import Foundation

final class InMemoryKeychainTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?

    init(initialToken: String? = nil) {
        self.token = initialToken
    }

    func currentToken() throws -> String? {
        lock.withLock { token }
    }

    func applyToken(_ token: String?) throws {
        lock.withLock { self.token = token }
    }

    func email(from token: String) -> String? {
        AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
    }

    func performSerialized<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}

@MainActor
final class MockAntigravityLifecycleController: DesktopApplicationLifecycleControlling {
    var isRunning: Bool
    private(set) var closeCallCount = 0
    private(set) var launchCallCount = 0
    var onClose: (() -> Void)?
    var onLaunch: (() -> Void)?

    init(isRunning: Bool = true) {
        self.isRunning = isRunning
    }

    func closeAndWait() async throws {
        closeCallCount += 1
        isRunning = false
        onClose?()
    }

    func launch() async throws {
        launchCallCount += 1
        isRunning = true
        onLaunch?()
    }
}

final class MockAntigravityTokenVault: AntigravityTokenVaulting {
    private var storage: [UUID: Data] = [:]
    func save(_ tokenData: Data, for accountID: UUID) throws { storage[accountID] = tokenData }
    func load(for accountID: UUID) throws -> Data? { storage[accountID] }
    func delete(for accountID: UUID) throws { storage.removeValue(forKey: accountID) }
}

final class MockGeminiVault: GeminiCredentialVaulting {
    private var storage: [UUID: GeminiOAuthCredential] = [:]
    func save(_ credential: GeminiOAuthCredential, for accountID: UUID) throws { storage[accountID] = credential }
    func load(for accountID: UUID) throws -> GeminiOAuthCredential {
        guard let cred = storage[accountID] else { throw GeminiAccountError.authCacheMissing }
        return cred
    }
    func delete(for accountID: UUID) throws { storage.removeValue(forKey: accountID) }
}

struct MockGeminiCLICredentialFile: GeminiCLICredentialFileHandling {
    var exists: Bool { false }
    func read() throws -> GeminiOAuthCredential { throw GeminiAccountError.authCacheMissing }
    func replace(with credential: GeminiOAuthCredential) throws {}
}

struct MockGeminiStatusProvider: GeminiAccountStatusProviding {
    func prepareCredential(_ credential: GeminiOAuthCredential) async throws -> GeminiOAuthCredential { credential }
    func fetchUserEmail(accessToken: String) async throws -> String? { nil }
    func refreshStatus(credential: GeminiOAuthCredential, cachedProjectID: String?) async throws -> GeminiAccountStatusRefreshResult {
        fatalError("Not used in Antigravity tests")
    }
}

func makeEncodedKeychainToken(email: String, accessToken: String) -> String {
    let payload: [String: Any] = [
        "id_token_email": email,
        "auth_method": "consumer",
        "token": [
            "access_token": accessToken,
            "refresh_token": "refresh-\(email)",
            "token_type": "Bearer",
        ],
    ]
    return AntigravityKeychainTokenStore.encodeToken(payload)!
}

func makeUsageJSON(percent5h: Int, percentWeekly: Int) -> Data {
    let obj: [String: Any] = [
        "status": "SUCCESS",
        "command": [
            "name": "usage",
            "data": [
                "groups": [
                    [
                        "name": "Gemini Models",
                        "buckets": [
                            [
                                "id": "gemini-5h",
                                "name": "Five Hour Limit Remaining",
                                "window": "5h",
                                "remaining_fraction": Double(percent5h) / 100.0,
                                "reset_time": "2026-12-14T12:00:00Z",
                            ],
                            [
                                "id": "gemini-weekly",
                                "name": "Weekly Limit Remaining",
                                "window": "weekly",
                                "remaining_fraction": Double(percentWeekly) / 100.0,
                                "reset_time": "2026-12-20T12:00:00Z",
                            ],
                        ],
                    ],
                ],
            ],
        ],
    ]
    return try! JSONSerialization.data(withJSONObject: obj)
}

func assertTrue(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("ASSERTION FAILED: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct AntigravityAccountsRegressionMain {
    @MainActor
    static func main() async {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("ob-agy-regression-\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let fakeAgyBin = tempRoot.appendingPathComponent("bin/agy")
        try! fm.createDirectory(at: fakeAgyBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! "#!/bin/sh\nexit 0\n".write(to: fakeAgyBin, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeAgyBin.path)

        let accountsRoot = tempRoot.appendingPathComponent("accounts", isDirectory: true)
        let idW = UUID()
        let idS = UUID()
        let dirW = try! AntigravityCLIService.prepareAccountDirectory(accountID: idW, customRoot: accountsRoot)
        let dirS = try! AntigravityCLIService.prepareAccountDirectory(accountID: idS, customRoot: accountsRoot)

        let emailW = "w1317548922@gmail.com"
        let emailS = "s1317548922@gmail.com"
        let tokenW = makeEncodedKeychainToken(email: emailW, accessToken: "access-w")
        let tokenS = makeEncodedKeychainToken(email: emailS, accessToken: "access-s")
        try! AntigravityCLIService.writeKeychainToken(tokenW, homeDirectory: dirW.path)
        try! AntigravityCLIService.writeKeychainToken(tokenS, homeDirectory: dirS.path)

        let appStorageURL = tempRoot.appendingPathComponent("app_storage.json")
        let initialAppStorage: [String: Any] = [
            "agy.onboarding.lastLoginUsername": emailS,
            "sidebarWidth": 260,
        ]
        try! JSONSerialization.data(withJSONObject: initialAppStorage).write(to: appStorageURL)

        let keychainStore = InMemoryKeychainTokenStore(initialToken: tokenS)
        let gate = AntigravityCLIExecutionGate()
        let fetchCountLock = NSLock()
        var fetchedEmails: [String] = []

        let cliService = AntigravityCLIService(
            fileManager: fm,
            extraSearchPaths: [fakeAgyBin.path],
            keychainTokens: keychainStore,
            executionGate: gate,
            desktopAppStorageURL: appStorageURL,
            usageRunner: { _, _, _ in
                let current = try? keychainStore.currentToken()
                let currentEmail = current.flatMap { keychainStore.email(from: $0) } ?? ""
                fetchCountLock.withLock { fetchedEmails.append(currentEmail) }
                if currentEmail == emailW {
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    return AntigravityCLIService.UsageCommandResult(
                        exitCode: 0,
                        stdoutData: makeUsageJSON(percent5h: 92, percentWeekly: 68),
                        stderrData: Data(),
                        authRequired: false,
                        timedOut: false,
                        cancelled: false
                    )
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
                return AntigravityCLIService.UsageCommandResult(
                    exitCode: 0,
                    stdoutData: makeUsageJSON(percent5h: 81, percentWeekly: 54),
                    stderrData: Data(),
                    authRequired: false,
                    timedOut: false,
                    cancelled: false
                )
            }
        )

        let suiteName = "com.oneboard.test.agy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = GeminiAccountStore(defaults: defaults)
        let lifecycle = MockAntigravityLifecycleController(isRunning: true)
        let service = GeminiAccountService(
            store: store,
            vault: MockGeminiVault(),
            antigravityTokenVault: MockAntigravityTokenVault(),
            cliFile: MockGeminiCLICredentialFile(),
            statusProvider: MockGeminiStatusProvider(),
            modelConfigWriter: AIModelConfigurationWriter(
                codexConfigURL: tempRoot.appendingPathComponent("codex.toml"),
                claudeSettingsURL: tempRoot.appendingPathComponent("claude.json"),
                antigravitySettingsURL: tempRoot.appendingPathComponent("agy.json")
            ),
            antigravityLifecycle: lifecycle,
            antigravityCLI: cliService
        )

        store.profiles = [
            GeminiAccountProfile(id: idW, title: emailW, email: emailW, status: nil, agyHomePath: dirW.path),
            GeminiAccountProfile(id: idS, title: emailS, email: emailS, status: nil, agyHomePath: dirS.path),
        ]
        store.activeAccountID = idS

        let viewModel = GeminiAccountViewModel(
            service: service,
            antigravityCLI: cliService,
            store: store,
            antigravityAccountsRoot: { accountsRoot },
            startsAutomaticStatusRefresh: false
        )

        // 用例 1：切换为 w 账号后，即使 app_storage.json 曾遗留 s 账号，也不得反向回退到 s
        let switchMsg = await viewModel.switchAccount(id: idW)
        assertTrue(switchMsg.contains(emailW), "switchAccount message should mention \(emailW), got: \(switchMsg)")
        assertTrue(lifecycle.closeCallCount == 1 && lifecycle.launchCallCount == 1, "lifecycle should close and relaunch")
        assertTrue(viewModel.activeAccountID == idW, "activeAccountID should be w after switch")
        assertTrue((try? keychainStore.currentToken()) == tokenW, "keychain token should be w after switch")

        // 模拟重启后桌面端激活触发的外部同步
        let syncAfterSwitch = await viewModel.syncExternalAntigravityAccount(force: true)
        assertTrue(syncAfterSwitch == .unchanged, "external sync during protection window must not revert account")
        assertTrue(viewModel.activeAccountID == idW, "activeAccountID must stay w after external sync")
        assertTrue((try? keychainStore.currentToken()) == tokenW, "keychain token must stay w after external sync")

        let storageData = try! Data(contentsOf: appStorageURL)
        let storageJSON = try! JSONSerialization.jsonObject(with: storageData) as! [String: Any]
        assertTrue((storageJSON["agy.onboarding.lastLoginUsername"] as? String) == emailW, "app_storage.json username should sync to w")
        assertTrue((storageJSON["sidebarWidth"] as? Int) == 260, "app_storage.json unrelated keys must be preserved")

        // 切回 s 为当前账号，继续测试刷新逻辑
        await gate.protectKeychain(for: 0, now: Date().addingTimeInterval(20))
        _ = await viewModel.switchAccount(id: idS)
        assertTrue(viewModel.activeAccountID == idS, "activeAccountID should be s before refresh tests")

        // 用例 2：即使当前账号正在后台刷新中，手动刷新额度也必须完整刷新 w 和 s 两个账号，且最终钥匙串保持 s
        fetchCountLock.withLock { fetchedEmails.removeAll() }
        let singleInFlight = Task { @MainActor in
            await viewModel.refreshAccountStatus(id: idS)
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
        await viewModel.refreshAllAccountStatuses(includeInactiveAntigravity: true)
        await singleInFlight.value

        let updatedW = viewModel.profiles.first(where: { $0.id == idW })
        let updatedS = viewModel.profiles.first(where: { $0.id == idS })
        assertTrue(updatedW?.status?.antigravityBuckets?.first(where: { $0.window == "5h" })?.remainingPercent == 92, "w 5h quota should refresh to 92%")
        assertTrue(updatedS?.status?.antigravityBuckets?.first(where: { $0.window == "5h" })?.remainingPercent == 81, "s 5h quota should refresh to 81%")
        assertTrue((try? keychainStore.currentToken()) == tokenS, "keychain token must be restored to active s after batch refresh")
        assertTrue(viewModel.activeAccountID == idS, "activeAccountID must remain s after batch refresh")

        // 用例 3：后台静默刷新仅刷当前账号，且在 60s 内刚刷新过时跳过 CLI 调用
        fetchCountLock.withLock { fetchedEmails.removeAll() }
        await viewModel.refreshAllAccountStatuses(includeInactiveAntigravity: false, skipFreshAntigravity: true)
        let callsDuringBackground = fetchCountLock.withLock { fetchedEmails }
        assertTrue(callsDuringBackground.isEmpty, "background refresh with fresh snapshot should not re-run CLI, got: \(callsDuringBackground)")

        // 用例 4：包内子孙进程树解析（覆盖 Electron 主进程 + language_server + 孙子 Helper，不误杀包外进程）
        let psSample = """
         35036     1 /Applications/Antigravity.app/Contents/MacOS/Antigravity
         35095 35036 /Applications/Antigravity.app/Contents/Resources/bin/language_server --standalone
         35143 35095 /Applications/Antigravity.app/Contents/Frameworks/Antigravity Helper.app/Contents/MacOS/Antigravity Helper
         99001     1 /Applications/Antigravity.app/Contents/MacOS/OtherUnrelated
         99002 35036 /usr/bin/python3 -c print(1)
        """
        let parsed = SystemDesktopApplicationLifecycleController.parseBundleDescendantPIDs(
            psSample,
            rootPIDs: [35036],
            bundlePaths: ["/Applications/Antigravity.app"]
        )
        assertTrue(Set(parsed) == Set([35095, 35143]), "expected bundle descendants [35095, 35143], got: \(parsed)")

        print("ALL ANTIGRAVITY REGRESSION TESTS PASSED")
    }
}
