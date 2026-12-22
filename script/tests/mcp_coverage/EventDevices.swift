import AppKit
import EventKit

extension Constants.UserDefaultsKeys {
    static let calendarSyncWithAppleCalendar = "calendar_sync_with_apple_calendar"
}

// These values replace only the EventKit boundary. Date handling, sorting, mapping, sync and storage
// run in the official calendar and todo sources.
struct FixtureBook {
    let type: EKCalendarType = .local
    let title = "Fixtures"
    let color: NSColor? = nil
}

final class FixtureEvent {
    var title: String?
    var startDate: Date?
    var endDate: Date?
    var eventIdentifier: String? = UUID().uuidString
    var isAllDay = false
    var calendar: FixtureBook?
    var recurrenceRules: [EKRecurrenceRule]? = []
    var hasRecurrenceRules: Bool { recurrenceRules?.isEmpty == false }
    var alarms = [EKAlarm]()
    func addAlarm(_ alarm: EKAlarm) { alarms.append(alarm) }
    func addRecurrenceRule(_ rule: EKRecurrenceRule) { recurrenceRules?.append(rule) }
}

final class FixtureCalendar: @unchecked Sendable {
    let defaultCalendarForNewEvents: FixtureBook? = FixtureBook()
    private let lock = NSLock()
    private var records = [FixtureEvent]()
    private(set) var removedSpan: EKSpan?
    func refreshSourcesIfNecessary() {}
    func calendars(for type: EKEntityType) -> [FixtureBook] { [FixtureBook()] }
    func predicateForEvents(withStart from: Date, end: Date, calendars: [FixtureBook]?) -> DateInterval {
        DateInterval(start: from, end: end)
    }
    func events(matching filter: DateInterval) -> [FixtureEvent] {
        lock.withLock { records.filter { filter.contains($0.startDate ?? .distantPast) } }
    }
    func save(_ event: FixtureEvent, span: EKSpan, commit: Bool) throws {
        precondition(commit && span == .thisEvent)
        lock.withLock { records.append(event) }
    }
    func remove(_ event: FixtureEvent, span: EKSpan, commit: Bool) throws {
        precondition(commit)
        lock.withLock { removedSpan = span; records.removeAll { $0 === event } }
    }
    func event(withIdentifier id: String) -> FixtureEvent? {
        lock.withLock { records.first { $0.eventIdentifier == id } }
    }
}

final class FixtureReminders: AppleRemindersBridge, @unchecked Sendable {
    var isAuthorized = true
    private let lock = NSLock()
    private var records = [String: AppleReminderRecord]()
    var count: Int { lock.withLock { records.count } }
    func availableLists() -> [AppleReminderListInfo] { [] }
    func createOrUpdate(todo: TodoItem) async -> AppleReminderRecord? {
        guard isAuthorized else { return nil }
        let record = AppleReminderRecord(identifier: todo.reminderIdentifier ?? UUID().uuidString, title: todo.text,
            priority: todo.priority, dueDate: todo.dueDate, isCompleted: todo.isCompleted,
            completionDate: todo.completedAt, listIdentifier: todo.listIdentifier, listName: "Sample", listColorHex: "#224466")
        lock.withLock { records[record.identifier] = record }
        return record
    }
    func delete(identifier: String) async { lock.withLock { records[identifier] = nil } }
    func fetchAllIncomplete(listIdentifiers: Set<String>?) async -> [AppleReminderRecord] {
        lock.withLock { records.values.filter { !$0.isCompleted && (listIdentifiers?.contains($0.listIdentifier ?? "") ?? true) } }
    }
    func fetchReminder(identifier: String) async -> AppleReminderRecord? {
        lock.withLock { records[identifier] }
    }
}

