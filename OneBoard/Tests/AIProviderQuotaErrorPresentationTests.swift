import XCTest
@testable import OneBoardKit

final class AIProviderQuotaErrorPresentationTests: XCTestCase {
    func testFailedRefreshKeepsCachedQuotaAndShowsActualErrorAndSnapshotTime() {
        let account = makeAccount(error: "HTTP 503：upstream unavailable")

        let value = AIProviderQuotaPresentation.make(profile: profile, activeCodexAccount: account)

        XCTAssertEqual(value.tone, .warning)
        XCTAssertTrue(value.text.contains("刷新失败"))
        XCTAssertTrue(value.text.contains("上次成功值"))
        XCTAssertTrue(value.detail?.contains("HTTP 503：upstream unavailable") == true)
        XCTAssertTrue(value.text.contains("82%"))
        XCTAssertTrue(value.text.contains("61%"))
        XCTAssertTrue(value.text.contains("PRO"))
        XCTAssertTrue(value.text.contains(account.title))
        XCTAssertTrue(value.detail?.contains(L10n.tr("上次成功")) == true)
        XCTAssertTrue(value.detail?.contains(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened)) == true)
        XCTAssertFalse(value.text.contains("HTTP 503"))
    }

    func testErrorWithoutSnapshotShowsActualServerFailure() {
        var account = makeAccount(error: "HTTP 401：workspace authorization expired")
        account.status = nil

        let value = AIProviderQuotaPresentation.make(profile: profile, activeCodexAccount: account)

        XCTAssertEqual(value.tone, .warning)
        XCTAssertTrue(value.detail?.contains("HTTP 401：workspace authorization expired") == true)
        XCTAssertFalse(value.text.contains("82%"))
        XCTAssertFalse(value.text.contains(L10n.tr("上次成功")))
    }

    func testSuccessfulRefreshClearsErrorPresentationAndKeepsQuota() {
        var account = makeAccount(error: "HTTP 503：upstream unavailable")
        account.statusError = nil

        let value = AIProviderQuotaPresentation.make(profile: profile, activeCodexAccount: account)

        XCTAssertEqual(value.tone, .normal)
        XCTAssertTrue(value.text.contains("82%"))
        XCTAssertTrue(value.text.contains("61%"))
        XCTAssertFalse(value.text.contains("HTTP 503"))
        XCTAssertFalse(value.text.contains(L10n.tr("上次成功")))
        XCTAssertNil(value.detail)
    }

    private var profile: AIProviderProfile {
        AIProviderProfile(client: .codex, kind: .official, title: "Official", model: "test")
    }

    private var snapshot: CodexAccountStatusSnapshot {
        CodexAccountStatusSnapshot(
            fiveHour: CodexUsageWindowSnapshot(remainingPercent: 82, resetAt: nil, windowMinutes: 300),
            weekly: CodexUsageWindowSnapshot(remainingPercent: 61, resetAt: nil, windowMinutes: 10_080),
            resetCreditsAvailable: nil,
            subscriptionActiveUntil: nil,
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func makeAccount(error: String?) -> CodexAccountProfile {
        CodexAccountProfile(title: "work@example.invalid", planType: "pro", status: snapshot, statusError: error)
    }
}
