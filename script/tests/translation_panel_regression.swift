import Foundation
import Translation

// 与 Plugins/_SDK/OneBoardPluginSDK.swift 和截图插件 Sources/*.swift 一同编译。
@main
struct TranslationPanelRegression {
    @MainActor
    static func main() async {
        let suite = "translation-regression-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let panel = TranslationPanelViewModel(sourceText: "AGENTS", translationServiceType: .apple, defaults: defaults)
        await panel.translate()
        let en = Locale.Language(identifier: "en")
        let zh = Locale.Language(identifier: "zh-Hans")
        precondition(panel.appleTranslationConfiguration?.source == en)
        precondition(panel.appleTranslationConfiguration?.target == zh)
        precondition(panel.targetLanguage == .simplifiedChinese && panel.sourceLanguage == .auto)
        precondition(TranslationLanguage.targetDefault(defaults: defaults) == .english)
        if #available(macOS 26, *), await LanguageAvailability().status(from: en, to: zh) == .installed {
            await panel.translateWithAppleSession(TranslationSession(installedSource: en, target: zh))
            precondition(!panel.translatedText.isEmpty && panel.errorMessage == nil, panel.errorMessage ?? "Empty")
            print("AGENTS →", panel.translatedText)
        } else {
            print("Skipped live translation, local model unavailable")
        }
        panel.sourceText = "你好"
        await panel.translate()
        precondition(panel.targetLanguage == .english && panel.appleTranslationConfiguration?.source == zh)
        panel.sourceText = "AGENTS"
        panel.targetLanguage = .japanese
        await panel.translate()
        precondition(panel.targetLanguage == .japanese)
        panel.sourceLanguage = .english
        panel.targetLanguage = .english
        await panel.translate()
        precondition(panel.errorMessage != nil && !panel.isTranslating && panel.targetLanguage == .english)
        precondition(TranslationLanguage.inferredSource(for: "日本語です") == .japanese)
        precondition(TranslationLanguage.inferredSource(for: "Bonjour tout le monde") == .french)
        print("Translation panel regression passed")
    }
}
