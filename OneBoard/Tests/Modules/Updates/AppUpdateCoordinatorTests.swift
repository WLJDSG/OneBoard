import XCTest
@testable import OneBoardKit

@MainActor
final class AppUpdateCoordinatorTests: XCTestCase {
    private func makeRelease(_ versionString: String, notes: String = "- Update") -> UpdateRelease {
        UpdateRelease(
            tagName: "v\(versionString)",
            version: AppVersion(parsing: versionString)!,
            title: "OneBoard v\(versionString)",
            notes: notes,
            publishedAt: Date(timeIntervalSince1970: 1_764_662_400),
            releasePageURL: URL(string: "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v\(versionString)")!,
            dmgAsset: UpdateAsset(
                name: "OneBoard.dmg",
                size: 1024,
                downloadURL: URL(string: "https://example.com/OneBoard.dmg")!
            ),
            sha256Asset: nil
        )
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "com.oneboard.tests.updates.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testManualCheckUpToDateAndUpdateAvailableWithSkipBehavior() async {
        let defaults = makeDefaults()
        var currentTime = Date(timeIntervalSince1970: 1_764_662_400)
        var promptCount = 0

        let client = StubReleaseClient(releases: [makeRelease("1.0.1")])
        let installer = StubUpdateInstaller()
        let coordinator = AppUpdateCoordinator(
            client: client,
            installer: installer,
            defaults: defaults,
            currentVersion: AppVersion(major: 1, minor: 0, patch: 1),
            now: { currentTime },
            onPromptUpdate: { _ in promptCount += 1 }
        )

        await coordinator.checkForUpdates(manual: true)
        XCTAssertEqual(coordinator.state, .upToDate(AppVersion(major: 1, minor: 0, patch: 1)))
        XCTAssertEqual(promptCount, 0)
        XCTAssertEqual(coordinator.lastCheckedAt, currentTime)

        // 发现新版本并自动弹窗
        client.releases = [makeRelease("1.0.3"), makeRelease("1.0.2"), makeRelease("1.0.1")]
        currentTime = currentTime.addingTimeInterval(3600)
        await coordinator.checkForUpdates(manual: false)
        XCTAssertEqual(coordinator.availableRelease?.version, AppVersion(major: 1, minor: 0, patch: 3))
        XCTAssertEqual(coordinator.incrementalReleases.map(\.version.rawString), ["1.0.3", "1.0.2"])
        XCTAssertEqual(promptCount, 1)

        // 用户跳过该版本后，自动检查不再打扰，但手动检查仍弹窗
        coordinator.skipAvailableVersion()
        XCTAssertEqual(coordinator.skippedVersion, "1.0.3")

        await coordinator.checkForUpdates(manual: false)
        XCTAssertEqual(promptCount, 1)

        await coordinator.checkForUpdates(manual: true)
        XCTAssertEqual(promptCount, 2)
    }

    func testRejectedUpdateDiscardsLateProgress() async throws {
        let installer = StubUpdateInstaller()
        installer.failure = .checksumMismatch
        let coordinator = AppUpdateCoordinator(
            client: StubReleaseClient(releases: [makeRelease("1.1.0")]),
            installer: installer, defaults: makeDefaults(),
            currentVersion: AppVersion(major: 1, minor: 0, patch: 1))
        await coordinator.checkForUpdates(manual: true)
        coordinator.startUpdate()
        for _ in 0..<100 where coordinator.state.isBusy { try await Task.sleep(for: .milliseconds(5)) }
        guard case .failed = coordinator.state else { return XCTFail("Expected checksum failure") }
        let state = coordinator.state
        let delayed = try XCTUnwrap(installer.progress)
        delayed(.verifying)
        delayed(.installing)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(coordinator.state, state)
    }

    func testSixHourAutoCheckIntervalAndWakeScheduling() {
        let defaults = makeDefaults()
        let start = Date(timeIntervalSince1970: 1_764_662_400)
        defaults.set(start.timeIntervalSince1970, forKey: Constants.UserDefaultsKeys.updateLastCheckedAt)

        let coordinator = AppUpdateCoordinator(
            client: StubReleaseClient(releases: []),
            installer: StubUpdateInstaller(),
            defaults: defaults,
            currentVersion: AppVersion(major: 1, minor: 0, patch: 1),
            now: { start },
            onPromptUpdate: { _ in }
        )

        XCTAssertFalse(coordinator.shouldPerformAutoCheck(at: start.addingTimeInterval(5 * 3600)))
        XCTAssertTrue(coordinator.shouldPerformAutoCheck(at: start.addingTimeInterval(6 * 3600)))

        coordinator.autoCheckEnabled = false
        XCTAssertFalse(coordinator.shouldPerformAutoCheck(at: start.addingTimeInterval(12 * 3600)))
    }
}

private final class StubReleaseClient: GitHubReleaseClientProtocol, @unchecked Sendable {
    var releases: [UpdateRelease]

    init(releases: [UpdateRelease]) {
        self.releases = releases
    }

    func fetchReleases(bypassCache: Bool) async throws -> [UpdateRelease] {
        releases
    }
}

private final class StubUpdateInstaller: AppUpdateInstalling {
    var progress: (@Sendable (UpdateInstallStage) -> Void)?
    var failure: AppUpdateInstallError?

    func install(
        release: UpdateRelease,
        onStage: @escaping @Sendable (UpdateInstallStage) -> Void
    ) async throws {
        progress = onStage
        if let failure { throw failure }
    }

    func cancelCurrentDownload() {}
}
