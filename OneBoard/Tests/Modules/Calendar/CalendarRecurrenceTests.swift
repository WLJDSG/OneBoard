import XCTest
@testable import OneBoardKit

final class CalendarRecurrenceTests: XCTestCase {
    private struct LegacyCountdown: Codable {
        var id = UUID()
        let title: String
        let date: Date
        var calendarEventIdentifier: String?
        var priority: Priority?
        var reminderDate: Date?
    }

    func testLegacyCountdownDecodesWithoutRecurrence() throws {
        let legacy = LegacyCountdown(title: "旧倒数日", date: Date())
        let data = try JSONEncoder().encode(legacy)
        let decoded = try JSONDecoder().decode(CalendarCountdown.self, from: data)
        XCTAssertNil(decoded.recurrence)
    }

    func testRecurrenceRoundTrips() throws {
        let countdown = CalendarCountdown(title: "每天", date: Date(), recurrence: .daily)
        let data = try JSONEncoder().encode(countdown)
        let decoded = try JSONDecoder().decode(CalendarCountdown.self, from: data)
        XCTAssertEqual(decoded.recurrence, .daily)
        XCTAssertEqual(CalendarRecurrence.allCases.map(\.rawValue), ["none", "daily", "weekly", "monthly", "yearly"])
    }
}
