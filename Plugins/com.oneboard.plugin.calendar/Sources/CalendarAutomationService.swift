@preconcurrency import EventKit
import Foundation

/// 日历非天气自动化服务：提供节假日、倒计时、EventKit 日程读取与幂等全天事件创建。
/// 所有返回均经过严格投影；未获 EventKit 授权时绝不静默弹窗，直接返回 `PERMISSION_REQUIRED`。
actor CalendarAutomationService {
    struct HolidaysArgs: Decodable, Sendable {
        let year: Int
        let region: String?
    }

    struct CountdownsArgs: Decodable, Sendable {
        let start: String?
        let end: String?
    }

    struct EventsArgs: Decodable, Sendable {
        let start: String
        let end: String
        let includeBirthdays: Bool
        let limit: Int
        let offset: Int
    }

    struct CreateAllDayArgs: Decodable, Sendable {
        let title: String
        let date: String
        let idempotencyKey: String
    }

    struct HolidayDayOutput: Encodable, Sendable {
        let date: String
        let name: String
        let type: String
        let isMakeupWorkday: Bool
    }

    struct HolidaysOutput: Encodable, Sendable {
        let year: Int
        let region: String
        let revision: Int
        let days: [HolidayDayOutput]
    }

    struct CountdownOutput: Encodable, Sendable {
        let id: String
        let title: String
        let date: String
        let daysRemaining: Int
    }

    struct CountdownsOutput: Encodable, Sendable {
        let items: [CountdownOutput]
    }

    struct EventOutput: Encodable, Sendable {
        let eventRef: String
        let title: String
        let start: String
        let end: String
        let isAllDay: Bool
        let isBirthday: Bool
        let isRecurring: Bool
        let calendarTitle: String
    }

    struct EventsOutput: Encodable, Sendable {
        let events: [EventOutput]
        let hasMore: Bool
    }

    struct CreateAllDayOutput: Encodable, Sendable {
        let eventRef: String
        let title: String
        let date: String
        let created: Bool
    }

    private struct ResultWrapper<T: Encodable>: Encodable { let result: T }

    private struct Receipt {
        let digest: String
        let output: CreateAllDayOutput
        let expiresAt: Date
    }

    struct Dependencies: Sendable {
        var now: @Sendable () -> Date
        var loadHolidayYear: @Sendable (Int) -> HolidayYear?
        var loadCountdowns: @Sendable () -> [CalendarCountdown]
        var eventKitAuthorized: @Sendable () -> Bool
        var fetchEvents: @Sendable (Date, Date, Bool) async -> [AppleCalendarEventItem]
        var createAllDay: @Sendable (String, Date) async -> String?

        static var live: Dependencies {
            Dependencies(
                now: { Date() },
                loadHolidayYear: { year in
                    let bundled = Bundle(for: HolidayStore.self).resourceURL?
                        .appendingPathComponent("Holidays/\(year).json")
                    if let bundled, let data = try? Data(contentsOf: bundled),
                       let decoded = HolidayYear.decode(data, year: year) {
                        return decoded
                    }
                    let cached = URL.applicationSupportDirectory
                        .appendingPathComponent("OneBoard/Calendar/Holidays/cn/v1/\(year).plist")
                    struct DiskCache: Decodable { let data: Data? }
                    if let raw = try? Data(contentsOf: cached),
                       let disk = try? PropertyListDecoder().decode(DiskCache.self, from: raw),
                       let decoded = HolidayYear.decode(disk.data, year: year) {
                        return decoded
                    }
                    return nil
                },
                loadCountdowns: {
                    guard let data = UserDefaults.standard.data(forKey: "calendar.countdowns"),
                          let decoded = try? JSONDecoder().decode([CalendarCountdown].self, from: data) else {
                        return []
                    }
                    return decoded
                },
                eventKitAuthorized: {
                    EKEventStore.authorizationStatus(for: .event) == .fullAccess
                },
                fetchEvents: { start, end, includeBirthdays in
                    let store = AppleEventKitStore.shared.eventStore
                    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
                    let found = store.events(matching: predicate)
                    return found.compactMap { ev in
                        guard let s = ev.startDate, let e = ev.endDate else { return nil }
                        let isBirthday = ev.calendar.type == .birthday
                        if isBirthday && !includeBirthdays { return nil }
                        return AppleCalendarEventItem(
                            id: ev.eventIdentifier ?? UUID().uuidString,
                            eventIdentifier: ev.eventIdentifier ?? "",
                            title: ev.title ?? "",
                            startDate: s,
                            endDate: e,
                            isAllDay: ev.isAllDay,
                            isBirthday: isBirthday,
                            isRecurring: ev.hasRecurrenceRules,
                            calendarTitle: ev.calendar.title,
                            colorRed: 0, colorGreen: 0, colorBlue: 0
                        )
                    }.sorted { $0.startDate < $1.startDate }
                },
                createAllDay: { title, date in
                    await MainActor.run {
                        AppleCalendarSyncService.shared.createAllDayEvent(title: title, date: date)
                    }
                }
            )
        }
    }

    static let shared = CalendarAutomationService(dependencies: .live)

    private let deps: Dependencies
    private var receipts: [String: Receipt] = [:]
    private let receiptTTL: TimeInterval = 86_400

    init(dependencies: Dependencies) {
        self.deps = dependencies
    }

    func perform(_ requestJSON: String, beginCommit: @escaping @Sendable () -> Bool) async throws -> String {
        struct Header: Decodable {
            let actionID: String
            let subject: UUID
            let domain: UUID
            let digest: String
        }
        guard let data = requestJSON.data(using: .utf8),
              let header = try? JSONDecoder().decode(Header.self, from: data) else {
            throw PluginAutomationError.invalidInput
        }
        switch header.actionID {
        case "calendar.holidays":
            let req = try PluginAutomationRequest<HolidaysArgs>.decode(requestJSON)
            return encodeResult(try holidays(req.arguments))
        case "calendar.countdowns":
            let req = try PluginAutomationRequest<CountdownsArgs>.decode(requestJSON)
            return encodeResult(try countdowns(req.arguments))
        case "calendar.events":
            let req = try PluginAutomationRequest<EventsArgs>.decode(requestJSON)
            return encodeResult(try await events(req.arguments))
        case "calendar.create_all_day":
            let req = try PluginAutomationRequest<CreateAllDayArgs>.decode(requestJSON)
            let out = try await createAllDay(req.arguments, subject: req.subject, domain: req.domain,
                                             digest: req.digest, beginCommit: beginCommit)
            return encodeResult(out)
        default:
            throw PluginAutomationError.denied
        }
    }

    func holidays(_ args: HolidaysArgs) throws -> HolidaysOutput {
        let region = (args.region ?? "CN").uppercased()
        guard region == "CN", (2020...2035).contains(args.year) else {
            throw PluginAutomationError.invalidInput
        }
        guard let yearData = deps.loadHolidayYear(args.year) else {
            throw PluginAutomationError.denied
        }
        let days = yearData.days.sorted { $0.key < $1.key }.map { date, entry in
            HolidayDayOutput(date: date, name: entry.name, type: entry.type, isMakeupWorkday: entry.work)
        }
        return HolidaysOutput(year: args.year, region: region, revision: Int(yearData.revision), days: days)
    }

    func countdowns(_ args: CountdownsArgs) throws -> CountdownsOutput {
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: deps.now())
        let startDate = try args.start.map { raw -> Date in
            guard let d = parseStrictDate(raw, timeZone: cal.timeZone) else { throw PluginAutomationError.invalidInput }
            return d
        }
        let endDate = try args.end.map { raw -> Date in
            guard let d = parseStrictDate(raw, timeZone: cal.timeZone) else { throw PluginAutomationError.invalidInput }
            return d
        }
        if let s = startDate, let e = endDate, s > e { throw PluginAutomationError.invalidInput }
        let items = deps.loadCountdowns().compactMap { cd -> CountdownOutput? in
            let day = cal.startOfDay(for: cd.date)
            if let s = startDate, day < s { return nil }
            if let e = endDate, day > e { return nil }
            let remaining = cal.dateComponents([.day], from: today, to: day).day ?? 0
            return CountdownOutput(
                id: cd.id.uuidString,
                title: String(cd.title.prefix(128)),
                date: formatDate(day, timeZone: cal.timeZone),
                daysRemaining: remaining
            )
        }.sorted { $0.date < $1.date }
        return CountdownsOutput(items: Array(items.prefix(100)))
    }

    func events(_ args: EventsArgs) async throws -> EventsOutput {
        guard deps.eventKitAuthorized() else { throw PluginAutomationError.permissionRequired }
        let cal = Calendar.current
        guard let start = parseStrictDate(args.start, timeZone: cal.timeZone),
              let endDay = parseStrictDate(args.end, timeZone: cal.timeZone),
              start <= endDay,
              let endExclusive = cal.date(byAdding: .day, value: 1, to: endDay) else {
            throw PluginAutomationError.invalidInput
        }
        guard (1...50).contains(args.limit), args.offset >= 0 else {
            throw PluginAutomationError.invalidInput
        }
        let found = await deps.fetchEvents(start, endExclusive, args.includeBirthdays)
        let slice = Array(found.dropFirst(args.offset).prefix(args.limit))
        let iso = ISO8601DateFormatter()
        let out = slice.map { ev in
            EventOutput(
                eventRef: ev.eventIdentifier.isEmpty ? ev.id : String(ev.eventIdentifier.prefix(128)),
                title: String(ev.title.prefix(200)),
                start: iso.string(from: ev.startDate),
                end: iso.string(from: ev.endDate),
                isAllDay: ev.isAllDay,
                isBirthday: ev.isBirthday,
                isRecurring: ev.isRecurring,
                calendarTitle: String(ev.calendarTitle.prefix(128))
            )
        }
        return EventsOutput(events: out, hasMore: found.count > args.offset + args.limit)
    }

    func createAllDay(
        _ args: CreateAllDayArgs,
        subject: UUID,
        domain: UUID,
        digest: String,
        beginCommit: @escaping @Sendable () -> Bool
    ) async throws -> CreateAllDayOutput {
        guard deps.eventKitAuthorized() else { throw PluginAutomationError.permissionRequired }
        let trimmed = args.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 200 else { throw PluginAutomationError.invalidInput }
        guard let date = parseStrictDate(args.date, timeZone: Calendar.current.timeZone) else {
            throw PluginAutomationError.invalidInput
        }
        let now = deps.now()
        receipts = receipts.filter { $0.value.expiresAt > now }
        let key = "\(subject.uuidString)|\(domain.uuidString)|\(args.idempotencyKey)"
        if let existing = receipts[key] {
            guard existing.digest == digest else { throw PluginAutomationError.conflict }
            return existing.output
        }
        guard beginCommit() else { throw PluginAutomationError.denied }
        guard let eventID = await deps.createAllDay(trimmed, date), !eventID.isEmpty else {
            throw PluginAutomationError.unknown
        }
        let output = CreateAllDayOutput(
            eventRef: String(eventID.prefix(128)),
            title: trimmed,
            date: args.date,
            created: true
        )
        receipts[key] = Receipt(digest: digest, output: output, expiresAt: now.addingTimeInterval(receiptTTL))
        return output
    }

    private func encodeResult<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(ResultWrapper(result: value)) else {
            return PluginAutomationError.unknown.response
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func parseStrictDate(_ raw: String, timeZone: TimeZone) -> Date? {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = timeZone
        fmt.isLenient = false
        guard let parsed = fmt.date(from: raw), fmt.string(from: parsed) == raw else { return nil }
        return parsed
    }

    private func formatDate(_ date: Date, timeZone: TimeZone) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = timeZone
        return fmt.string(from: date)
    }
}
