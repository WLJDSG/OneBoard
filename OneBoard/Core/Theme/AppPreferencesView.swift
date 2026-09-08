import SwiftUI

struct AppPreferencesView: View {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system.rawValue
    @AppStorage("appLanguage") private var language = "zh-Hans"

    @State private var showsLanguageNotice = false
    private var needsRestart: Bool { language != L10n.language }
    private func selectedText(_ key: String) -> String { L10n.translate(key, language: language) }

    var body: some View {
        SettingsForm {
            Section {
                Picker(L10n.tr("外观"), selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text(L10n.tr($0.title)).tag($0.rawValue) }
                }
                Text(L10n.tr("外观立即生效，跟随系统会自动适配系统的浅色与深色。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker(L10n.tr("界面语言"), selection: $language) {
                    Text("简体中文").tag("zh-Hans")
                    Text("繁體中文").tag("zh-Hant")
                    Text("English").tag("en")
                }
                Text(L10n.tr("语言更改将在下次启动 OneBoard 时生效。不会修改翻译目标语言或用户内容。"))
                    .font(.caption).foregroundStyle(.secondary)
                if needsRestart {
                    Label(selectedText("语言已保存，请退出并重新打开 OneBoard 以应用更改。"), systemImage: "arrow.clockwise.circle")
                        .font(.callout).foregroundStyle(SettingsPalette.accent)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(SettingsPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .alert(selectedText("重启后切换语言"), isPresented: $showsLanguageNotice) {
            Button(selectedText("知道了"), role: .cancel) {}
        } message: {
            Text(selectedText("语言已保存，请退出并重新打开 OneBoard 以应用更改。"))
        }
        .onChange(of: appearance) { AppearanceReveal.perform { AppAppearance.applySaved() } }
        .onChange(of: language) {
            UserDefaults.standard.set([language], forKey: "AppleLanguages")
            showsLanguageNotice = needsRestart
        }
    }
}
