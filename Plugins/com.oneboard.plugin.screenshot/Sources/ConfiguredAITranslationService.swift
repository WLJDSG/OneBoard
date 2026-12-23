import Foundation

/// 翻译复用宿主 AI 桥接；不直接耦合 AI 模型/账号存储。
struct ConfiguredAITranslationService: TranslationServiceProtocol {
    static let selectionKey = "translation_ai_provider_id"
    var providerID: UUID? = UserDefaults.standard.string(forKey: Self.selectionKey).flatMap(UUID.init(uuidString:))
    var selection: String? = UserDefaults.standard.string(forKey: Self.selectionKey)
    var session: URLSession = .shared

    init(
        providerID: UUID? = UserDefaults.standard.string(forKey: Self.selectionKey).flatMap(UUID.init(uuidString:)),
        selection: String? = nil,
        session: URLSession = .shared
    ) {
        self.providerID = providerID
        self.selection = selection ?? providerID?.uuidString ?? UserDefaults.standard.string(forKey: Self.selectionKey)
        self.session = session
    }

    func translate(_ text: String, from sourceLanguage: String?, to targetLanguage: String) async throws -> String {
        try await complete(prompt: Self.translationPrompt(text, source: sourceLanguage, target: targetLanguage))
    }

    func complete(prompt: String) async throws -> String {
        do {
            let result = try await PluginHostBridge.completeAI(
                selection: selection ?? "",
                prompt: prompt
            )
            let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw TranslationServiceError.translationFailed("AI 服务未返回可用译文")
            }
            return trimmed
        } catch let error as TranslationServiceError {
            throw error
        } catch {
            throw TranslationServiceError.translationFailed(error.localizedDescription)
        }
    }

    static func translationPrompt(_ text: String, source: String?, target: String) -> String {
        let sourcePart = source.map { " from \($0)" } ?? ""
        return "Translate the following text\(sourcePart) into \(target). Merge broken mid-sentence line wraps naturally and avoid inserting extra blank lines. Return only the translated text without explanations or markdown formatting:\n\n\(text)"
    }
}
