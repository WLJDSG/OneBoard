import SwiftUI

struct AppPreferencesView: View {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system.rawValue
    @AppStorage("appLanguage") private var language = "zh-Hans"

    @State private var showsLanguageNotice = false
    @StateObject private var systemCapabilities = SystemCapabilityViewModel.shared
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
                                let currentIsDark = (NSApp.keyWindow?.effectiveAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                                if currentIsDark == item.effectiveIsDark {
                                    appearance = item.rawValue
                                    AppAppearance.applySaved()
                                } else {
                                    AppearanceReveal.perform {
                                        appearance = item.rawValue
                                        AppAppearance.applySaved()
                                    }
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
            }
            Section {
                SettingsDropdownPicker(
                    title: L10n.tr("界面语言"),
                    selection: $language,
                    options: [
                        SettingsPickerOption("zh-Hans", "简体中文"),
                        SettingsPickerOption("zh-Hant", "繁體中文"),
                        SettingsPickerOption("en", "English"),
                    ]
                )
                if needsRestart {
                    Label(selectedText("语言已保存，请退出并重新打开 OneBoard 以应用更改。"), systemImage: "arrow.clockwise.circle")
                        .font(.callout).foregroundStyle(SettingsPalette.accent)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(SettingsPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            } footer: {
                Text(L10n.tr("语言更改将在下次启动 OneBoard 时生效。不会修改翻译目标语言或用户内容。"))
            }
            Section {
                Toggle(
                    L10n.tr("开机自启"),
                    isOn: Binding(
                        get: { systemCapabilities.launchAtLoginEnabled },
                        set: { systemCapabilities.setLaunchAtLoginEnabled($0) }
                    )
                )
            } header: {
                Text(L10n.tr("启动"))
            } footer: {
                Text(L10n.tr("登录 macOS 后自动启动 OneBoard 并恢复菜单栏入口。"))
            }
        }
        .alert(selectedText("重启后切换语言"), isPresented: $showsLanguageNotice) {
            Button(selectedText("知道了"), role: .cancel) {}
        } message: {
            Text(selectedText("语言已保存，请退出并重新打开 OneBoard 以应用更改。"))
        }
        .onAppear {
            systemCapabilities.refresh()
            DispatchQueue.main.async { AppearanceReveal.warmUp() }
        }
        .onChange(of: language) {
            UserDefaults.standard.set([language], forKey: "AppleLanguages")
            showsLanguageNotice = needsRestart
        }
    }
}
