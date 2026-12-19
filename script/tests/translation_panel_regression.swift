import AppKit
import Foundation
import Translation

// 与 Plugins/_SDK/OneBoardPluginSDK.swift 和截图插件 Sources/*.swift 一同编译。
private actor Recorder: TranslationServiceProtocol {
    var calls: [String] = []
    func translate(_ text: String, from sourceLanguage: String?, to targetLanguage: String) async throws -> String {
        calls.append(text)
        return text + "-" + targetLanguage
    }
}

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
        for word in ["Apple", "apple", "AI", "OK"] {
            panel.sourceText = word
            await panel.translate()
            precondition(panel.appleTranslationConfiguration?.source == en, word)
            precondition(panel.appleTranslationConfiguration?.target == zh)
        }
        panel.translatedText = "苹果"
        panel.cancelTranslation()
        precondition(!panel.isTranslating && panel.errorMessage == nil && panel.translatedText == "苹果")
        precondition(panel.appleTranslationConfiguration == nil)
        precondition(TranslationPanelViewModel.isAppleCancellation(CocoaError(.userCancelled)))
        precondition(TranslationPanelViewModel.isAppleCancellation(URLError(.cancelled)))
        precondition(!TranslationPanelViewModel.isAppleCancellation(URLError(.timedOut)))
        if #available(macOS 26, *) {
            precondition(TranslationPanelViewModel.isAppleCancellation(TranslationError.alreadyCancelled))
        }
        if CommandLine.arguments.contains("--live-panel") {
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            NSApp.finishLaunching()
            panel.sourceText = "Apple"
            panel.translatedText = ""
            TranslationPanelWindowManager.shared.show(viewModel: panel)
            for _ in 0..<100 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                precondition(!NSApp.windows.contains { $0.attachedSheet != nil })
                if !panel.isTranslating && !panel.translatedText.isEmpty { break }
            }
            precondition(!panel.translatedText.isEmpty && panel.errorMessage == nil)
            print("Apple →", panel.translatedText)
            TranslationPanelWindowManager.shared.closePanel()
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
        for service in [TranslationServiceType.apple, .google, .deepSeek] {
            let recorder = Recorder()
            let vm = TranslationPanelViewModel(sourceText: "", translationServiceType: service,
                translationServiceProvider: { _ in recorder }, usesInjectedTranslationService: true, defaults: defaults)
            vm.editSourceText("App")
            vm.editSourceText("Apple")
            try? await Task.sleep(for: .milliseconds(800))
            precondition(vm.translatedText == "Apple-en")
            vm.selectSourceLanguage(.english)
            vm.selectTargetLanguage(.japanese)
            vm.selectTargetLanguage(.french)
            try? await Task.sleep(for: .milliseconds(450))
            precondition(vm.translatedText == "Apple-fr")
            vm.editSourceText("Manual")
            await vm.translate()
            try? await Task.sleep(for: .milliseconds(750))
            vm.editSourceText("Cancel")
            vm.cancelTranslation()
            try? await Task.sleep(for: .milliseconds(750))
            vm.editSourceText("Clear")
            vm.clearSourceText()
            try? await Task.sleep(for: .milliseconds(750))
            let calls = await recorder.calls
            precondition(calls == ["Apple", "Apple", "Manual"])
            print(service, "debounce, manual submit, cancel and clear passed")
        }
        print("Translation panel regression passed")
    }
}
