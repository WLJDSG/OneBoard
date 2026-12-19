import AppKit
import Foundation
import Translation
import os

// 与 Plugins/_SDK/OneBoardPluginSDK.swift 和截图插件 Sources/*.swift 一同编译。
private actor Recorder: TranslationServiceProtocol {
    var calls: [String] = []
    func translate(_ text: String, from sourceLanguage: String?, to targetLanguage: String) async throws -> String {
        calls.append(text)
        return text + "-" + targetLanguage
    }
}

private final class StubGoogle: URLProtocol {
    static let counts = OSAllocatedUnfairLock(initialState: 0)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let index = Self.counts.withLock { count in count += 1; return count }
        let response = HTTPURLResponse(url: request.url!, statusCode: index == 2 ? 429 : 200,
                                       httpVersion: nil, headerFields: ["Retry-After": "90"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"[[["谷歌"]]]"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func checkGoogle() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubGoogle.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 0))
    let google = GoogleTranslationService(session: session, now: { clock.withLock { $0 } })
    let epoch = clock.withLock { $0 }
    precondition(GoogleTranslationService.retryDelay(nil, now: epoch) == 60)
    precondition(GoogleTranslationService.retryDelay("Thu, 01 Jan 1970 00:02:00 GMT", now: epoch) == 120)
    func expect(_ language: String, requests: Int, limited: Bool = false) async throws {
        do {
            let output = try await google.translate("Google", from: nil, to: language)
            precondition(!limited && output == "谷歌")
        } catch {
            precondition(limited && error.localizedDescription.contains("限流"))
        }
        precondition(StubGoogle.counts.withLock { $0 } == requests)
    }
    try await expect("zh-Hans", requests: 1)
    try await expect("zh-Hans", requests: 1)
    try await expect("ja", requests: 2, limited: true)
    clock.withLock { $0.addTimeInterval(89) }
    try await expect("fr", requests: 2, limited: true)
    try await expect("zh-Hans", requests: 2)
    clock.withLock { $0.addTimeInterval(1) }
    try await expect("ja", requests: 3)
    clock.withLock { $0.addTimeInterval(211) }
    try await expect("zh-Hans", requests: 4)
    print("Google cache, TTL, 429 and Retry-After passed")
}

@main
struct TranslationPanelRegression {
    @MainActor
    static func main() async throws {
        try await checkGoogle()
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
        precondition(panel.appleTranslationConfiguration?.source == en)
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
            for word in ["Google", "Apple", "Google"] {
                let start = ContinuousClock.now
                panel.editSourceText(word)
                while start.duration(to: .now) < .seconds(5) && panel.translatedText.isEmpty {
                    try await Task.sleep(for: .milliseconds(5))
                }
                precondition(!panel.translatedText.isEmpty && panel.errorMessage == nil)
                print(word, panel.translatedText, start.duration(to: .now))
            }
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
            let delay = service == .apple ? 150 : service == .google ? 600 : 800
            try await Task.sleep(for: .milliseconds(delay - 80))
            precondition(vm.translatedText.isEmpty)
            try await Task.sleep(for: .milliseconds(250))
            precondition(vm.translatedText == "Apple-en")
            vm.selectSourceLanguage(.english)
            vm.selectTargetLanguage(.japanese)
            vm.selectTargetLanguage(.french)
            try? await Task.sleep(for: .milliseconds(450))
            precondition(vm.translatedText == "Apple-fr")
            vm.pastedSourceText("Paste")
            try await Task.sleep(for: .milliseconds(100))
            precondition(vm.translatedText == "Paste-fr")
            vm.editSourceText("Manual")
            await vm.translate()
            try? await Task.sleep(for: .milliseconds(950))
            vm.editSourceText("Cancel")
            vm.cancelTranslation()
            try? await Task.sleep(for: .milliseconds(950))
            vm.editSourceText("Clear")
            vm.clearSourceText()
            try? await Task.sleep(for: .milliseconds(950))
            let calls = await recorder.calls
            precondition(calls == ["Apple", "Apple", "Paste", "Manual"])
            print(service, "debounce, manual submit, cancel and clear passed")
        }
        print("Translation panel regression passed")
    }
}
