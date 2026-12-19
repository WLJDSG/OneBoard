import Foundation

final class InMemoryKeychainTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private var unified: String?

    func unifiedToken() throws -> String? { lock.withLock { unified } }
    func applyUnifiedToken(_ token: String?) throws { lock.withLock { unified = token } }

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
            usageRunner: { _, _, _ in
                let current = try? keychainStore.currentToken()
                let currentEmail = current.flatMap { keychainStore.email(from: $0) } ?? ""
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

        // 用例 2：即使当前账号正在后台刷新中，手动刷新额度也必须完整刷新 w 和 s 两个账号，且最终钥匙串保持 s
        fetchLog.reset()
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
        fetchLog.reset()
        await viewModel.refreshAllAccountStatuses(includeInactiveAntigravity: false, skipFreshAntigravity: true)
        let callsDuringBackground = fetchLog.values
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

        print("ALL ANTIGRAVITY REGRESSION TESTS PASSED")
    }
}
