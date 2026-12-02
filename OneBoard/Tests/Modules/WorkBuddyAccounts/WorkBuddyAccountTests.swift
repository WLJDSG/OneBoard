import XCTest
@testable import OneBoardKit

@MainActor
final class WorkBuddyAccountTests: XCTestCase {
    func testApplyWorkBuddyWritesModelsJSONPreservingExistingEntries() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("workbuddy-writer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let modelsURL = dir.appendingPathComponent("models.json")
        let initialJSON = """
        [
          {
            "id": "existing-model",
            "name": "Existing",
            "url": "https://example.com/v1/chat/completions",
            "apiKey": "old-key"
          }
        ]
        """
        try Data(initialJSON.utf8).write(to: modelsURL)

        let writer = AIModelConfigurationWriter(
            codexConfigURL: dir.appendingPathComponent("config.toml"),
            claudeSettingsURL: dir.appendingPathComponent("settings.json"),
            workBuddyModelsURL: modelsURL
        )

        let profile = AIProviderProfile(
            client: .workbuddy,
            kind: .custom,
            title: "DeepSeek",
            baseURL: "https://api.deepseek.com/v1",
            model: "deepseek-chat",
            presetID: "deepseek"
        )
        try writer.apply(profile, apiKey: "sk-test-123", routing: nil)

        let data = try Data(contentsOf: modelsURL)
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.first?["id"] as? String, "existing-model")
        let added = try XCTUnwrap(list.last)
        XCTAssertEqual(added["id"] as? String, "deepseek-chat")
        XCTAssertEqual(added["url"] as? String, "https://api.deepseek.com/v1/chat/completions")
        XCTAssertEqual(added["apiKey"] as? String, "sk-test-123")
    }

    func testWorkBuddyAddAndDailyCheckinUpdatesProfile() async throws {
        let suiteName = "oneboard-wb-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = WorkBuddyAccountStore(defaults: defaults)
        let vault = InMemoryWorkBuddyVault()
        let checkin = MockWorkBuddyCheckinProvider()
        let lifecycle = MockWorkBuddyLifecycle()
        let service = WorkBuddyAccountService(
            store: store,
            vault: vault,
            checkinService: checkin,
            lifecycle: lifecycle
        )

        let profile = try await service.addAccount(title: "测试账号", credentialInput: "wb_token_abc")
        XCTAssertEqual(service.profiles.count, 1)
        XCTAssertEqual(profile.checkinStatus?.todayCheckedIn, false)

        let updated = try await service.performCheckin(id: profile.id)
        XCTAssertEqual(updated.checkinStatus?.todayCheckedIn, true)
        XCTAssertEqual(updated.checkinStatus?.todayCredit, 100)
        XCTAssertEqual(updated.checkinStatus?.streakDays, 5)
    }
}

private final class InMemoryWorkBuddyVault: WorkBuddyCredentialVaulting {
    private var storage: [UUID: WorkBuddyCredential] = [:]
    func save(_ credential: WorkBuddyCredential, for accountID: UUID) throws { storage[accountID] = credential }
    func load(for accountID: UUID) throws -> WorkBuddyCredential {
        guard let c = storage[accountID] else { throw WorkBuddyAccountError.credentialMissing }
        return c
    }
    func delete(for accountID: UUID) throws { storage.removeValue(forKey: accountID) }
}

private final class MockWorkBuddyCheckinProvider: WorkBuddyCheckinProviding, @unchecked Sendable {
    func fetchCheckinStatus(credential: WorkBuddyCredential) async throws -> WorkBuddyCheckinStatus {
        WorkBuddyCheckinStatus(
            active: true,
            todayCheckedIn: false,
            streakDays: 4,
            dailyCredit: 100,
            todayCredit: 0,
            totalCredits: 400,
            checkedInDateKey: nil,
            lastError: nil,
            updatedAt: Date()
        )
    }

    func claimDailyCheckin(credential: WorkBuddyCredential) async throws -> WorkBuddyCheckinStatus {
        WorkBuddyCheckinStatus(
            active: true,
            todayCheckedIn: true,
            streakDays: 5,
            dailyCredit: 100,
            todayCredit: 100,
            totalCredits: 500,
            checkedInDateKey: WorkBuddyAccountProfile.todayDateKey(),
            lastError: nil,
            updatedAt: Date()
        )
    }
}

@MainActor
private final class MockWorkBuddyLifecycle: DesktopApplicationLifecycleControlling {
    var isRunning = false
    func closeAndWait() async throws { isRunning = false }
    func launch() async throws { isRunning = true }
}

// MARK: - WorkBuddy 设备码登录

final class WorkBuddyDeviceAuthTests: XCTestCase {
    private static func response(_ json: String, request: URLRequest) -> (Data, URLResponse) {
        (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func testBeginLoginParsesStateAndAuthURL() async throws {
        let service = WorkBuddyDeviceAuthService(dataLoader: { request in
            WorkBuddyDeviceAuthTests.response(
                "{\"code\":0,\"msg\":\"OK\",\"data\":{\"state\":\"state-123\",\"authUrl\":\"https://www.workbuddy.cn/login?state=state-123\"}}",
                request: request
            )
        })
        let session = try await service.beginLogin()
        XCTAssertEqual(session.state, "state-123")
        XCTAssertTrue(session.authorizationURL.absoluteString.hasPrefix("https://www.workbuddy.cn/login?state=state-123"))
        XCTAssertTrue(session.authorizationURL.absoluteString.contains("loginSessionId=wb_"))
    }

    func testQuotaServiceParsesResourcePackagesAndEnterpriseUsage() throws {
        let resourceRoot: [String: Any] = [
            "data": [
                "Response": [
                    "Data": [
                        "Accounts": [
                            [
                                "PackageCode": "pkg_pro",
                                "PackageName": "WorkBuddy Pro",
                                "CycleCapacitySizePrecise": "1000",
                                "CycleCapacityRemainPrecise": "750",
                                "CycleResetTime": 1_800_000_000,
                                "Unlimited": false,
                            ],
                        ],
                    ],
                ],
            ],
        ]
        let packages = WorkBuddyQuotaService.parseResourcePackages(from: resourceRoot)
        XCTAssertEqual(packages.count, 1)
        XCTAssertEqual(packages[0].packageName, "WorkBuddy Pro")
        XCTAssertEqual(packages[0].totalCapacity, 1000)
        XCTAssertEqual(packages[0].remainingCapacity, 750)
        XCTAssertEqual(packages[0].remainingPercent, 75)

        let enterpriseRoot: [String: Any] = [
            "data": [
                "data": [
                    "limitNum": "200",
                    "credit": "50",
                    "cycleResetTime": 1_800_000_000,
                ],
            ],
        ]
        let entPkg = try XCTUnwrap(WorkBuddyQuotaService.parseEnterprisePackage(from: enterpriseRoot))
        XCTAssertEqual(entPkg.totalCapacity, 200)
        XCTAssertEqual(entPkg.remainingCapacity, 150)
        XCTAssertEqual(entPkg.remainingPercent, 75)
    }

    func testWaitForTokenPollsUntilSuccess() async throws {
        final class CallCounter: @unchecked Sendable {
            var count = 0
            var progresses: [String] = []
        }
        let counter = CallCounter()
        let service = WorkBuddyDeviceAuthService(dataLoader: { request in
            counter.count += 1
            let json = counter.count < 2
                ? "{\"code\":11217,\"msg\":\"login ing...\"}"
                : "{\"code\":0,\"data\":{\"accessToken\":\"token-abc\"}}"
            return WorkBuddyDeviceAuthTests.response(json, request: request)
        }, sleep: { _ in })
        let token = try await service.waitForToken(
            state: "s",
            isCancelled: { false },
            onProgress: { counter.progresses.append($0) }
        )
        XCTAssertEqual(token, "token-abc")
        XCTAssertEqual(counter.count, 2)
        XCTAssertEqual(counter.progresses, ["login ing..."])
    }

    func testWaitForTokenHonorsCancellation() async throws {
        let service = WorkBuddyDeviceAuthService(dataLoader: { request in
            WorkBuddyDeviceAuthTests.response("{\"code\":11217,\"msg\":\"login ing...\"}", request: request)
        }, sleep: { _ in })
        do {
            _ = try await service.waitForToken(state: "s", isCancelled: { true }, onProgress: { _ in })
            XCTFail("expected cancellation")
        } catch let error as WorkBuddyDeviceAuthError {
            XCTAssertEqual(error, .cancelled)
        }
    }
}
