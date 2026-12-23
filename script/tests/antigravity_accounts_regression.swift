import Foundation

final class InMemoryKeychainTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private var unified: String?
    private var applyCalls = 0

    var applyCallCount: Int { lock.withLock { applyCalls } }
    func resetApplyCallCount() { lock.withLock { applyCalls = 0 } }

    func unifiedToken() throws -> String? { lock.withLock { unified } }
    func applyUnifiedToken(_ token: String?) throws { lock.withLock { unified = token } }

    init(initialToken: String? = nil) {
        self.token = initialToken
    }

    func currentToken() throws -> String? {
        lock.withLock { token }
    }

    func applyToken(_ token: String?) throws {
        lock.withLock {
            applyCalls += 1
            self.token = token
        }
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
    makeEncodedKeychainToken(email: email, accessToken: accessToken, refreshToken: "refresh-\(email)", expiry: nil)
}

func makeEncodedKeychainToken(email: String, accessToken: String, refreshToken: String, expiry: String?) -> String {
    var tokenObj: [String: Any] = [
        "access_token": accessToken,
        "refresh_token": refreshToken,
        "token_type": "Bearer",
    ]
    if let expiry {
        tokenObj["expiry"] = expiry
    }
    let payload: [String: Any] = [
        "id_token_email": email,
        "auth_method": "consumer",
        "token": tokenObj,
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

@MainActor
final class LoginTestBrowser: GeminiOAuthBrowserOpening {
    var count = 0
    var onOpen: ((URL) -> Void)?
    func open(_ url: URL) -> Bool {
        count += 1
        onOpen?(url)
        return true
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
        final class FetchLog: @unchecked Sendable {
            private let lock = NSLock()
            private var emails: [String] = []
            func append(_ email: String) { lock.withLock { emails.append(email) } }
            func reset() { lock.withLock { emails.removeAll() } }
            var values: [String] { lock.withLock { emails } }
        }
        let fetchLog = FetchLog()

        let cliService = AntigravityCLIService(
            fileManager: fm,
            extraSearchPaths: [fakeAgyBin.path],
            keychainTokens: keychainStore,
            executionGate: gate,
            desktopAppStorageURL: appStorageURL,
            usageRunner: { _, homeDirectory, _ in
                guard let homeDirectory,
                      let fileData = AntigravityCLIService.readOAuthTokenData(homeDirectory: homeDirectory),
                      let currentEmail = AntigravityKeychainTokenStore.email(fromRawJSONData: fileData) else {
                    return AntigravityCLIService.UsageCommandResult(
                        exitCode: 1,
                        stdoutData: Data(),
                        stderrData: Data("Please sign in to view account usage.".utf8),
                        authRequired: true,
                        timedOut: false,
                        cancelled: false
                    )
                }
                fetchLog.append(currentEmail)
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

        // 用例 2：即使当前账号正在后台刷新中，手动刷新额度也必须完整刷新 w 和 s 两个账号，且零钥匙串修改
        fetchLog.reset()
        keychainStore.resetApplyCallCount()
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
        assertTrue(keychainStore.applyCallCount == 0, "quota refresh must NEVER write to system keychain, applyCount=\(keychainStore.applyCallCount)")
        assertTrue((try? keychainStore.currentToken()) == tokenS, "keychain token must remain active s after batch refresh")
        assertTrue(viewModel.activeAccountID == idS, "activeAccountID must remain s after batch refresh")

        // 用例 3：后台静默刷新覆盖全部账号，60s 内刚刷新过且未过重置点时跳过 CLI 调用
        fetchLog.reset()
        await viewModel.refreshAllAccountStatuses(includeInactiveAntigravity: true, skipFreshAntigravity: true)
        let callsDuringBackground = fetchLog.values
        assertTrue(callsDuringBackground.isEmpty, "background refresh with fresh snapshot should not re-run CLI, got: \(callsDuringBackground)")

        // 用例 3b：即使在 60s 内刷新过，只要跨过 resetAt 且 fetchedAt < resetAt，仍应触发补刷
        let nowForReset = Date()
        let resetBeforeNow = nowForReset.addingTimeInterval(-10)
        let fetchedBeforeReset = nowForReset.addingTimeInterval(-30)
        let resetProfile = GeminiAccountProfile(
            id: UUID(),
            title: "reset@example.com",
            email: "reset@example.com",
            status: GeminiAccountStatusSnapshot(
                buckets: [],
                tierID: nil,
                tierName: nil,
                projectID: nil,
                fetchedAt: fetchedBeforeReset,
                antigravityBuckets: [
                    AntigravityQuotaBucket(
                        id: "gemini-5h",
                        groupName: "Gemini Models",
                        windowName: "5h",
                        window: "5h",
                        remainingPercent: 40,
                        resetAt: resetBeforeNow,
                        detail: nil
                    ),
                ]
            ),
            agyHomePath: dirW.path
        )
        assertTrue(
            GeminiAccountViewModel.needsQuotaRefresh(resetProfile, maxAge: 60, now: nowForReset),
            "needsQuotaRefresh must return true when resetAt <= now && fetchedAt < resetAt"
        )
        assertTrue(
            GeminiAccountViewModel.earliestPendingResetDate(in: [resetProfile]) == resetBeforeNow,
            "earliestPendingResetDate should return overdue resetAt"
        )
        assertTrue(
            GeminiAccountViewModel.earliestPendingResetDate(in: [resetProfile], triggeredMarks: [resetProfile.id: resetBeforeNow]) == nil,
            "earliestPendingResetDate should skip already-triggered resetAt"
        )

        // 用例 3c：非当前账号超过 60s 未更新时，refreshAllAccountStatuses(includeInactiveAntigravity: true, skipFreshAntigravity: true) 必须自动刷新它
        var staleW = updatedW!
        staleW.status = GeminiAccountStatusSnapshot(
            buckets: [],
            tierID: nil,
            tierName: nil,
            projectID: nil,
            fetchedAt: Date().addingTimeInterval(-120),
            antigravityBuckets: staleW.status?.antigravityBuckets
        )
        store.update(staleW)
        viewModel.refreshState()
        fetchLog.reset()
        keychainStore.resetApplyCallCount()
        await viewModel.refreshAllAccountStatuses(includeInactiveAntigravity: true, skipFreshAntigravity: true)
        assertTrue(fetchLog.values == [emailW], "stale inactive account W must be auto-refreshed while fresh S is skipped, got: \(fetchLog.values)")
        assertTrue(keychainStore.applyCallCount == 0, "auto-refreshing inactive account must not touch keychain")

        // 用例 3d：凭据失效时保留上一次成功快照并提示重新登录，禁止回退到共享钥匙串
        let idC = UUID()
        let emailC = "c1317548922@gmail.com"
        let dirC = try! AntigravityCLIService.prepareAccountDirectory(accountID: idC, customRoot: accountsRoot)
        let lastCSnapshot = GeminiAccountStatusSnapshot(
            buckets: [],
            tierID: nil,
            tierName: nil,
            projectID: nil,
            fetchedAt: Date().addingTimeInterval(-3600),
            antigravityBuckets: [
                AntigravityQuotaBucket(
                    id: "gemini-5h",
                    groupName: "Gemini Models",
                    windowName: "5h",
                    window: "5h",
                    remainingPercent: 77,
                    resetAt: nil,
                    detail: nil
                ),
            ]
        )
        store.add(GeminiAccountProfile(id: idC, title: emailC, email: emailC, status: lastCSnapshot, agyHomePath: dirC.path))
        viewModel.refreshState()
        fetchLog.reset()
        keychainStore.resetApplyCallCount()
        await viewModel.refreshAccountStatus(id: idC)
        let failedC = viewModel.profiles.first(where: { $0.id == idC })
        assertTrue(fetchLog.values.isEmpty, "missing isolated credential must not invoke agy or fallback to keychain")
        assertTrue(keychainStore.applyCallCount == 0, "missing isolated credential must not touch keychain")
        assertTrue(failedC?.status == lastCSnapshot, "failed refresh must preserve previous quota snapshot")
        assertTrue(failedC?.statusError?.contains("重新登录") == true, "failed refresh must prompt relogin")
        store.delete(id: idC)
        viewModel.refreshState()

        // 用例 3e：真实子进程必须注入 AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 与隔离 HOME，并把续期后的文件 token 回写到 keychain-token
        let envCheckBin = tempRoot.appendingPathComponent("bin/agy-env-check")
        let idEnv = UUID()
        let emailEnv = "envtest@example.com"
        let dirEnv = try! AntigravityCLIService.prepareAccountDirectory(accountID: idEnv, customRoot: accountsRoot)
        let tokenEnv = makeEncodedKeychainToken(email: emailEnv, accessToken: "old-env-token")
        try! AntigravityCLIService.writeKeychainToken(tokenEnv, homeDirectory: dirEnv.path)
        let envScript = """
        #!/bin/sh
        if [ "$AGY_CLI_FORCE_FILE_TOKEN_STORAGE" != "1" ]; then
          echo "MISSING_FORCE_FILE_STORAGE" >&2
          exit 21
        fi
        if [ "$HOME" != "\(dirEnv.path)" ]; then
          echo "WRONG_HOME=$HOME" >&2
          exit 22
        fi
        TOKEN_FILE="$HOME/.gemini/antigravity-cli/antigravity-oauth-token"
        if [ ! -f "$TOKEN_FILE" ]; then
          echo "MISSING_TOKEN_FILE" >&2
          exit 23
        fi
        /usr/bin/python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["token"]["access_token"]="renewed-env-token"; json.dump(d,open(p,"w"))' "$TOKEN_FILE"
        cat <<'EOF'
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.88}]}]}}}
        EOF
        """
        try! envScript.write(to: envCheckBin, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: envCheckBin.path)
        let envCLI = AntigravityCLIService(fileManager: fm, extraSearchPaths: [envCheckBin.path], keychainTokens: keychainStore)
        keychainStore.resetApplyCallCount()
        let envSnap = try! await envCLI.fetchUsage(homeDirectory: dirEnv.path, expectedEmail: emailEnv)
        assertTrue(envSnap.buckets.first?.remainingPercent == 88, "env-checked agy usage should parse 88%")
        assertTrue(envSnap.accountEmail == emailEnv, "env-checked snapshot should return matching email")
        assertTrue(keychainStore.applyCallCount == 0, "env-checked usage must not touch keychain")
        let syncedKC = AntigravityCLIService.readKeychainToken(homeDirectory: dirEnv.path)!
        assertTrue(AntigravityKeychainTokenStore.accessToken(from: syncedKC) == "renewed-env-token", "refreshed file token must sync back to keychain-token")

        // 污染邮箱时拒绝回写 keychain-token
        let pollutedJSON: [String: Any] = [
            "id_token_email": "other@example.com",
            "token": ["access_token": "polluted-token", "token_type": "Bearer"],
        ]
        try! AntigravityCLIService.writeOAuthTokenData(JSONSerialization.data(withJSONObject: pollutedJSON), homeDirectory: dirEnv.path)
        _ = envCLI.syncRefreshedFileTokenToKeychainStore(homeDirectory: dirEnv.path, expectedEmail: emailEnv)
        let stillCleanKC = AntigravityCLIService.readKeychainToken(homeDirectory: dirEnv.path)!
        assertTrue(AntigravityKeychainTokenStore.accessToken(from: stillCleanKC) == "renewed-env-token", "mismatched email must not overwrite keychain-token")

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

        // 登录命令分块输出授权链接，stdin 收到一次授权码后正常退出，无额度 JSON。
        let loginScript = """
        #!/bin/sh
        if [ "$*" = "usage --json" ]; then
          echo 'Please sign in to view account usage.' >&2
          exit 1
        fi
        [ "$*" = "login --no-browser" ] || exit 12
        printf 'Open this URL:\\nhttps://accounts.google.com/o/oauth2/auth?state='
        sleep 0.03
        printf 'test-state-1234567890\\nPaste the authorization code:\\n'
        read -r code
        if [ "$code" = "4/test-verify-1234567890" ]; then
          echo 'Please verify your account in your browser to continue:' >&2
          echo 'https://accounts.google.com/v3/signin/continue?challenge=test-Case&step=2'
          exit 1
        fi
        if [ "$code" = "4/test-offline-1234567890" ]; then
          echo 'Error: dial tcp: connection refused' >&2
          exit 14
        fi
        if [ "$code" != "4/test-code-1234567890" ]; then
          echo "Error: token exchange failed: oauth2: invalid_grant $code"
          exit 13
        fi
        echo 'Logged in'
        """
        try! loginScript.write(to: fakeAgyBin, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeAgyBin.path)
        let loginCLI = AntigravityCLIService(extraSearchPaths: [fakeAgyBin.path], keychainTokens: keychainStore)
        let authURL = URL(string: "https://accounts.google.com/o/oauth2/auth?state=test-state-1234567890")!
        typealias Fill = AntigravityOAuthCodeAutoFill
        assertTrue(Fill.matchesLogin(authURL, authorizationURL: authURL), "bind to login state")
        assertTrue(!Fill.matchesLogin(URL(string: "https://accounts.google.com/?state=other")!, authorizationURL: authURL), "ignore another flow")
        assertTrue(Fill.isCallback(URL(string: "https://antigravity.google/oauth-callback")!), "real callback URL")
        for url in ["https://antigravity.google.example/oauth-callback", "http://antigravity.google/oauth-callback", "https://antigravity.google/docs"] {
            assertTrue(!Fill.isCallback(URL(string: url)!), "reject unrelated pages")
        }
        assertTrue(Fill.isAuthorizationCode("4/test-code-1234567890"), "accept Google code")
        assertTrue(!Fill.isAuthorizationCode("this is an unrelated clipboard value"), "ignore unrelated clipboard")
        let callback = "https://antigravity.google/oauth-callback?state=test-state-1234567890&code=4%2Ftest-code-1234567890"
        assertTrue(Fill.normalizedCode(callback, authorizationURL: authURL) == "4/test-code-1234567890", "decode callback")
        assertTrue(Fill.normalizedCode("4%2Ftest-code-1234567890", authorizationURL: authURL) == "4/test-code-1234567890", "decode escaped slash")
        for invalid in [callback + "&code=duplicate", callback.replacingOccurrences(of: "test-state", with: "old-state"),
                        callback.replacingOccurrences(of: "google/", with: "google.example/")] {
            assertTrue(Fill.normalizedCode(invalid, authorizationURL: authURL) == nil, "reject unrelated or ambiguous callback")
        }
        for (diagnostic, expected) in [
            ("Error: token exchange failed: oauth2: invalid_grant", "invalid_grant"),
            ("This account is not eligible for Antigravity.", "不支持此账号"),
            ("failed to store OAuth token", "钥匙串"),
            ("Error: failed to fetch user info", "账号信息"),
            ("Error: HTTP 403", "HTTP 403"),
            ("Error: validation_required", "验证账号"),
            ("unexpected CLI response", "退出码 17")
        ] {
            let failure = AntigravityCLIService.loginFailure(
                stdout: Data("https://accounts.google.com/?state=invalid_grant".utf8),
                stderr: Data((diagnostic + " 4/test-secret-1234567890 alice@example.com").utf8),
                exitCode: 17, submitted: true, timedOut: false, writeFailed: false
            )?.localizedDescription ?? ""
            assertTrue(failure.contains(expected) && !failure.contains("secret") && !failure.contains("@") && !failure.contains("https"), "safe reason: " + expected)
        }
        let verifyURL = URL(string: "https://accounts.google.com/v3/signin/continue?challenge=test-Case&step=2")!
        let legacyURL = "https://accounts.google.com/signin/continue?challenge=test-Case&step=2"
        assertTrue(AntigravityCLIService.verificationURL(in: "\u{1b}[34m\(legacyURL)\u{1b}[0m")?.absoluteString == legacyURL, "keep case and query")
        for invalid in ["https://accounts.google.com.example/signin/continue?test=1", "http://accounts.google.com/signin/continue?test=1",
                        "https://accounts.google.com@other.example/signin/continue?test=1", "https://accounts.google.com/signin/continue",
                        "https://accounts.google.com/other?test=1", authURL.absoluteString] {
            assertTrue(AntigravityCLIService.verificationURL(in: invalid) == nil, "ignore unrelated links")
        }
        let freshW = makeEncodedKeychainToken(email: emailW, accessToken: "renewed")
        let result = try! await loginCLI.loginWithBrowser(
            homeDirectory: dirW.path, expectedEmail: emailW, restoreOriginalKeychainAfterSuccess: true
        ) { url in
            assertTrue(url == authURL, "wait for complete stdout URL")
            assertTrue((try? keychainStore.currentToken()) == tokenS, "starting login must not remove current login")
            try! keychainStore.applyToken(freshW)
            loginCLI.submitAuthorizationCode("4/test-code-1234567890")
        }
        assertTrue(result == emailW, "login should not require usage JSON")
        assertTrue(AntigravityCLIService.readKeychainToken(homeDirectory: dirW.path) == freshW, "save refreshed credential")
        assertTrue((try? keychainStore.currentToken()) == tokenS, "preserve active account")
        do {
            _ = try await loginCLI.loginWithBrowser(
                homeDirectory: dirS.path, expectedEmail: emailS, restoreOriginalKeychainAfterSuccess: false
            ) { _ in
                try! keychainStore.applyToken(freshW)
                loginCLI.submitAuthorizationCode("4/test-code-1234567890")
            }
            assertTrue(false, "refuse mismatched identity")
        } catch {
            assertTrue(error as? AntigravityCLIError == .sessionAccountMismatch(expected: emailS, actual: emailW), "report identity mismatch")
        }
        assertTrue((try? keychainStore.currentToken()) == tokenS, "rollback wrong account")
        assertTrue(AntigravityCLIService.readKeychainToken(homeDirectory: dirS.path) == tokenS, "do not overwrite other home")
        do {
            _ = try await loginCLI.fetchUsage(homeDirectory: dirS.path)
            assertTrue(false, "usage cannot start login")
        } catch {
            assertTrue(error as? AntigravityCLIError == .authenticationRequired, "detect sign-in prompt on immediate exit")
        }

        // agy 1.6.1 的 login 只写 unified，usage 和 login --status 读取原活动项。
        let splitStore = InMemoryKeychainTokenStore(initialToken: tokenS)
        let splitCLI = AntigravityCLIService(extraSearchPaths: [fakeAgyBin.path], keychainTokens: splitStore)
        try! splitStore.applyUnifiedToken(tokenW)
        do {
            _ = try await splitCLI.loginWithBrowser(homeDirectory: nil, expectedEmail: nil,
                                                   restoreOriginalKeychainAfterSuccess: false) { _ in
                splitCLI.submitAuthorizationCode("4/test-code-1234567890")
            }
            assertTrue(false, "unchanged items cannot prove login")
        } catch {
            assertTrue(error.localizedDescription.contains("未写入新凭据"), "do not reuse stale unified credentials")
        }
        let refreshedW = try! await splitCLI.loginWithBrowser(homeDirectory: dirW.path, expectedEmail: emailW,
                                                              restoreOriginalKeychainAfterSuccess: true) { _ in
            try! splitStore.applyUnifiedToken(freshW)
            splitCLI.submitAuthorizationCode("4/test-code-1234567890")
        }
        assertTrue(refreshedW == emailW && (try? splitStore.currentToken()) == tokenS &&
                   (try? splitStore.unifiedToken()) == tokenW, "relogin of inactive account restores both slots")
        do {
            _ = try await splitCLI.loginWithBrowser(homeDirectory: dirS.path, expectedEmail: emailS,
                                                   restoreOriginalKeychainAfterSuccess: false) { _ in
                try! splitStore.applyUnifiedToken(freshW)
                splitCLI.submitAuthorizationCode("4/test-code-1234567890")
            }
            assertTrue(false, "reject another email in unified token")
        } catch {
            assertTrue((try? splitStore.currentToken()) == tokenS && (try? splitStore.unifiedToken()) == tokenW,
                       "mismatched unified login cannot change active credentials")
        }
        let addedW = try! await splitCLI.loginWithBrowser(homeDirectory: dirW.path, expectedEmail: nil,
                                                         restoreOriginalKeychainAfterSuccess: false) { _ in
            try! splitStore.applyUnifiedToken(freshW)
            splitCLI.submitAuthorizationCode("4/test-code-1234567890")
        }
        assertTrue(addedW == emailW && (try? splitStore.currentToken()) == freshW &&
                   AntigravityCLIService.readKeychainToken(homeDirectory: dirW.path) == freshW,
                   "new unified login is saved and selected for CLI usage")

        let browser = LoginTestBrowser()
        let authModel = GeminiAccountViewModel(
            service: service, browserOpener: browser, antigravityCLI: loginCLI, store: store
        )
        browser.onOpen = { url in
            assertTrue(url == authURL, "open exactly the CLI URL")
            authModel.submitAntigravityAuthCode("4/wrong-code-1234567890")
        }
        let didFail = await authModel.reloginAccount(id: idS)
        assertTrue(!didFail && browser.count == 1, "failed login opens once")
        assertTrue(authModel.antigravityStatusError?.contains("invalid_grant") == true && authModel.antigravityStatusError?.contains("wrong-code") == false, "no URL or code in error")
        assertTrue(!authModel.isLoggingInAntigravityCLI && authModel.antigravityAuthorizationURL == nil, "dismiss login on failure")
        browser.onOpen = { _ in authModel.submitAntigravityAuthCode("4/test-offline-1234567890") }
        let networkFailed = await authModel.reloginAccount(id: idS)
        assertTrue(!networkFailed && authModel.antigravityStatusError == AntigravityCLIError.loginNetworkFailure.localizedDescription, "distinguish network errors")
        var verificationOpened = false
        browser.onOpen = { url in
            if url == authURL { authModel.submitAntigravityAuthCode("4/test-verify-1234567890") }
            else { verificationOpened = url == verifyURL }
        }
        let needsVerification = await authModel.reloginAccount(id: idS)
        assertTrue(!needsVerification && verificationOpened && browser.count == 4, "open Google verification once after sign-in")
        assertTrue(authModel.antigravityStatusError?.contains("浏览器") == true &&
                   authModel.antigravityStatusError?.contains("challenge") == false, "verification URL stays private")
        assertTrue((try? keychainStore.currentToken()) == tokenS, "verification cannot replace the current account")
        browser.onOpen = { _ in authModel.cancelAntigravityLogin() }
        let cancelled = await authModel.reloginAccount(id: idS)
        assertTrue(!cancelled && authModel.antigravityStatusError == nil, "cancel silently")
        assertTrue((try? keychainStore.currentToken()) == tokenS, "cancel preserves current login")
        browser.onOpen = { _ in
            authModel.submitAntigravityAuthCode("invalid")
            assertTrue(authModel.antigravityStatusError != nil && authModel.isLoggingInAntigravityCLI, "correct input without losing session")
            try! keychainStore.applyUnifiedToken(makeEncodedKeychainToken(email: emailS, accessToken: "new-s"))
            authModel.submitAntigravityAuthCode(callback)
        }
        let authorized = await authModel.reloginAccount(id: idS)
        assertTrue(authorized && !authModel.isLoggingInAntigravityCLI, "finish before refreshing usage")
        try? await Task.sleep(for: .milliseconds(350))
        assertTrue(authModel.antigravityAuthRequired, "separate subsequent usage failure")
        assertTrue(authModel.activeProfile?.status == updatedS?.status, "preserve last quota")
        browser.onOpen = nil

        // 用例 5：瞬时网络/超时/TLS 误差分类与 cli.log 新鲜度校验
        let timeoutMsg = AntigravityCLIService.classifyTransientAuthRefreshError(
            fromLogText: "W1223 18:54:22 keyring.go:71] keyringAuth: timed out after 15s, skipping keyring auth"
        )
        assertTrue(timeoutMsg?.contains("超时") == true, "classify keyringAuth timeout, got: \(timeoutMsg ?? "nil")")
        let tlsMsg = AntigravityCLIService.classifyTransientAuthRefreshError(
            fromLogText: "W1223 18:54:22 browser.go:402] token refresh failed: tls: failed to verify certificate: x509: certificate signed by unknown authority"
        )
        assertTrue(tlsMsg?.contains("TLS") == true, "classify TLS certificate error, got: \(tlsMsg ?? "nil")")
        let revokedMsg = AntigravityCLIService.classifyTransientAuthRefreshError(
            fromLogText: "W1223 18:54:22 browser.go:402] token refresh failed: oauth2: \"invalid_grant\""
        )
        assertTrue(revokedMsg == nil, "hard invalid_grant must not be classified as transient")

        // 用例 5b：agy 在 stderr 输出 Please sign in，但新写入的 cli.log 显示网络错误时，不得误判为凭据失效且后续自动恢复
        let idNet = UUID()
        let emailNet = "nettest@example.com"
        let dirNet = try! AntigravityCLIService.prepareAccountDirectory(accountID: idNet, customRoot: accountsRoot)
        let tokenNet = makeEncodedKeychainToken(email: emailNet, accessToken: "net-token")
        try! AntigravityCLIService.writeKeychainToken(tokenNet, homeDirectory: dirNet.path)
        let netFlag = tempRoot.appendingPathComponent("net-recover-flag")
        let netBin = tempRoot.appendingPathComponent("bin/agy-net-check")
        let netScript = """
        #!/bin/sh
        LOG_DIR="$HOME/.gemini/antigravity-cli/log"
        mkdir -p "$LOG_DIR"
        if [ -f "\(netFlag.path)" ]; then
          cat <<'EOF'
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.77}]}]}}}
        EOF
          exit 0
        fi
        LOG_FILE="$LOG_DIR/cli-test.log"
        cat <<'EOF' > "$LOG_FILE"
        W1223 19:26:57.141137 228 browser.go:402] token refresh failed due to network error: Post "https://oauth2.googleapis.com/token": dial tcp: lookup oauth2.googleapis.com: no such host
        W1223 19:26:57.141177 228 keyring.go:71] keyringAuth: token validation failed due to network error (token may still be valid): Post "https://oauth2.googleapis.com/token": dial tcp: lookup oauth2.googleapis.com: no such host
        EOF
        ln -sf "log/cli-test.log" "$HOME/.gemini/antigravity-cli/cli.log"
        echo 'Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.' >&2
        exit 1
        """
        try! netScript.write(to: netBin, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: netBin.path)
        let netCLI = AntigravityCLIService(fileManager: fm, extraSearchPaths: [netBin.path], keychainTokens: keychainStore)
        do {
            _ = try await netCLI.fetchUsage(homeDirectory: dirNet.path, expectedEmail: emailNet)
            assertTrue(false, "network error during token refresh must throw commandFailed")
        } catch let err as AntigravityCLIError {
            if case .commandFailed(let detail) = err {
                assertTrue(detail.contains("网络异常"), "expected network error message, got: \(detail)")
            } else {
                assertTrue(false, "expected commandFailed for transient network error, got: \(err)")
            }
        } catch {
            assertTrue(false, "unexpected error: \(error)")
        }

        // 用例 5c：陈旧未更新的 cli.log（虽含历史网络错误）在本次未变动时必须忽略，仍判为 authenticationRequired
        let staleBin = tempRoot.appendingPathComponent("bin/agy-stale-log")
        let staleScript = """
        #!/bin/sh
        echo 'Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.' >&2
        exit 1
        """
        try! staleScript.write(to: staleBin, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staleBin.path)
        let staleCLI = AntigravityCLIService(fileManager: fm, extraSearchPaths: [staleBin.path], keychainTokens: keychainStore)
        do {
            _ = try await staleCLI.fetchUsage(homeDirectory: dirNet.path, expectedEmail: emailNet)
            assertTrue(false, "stale cli.log must not mask authenticationRequired")
        } catch {
            assertTrue(error as? AntigravityCLIError == .authenticationRequired, "stale untouched cli.log should return authenticationRequired, got: \(error)")
        }

        // 用例 5d：通过 ViewModel 确认瞬时网络错误保留旧快照、不设 antigravityAuthRequired、不拉黑且网络恢复后自动重刷成功
        let netSuite = "com.oneboard.test.agy.net.\(UUID().uuidString)"
        let netDefaults = UserDefaults(suiteName: netSuite)!
        defer { netDefaults.removePersistentDomain(forName: netSuite) }
        let netStore = GeminiAccountStore(defaults: netDefaults)
        let netService = GeminiAccountService(
            store: netStore,
            vault: MockGeminiVault(),
            antigravityTokenVault: MockAntigravityTokenVault(),
            cliFile: MockGeminiCLICredentialFile(),
            statusProvider: MockGeminiStatusProvider(),
            modelConfigWriter: AIModelConfigurationWriter(
                codexConfigURL: tempRoot.appendingPathComponent("net-codex.toml"),
                claudeSettingsURL: tempRoot.appendingPathComponent("net-claude.json"),
                antigravitySettingsURL: tempRoot.appendingPathComponent("net-agy.json")
            ),
            antigravityLifecycle: MockAntigravityLifecycleController(isRunning: false),
            antigravityCLI: netCLI
        )
        let lastNetSnapshot = GeminiAccountStatusSnapshot(
            buckets: [],
            tierID: nil,
            tierName: nil,
            projectID: nil,
            fetchedAt: Date(),
            antigravityBuckets: [
                AntigravityQuotaBucket(
                    id: "gemini-5h",
                    groupName: "Gemini Models",
                    windowName: "5h",
                    window: "5h",
                    remainingPercent: 64,
                    resetAt: nil,
                    detail: nil
                ),
            ]
        )
        netStore.profiles = [
            GeminiAccountProfile(id: idNet, title: emailNet, email: emailNet, status: lastNetSnapshot, agyHomePath: dirNet.path),
        ]
        netStore.activeAccountID = idNet
        let netVM = GeminiAccountViewModel(
            service: netService,
            antigravityCLI: netCLI,
            store: netStore,
            antigravityAccountsRoot: { accountsRoot },
            startsAutomaticStatusRefresh: false
        )
        await netVM.refreshAccountStatus(id: idNet)
        let afterNetFail = netVM.profiles.first(where: { $0.id == idNet })
        assertTrue(!netVM.antigravityAuthRequired, "transient network failure must not set antigravityAuthRequired")
        assertTrue(afterNetFail?.status == lastNetSnapshot, "transient network failure must preserve last quota snapshot")
        assertTrue(afterNetFail?.statusError?.contains("网络异常") == true, "statusError should explain transient network failure")

        try! "ok".write(to: netFlag, atomically: true, encoding: .utf8)
        await netVM.refreshAllAccountStatuses(includeInactiveAntigravity: true, skipFreshAntigravity: true)
        let afterNetRecover = netVM.profiles.first(where: { $0.id == idNet })
        assertTrue(afterNetRecover?.statusError == nil, "auto-refresh must retry and clear transient network error after recovery")
        assertTrue(afterNetRecover?.status?.antigravityBuckets?.first?.remainingPercent == 77, "auto-refresh must update quota to 77% after recovery")

        // 用例 6：兼容 antigravity-oauth-token-unified 选择、回写与旧文件清理
        let idUni = UUID()
        let emailUni = "unitest@example.com"
        let dirUni = try! AntigravityCLIService.prepareAccountDirectory(accountID: idUni, customRoot: accountsRoot)
        let olderLegacy: [String: Any] = [
            "id_token_email": emailUni,
            "auth_method": "consumer",
            "token": [
                "access_token": "legacy-old",
                "refresh_token": "refresh-uni",
                "token_type": "Bearer",
                "expiry": "2026-12-23T10:00:00+08:00",
            ],
        ]
        let newerUnified: [String: Any] = [
            "id_token_email": emailUni,
            "auth_method": "consumer",
            "unified": true,
            "token": [
                "access_token": "unified-renewed",
                "refresh_token": "refresh-uni",
                "token_type": "Bearer",
                "expiry": "2026-12-23T22:00:00+08:00",
            ],
        ]
        let legacyData = try! JSONSerialization.data(withJSONObject: olderLegacy)
        let unifiedData = try! JSONSerialization.data(withJSONObject: newerUnified)
        try! AntigravityCLIService.writeOAuthTokenData(legacyData, homeDirectory: dirUni.path)
        try! AntigravityCLIService.writeUnifiedOAuthTokenData(unifiedData, homeDirectory: dirUni.path)

        let picked = try! envCLI.prepareIsolatedFileToken(homeDirectory: dirUni.path, expectedEmail: emailUni)
        let pickedJSON = try! JSONSerialization.jsonObject(with: picked) as! [String: Any]
        assertTrue(((pickedJSON["token"] as? [String: Any])?["access_token"] as? String) == "unified-renewed", "prepareIsolatedFileToken must prefer newer unified token")
        let diskUnified = AntigravityCLIService.readUnifiedOAuthTokenData(homeDirectory: dirUni.path)!
        assertTrue(diskUnified == unifiedData, "prepareIsolatedFileToken must preserve unified token file")

        _ = envCLI.syncRefreshedFileTokenToKeychainStore(homeDirectory: dirUni.path, expectedEmail: emailUni)
        let uniKC = AntigravityCLIService.readKeychainToken(homeDirectory: dirUni.path)!
        assertTrue(AntigravityKeychainTokenStore.accessToken(from: uniKC) == "unified-renewed", "syncRefreshedFileTokenToKeychainStore must sync newer unified token to keychain-token")

        let freshNonUnified = makeEncodedKeychainToken(email: emailUni, accessToken: "non-unified-fresh")
        try! AntigravityCLIService.writeKeychainToken(freshNonUnified, homeDirectory: dirUni.path)
        assertTrue(
            !fm.fileExists(atPath: AntigravityCLIService.unifiedOAuthTokenFileURL(homeDirectory: dirUni.path).path),
            "writeKeychainToken with non-unified token must remove stale antigravity-oauth-token-unified"
        )

        // 用例 7：外部钥匙串同步不得用过期旧 token 覆盖本地已续期的新 token
        let idSync = UUID()
        let emailSync = "synctest@example.com"
        let dirSync = try! AntigravityCLIService.prepareAccountDirectory(accountID: idSync, customRoot: accountsRoot)
        let newerLocal = makeEncodedKeychainToken(
            email: emailSync,
            accessToken: "fresh-local",
            refreshToken: "shared-refresh",
            expiry: "2026-12-23T21:13:44+08:00"
        )
        let olderKeychain = makeEncodedKeychainToken(
            email: emailSync,
            accessToken: "stale-keychain",
            refreshToken: "shared-refresh",
            expiry: "2026-12-23T17:33:36+08:00"
        )
        let evenNewerKeychain = makeEncodedKeychainToken(
            email: emailSync,
            accessToken: "even-newer-keychain",
            refreshToken: "shared-refresh",
            expiry: "2026-12-23T22:30:00+08:00"
        )
        let reauthorizedKeychain = makeEncodedKeychainToken(
            email: emailSync,
            accessToken: "reauth-keychain",
            refreshToken: "new-refresh-token",
            expiry: "2026-12-23T18:00:00+08:00"
        )
        try! AntigravityCLIService.writeKeychainToken(newerLocal, homeDirectory: dirSync.path)

        let syncSuite = "com.oneboard.test.agy.sync.\(UUID().uuidString)"
        let syncDefaults = UserDefaults(suiteName: syncSuite)!
        defer { syncDefaults.removePersistentDomain(forName: syncSuite) }
        let syncStore = GeminiAccountStore(defaults: syncDefaults)
        syncStore.profiles = [
            GeminiAccountProfile(id: idSync, title: emailSync, email: emailSync, status: nil, agyHomePath: dirSync.path),
        ]
        syncStore.activeAccountID = idSync
        let syncService = GeminiAccountService(
            store: syncStore,
            vault: MockGeminiVault(),
            antigravityTokenVault: MockAntigravityTokenVault(),
            cliFile: MockGeminiCLICredentialFile(),
            statusProvider: MockGeminiStatusProvider(),
            modelConfigWriter: AIModelConfigurationWriter(
                codexConfigURL: tempRoot.appendingPathComponent("sync-codex.toml"),
                claudeSettingsURL: tempRoot.appendingPathComponent("sync-claude.json"),
                antigravitySettingsURL: tempRoot.appendingPathComponent("sync-agy.json")
            ),
            antigravityLifecycle: MockAntigravityLifecycleController(isRunning: false),
            antigravityCLI: cliService
        )

        let staleSyncResult = syncService.syncExternalAntigravitySession(
            AntigravityKeychainSession(email: emailSync, token: olderKeychain),
            customRoot: accountsRoot
        )
        assertTrue(staleSyncResult == .unchanged, "older keychain token with same refresh_token must not trigger update")
        assertTrue(
            AntigravityKeychainTokenStore.accessToken(from: AntigravityCLIService.readKeychainToken(homeDirectory: dirSync.path)!) == "fresh-local",
            "older keychain token must not overwrite newer local token"
        )

        let newerSyncResult = syncService.syncExternalAntigravitySession(
            AntigravityKeychainSession(email: emailSync, token: evenNewerKeychain),
            customRoot: accountsRoot
        )
        assertTrue(newerSyncResult == .activatedExisting(idSync, tokenUpdated: true), "newer keychain token must update local token")
        assertTrue(
            AntigravityKeychainTokenStore.accessToken(from: AntigravityCLIService.readKeychainToken(homeDirectory: dirSync.path)!) == "even-newer-keychain",
            "newer keychain token must overwrite older local token"
        )

        let reauthSyncResult = syncService.syncExternalAntigravitySession(
            AntigravityKeychainSession(email: emailSync, token: reauthorizedKeychain),
            customRoot: accountsRoot
        )
        assertTrue(reauthSyncResult == .activatedExisting(idSync, tokenUpdated: true), "changed refresh_token must update local token")
        assertTrue(
            AntigravityKeychainTokenStore.accessToken(from: AntigravityCLIService.readKeychainToken(homeDirectory: dirSync.path)!) == "reauth-keychain",
            "changed refresh_token must overwrite stored token even if expiry is older"
        )

        // 用例 8：瞬时 EOF 报错自动静默重试 1 次；持续失败时返回友好中文提示
        let eofBin = tempRoot.appendingPathComponent("bin/agy-eof-check")
        let eofCounter = tempRoot.appendingPathComponent("eof-attempt-count")
        let eofAlwaysFailFlag = tempRoot.appendingPathComponent("eof-always-fail")
        let eofScript = """
        #!/bin/sh
        COUNT=0
        if [ -f "\(eofCounter.path)" ]; then
          COUNT="$(cat "\(eofCounter.path)")"
        fi
        COUNT=$((COUNT + 1))
        printf '%s' "$COUNT" > "\(eofCounter.path)"
        if [ -f "\(eofAlwaysFailFlag.path)" ] || [ "$COUNT" -eq 1 ]; then
          echo 'Error: Eligibility check failed: Post "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist": EOF' >&2
          exit 1
        fi
        cat <<'EOF'
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.66}]}]}}}
        EOF
        """
        try! eofScript.write(to: eofBin, atomically: true, encoding: .utf8)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: eofBin.path)
        let eofCLI = AntigravityCLIService(fileManager: fm, extraSearchPaths: [eofBin.path], keychainTokens: keychainStore)

        // 8a：首次 EOF，第 2 次成功
        try? fm.removeItem(at: eofCounter)
        try? fm.removeItem(at: eofAlwaysFailFlag)
        let eofSnap = try! await eofCLI.fetchUsage(homeDirectory: dirSync.path, expectedEmail: emailSync)
        assertTrue(eofSnap.buckets.first?.remainingPercent == 66, "transient EOF should transparently retry and return 66%")
        assertTrue((try? String(contentsOf: eofCounter, encoding: .utf8)) == "2", "EOF retry should run exactly 2 attempts")

        // 8b：两次均 EOF，返回友好中文提示且不含原始 URL
        try? fm.removeItem(at: eofCounter)
        try! "1".write(to: eofAlwaysFailFlag, atomically: true, encoding: .utf8)
        do {
            _ = try await eofCLI.fetchUsage(homeDirectory: dirSync.path, expectedEmail: emailSync)
            assertTrue(false, "persistent EOF should throw commandFailed")
        } catch let err as AntigravityCLIError {
            if case .commandFailed(let detail) = err {
                assertTrue(detail.contains("网络连接中途断开"), "expected friendly EOF message, got: \(detail)")
                assertTrue(!detail.contains("daily-cloudcode-pa"), "friendly EOF message must not leak raw URL, got: \(detail)")
            } else {
                assertTrue(false, "expected commandFailed for persistent EOF, got: \(err)")
            }
        } catch {
            assertTrue(false, "unexpected error for persistent EOF: \(error)")
        }
        assertTrue((try? String(contentsOf: eofCounter, encoding: .utf8)) == "2", "persistent EOF should stop after 2 attempts")

        print("ALL ANTIGRAVITY REGRESSION TESTS PASSED")
    }
}
