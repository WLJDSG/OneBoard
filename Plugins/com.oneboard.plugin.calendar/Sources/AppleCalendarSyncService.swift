import AppKit
@preconcurrency import EventKit
import SwiftUI

/// 日历面板展示的系统日历日程条目
struct AppleCalendarEventItem: Identifiable, Equatable, Sendable {
    let id: String
    let eventIdentifier: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let isBirthday: Bool
    let isRecurring: Bool
    let calendarTitle: String
    let colorRed: Double
    let colorGreen: Double
    let colorBlue: Double

    var accentColor: Color {
        Color(red: colorRed, green: colorGreen, blue: colorBlue)
    }
}

/// OneBoard 日历与 macOS 系统日历（iCloud）同步服务
@MainActor
final class AppleCalendarSyncService: ObservableObject {
    static let shared = AppleCalendarSyncService()

    @Published private(set) var eventsByDay: [Date: [AppleCalendarEventItem]] = [:]
    @Published private(set) var upcomingBirthdays: [AppleCalendarEventItem] = []

    private let store: EKEventStore
    private let defaults: UserDefaults
    private var loadedMonth: Date = Date()
    private var loadedCalendar: Calendar = .current
    private let hasAccess: () -> Bool
    private var running = false
    private var observationID = UUID()
    private var observer: NSObjectProtocol?
    private var debounceTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var lastLocalMutationAt: Date = .distantPast

    init(store: EKEventStore = AppleEventKitStore.shared.eventStore, defaults: UserDefaults = .standard,
         hasAccess: @escaping () -> Bool = { EKEventStore.authorizationStatus(for: .event) == .fullAccess }) {
        self.hasAccess = hasAccess
        self.store = store
        self.defaults = defaults
    }

    var isEnabled: Bool {
        running && defaults.bool(forKey: Constants.UserDefaultsKeys.calendarSyncWithAppleCalendar)
            && hasAccess()
    }

    func startObserving() {
        running = true
        updateObservation()
    }

    func stopObserving() {
        running = false
        updateObservation()
    }

    private func updateObservation() {
        guard isEnabled else {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            observationID = UUID()
            debounceTask?.cancel()
            debounceTask = nil
            loadTask?.cancel()
            loadTask = nil
            loadGeneration &+= 1
            if !eventsByDay.isEmpty { eventsByDay = [:] }
            if !upcomingBirthdays.isEmpty { upcomingBirthdays = [] }
            return
        }
        guard observer == nil else { return }
        let id = observationID
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.observationID == id, self.isEnabled else { return }
                if Date().timeIntervalSince(self.lastLocalMutationAt) < 1.0 {
                    return
                }
                self.debounceTask?.cancel()
                self.debounceTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard !Task.isCancelled else { return }
                    self.reloadCurrentMonth()
                }
            }
        }
    }

    func reloadCurrentMonth() {
        loadMonth(containing: loadedMonth, calendar: loadedCalendar)
    }

    func loadMonth(containing date: Date, calendar: Calendar = .current) {
        loadedMonth = date
        loadedCalendar = calendar

        updateObservation()
        guard isEnabled else { return }
        guard let monthInterval = calendar.dateInterval(of: .month, for: date),
              let rangeStart = calendar.date(byAdding: .day, value: -7, to: monthInterval.start),
              let rangeEnd = calendar.date(byAdding: .day, value: 14, to: monthInterval.end) else {
            return
        }

        loadTask?.cancel()
        loadGeneration &+= 1
        let currentGeneration = loadGeneration
        let store = self.store

        loadTask = Task { @MainActor [weak self] in
            let fetch = Task.detached(priority: .userInitiated) {
                store.refreshSourcesIfNecessary()
                let grouped = Self.fetchGroupedEvents(store: store, rangeStart: rangeStart, rangeEnd: rangeEnd, calendar: calendar)
                let birthdays = Self.fetchUpcomingBirthdays(store: store, calendar: calendar)
                return (grouped, birthdays)
            }
            let (grouped, birthdays) = await withTaskCancellationHandler {
                await fetch.value
            } onCancel: { fetch.cancel() }
            guard !Task.isCancelled,
                  let self,
                  self.loadGeneration == currentGeneration,
                  self.isEnabled else { return }
            self.eventsByDay = grouped
            self.upcomingBirthdays = birthdays
        }
    }

    private nonisolated static func fetchUpcomingBirthdays(
        store: EKEventStore,
        calendar: Calendar
    ) -> [AppleCalendarEventItem] {
        let birthdayCalendars = store.calendars(for: .event).filter { $0.type == .birthday }
        guard !birthdayCalendars.isEmpty else { return [] }
        let start = calendar.startOfDay(for: Date())
        guard let end = calendar.date(byAdding: .day, value: 90, to: start) else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: birthdayCalendars)
        let ekEvents = store.events(matching: predicate)

        var seen = Set<String>()
        var results: [AppleCalendarEventItem] = []
        for event in ekEvents {
            guard !Task.isCancelled, let startDate = event.startDate else { continue }
            let day = calendar.startOfDay(for: startDate)
            let dedupKey = "\(event.title ?? "")-\(Int(day.timeIntervalSince1970))"
            guard seen.insert(dedupKey).inserted else { continue }
            results.append(makeItem(from: event, startDate: day))
        }
        return results.sorted { $0.startDate < $1.startDate }
    }

    private nonisolated static func fetchGroupedEvents(
        store: EKEventStore,
        rangeStart: Date,
        rangeEnd: Date,
        calendar: Calendar
    ) -> [Date: [AppleCalendarEventItem]] {
        let predicate = store.predicateForEvents(withStart: rangeStart, end: rangeEnd, calendars: nil)
        let ekEvents = store.events(matching: predicate)

        var grouped: [Date: [AppleCalendarEventItem]] = [:]
        let minDay = calendar.startOfDay(for: rangeStart)
        let maxDay = calendar.startOfDay(for: rangeEnd)

        for event in ekEvents {
            guard !Task.isCancelled else { return [:] }
            guard let startDate = event.startDate else { continue }
            let item = makeItem(from: event, startDate: startDate)
            let eventStartDay = max(minDay, calendar.startOfDay(for: startDate))

            // 处理全天事件 endDate 落在次日 00:00:00 的情况，避免误占下一天。
            var effectiveEnd = event.endDate ?? startDate
            if effectiveEnd > startDate && calendar.startOfDay(for: effectiveEnd) == effectiveEnd {
                effectiveEnd = effectiveEnd.addingTimeInterval(-1)
            }
            let eventEndDay = min(maxDay, calendar.startOfDay(for: effectiveEnd))

            var day = eventStartDay
            while day <= eventEndDay {
                grouped[day, default: []].append(item)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }

        for (day, list) in grouped {
            grouped[day] = list.sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                return lhs.title < rhs.title
            }
        }

        return grouped
    }

    func events(on date: Date, calendar: Calendar = .current) -> [AppleCalendarEventItem] {
        guard !eventsByDay.isEmpty else { return [] }
        return eventsByDay[calendar.startOfDay(for: date)] ?? []
    }

    func createAllDayEvent(title: String, date: Date, reminderDate: Date? = nil, recurrence: CalendarRecurrence = .none) -> String? {
        guard isEnabled else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let calendar = store.defaultCalendarForNewEvents ?? store.calendars(for: .event).first else {
            return nil
        }

        let dayStart = Calendar.current.startOfDay(for: date)
        let event = EKEvent(eventStore: store)
        event.title = trimmed
        event.isAllDay = true
        event.startDate = dayStart
        event.endDate = dayStart
        event.calendar = calendar
        if let reminderDate {
            event.addAlarm(EKAlarm(absoluteDate: reminderDate))
        }
        if let rule = recurrenceRule(for: recurrence) {
            event.addRecurrenceRule(rule)
        }

        do {
            lastLocalMutationAt = Date()
            try store.save(event, span: .thisEvent, commit: true)
            reloadCurrentMonth()
            return event.eventIdentifier
        } catch {
            AppLogger.todo.error("[AppleCalendarSync] 创建系统日历事件失败: \(error)")
            return nil
        }
    }

    private func recurrenceRule(for recurrence: CalendarRecurrence) -> EKRecurrenceRule? {
        let frequency: EKRecurrenceFrequency
        switch recurrence {
        case .none: return nil
        case .daily: frequency = .daily
        case .weekly: frequency = .weekly
        case .monthly: frequency = .monthly
        case .yearly: frequency = .yearly
        }
        return EKRecurrenceRule(recurrenceWith: frequency, interval: 1, end: nil)
    }

    func deleteEvent(identifier: String?, deleteSeries: Bool = false) {
        guard isEnabled, let identifier, !identifier.isEmpty,
              let event = store.event(withIdentifier: identifier) else { return }
        do {
            lastLocalMutationAt = Date()
            let span: EKSpan = deleteSeries && (event.hasRecurrenceRules || event.recurrenceRules?.isEmpty == false)
                ? .futureEvents
                : .thisEvent
            try store.remove(event, span: span, commit: true)
            reloadCurrentMonth()
        } catch {
            AppLogger.todo.error("[AppleCalendarSync] 删除系统日历事件失败: \(error)")
        }
    }

    private nonisolated static func makeItem(from event: EKEvent, startDate: Date) -> AppleCalendarEventItem {
        let srgb = event.calendar?.color?.usingColorSpace(.sRGB)
        let red = Double(srgb?.redComponent ?? 0.2)
        let green = Double(srgb?.greenComponent ?? 0.5)
        let blue = Double(srgb?.blueComponent ?? 0.95)
        let eventID = event.eventIdentifier ?? UUID().uuidString
        let occurrenceStamp = Int(startDate.timeIntervalSince1970)
        return AppleCalendarEventItem(
            id: "\(eventID)-\(occurrenceStamp)",
            eventIdentifier: eventID,
            title: event.title ?? "",
            startDate: startDate,
            endDate: event.endDate ?? startDate,
            isAllDay: event.isAllDay,
            isBirthday: event.calendar?.type == .birthday,
            isRecurring: !(event.recurrenceRules?.isEmpty ?? true),
            calendarTitle: event.calendar?.title ?? "",
            colorRed: red,
            colorGreen: green,
            colorBlue: blue
        )
    }
}
