import AppKit
import Combine
import Foundation
import Translation

@MainActor
final class TranslationPanelViewModel: ObservableObject {
    @Published var selectedProviderID: String { didSet { if oldValue != selectedProviderID { cancelTranslation() } } }
    @Published var sourceText: String { didSet { if oldValue != sourceText { cancelTranslation() } } }
    @Published var translatedText: String
    @Published var sourceLanguage: TranslationLanguage { didSet { if oldValue != sourceLanguage { cancelTranslation() } } }
    @Published var targetLanguage: TranslationLanguage { didSet { if oldValue != targetLanguage { cancelTranslation() } } }
    @Published var translationServiceType: TranslationServiceType { didSet { if oldValue != translationServiceType { cancelTranslation() } } }
    @Published var isTranslating: Bool
    @Published var errorMessage: String?
    @Published var appleTranslationConfiguration: TranslationSession.Configuration?

    private let translationServiceProvider: (TranslationServiceType) -> TranslationServiceProtocol
    private let usesInjectedTranslationService: Bool
    private let pasteboardWriter: @MainActor (String) -> Void
    private var activeTranslation: Task<String, Error>?
    private var translationRequestID = 0

    private var scheduledTranslation: Task<Void, Never>?

    func cancelTranslation() {
        scheduledTranslation?.cancel()
        scheduledTranslation = nil
        activeTranslation?.cancel(); activeTranslation = nil
        translationRequestID += 1
        pendingAppleRequest = nil
        // 保留配置的失效计数，避免连续编辑时 SwiftUI 忽略下一次同语言请求。
        isTranslating = false
    }
    private var pendingAppleRequest: TranslationRequestSnapshot?

    init(
        sourceText: String,
        translationServiceType: TranslationServiceType? = nil,
        translationServiceProvider: @escaping (TranslationServiceType) -> TranslationServiceProtocol = TranslationServiceFactory.create(type:),
        usesInjectedTranslationService: Bool = false,
        pasteboardWriter: @escaping @MainActor (String) -> Void = TranslationPanelViewModel.writeStringToGeneralPasteboard,
        defaults: UserDefaults = .standard
    ) {
        self.selectedProviderID = defaults.string(forKey: ConfiguredAITranslationService.selectionKey) ?? ""
        self.sourceText = sourceText
        translatedText = ""
        sourceLanguage = TranslationLanguage.sourceDefault(defaults: defaults)
        targetLanguage = TranslationLanguage.targetDefault(defaults: defaults)
        self.translationServiceType = translationServiceType ?? .current(defaults: defaults)
        isTranslating = false
        errorMessage = nil
        self.translationServiceProvider = translationServiceProvider
        self.usesInjectedTranslationService = usesInjectedTranslationService
        self.pasteboardWriter = pasteboardWriter
    }

    convenience init(
        sourceText: String,
        translationService: TranslationServiceProtocol,
        pasteboardWriter: @escaping @MainActor (String) -> Void = TranslationPanelViewModel.writeStringToGeneralPasteboard,
        defaults: UserDefaults = .standard
    ) {
        self.init(
            sourceText: sourceText,
            translationServiceType: .current(defaults: defaults),
            translationServiceProvider: { _ in translationService },
            usesInjectedTranslationService: true,
            pasteboardWriter: pasteboardWriter,
            defaults: defaults
        )
    }

    // 只对用户编辑排队，避免自动调整目标语言、交换译文时重复请求。
    func editSourceText(_ text: String) {
        guard text != sourceText else { return }
        sourceText = text
        switch translationServiceType {
        case .apple: scheduleTranslation(after: 150)
        case .google: scheduleTranslation(after: 600)
        case .deepSeek: scheduleTranslation(after: 800)
        }
    }

    func pastedSourceText(_ text: String) {
        sourceText = text
        scheduledTranslation?.cancel()
        scheduleTranslation(after: 0)
    }

    func selectSourceLanguage(_ language: TranslationLanguage) {
        guard sourceLanguage != language else { return }
        sourceLanguage = language
        scheduleTranslation(after: 250)
    }

    func selectTargetLanguage(_ language: TranslationLanguage) {
        guard targetLanguage != language else { return }
        targetLanguage = language
        scheduleTranslation(after: 250)
    }

    private func scheduleTranslation(after milliseconds: Int) {
        translatedText = ""
        errorMessage = nil
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        scheduledTranslation = Task { [weak self] in
            if milliseconds > 0 {
                do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            self.scheduledTranslation = nil
            await self.translate()
        }
    }

    func translate() async {
        guard !isTranslating else { return }
        scheduledTranslation?.cancel()
        scheduledTranslation = nil
        activeTranslation?.cancel(); activeTranslation = nil
        translationRequestID += 1
        let trimmedText = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedSourceText = trimmedText
        let requestedSourceLanguage = sourceLanguage
        // 自动调整会取消旧请求，先同步面板，再记录本次请求的标识和语言。
        let inferSource = translationServiceType == .apple && !usesInjectedTranslationService && sourceLanguage == .auto
        let inferredSource = inferSource ? TranslationLanguage.inferredSource(for: trimmedText) : nil
        if inferredSource == targetLanguage {
            switch targetLanguage {
            case .english: targetLanguage = .simplifiedChinese
            case .simplifiedChinese, .traditionalChinese: targetLanguage = .english
            default: break
            }
        }
        let requestID = translationRequestID
        let requestedTargetLanguage = targetLanguage
        let requestedServiceType = translationServiceType
        let effectiveSelection: String
        if requestedServiceType == .deepSeek && !usesInjectedTranslationService {
            switch PluginAIBridge.loadModelCatalog() {
            case .pluginDisabled:
                translatedText = ""
                errorMessage = "请先在插件中启用「AI 模型与账号中心」插件"
                isTranslating = false
                return
            case .noModelsConfigured:
                translatedText = ""
                errorMessage = "请先在 AI 中心配置可用模型"
                isTranslating = false
                return
            case let .ready(defaultSelection, _):
                let trimmed = selectedProviderID.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolved = trimmed.isEmpty ? defaultSelection.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
                if resolved.isEmpty {
                    translatedText = ""
                    errorMessage = "请先选择 AI 模型"
                    isTranslating = false
                    return
                }
                effectiveSelection = resolved
            }
        } else {
            effectiveSelection = selectedProviderID
        }
        let translationService: TranslationServiceProtocol = requestedServiceType == .deepSeek && !usesInjectedTranslationService
            ? ConfiguredAITranslationService(selection: effectiveSelection)
            : translationServiceProvider(requestedServiceType)
        let effectiveSourceLanguage = sourceLanguage == .auto ? inferredSource : sourceLanguage
        let sourceCode = effectiveSourceLanguage?.rawValue
        let targetCode = targetLanguage.rawValue

        guard !trimmedText.isEmpty else {
            translatedText = ""
            errorMessage = "没有可翻译的文字"
            isTranslating = false
            return
        }

        isTranslating = true
        errorMessage = nil

        if requestedServiceType == .apple, !usesInjectedTranslationService {
            guard effectiveSourceLanguage != targetLanguage else {
                translatedText = ""
                errorMessage = "原文和目标语言相同，请选择其他目标语言。"
                isTranslating = false
                return
            }
            pendingAppleRequest = TranslationRequestSnapshot(
                requestID: requestID,
                text: requestedSourceText,
                sourceLanguage: requestedSourceLanguage,
                targetLanguage: requestedTargetLanguage,
                serviceType: requestedServiceType
            )
            var configuration = appleTranslationConfiguration ?? TranslationSession.Configuration()
            configuration.source = sourceCode.map { Locale.Language(identifier: $0) }
            configuration.target = Locale.Language(identifier: targetCode)
            configuration.invalidate()
            appleTranslationConfiguration = configuration
            return
        }

        do {
            let task = Task { try await translationService.translate(trimmedText, from: sourceCode, to: targetCode) }
            activeTranslation = task
            defer { if requestID == translationRequestID { activeTranslation = nil } }
            let result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, requestID == translationRequestID else { return }
            guard requestStillMatches(
                sourceText: requestedSourceText,
                sourceLanguage: requestedSourceLanguage,
                targetLanguage: requestedTargetLanguage,
                serviceType: requestedServiceType
            ) else {
                isTranslating = false
                return
            }
            translatedText = Self.cleanTranslatedOutput(result, sourceHadBlankLines: requestedSourceText.contains("\n\n"))
            errorMessage = nil
        } catch is CancellationError {
            guard requestID == translationRequestID else { return }
            isTranslating = false
            return
        } catch {
            guard !Task.isCancelled, requestID == translationRequestID else { return }
            guard requestStillMatches(
                sourceText: requestedSourceText,
                sourceLanguage: requestedSourceLanguage,
                targetLanguage: requestedTargetLanguage,
                serviceType: requestedServiceType
            ) else {
                isTranslating = false
                return
            }
            translatedText = ""
            errorMessage = error.localizedDescription
        }

        isTranslating = false
    }

    func clearSourceText() {
        cancelTranslation()
        sourceText = ""
        translatedText = ""
        errorMessage = nil
        isTranslating = false
    }

    func selectProvider(_ id: String) async {
        guard selectedProviderID != id || translationServiceType != .deepSeek else { return }
        selectedProviderID = id
        translationServiceType = .deepSeek
        translationRequestID += 1
        pendingAppleRequest = nil
        translatedText = ""
        errorMessage = nil
        if PluginAIBridge.isSelectionAvailable(id) && !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { await translate() }
    }

    func selectService(_ serviceType: TranslationServiceType) async {
        guard serviceType != translationServiceType else { return }

        translationRequestID += 1
        pendingAppleRequest = nil
        translationServiceType = serviceType
        translatedText = ""
        errorMessage = nil
        isTranslating = false

        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if serviceType == .deepSeek && !usesInjectedTranslationService && selectedProviderID.isEmpty { return }
        await translate()
    }

    func translateWithAppleSession(_ session: TranslationSession) async {
        guard let request = pendingAppleRequest else { return }
        defer {
            if request.requestID == translationRequestID {
                pendingAppleRequest = nil
                isTranslating = false
            }
        }

        do {
            let response = try await session.translate(request.text)
            guard !Task.isCancelled, request.requestID == translationRequestID else { return }
            guard requestStillMatches(
                sourceText: request.text,
                sourceLanguage: request.sourceLanguage,
                targetLanguage: request.targetLanguage,
                serviceType: request.serviceType
            ) else {
                isTranslating = false
                return
            }
            translatedText = Self.cleanTranslatedOutput(response.targetText, sourceHadBlankLines: request.text.contains("\n\n"))
            errorMessage = translatedText.isEmpty ? "Apple Translation 返回了空翻译结果" : nil
        } catch {
            guard !Task.isCancelled, request.requestID == translationRequestID,
                  !Self.isAppleCancellation(error) else { return }
            guard requestStillMatches(
                sourceText: request.text,
                sourceLanguage: request.sourceLanguage,
                targetLanguage: request.targetLanguage,
                serviceType: request.serviceType
            ) else {
                isTranslating = false
                return
            }
            translatedText = ""
            errorMessage = appleTranslationErrorMessage(error)
        }
    }

    static func cleanTranslatedOutput(_ text: String, sourceHadBlankLines: Bool) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
            .map { line -> String in
                var trimmed = line
                while let last = trimmed.last, last == " " || last == "\t" {
                    trimmed.removeLast()
                }
                return trimmed
            }
        var result = lines.joined(separator: "\n")
        if sourceHadBlankLines {
            while result.contains("\n\n\n") {
                result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
            }
        } else {
            while result.contains("\n\n") {
                result = result.replacingOccurrences(of: "\n\n", with: "\n")
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isAppleCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if #available(macOS 26, *), TranslationError.alreadyCancelled ~= error { return true }
        return (error as? CocoaError)?.code == .userCancelled || (error as? URLError)?.code == .cancelled
    }

    func swapLanguages() {
        guard sourceLanguage != .auto, !translatedText.isEmpty else { return }

        let oldSourceLanguage = sourceLanguage
        sourceLanguage = targetLanguage
        targetLanguage = oldSourceLanguage

        let oldSourceText = sourceText
        sourceText = translatedText
        translatedText = oldSourceText
        errorMessage = nil
    }

    func copyTranslatedText() {
        guard !translatedText.isEmpty else { return }

        pasteboardWriter(translatedText)
    }

    private static func writeStringToGeneralPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.writeObjects([text as NSString]) {
            NSPasteboard.general.declareTypes([.string], owner: nil)
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    private func requestStillMatches(
        sourceText requestedSourceText: String,
        sourceLanguage requestedSourceLanguage: TranslationLanguage,
        targetLanguage requestedTargetLanguage: TranslationLanguage,
        serviceType requestedServiceType: TranslationServiceType
    ) -> Bool {
        sourceText.trimmingCharacters(in: .whitespacesAndNewlines) == requestedSourceText
            && sourceLanguage == requestedSourceLanguage
            && targetLanguage == requestedTargetLanguage
            && translationServiceType == requestedServiceType
    }

    private func appleTranslationErrorMessage(_ error: Error) -> String {
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.isEmpty || message == "无法翻译" {
            return "Apple 翻译无法处理当前内容，请切换服务或手动选择源语言。"
        }
        return "Apple 翻译失败：\(message)"
    }

    private struct TranslationRequestSnapshot {
        let requestID: Int
        let text: String
        let sourceLanguage: TranslationLanguage
        let targetLanguage: TranslationLanguage
        let serviceType: TranslationServiceType
    }
}
