import Foundation

// The lifecycle only records invocations. It never observes, signals or launches a desktop application.
@MainActor private final class FixtureLifecycle: CodexApplicationLifecycleControlling, DesktopApplicationLifecycleControlling {
    var isRunning = true
    var hold = false
    var closes = 0
    var launches = 0
    func closeAndWait() async throws { closes += 1; isRunning = hold }
    func launch() async throws { launches += 1; isRunning = true }
}

private final class FixtureStatus: CodexAccountStatusProviding, GeminiAccountStatusProviding {
    var expired = false
    var replacement: Data?
    func prepareCredential(_ authCache: Data) async throws -> Data {
        if expired { throw URLError(.userAuthenticationRequired) }
        return replacement ?? authCache
    }
    func refreshStatus(authCache: Data, accountID: String?,
                       allowCredentialRefresh: Bool) async throws -> CodexAccountStatusRefreshResult {
        throw URLError(.notConnectedToInternet)
    }
    func prepareCredential(_ credential: GeminiOAuthCredential) async throws -> GeminiOAuthCredential {
        if expired { throw URLError(.userAuthenticationRequired) }
        return credential
    }
    func fetchUserEmail(accessToken: String) async throws -> String? { nil }
    func refreshStatus(credential: GeminiOAuthCredential,
                       cachedProjectID: String?) async throws -> GeminiAccountStatusRefreshResult {
        throw URLError(.notConnectedToInternet)
    }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["models": models, "accounts": accounts]
    private static let key = "ob-test-secret-never-log"
    private static let balance = Data(#"{"is_available":true,"balance_infos":[{"total_balance":"2.75","currency":"CNY","granted_balance":"0","topped_up_balance":"2.75"}]}"#.utf8)

    private static func isolate(_ c: Checks) throws {
        let parent = AppStoragePaths.appSupportDirectory().resolvingSymlinksInPath()
        try c.require(parent.path.hasPrefix(c.home.resolvingSymlinksInPath().path + "/") &&
                      !FileManager.default.fileExists(atPath: AppStoragePaths.oneBoardDatabaseURL().path), "model_home")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    }

    private static func models(_ c: Checks) async throws {
        try isolate(c)
        let session = URLSession(configuration: FixtureHTTP.configuration)
        defer { session.invalidateAndCancel() }
        let catalog = AIModelCatalogService(session: session)
        let url = URL(string: "https://fixture.invalid/v1/models")!
        FixtureHTTP.serve(url.absoluteString, 200, Data(#"{"data":[{"id":"z"},"a",{"id":"a"}]}"#.utf8))
        let ids = try await catalog.fetch(url: url, format: .openAIChat, keyField: .apiKey, key: key)
        try c.require(ids == ["a", "z"] &&
                      FixtureHTTP.calls(url.absoluteString).first?.value(forHTTPHeaderField: "Authorization") == "Bearer " + key,
                      "catalog_dedup")
        let reflected = Data(#"{"error":{"message":"denied \#(key)"}}"#.utf8)
        FixtureHTTP.serve(url.absoluteString, 401, reflected)
        var message = ""
        do { _ = try await catalog.fetch(url: url, format: .openAIChat, keyField: .apiKey, key: key) }
        catch { message = error.localizedDescription }
        try c.require(message.contains("401") && !message.contains(key), "catalog_denied")
        let invalid = try? await catalog.fetch(url: url, format: .openAIChat, keyField: .apiKey, key: key,
                                               headersJSON: #"{"role":2}"#)
        try c.require(invalid == nil && FixtureHTTP.calls(url.absoluteString).count == 2, "catalog_invalid_header")
        let quotaURL = "https://fixture.invalid/quota"
        let profile = AIProviderProfile(client: .codex, title: "Fixture", baseURL: "https://fixture.invalid/v1",
                                        model: "example", quotaAPI: .deepseek, quotaURL: quotaURL, apiFormat: .openAIChat)
        let store = AIProviderStore.shared
        store.save(profile)
        store.setActiveID(profile.id, for: .codex)
        let vault = SQLiteAIProviderSecretVault()
        try vault.save(key, for: profile.id)
        let available = AIConfiguredModelSelection.available(store.profiles) { vault.contains(profileID: $0.id) }
        let missing = AIConfiguredModelSelection.normalized(UUID().uuidString, available: available)
        try c.require(available.map(\.id) == [profile.id] && missing.isEmpty &&
                      AIConfiguredModelSelection.available(available, hasKey: { _ in false }).isEmpty, "model_fallback")
        let quota = AIProviderUsageService(session: session)
        FixtureHTTP.serve(quotaURL, 200, balance)
        let snapshot = try await quota.query(profile: profile, key: key)
        try c.require(snapshot.balance.contains("2.7500 CNY") && !snapshot.balance.contains(key), "quota_balance")
        FixtureHTTP.serve(quotaURL, 429, reflected)
        message = ""
        do { _ = try await quota.query(profile: profile, key: key) } catch { message = error.localizedDescription }
        try c.require(message.contains("429") && !message.contains(key) &&
                      store.activeID(for: .codex) == profile.id, "quota_throttled")

        typealias AI = ConfiguredAITranslationService
        let route = "https://fixture.invalid/v1/chat/completions"
        let service = ConfiguredAISelectionService(selection: profile.id.uuidString, session: session)
        let response = #"{"choices":[{"message":{"content":"result"}}],"usage":{"prompt_tokens":13,"completion_tokens":5,"prompt_tokens_details":{"cached_tokens":3}}}"#
        FixtureHTTP.serve(route, 200, Data(response.utf8))
        let translated = try await service.translate("sample", from: nil, to: "zh")
        try c.require(translated == "result" && FixtureHTTP.calls(route).count == 1, "model_translate")
        let other = BuiltInAISelectionTarget.providerModel(profileID: profile.id, model: "alternate").rawValue
        let polished = try await ConfiguredAISelectionService(selection: other, session: session).complete(prompt: "Polish sample")
        try c.require(polished == "result" && FixtureHTTP.calls(route).count == 2 &&
                      store.profiles.first?.model == "example", "model_polish")
        let identity = AIUsageIdentity.make(profile: profile, key: key)
        let usage = try AIUsageStore.shared.totals(credentialID: identity)
        try c.require(!identity.contains(key) && usage.total == 36 && usage.input == 20 &&
                      usage.output == 10 && usage.cacheRead == 6, "usage_count")
        FixtureHTTP.serve(route, 0)
        let offline = try? await service.complete(prompt: "sample")
        try c.require(offline == nil && store.activeID(for: .codex) == profile.id, "translation_offline")
        FixtureHTTP.serve(route, 403, reflected)
        message = ""
        do { _ = try await service.complete(prompt: "sample") } catch { message = error.localizedDescription }
        try c.require(message.contains("403") && !message.contains(key) &&
                      (try AIUsageStore.shared.totals(credentialID: identity)) == usage, "translation_error")
        for (format, suffix, body) in [
            (AIUpstreamAPIFormat.openAIChat, "/chat/completions", #"{"choices":[{"message":{"content":"ok"}}]}"#),
            (AIUpstreamAPIFormat.openAIResponses, "/responses", #"{"output":[{"type":"message","content":[{"text":"ok"}]}]}"#),
            (.anthropic, "/messages", #"{"content":[{"text":"ok"}]}"#),
            (.geminiNative, ":generateContent", #"{"candidates":[{"content":{"parts":[{"thought":true,"text":"private"},{"text":"ok"}]}}]}"#)
        ] {
            var custom = profile
            custom.apiFormat = format
            custom.requestBodyOverridesJSON = #"{"stream":true,"messages":[],"input":"replaced","contents":[]}"#
            let req = try AI.request(profile: custom, key: key, prompt: "visible")
            let text = try AI.parse(Data(body.utf8), format: format).text
            try c.require(req.url?.path.hasSuffix(suffix) == true && text == "ok" &&
                          req.url?.absoluteString.contains(key) == false, "model_route")
            let body = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
            let parameters = try JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any]
            let stream = parameters?["stream"] as? Bool
            try c.require(body.contains("visible") && !body.contains(key) &&
                          (format == .geminiNative ? parameters?["stream"] == nil : stream == false), "model_body")
            try c.require((try? AI.parse(Data("{}".utf8), format: format)) == nil, "bad_model_reply")
        }
        let conf = c.home.appendingPathComponent("config.toml")
        let seed = Data("# fixture\n[mcp_servers.other]\ncommand = \"untouched\"\n".utf8)
        try seed.write(to: conf)
        let writer = AIModelConfigurationWriter(codexConfigURL: conf,
                                                 claudeSettingsURL: c.home.appendingPathComponent("fixture.json"))
        try writer.apply(profile, apiKey: key, routing: AIProxyRouting(baseURL: "http://127.0.0.1:15731"))
        let edited = try String(contentsOf: conf, encoding: .utf8)
        try c.require(edited.contains("[mcp_servers.other]") && edited.contains("untouched") &&
                      !edited.contains(key) && edited.contains("127.0.0.1"), "model_config")
        try writer.restoreBackup(for: .codex)
        try c.require(try Data(contentsOf: conf) == seed, "model_restore")
        let count = FixtureHTTP.calls(route).count
        store.delete(id: profile.id)
        let removed = try? await service.complete(prompt: "sample")
        try c.require(removed == nil && FixtureHTTP.calls(route).count == count && store.activeID(for: .codex) == nil,
                      "provider_removed")
        try vault.delete(for: profile.id)
        try c.require(!vault.contains(profileID: profile.id) && store.profiles.isEmpty, "provider_cleanup")
    }

    private static func accounts(_ c: Checks) async throws {
        try isolate(c)
        let store = CodexAccountStore(repository: .shared)
        let vault = SQLiteCodexAuthCacheVault()
        let file = CodexAuthCacheFile(url: c.home.appendingPathComponent("profiles/current.json"))
        let lifecycle = FixtureLifecycle(), status = FixtureStatus()
        let a = CodexAccountProfile(title: "Alpha", accountID: "a")
        let b = CodexAccountProfile(title: "Beta", accountID: "b")
        let original = Data(#"{"tokens":{"account_id":"a"}}"#.utf8)
        let second = Data(#"{"tokens":{"account_id":"b"}}"#.utf8)
        store.profiles = [a, b]
        store.activeAccountID = a.id
        try file.replace(with: original)
        try vault.save(second, for: b.id)
        let service = CodexAccountService(store: store, vault: vault, authCacheFile: file,
                                          applicationLifecycle: lifecycle, statusProvider: status)
        try c.require(service.activeAccountID == a.id && lifecycle.closes == 0, "account_original")
        status.expired = true
        var result = try? await service.requestSwitch(to: b.id)
        try c.require(result == nil && lifecycle.closes == 0 && (try file.read()) == original, "expired_credential")
        status.expired = false
        status.replacement = original
        result = try? await service.requestSwitch(to: b.id)
        try c.require(result == nil && lifecycle.closes == 0 && (try vault.load(for: b.id)) == second, "wrong_account")
        status.replacement = nil
        lifecycle.hold = true
        result = try? await service.requestSwitch(to: b.id)
        try c.require(result == nil && lifecycle.closes == 1 && lifecycle.launches == 0 &&
                      store.pendingAccountID == nil && (try file.read()) == original, "switch_failed")
        lifecycle.hold = false
        result = try await service.requestSwitch(to: b.id)
        try c.require(result == .switched && lifecycle.launches == 1 && lifecycle.isRunning &&
                      service.activeAccountID == b.id && (try file.read()) == second, "switch_ok")
        result = try await service.requestSwitch(to: b.id)
        try c.require(result == .alreadyActive && lifecycle.launches == 1 && lifecycle.closes == 2, "switch_idempotent")
        let reopen = CodexAccountStore(repository: .shared)
        try c.require(reopen.activeAccountID == b.id && (try SQLiteCodexAuthCacheVault().load(for: a.id)) == original,
                      "credential_reopen")
        service.reorderAccounts([b.id, a.id])
        try c.require(service.profiles.map(\.id) == [b.id, a.id], "profile_order")
        try service.deleteAccount(id: a.id)
        try c.require(service.profiles.map(\.id) == [b.id] && (try? vault.load(for: a.id)) == nil &&
                      (try file.read()) == second, "profile_removed")
        let info = try DeepSeekBalanceService.parseBalance(balance)
        try c.require(info.isAvailable && info.balanceInfos.first?.formatted("2.75") == "¥2.75", "balance_fixture")
        let keys = SQLiteDeepSeekCredentialVault()
        let id = UUID()
        try keys.save(key, for: id)
        let deepSeek = DeepSeekAccountProfile(id: id, title: "Fixture", maskedKey: "…")
        let lookup = BuiltInAISelectionTarget.deepSeekModel(accountID: id, model: "example").rawValue
        let resolved = try ConfiguredAITranslationService.resolveCustomTarget(selection: lookup,
                                                                             deepSeekAccounts: [deepSeek])
        try c.require(resolved.profile.id == id && resolved.profile.model == "example" &&
                      resolved.profile.apiFormat == .openAIChat && resolved.apiKey == key, "deepseek_model")
        try keys.delete(for: id)
        try c.require((try? keys.load(for: id)) == nil && (try vault.load(for: b.id)) == second, "empty_vault")
        try await otherAccounts(c)
        let entry = OneBoardAIHubPluginEntry()
        entry.deactivate()
        try c.require(!AIProxyCoordinator.shared.isRunning && entry.performAction("unknown", payloadJSON: nil) == nil,
                      "deactivate")
    }

    private static func otherAccounts(_ c: Checks) async throws {
        let profiles = WorkBuddyAccountStore.shared
        let first = WorkBuddyAccountProfile(title: "One")
        let second = WorkBuddyAccountProfile(title: "Two")
        profiles.add(first)
        profiles.add(second)
        profiles.activeAccountID = first.id
        let desktop = FixtureLifecycle()
        let buddy = WorkBuddyAccountService(lifecycle: desktop)
        let denied: Void? = try? await buddy.switchAccount(id: second.id)
        try c.require(denied == nil && buddy.activeAccountID == first.id && desktop.closes == 0, "buddy_denied")
        let vault = SQLiteWorkBuddyCredentialVault()
        try vault.save(WorkBuddyCredential(token: key, baseURL: "https://fixture.invalid"), for: second.id)
        try await buddy.switchAccount(id: second.id)
        try c.require(buddy.activeAccountID == second.id && desktop.closes == 1 && desktop.launches == 1, "buddy_switch")
        let packages = WorkBuddyQuotaService.parseResourcePackages(from: [
            "data": ["resources": [["PackageName": "test", "TotalCapacity": 50, "RemainCapacity": 10]]]
        ])
        try c.require(packages.count == 1 && packages[0].remainingPercent == 20, "buddy_quota")
        let status = FixtureStatus()
        let cli = GeminiCLICredentialFile(geminiHome: c.home.appendingPathComponent("cli"))
        let google = GeminiAccountService(cliFile: cli, statusProvider: status, antigravityLifecycle: desktop)
        let oauth = GeminiOAuthCredential(accessToken: key, expiresAt: Date(timeIntervalSince1970: 2_000_000_000))
        let authorization = GeminiOAuthAuthorizationResult(email: "fixture@example.invalid", credential: oauth)
        let wrong = try? google.saveAuthorizedAccount(requestedEmail: "wrong@example.invalid", result: authorization)
        try c.require(wrong == nil && google.profiles.isEmpty && !cli.exists, "google_denied")
        let account = try google.saveAuthorizedAccount(requestedEmail: nil, result: authorization)
        status.expired = true
        let refused: Void? = try? await google.switchAccount(id: account.id)
        try c.require(refused == nil && !cli.exists, "google_expired")
        status.expired = false
        try await google.switchAccount(id: account.id)
        try c.require(google.activeAccountID == account.id && (try cli.read()).accessToken == key, "google_switch")
        let usage = Data(#"{"command":{"data":{"groups":[{"name":"example","buckets":[{"id":"a","remaining_fraction":0.3},{"id":"b","disabled":true,"remaining_fraction":1.0}]}]}}}"#.utf8)
        let parsed = try AntigravityCLIService.parseUsageJSON(usage)
        try c.require(parsed.buckets.count == 2 && Set(parsed.buckets.map(\.remainingPercent)) == [30, 0] &&
                      (try? AntigravityCLIService.parseUsageJSON(Data("{}".utf8))) == nil, "agy_quota")
    }
}
