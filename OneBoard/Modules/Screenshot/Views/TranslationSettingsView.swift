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
        case .deepSeek: return "deepseek-chat"
        case .openRouter: return "openai/gpt-4o-mini"
        case .siliconFlow: return "Qwen/Qwen2.5-7B-Instruct"
        }
    }
}

struct TranslationSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.translationServiceType) private var serviceType = TranslationServiceType.apple.rawValue
    @AppStorage(ConfiguredAITranslationService.selectionKey) private var providerID = ""
    @AppStorage(Constants.UserDefaultsKeys.translationSourceLanguage) private var sourceLanguage = ""
    @AppStorage(Constants.UserDefaultsKeys.translationTargetLanguage) private var targetLanguage = "zh-Hans"
    @ObservedObject private var providers = AIModelSwitcherViewModel.shared
    var body: some View {
        SettingsForm {
            Section {
                SettingsSegmentedPicker(
                    title: L10n.tr("翻译引擎"),
                    selection: $serviceType,
                    options: [
                        SettingsPickerOption(TranslationServiceType.apple.rawValue, L10n.tr("系统翻译")),
                        SettingsPickerOption(TranslationServiceType.google.rawValue, "Google"),
                        SettingsPickerOption(TranslationServiceType.deepSeek.rawValue, L10n.tr("自定义 API")),
                    ]
                )
            } header: { Text(L10n.tr("翻译引擎")) }
            if serviceType == TranslationServiceType.deepSeek.rawValue || serviceType == "third_party" {
                Section {
                    AIConfiguredModelPicker(selection: $providerID)
                } header: { Text(L10n.tr("自定义 API")) }
            }
            Section {
                languagePicker(L10n.tr("源语言"), selection: $sourceLanguage, auto: true)
                languagePicker(L10n.tr("目标语言"), selection: $targetLanguage, auto: false)
            } header: { Text(L10n.tr("翻译语言")) }
        }
        .onAppear { providers.reload() }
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
