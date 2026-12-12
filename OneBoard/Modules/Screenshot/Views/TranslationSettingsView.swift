import OneBoardCore
import SwiftUI

enum TranslationProviderPreset: String, CaseIterable, Identifiable {
    case custom
    case deepSeek
    case openRouter
    case siliconFlow

    var id: String { rawValue }
    var title: String {
        switch self {
        case .custom: return L10n.tr("自定义")
        case .deepSeek: return "DeepSeek"
        case .openRouter: return "OpenRouter"
        case .siliconFlow: return "SiliconFlow"
        }
    }
    var baseURL: String {
        switch self {
        case .custom: return ""
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .siliconFlow: return "https://api.siliconflow.cn/v1"
        }
    }
    var model: String {
        switch self {
        case .custom: return ""
        case .deepSeek: return "deepseek-flash"
        case .openRouter: return "openai/gpt-4o-mini"
        case .siliconFlow: return "Qwen/Qwen2.5-7B-Instruct"
        }
    }
}

struct TranslationSettingsView: View {
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    @AppStorage(Constants.UserDefaultsKeys.translationSourceLanguage) private var sourceLanguage = ""
    @AppStorage(Constants.UserDefaultsKeys.translationTargetLanguage) private var targetLanguage = "zh-Hans"
    @AppStorage(Constants.UserDefaultsKeys.ocrLanguage) private var ocrLanguage = "zh-Hans"
    @AppStorage(Constants.UserDefaultsKeys.translationServiceType) private var translationServiceType = TranslationServiceType.apple.rawValue
    @AppStorage(ConfiguredAITranslationService.selectionKey) private var translationProviderID = ""
    @AppStorage(Constants.UserDefaultsKeys.ocrServiceType) private var ocrServiceType = "apple"
    @AppStorage(Constants.UserDefaultsKeys.ocrAIProviderID) private var ocrProviderID = ""

    private var translationEnabled: Bool { pluginRegistry.isEnabled(OneBoardPluginID.translation) }
    private var ocrEnabled: Bool { pluginRegistry.isEnabled(OneBoardPluginID.ocr) }
    private var aiAvailable: Bool { pluginRegistry.isCapabilityAvailable(.aiCompletion) }

    var body: some View {
        SettingsForm {
            if translationEnabled || ocrEnabled {
                Section {
                    if translationEnabled {
                        languagePicker(L10n.tr("翻译源语言"), selection: $sourceLanguage, auto: true)
                        languagePicker(L10n.tr("翻译目标语言"), selection: $targetLanguage, auto: false)
                    }
                    if ocrEnabled {
                        SettingsDropdownPicker(
                            title: L10n.tr("OCR 识别语言"),
                            selection: $ocrLanguage,
                            options: [
                                SettingsPickerOption("zh-Hans", L10n.tr("中文（简体）")),
                                SettingsPickerOption("zh-Hant", L10n.tr("中文（繁体）")),
                                SettingsPickerOption("en-US", L10n.tr("英文")),
                                SettingsPickerOption("ja-JP", L10n.tr("日文")),
                            ]
                        )
                    }
                } header: { Text(L10n.tr("语言偏好")) }
            }

            if translationEnabled {
                Section {
                    let serviceOptions = TranslationServiceType.allCases
                        .filter { aiAvailable || $0 != .deepSeek }
                        .map { SettingsPickerOption($0.rawValue, L10n.tr($0.displayName)) }
                    SettingsDropdownPicker(
                        title: L10n.tr("翻译服务"),
                        selection: $translationServiceType,
                        options: serviceOptions
                    )
                    if aiAvailable, translationServiceType == TranslationServiceType.deepSeek.rawValue {
                        AIConfiguredModelPicker(selection: $translationProviderID)
                    }
                } header: { Text(L10n.tr("翻译服务")) }
            }

            if ocrEnabled {
                Section {
                    let ocrOptions: [SettingsPickerOption<String>] = aiAvailable
                        ? [
                            SettingsPickerOption("apple", L10n.tr("Apple Vision（离线）")),
                            SettingsPickerOption("third_party", L10n.tr("AI 识别")),
                        ]
                        : [
                            SettingsPickerOption("apple", L10n.tr("Apple Vision（离线）")),
                        ]
                    SettingsDropdownPicker(
                        title: L10n.tr("文字识别服务"),
                        selection: $ocrServiceType,
                        options: ocrOptions
                    )
                    if aiAvailable, ocrServiceType == "third_party" {
                        AIConfiguredModelPicker(selection: $ocrProviderID)
                    }
                } header: { Text(L10n.tr("文字识别")) }
            }
        }
        .onAppear {
            if TranslationServiceType(rawValue: translationServiceType) == nil || (!aiAvailable && translationServiceType == TranslationServiceType.deepSeek.rawValue) {
                translationServiceType = TranslationServiceType.apple.rawValue
            }
            if !aiAvailable && ocrServiceType == "third_party" {
                ocrServiceType = "apple"
            }
        }
    }
    private func languagePicker(_ title: String, selection: Binding<String>, auto: Bool) -> some View {
        var options: [SettingsPickerOption<String>] = []
        if auto { options.append(SettingsPickerOption("", L10n.tr("自动检测"))) }
        options.append(contentsOf: [
            SettingsPickerOption("zh-Hans", L10n.tr("简体中文")),
            SettingsPickerOption("zh-Hant", L10n.tr("繁体中文")),
            SettingsPickerOption("en", L10n.tr("英语")),
            SettingsPickerOption("ja", L10n.tr("日语")),
            SettingsPickerOption("ko", L10n.tr("韩语")),
            SettingsPickerOption("fr", L10n.tr("法语")),
            SettingsPickerOption("de", L10n.tr("德语")),
        ])
        return SettingsDropdownPicker(title: title, selection: selection, options: options)
    }
}
