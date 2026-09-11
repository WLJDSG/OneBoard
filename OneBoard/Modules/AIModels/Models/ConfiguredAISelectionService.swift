import Foundation

/// 保留旧 API UUID 选择，Codex 选择单独编码账号和模型，避免与供应商混用。
struct ConfiguredAISelectionService: TranslationServiceProtocol {
    var selection: String = UserDefaults.standard.string(forKey: ConfiguredAITranslationService.selectionKey) ?? ""
    var session: URLSession = .shared
    func translate(_ text: String, from sourceLanguage: String?, to targetLanguage: String) async throws -> String {
        try await complete(prompt: "Translate the following text from \(sourceLanguage ?? "auto-detected language") to \(targetLanguage). Return only the translation, without explanations.\n\n\(text)")
    }
    func complete(prompt: String, images: [AIImageAttachment] = []) async throws -> String {
        if let codex = CodexModelSelection(selection) { return try await CodexTextBridge.complete(selection: codex, prompt: prompt, images: images) }
        return try await ConfiguredAITranslationService(providerID: UUID(uuidString: selection), session: session).complete(prompt: prompt, images: images)
    }
    static func isAvailable(_ selection: String, profiles: [AIProviderProfile]) -> Bool {
        if let codex = CodexModelSelection(selection) {
            return CodexTextBridge.executable != nil && CodexAccountStore.shared.profiles.contains { $0.id == codex.accountID && $0.accountID != nil }
        }
        return profiles.contains { $0.id.uuidString == selection }
    }
}
