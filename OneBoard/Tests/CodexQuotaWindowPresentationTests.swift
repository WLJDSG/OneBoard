import XCTest
@testable import OneBoardKit

final class CodexQuotaWindowPresentationTests: XCTestCase {
    func testThirtyMinuteWindowUsesActualFractionalHours() {
        XCTAssertEqual(QuotaWindowDuration.label(minutes: Optional(30)), duration("0.5 小时", "0.5 hours"))
    }

    func testOneDayBoundaryStaysInHoursAndLongerWindowUsesDays() {
        XCTAssertEqual(QuotaWindowDuration.label(minutes: Optional(1440)), duration("24 小时", "24 hours"))
        XCTAssertEqual(QuotaWindowDuration.label(minutes: Optional(2880)), duration("2 天", "2 days"))
    }

    func testThirtyDayWindowIsNotPresentedAsWeekly() {
        XCTAssertEqual(QuotaWindowDuration.label(minutes: Optional(43_200)), duration("30 天", "30 days"))
    }

    func testMissingOrInvalidDurationDoesNotGuessHoursOrDays() {
        for minutes: Int? in [nil, 0, -1] {
            XCTAssertEqual(QuotaWindowDuration.label(minutes: minutes), unknownWindowTitle)
        }
    }

    func testOfficialQuotaUsesActualDurationsInHistoricalShortAndLongSlots() {
        let value = presentation(short: 30, long: 43_200)
        XCTAssertEqual(
            value,
            AIProviderQuotaPresentation(
                text: "额度：PRO · \(duration("0.5 小时", "0.5 hours")) 82% · \(duration("30 天", "30 days")) 61% · work@example.com",
                tone: .normal
            )
        )
    }

    func testOfficialQuotaKeepsOneDayAndTwoDayWindowLengths() {
        XCTAssertEqual(
            presentation(short: 1440, long: 2880).text,
            "额度：PRO · \(duration("24 小时", "24 hours")) 82% · \(duration("2 天", "2 days")) 61% · work@example.com"
        )
    }

    func testOfficialQuotaRetainsPercentagesWhenWindowDurationsAreAbsent() {
        XCTAssertEqual(
            presentation(short: nil, long: nil).text,
            "额度：PRO · \(unknownWindowTitle) 82% · \(unknownWindowTitle) 61% · work@example.com"
        )
    }

    private func presentation(short: Int?, long: Int?) -> AIProviderQuotaPresentation {
        let profile = AIProviderProfile(client: .codex, kind: .official, title: "Official", model: "test")
        let account = CodexAccountProfile(
            title: "work@example.com",
            planType: "pro",
            status: CodexAccountStatusSnapshot(
                fiveHour: CodexUsageWindowSnapshot(remainingPercent: 82, resetAt: nil, windowMinutes: short),
                weekly: CodexUsageWindowSnapshot(remainingPercent: 61, resetAt: nil, windowMinutes: long),
                resetCreditsAvailable: nil,
                subscriptionActiveUntil: nil,
                fetchedAt: Date(timeIntervalSince1970: 1_800_000_000)
            )
        )
        return AIProviderQuotaPresentation.make(profile: profile, activeCodexAccount: account)
    }

    private func duration(_ chinese: String, _ english: String) -> String {
        L10n.language == "en" ? english : chinese
    }

    private var unknownWindowTitle: String {
        switch L10n.language {
        case "en": return "Limit window"
        case "zh-Hant": return "額度窗口"
        default: return "额度窗口"
        }
    }
}
