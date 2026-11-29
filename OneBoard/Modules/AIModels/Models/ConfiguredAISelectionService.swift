import Foundation

/// 保留旧 API UUID 选择，支持「供应商」库内任意 API 模型及 OpenAI/Codex 官方账号与模型组合。
struct ConfiguredAISelectionService: TranslationServiceProtocol {
    var selection: String = UserDefaults.standard.string(forKey: ConfiguredAITranslationService.selectionKey) ?? ""
    var session: URLSession = .shared

    func translate(_ text: String, from sourceLanguage: String?, to targetLanguage: String) async throws -> String {
        try await complete(prompt: "Translate the following text from \(sourceLanguage ?? "auto-detected language") to \(targetLanguage). Return only the translation, without explanations.\n\n\(text)")
    }

    func complete(prompt: String, images: [AIImageAttachment] = []) async throws -> String {
        if let codex = CodexModelSelection(selection) {
            return try await CodexTextBridge.complete(selection: codex, prompt: prompt, images: images)
        }
        return try await ConfiguredAITranslationService(selection: selection, session: session).complete(prompt: prompt, images: images)
    }

    static func isAvailable(
        _ selection: String,
        profiles: [AIProviderProfile],
        codexAccounts: [CodexAccountProfile] = CodexAccountStore.shared.profiles,
        deepSeekAccounts: [DeepSeekAccountProfile] = DeepSeekAccountStore.shared.profiles,
        hasDeepSeekKey: (UUID) -> Bool = { (try? SQLiteDeepSeekCredentialVault().load(for: $0))?.isEmpty == false },
        hasCodexCLI: () -> Bool = { CodexTextBridge.executable != nil }
    ) -> Bool {
        guard let target = BuiltInAISelectionTarget(rawValue: selection) else { return false }
        switch target {
        case let .codex(accountID, _):
            return hasCodexCLI() && codexAccounts.contains { $0.id == accountID && $0.accountID != nil }
        case let .gemini(accountID, _):
            return GeminiAccountStore.shared.profiles.contains { $0.id == accountID }
        case let .claudeOfficial(profileID, _):
            return profiles.contains { $0.id == profileID && $0.kind == .official && $0.client == .claude }
        case let .workbuddy(accountID, _):
            return WorkBuddyAccountStore.shared.profiles.contains { $0.id == accountID }
        case let .providerModel(profileID, _), let .legacyProfile(profileID):
            return profiles.contains { $0.id == profileID && $0.kind == .custom }
        case let .deepSeekModel(accountID, _):
            return deepSeekAccounts.contains { $0.id == accountID } && hasDeepSeekKey(accountID)
        }
    }

    static func displaySummary(
        for selection: String,
        profiles: [AIProviderProfile] = AIProviderStore.shared.profiles,
        codexAccounts: [CodexAccountProfile] = CodexAccountStore.shared.profiles,
        deepSeekAccounts: [DeepSeekAccountProfile] = DeepSeekAccountStore.shared.profiles
    ) -> (vendor: String, model: String)? {
        guard let target = BuiltInAISelectionTarget(rawValue: selection) else { return nil }
        switch target {
        case let .codex(accountID, model):
            guard let account = codexAccounts.first(where: { $0.id == accountID }) else { return nil }
            return (account.title, model)
        case let .gemini(accountID, model):
            guard let account = GeminiAccountStore.shared.profiles.first(where: { $0.id == accountID }) else { return nil }
            return (account.primaryDisplayTitle, model)
        case let .claudeOfficial(profileID, model):
            guard let profile = profiles.first(where: { $0.id == profileID }) else { return nil }
            return (profile.title, model)
        case let .workbuddy(accountID, model):
            guard let account = WorkBuddyAccountStore.shared.profiles.first(where: { $0.id == accountID }) else { return nil }
            return (account.displayTitle, model)
        case let .providerModel(profileID, model):
            guard let profile = profiles.first(where: { $0.id == profileID }) else { return nil }
            return (profile.title, model)
        case let .deepSeekModel(accountID, model):
            guard let account = deepSeekAccounts.first(where: { $0.id == accountID }) else { return nil }
            return (account.title, model)
        case let .legacyProfile(profileID):
            guard let profile = profiles.first(where: { $0.id == profileID }) else { return nil }
            return (profile.title, profile.model)
        }
    }
}
