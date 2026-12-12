import XCTest
@testable import OneBoardKit

@MainActor
final class AIModelSwitcherViewModelTests: XCTestCase {
    func testCodexSwitchRestartsRunningApplicationAfterWritingConfiguration() async throws {
        let suiteName = "AIModelSwitcherViewModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let events = AIModelSwitchEventLog()
        let store = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude"
        )
        let profile = AIProviderProfile(
            client: .codex,
            title: "Relay",
            baseURL: "https://relay.example/v1",
            model: "gpt-test"
        )
        store.save(profile)
        let vault = AIModelSwitchSecretVault(secrets: [profile.id: "secret-token"])
        let lifecycle = AIModelSwitchLifecycle(events: events, isRunning: true)
        let viewModel = AIModelSwitcherViewModel(
            store: store,
            vault: vault,
            writer: AIModelSwitchWriter(events: events),
            proxyCoordinator: AIModelSwitchProxy(events: events),
            applicationLifecycle: lifecycle
        )

        let message = await viewModel.switchProfile(id: profile.id)

        XCTAssertEqual(events.values, ["proxy.prepare", "codex.close", "config.write", "codex.launch"])
        XCTAssertEqual(store.activeID(for: .codex), profile.id)
        XCTAssertEqual(message, "已切换 Codex 到 Relay / gpt-test；Codex 已重新打开")
    }

    func testSavingActiveCodexProviderReloadsProxyAndApplication() async throws {
        let suiteName = "AIModelSwitcherViewModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let events = AIModelSwitchEventLog()
        let store = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude"
        )
        let profile = AIProviderProfile(
            client: .codex,
            title: "Relay",
            baseURL: "https://relay.example/v1",
            model: "old-model"
        )
        store.save(profile)
        store.setActiveID(profile.id, for: .codex)
        let vault = AIModelSwitchSecretVault(secrets: [profile.id: "old-token"])
        let viewModel = AIModelSwitcherViewModel(
            store: store,
            vault: vault,
            writer: AIModelSwitchWriter(events: events),
            proxyCoordinator: AIModelSwitchProxy(events: events),
            applicationLifecycle: AIModelSwitchLifecycle(events: events, isRunning: true)
        )
        var updated = profile
        updated.model = "new-model"

        try await viewModel.save(updated, apiKey: "new-token")

        XCTAssertEqual(events.values, ["proxy.prepare", "codex.close", "config.write", "codex.launch"])
        XCTAssertEqual(try vault.load(for: profile.id), "new-token")
        XCTAssertEqual(store.profiles.first?.model, "new-model")
    }

    func testCodexSwitchKeepsPreviousSelectionWhenApplicationCannotClose() async throws {
        let context = try makeSwitchContext()
        context.lifecycle.closeError = CodexAccountError.applicationCloseFailed

        let message = await context.viewModel.switchProfile(id: context.target.id)

        XCTAssertEqual(context.events.values, ["proxy.prepare", "codex.close", "proxy.restore"])
        XCTAssertEqual(context.store.activeID(for: .codex), context.current.id)
        XCTAssertEqual(message, CodexAccountError.applicationCloseFailed.localizedDescription)
    }

    func testCodexSwitchKeepsNewSelectionWhenOnlyRelaunchFails() async throws {
        let context = try makeSwitchContext()
        context.lifecycle.launchError = CodexAccountError.applicationLaunchFailed

        let message = await context.viewModel.switchProfile(id: context.target.id)

        XCTAssertEqual(context.events.values, ["proxy.prepare", "codex.close", "config.write", "codex.launch"])
        XCTAssertEqual(context.store.activeID(for: .codex), context.target.id)
        XCTAssertEqual(message, "已切换 Codex 到 Relay / gpt-test，但 Codex 重新打开失败，请手动打开")
    }

    func testSaveAndSwitchActivatesNewCodexProvider() async throws {
        let suiteName = "AIModelSwitcherViewModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude"
        )
        let profile = AIProviderProfile(
            client: .codex,
            title: "Relay",
            baseURL: "https://relay.example/v1",
            model: "gpt-test"
        )
        let events = AIModelSwitchEventLog()
        let viewModel = AIModelSwitcherViewModel(
            store: store,
            vault: AIModelSwitchSecretVault(secrets: [:]),
            writer: AIModelSwitchWriter(events: events),
            proxyCoordinator: AIModelSwitchProxy(events: events),
            applicationLifecycle: AIModelSwitchLifecycle(events: events, isRunning: true)
        )

        try await viewModel.saveAndSwitch(profile, apiKey: "secret-token")

        XCTAssertEqual(store.activeID(for: .codex), profile.id)
        XCTAssertEqual(events.values, ["proxy.prepare", "codex.close", "config.write", "codex.launch"])
    }

    private func makeSwitchContext() throws -> (
        viewModel: AIModelSwitcherViewModel,
        store: AIProviderStore,
        current: AIProviderProfile,
        target: AIProviderProfile,
        lifecycle: AIModelSwitchLifecycle,
        events: AIModelSwitchEventLog
    ) {
        let suiteName = "AIModelSwitcherViewModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let store = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude"
        )
        let current = AIProviderProfile(client: .codex, kind: .official, title: "Official", model: "gpt-official")
        let target = AIProviderProfile(
            client: .codex,
            title: "Relay",
            baseURL: "https://relay.example/v1",
            model: "gpt-test"
        )
        store.profiles = [current, target]
        store.setActiveID(current.id, for: .codex)
        let events = AIModelSwitchEventLog()
        let lifecycle = AIModelSwitchLifecycle(events: events, isRunning: true)
        let viewModel = AIModelSwitcherViewModel(
            store: store,
            vault: AIModelSwitchSecretVault(secrets: [target.id: "secret-token"]),
            writer: AIModelSwitchWriter(events: events),
            proxyCoordinator: AIModelSwitchProxy(events: events),
            applicationLifecycle: lifecycle
        )
        return (viewModel, store, current, target, lifecycle, events)
    }

    func testAntigravityCustomSwitchStartsProxyAndMutuallyExcludesOfficial() async throws {
        let suiteName = "AIModelSwitcherViewModelTests.agy-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let events = AIModelSwitchEventLog()
        let store = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude",
            activeAntigravityKey: "agy"
        )
        let profile = AIProviderProfile(
            client: .antigravity,
            title: "DeepSeek",
            baseURL: "https://api.deepseek.com",
            model: "deepseek-chat",
            apiFormat: .openAIChat
        )
        store.save(profile)
        let writer = AIModelSwitchWriter(events: events)
        let proxy = StubAntigravityProxy(events: events)
        let viewModel = AIModelSwitcherViewModel(
            store: store,
            vault: AIModelSwitchSecretVault(secrets: [profile.id: "sk-test"]),
            writer: writer,
            proxyCoordinator: AIModelSwitchProxy(events: events),
            applicationLifecycle: AIModelSwitchLifecycle(events: events, isRunning: false),
            antigravityProxy: proxy
        )

        let message = await viewModel.switchProfile(id: profile.id)
        XCTAssertTrue(message.contains("DeepSeek"))
        XCTAssertEqual(events.values, ["agy.start", "agy.apply"])
        XCTAssertEqual(store.activeID(for: .antigravity), profile.id)
        XCTAssertEqual(store.activeID(for: .codex), nil)

        // 切回官方账号时清空第三方选中态并停止代理。
        viewModel.clearAntigravityCustomSelection()
        XCTAssertNil(store.activeID(for: .antigravity))
        XCTAssertTrue(events.values.contains("agy.stop"))
        XCTAssertTrue(writer.clearedAntigravity)
    }

    func testAntigravityActiveIDPersistsSeparatelyFromCodexAndClaude() throws {
        let suiteName = "AIProviderStoreTests.agy-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude",
            activeAntigravityKey: "agy"
        )
        let agyID = UUID()
        let codexID = UUID()
        store.setActiveID(agyID, for: .antigravity)
        store.setActiveID(codexID, for: .codex)

        XCTAssertEqual(store.activeID(for: .antigravity), agyID)
        XCTAssertEqual(store.activeID(for: .codex), codexID)
        XCTAssertNil(store.activeID(for: .claude))

        let reloaded = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude",
            activeAntigravityKey: "agy"
        )
        XCTAssertEqual(reloaded.activeID(for: .antigravity), agyID)
    }

    func testCloneDraftGeneratesFreshIDAndClearsSourceIdentifier() throws {
        let context = try makeSwitchContext()
        var original = context.target
        original.sourceIdentifier = "cc-switch-123"
        original.note = "primary"

        let cloned = context.viewModel.cloneDraft(from: original)

        XCTAssertNotEqual(cloned.id, original.id)
        XCTAssertTrue(cloned.title.hasPrefix(original.title))
        XCTAssertEqual(cloned.baseURL, original.baseURL)
        XCTAssertEqual(cloned.model, original.model)
        XCTAssertEqual(cloned.note, "primary")
        XCTAssertNil(cloned.sourceIdentifier)
    }

    func testQuickSwitchModelUpdatesActiveProfileAndClearsSwitchingID() async throws {
        let context = try makeSwitchContext()
        context.store.setActiveID(context.target.id, for: .codex)

        await context.viewModel.quickSwitchModel("gpt-5-mini", for: context.target)

        XCTAssertNil(context.viewModel.switchingProfileID)
        XCTAssertEqual(context.store.profiles.first(where: { $0.id == context.target.id })?.model, "gpt-5-mini")
        XCTAssertEqual(context.events.values, ["proxy.prepare", "codex.close", "config.write", "codex.launch"])
    }

    func testPruneOrphanedCodexOfficialProfilesRemovesPlaceholderAndStaleRecords() throws {
        let suiteName = "AIModelSwitcherViewModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude"
        )
        let validAccountID = UUID()
        let staleAccountID = UUID()

        var validCodexOfficial = AIProviderProfile(client: .codex, kind: .official, title: "Valid Codex", model: "gpt-5.4")
        validCodexOfficial.officialAccountID = validAccountID
        let placeholderCodexOfficial = AIProviderProfile(client: .codex, kind: .official, title: "OpenAI Official", model: "gpt-5.4")
        var staleCodexOfficial = AIProviderProfile(client: .codex, kind: .official, title: "Stale Codex", model: "gpt-5.4")
        staleCodexOfficial.officialAccountID = staleAccountID
        let customCodex = AIProviderProfile(client: .codex, kind: .custom, title: "Relay", baseURL: "https://relay.example/v1", model: "gpt-test")
        var validClaudeOfficial = AIProviderProfile(client: .claude, kind: .official, title: "Claude Official", model: "sonnet")
        validClaudeOfficial.officialAccountID = UUID()
        let antigravityCustom = AIProviderProfile(client: .antigravity, kind: .custom, title: "AGY Relay", baseURL: "https://agy.example/v1", model: "gemini-2.5-pro")

        for profile in [validCodexOfficial, placeholderCodexOfficial, staleCodexOfficial, customCodex, validClaudeOfficial, antigravityCustom] {
            store.save(profile)
        }
        store.setActiveID(placeholderCodexOfficial.id, for: .codex)

        let events = AIModelSwitchEventLog()
        let viewModel = AIModelSwitcherViewModel(
            store: store,
            vault: AIModelSwitchSecretVault(secrets: [:]),
            writer: AIModelSwitchWriter(events: events),
            proxyCoordinator: AIModelSwitchProxy(events: events),
            applicationLifecycle: AIModelSwitchLifecycle(events: events, isRunning: false)
        )

        viewModel.pruneOrphanedCodexOfficialProfiles(validAccountIDs: [validAccountID])

        let remainingIDs = Set(viewModel.profiles.map(\.id))
        XCTAssertTrue(remainingIDs.contains(validCodexOfficial.id))
        XCTAssertTrue(remainingIDs.contains(customCodex.id))
        XCTAssertTrue(remainingIDs.contains(validClaudeOfficial.id))
        XCTAssertTrue(remainingIDs.contains(antigravityCustom.id))
        XCTAssertFalse(remainingIDs.contains(placeholderCodexOfficial.id))
        XCTAssertFalse(remainingIDs.contains(staleCodexOfficial.id))
        XCTAssertNil(store.activeID(for: .codex))
    }

    func testRemoveCodexOfficialProfilesForAccountIDOnlyDeletesMatchingOfficialProfile() throws {
        let suiteName = "AIModelSwitcherViewModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude"
        )
        let targetAccountID = UUID()
        let otherAccountID = UUID()

        var targetOfficial = AIProviderProfile(client: .codex, kind: .official, title: "Target", model: "gpt-5.4")
        targetOfficial.officialAccountID = targetAccountID
        var otherOfficial = AIProviderProfile(client: .codex, kind: .official, title: "Other", model: "gpt-5.4")
        otherOfficial.officialAccountID = otherAccountID
        let customCodex = AIProviderProfile(client: .codex, kind: .custom, title: "Relay", baseURL: "https://relay.example/v1", model: "gpt-test")

        for profile in [targetOfficial, otherOfficial, customCodex] {
            store.save(profile)
        }

        let events = AIModelSwitchEventLog()
        let viewModel = AIModelSwitcherViewModel(
            store: store,
            vault: AIModelSwitchSecretVault(secrets: [:]),
            writer: AIModelSwitchWriter(events: events),
            proxyCoordinator: AIModelSwitchProxy(events: events),
            applicationLifecycle: AIModelSwitchLifecycle(events: events, isRunning: false)
        )

        viewModel.removeCodexOfficialProfiles(forAccountID: targetAccountID)

        let remainingIDs = Set(viewModel.profiles.map(\.id))
        XCTAssertFalse(remainingIDs.contains(targetOfficial.id))
        XCTAssertTrue(remainingIDs.contains(otherOfficial.id))
        XCTAssertTrue(remainingIDs.contains(customCodex.id))
    }

    func testCustomProfilesAndClaudeOfficialProfilesFiltering() throws {
        let suiteName = "AIModelSwitcherViewModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AIProviderStore(
            defaults: defaults,
            profilesKey: "profiles",
            activeCodexKey: "codex",
            activeClaudeKey: "claude"
        )
        let codexOfficial = AIProviderProfile(client: .codex, kind: .official, title: "Codex Official", model: "gpt-5.4")
        let codexCustom = AIProviderProfile(client: .codex, kind: .custom, title: "Codex Custom", baseURL: "https://relay.example/v1", model: "gpt-test")
        var claudeOfficialValid = AIProviderProfile(client: .claude, kind: .official, title: "Claude Valid", model: "sonnet")
        claudeOfficialValid.officialAccountID = UUID()
        let claudeOfficialNil = AIProviderProfile(client: .claude, kind: .official, title: "Claude Placeholder", model: "sonnet")
        let claudeCustom = AIProviderProfile(client: .claude, kind: .custom, title: "Claude Custom", baseURL: "https://claude.example/v1", model: "claude-3")

        for profile in [codexOfficial, codexCustom, claudeOfficialValid, claudeOfficialNil, claudeCustom] {
            store.save(profile)
        }

        let events = AIModelSwitchEventLog()
        let viewModel = AIModelSwitcherViewModel(
            store: store,
            vault: AIModelSwitchSecretVault(secrets: [:]),
            writer: AIModelSwitchWriter(events: events),
            proxyCoordinator: AIModelSwitchProxy(events: events),
            applicationLifecycle: AIModelSwitchLifecycle(events: events, isRunning: false)
        )

        XCTAssertEqual(viewModel.customProfiles(for: .codex).map(\.id), [codexCustom.id])
        XCTAssertEqual(viewModel.customProfiles(for: .claude).map(\.id), [claudeCustom.id])
        XCTAssertEqual(viewModel.claudeOfficialProfiles.map(\.id), [claudeOfficialValid.id])
    }
}

private final class AIModelSwitchEventLog: @unchecked Sendable {
    var values: [String] = []
}

private final class AIModelSwitchSecretVault: AIProviderSecretVaulting {
    var secrets: [UUID: String]

    init(secrets: [UUID: String]) {
        self.secrets = secrets
    }

    func save(_ secret: String, for profileID: UUID) throws { secrets[profileID] = secret }
    func load(for profileID: UUID) throws -> String {
        guard let secret = secrets[profileID] else { throw AIModelSwitchError.apiKeyMissing }
        return secret
    }
    func contains(profileID: UUID) -> Bool { secrets[profileID] != nil }
    func delete(for profileID: UUID) throws { secrets.removeValue(forKey: profileID) }
}

private final class AIModelSwitchWriter: AIModelConfigurationWriting {
    let events: AIModelSwitchEventLog
    var clearedAntigravity = false

    init(events: AIModelSwitchEventLog) {
        self.events = events
    }

    func apply(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws {
        events.values.append("config.write")
    }

    func restoreBackup(for client: AIClient) throws {}

    func applyAntigravity(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws {
        events.values.append("agy.apply")
    }

    func clearAntigravityCustomModel() throws {
        clearedAntigravity = true
        events.values.append("agy.clear")
    }
}

private final class StubAntigravityProxy: AntigravityProxyServing {
    let events: AIModelSwitchEventLog

    init(events: AIModelSwitchEventLog) {
        self.events = events
    }

    @discardableResult
    func start(profile: AIProviderProfile, apiKey: String) throws -> UInt16 {
        events.values.append("agy.start")
        return 15732
    }

    func stop() {
        events.values.append("agy.stop")
    }
}

private final class AIModelSwitchProxy: AIProxyCoordinating {
    let events: AIModelSwitchEventLog

    init(events: AIModelSwitchEventLog) {
        self.events = events
    }

    func prepare(
        switching profile: AIProviderProfile,
        apiKey: String,
        profiles: [AIProviderProfile],
        activeIDs: [AIClient: UUID],
        secretLoader: (UUID) throws -> String
    ) throws -> AIProxyRouting {
        events.values.append("proxy.prepare")
        return AIProxyRouting(baseURL: "http://127.0.0.1:15731/v1")
    }

    func restore(
        profiles: [AIProviderProfile],
        activeIDs: [AIClient: UUID],
        secretLoader: (UUID) throws -> String
    ) throws {
        events.values.append("proxy.restore")
    }

    func stop() {}
}

@MainActor
private final class AIModelSwitchLifecycle: CodexApplicationLifecycleControlling {
    let events: AIModelSwitchEventLog
    var isRunning: Bool
    var closeError: Error?
    var launchError: Error?

    init(events: AIModelSwitchEventLog, isRunning: Bool) {
        self.events = events
        self.isRunning = isRunning
    }

    func closeAndWait() async throws {
        events.values.append("codex.close")
        if let closeError { throw closeError }
        isRunning = false
    }

    func launch() async throws {
        events.values.append("codex.launch")
        if let launchError { throw launchError }
        isRunning = true
    }
}
