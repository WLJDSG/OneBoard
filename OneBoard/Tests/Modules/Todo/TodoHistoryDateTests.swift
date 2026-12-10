import XCTest
import GRDB
@testable import OneBoardKit
@testable import OneBoardPersistence

final class TodoHistoryDateTests: XCTestCase {
    private func repository() throws -> TodoRepository {
        let queue = try DatabaseQueue()
        try queue.write {
            try V3_CreateTodoTable.migrate($0)
            try V4_AddTodoSortOrder.migrate($0)
            try V10_AddTodoReminderIdentifier.migrate($0)
            try V11_AddTodoListMetadata.migrate($0)
        }
        return TodoRepository(dbManager: DatabaseManager(queue: queue))
    }

    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func complete(_ repository: TodoRepository, at time: String) async throws {
        _ = try await repository.insert(TodoItem(text: "history fixture", isCompleted: true, completedAt: date(time)))
    }

    func testShanghaiMidnightGroupsAndCountsTheLocalDay() async throws {
        let repository = try repository()
        try await complete(repository, at: "2026-10-01T15:59:59Z")
        try await complete(repository, at: "2026-10-01T16:00:00Z")
        try await complete(repository, at: "2026-10-01T20:00:00Z")
        let counts = try await repository.dailyCompletionCount(days: 2, now: date("2026-10-01T20:01:00Z"), calendar: calendar("Asia/Shanghai"))
        XCTAssertEqual(counts.map(\.date), ["2026-10-01", "2026-10-02"])
        XCTAssertEqual(counts.map(\.count), [1, 2])
    }

    func testNegativeOffsetDoesNotMoveLateEveningIntoTomorrow() async throws {
        let repository = try repository()
        try await complete(repository, at: "2026-10-02T03:59:59Z")
        try await complete(repository, at: "2026-10-02T04:00:00Z")
        let counts = try await repository.dailyCompletionCount(days: 1, now: date("2026-10-02T03:59:59Z"), calendar: calendar("America/New_York"))
        XCTAssertEqual(counts.map(\.date), ["2026-10-01"])
        XCTAssertEqual(counts.map(\.count), [1])
    }

    func testThirtyDaysUsesInclusiveFirstLocalDayAndExclusiveTomorrow() async throws {
        let repository = try repository()
        for time in ["2026-09-02T15:59:59Z", "2026-09-02T16:00:00Z", "2026-10-02T15:59:59Z", "2026-10-02T16:00:00Z"] {
            try await complete(repository, at: time)
        }
        _ = try await repository.insert(TodoItem(text: "unfinished", completedAt: date("2026-10-01T20:00:00Z")))
        _ = try await repository.insert(TodoItem(text: "no timestamp", isCompleted: true))
        let counts = try await repository.dailyCompletionCount(now: date("2026-10-01T20:00:00Z"), calendar: calendar("Asia/Shanghai"))
        XCTAssertEqual(counts.map(\.date), ["2026-09-03", "2026-10-02"])
        XCTAssertEqual(counts.map(\.count), [1, 1])
    }

    func testDSTDaysIncludeBothRepeatedHoursAndUseCalendarBoundaries() async throws {
        let repository = try repository()
        for time in ["2026-11-01T03:59:59Z", "2026-11-01T04:00:00Z", "2026-11-01T05:30:00Z", "2026-11-01T06:30:00Z", "2026-11-02T04:59:59Z", "2026-11-02T05:00:00Z"] {
            try await complete(repository, at: time)
        }
        let counts = try await repository.dailyCompletionCount(days: 1, now: date("2026-11-01T12:00:00Z"), calendar: calendar("America/New_York"))
        XCTAssertEqual(counts.map(\.date), ["2026-11-01"])
        XCTAssertEqual(counts.map(\.count), [4])
    }

    func testNonPositiveRangesAreEmpty() async throws {
        let repository = try repository()
        try await complete(repository, at: "2026-10-01T20:00:00Z")
        for days in [0, -1, Int.min] {
            let counts = try await repository.dailyCompletionCount(days: days)
            XCTAssertTrue(counts.isEmpty)
        }
    }
}
