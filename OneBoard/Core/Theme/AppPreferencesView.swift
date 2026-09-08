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
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.tr("外观")).font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 10) {
                        ForEach(AppAppearance.allCases) { item in
                            Button {
                                guard appearance != item.rawValue else { return }
                                AppearanceReveal.perform {
                                    appearance = item.rawValue
                                    AppAppearance.applySaved()
                                }
                            } label: {
                                Label(item.title, systemImage: item == .system ? "desktopcomputer" : item == .light ? "sun.max" : "moon")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(SettingsActionStyle(prominent: appearance == item.rawValue))
                            .accessibilityAddTraits(appearance == item.rawValue ? .isSelected : [])
                        }
                    }
                }
                Text(L10n.tr("外观立即生效，跟随系统会自动适配系统的浅色与深色。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Text(L10n.tr("界面语言")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Picker(L10n.tr("界面语言"), selection: $language) {
                    Text("简体中文").tag("zh-Hans")
                    Text("繁體中文").tag("zh-Hant")
                    Text("English").tag("en")
                    }.labelsHidden().frame(width: 180)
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
        .onChange(of: language) {
            UserDefaults.standard.set([language], forKey: "AppleLanguages")
            showsLanguageNotice = needsRestart
        }
    }
}
