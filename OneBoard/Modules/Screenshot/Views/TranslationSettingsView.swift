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
                Picker(L10n.tr("翻译引擎"), selection: $serviceType) {
                    Text(L10n.tr("系统翻译")).tag(TranslationServiceType.apple.rawValue)
                    Text("Google").tag(TranslationServiceType.google.rawValue)
                    Text(L10n.tr("自定义 API")).tag(TranslationServiceType.deepSeek.rawValue)
                }.pickerStyle(.segmented)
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
        Picker(title, selection: selection) {
            if auto { Text(L10n.tr("自动检测")).tag("") }
            Text(L10n.tr("简体中文")).tag("zh-Hans"); Text(L10n.tr("繁体中文")).tag("zh-Hant")
            Text(L10n.tr("英语")).tag("en"); Text(L10n.tr("日语")).tag("ja"); Text(L10n.tr("韩语")).tag("ko")
            Text(L10n.tr("法语")).tag("fr"); Text(L10n.tr("德语")).tag("de")
        }
    }
}
