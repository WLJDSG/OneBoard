import SwiftUI

struct AppPreferencesView: View {
    @ObservedObject private var plugins = FeaturePluginRegistry.shared
    @AppStorage("appLanguage") private var language = "zh-Hans"

    @State private var showsLanguageNotice = false
    @State private var showingChangelogSheet = false
    @StateObject private var systemCapabilities = SystemCapabilityViewModel.shared
    @StateObject private var updateCoordinator = AppUpdateCoordinator.shared
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    private var needsRestart: Bool { language != L10n.language }
    private func selectedText(_ key: String) -> String { L10n.translate(key, language: language) }

    var body: some View {
        SettingsForm {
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
                    let tipOv = themeManager.resolvedOverride(elementID: "subCard:general:languageRestart", role: "subCard", pageID: "general")
                    Label(selectedText("语言已保存，请退出并重新打开 OneBoard 以应用更改。"), systemImage: "arrow.clockwise.circle")
                        .font(.callout)
                        .foregroundStyle(tipOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? SettingsPalette.accent)
                        .padding(12 * CGFloat(tipOv?.paddingScale ?? 1.0)).frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            tipOv?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) } ?? SettingsPalette.accent.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: CGFloat(tipOv?.cornerRadius ?? 8), style: .continuous)
                        )
                        .liveCanvasTarget(id: "subCard:general:languageRestart", kind: .subCard, label: L10n.tr("内嵌子卡片"))
                }
                Toggle(
                    L10n.tr("开机自启"),
                    isOn: Binding(
                        get: { systemCapabilities.launchAtLoginEnabled },
                        set: { systemCapabilities.setLaunchAtLoginEnabled($0) }
                    )
                )
            } header: {
                Text(L10n.tr("语言与启动"))
            }

            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                        .resizable()
                        .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 4) {
                        let nameOv = themeManager.resolvedOverride(elementID: "about:appName", role: "cardTitle", pageID: "about")
                        let verOv = themeManager.resolvedOverride(elementID: "status:appVersion", role: "statusBadge", pageID: "about")
                        let subOv = themeManager.resolvedOverride(elementID: "about:subtitle", role: "cardSubtitle", pageID: "about")
                        HStack(spacing: 8) {
                            Text(Constants.appName)
                                .font(.system(size: 16 * CGFloat(nameOv?.fontScale ?? 1.0), weight: .bold))
                                .foregroundStyle(nameOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)
                                .liveCanvasTarget(id: "about:appName", kind: .cardTitle, label: L10n.tr("卡片标题"))
                            Text(updateCoordinator.currentVersion.displayString)
                                .font(.system(size: 11 * CGFloat(verOv?.fontScale ?? 1.0), weight: .medium, design: .monospaced))
                                .foregroundStyle(verOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? SettingsPalette.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(
                                    verOv?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) } ?? SettingsPalette.accent.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: CGFloat(verOv?.cornerRadius ?? 999), style: .continuous)
                                )
                                .liveCanvasTarget(id: "status:appVersion", kind: .statusBadge, label: L10n.tr("版本徽章"))
                            aboutUpdateStatusBadge
                        }

                        if case .failed(let message) = updateCoordinator.state {
                            Text(message)
                                .font(.system(size: 11.5 * CGFloat(subOv?.fontScale ?? 1.0)))
                                .foregroundStyle(.orange)
                                .lineLimit(2)
                                .liveCanvasTarget(id: "about:subtitle", kind: .cardSubtitle, label: L10n.tr("说明文字"))
                        } else {
                            Text(L10n.tr("一个轻巧、专注的 macOS 效率工具。"))
                                .font(.system(size: 11.5 * CGFloat(subOv?.fontScale ?? 1.0)))
                                .foregroundStyle(subOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? .secondary)
                                .liveCanvasTarget(id: "about:subtitle", kind: .cardSubtitle, label: L10n.tr("说明文字"))
                        }
                    }

                    Spacer(minLength: 8)

                    Button(L10n.tr("更新日志")) {
                        showingChangelogSheet = true
                    }
                    .buttonStyle(SettingsActionStyle(elementID: "btn:about:changelog"))

                    Button(aboutUpdateActionTitle) {
                        if updateCoordinator.availableRelease != nil {
                            UpdatePromptWindowController.shared.show(coordinator: updateCoordinator)
                        } else {
                            Task { await updateCoordinator.checkForUpdates(manual: true) }
                        }
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true, elementID: "btn:about:checkUpdate"))
                    .disabled(updateCoordinator.state.isBusy)
                }
                .padding(.vertical, 4)

                Toggle(
                    L10n.tr("自动检查更新"),
                    isOn: $updateCoordinator.autoCheckEnabled
                )
            } header: {
                Text(L10n.tr("关于与更新"))
            }
        }
        .sheet(isPresented: $showingChangelogSheet) { ChangelogSheetView(coordinator: updateCoordinator) }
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

    @ViewBuilder
    private var aboutUpdateStatusBadge: some View {
        switch updateCoordinator.state {
        case .checking:
            statusPill(L10n.tr("正在检查…"), color: .secondary)
        case .upToDate:
            statusPill(L10n.tr("已是最新版本"), color: .green)
        case .updateAvailable(let latest, _):
            statusPill(L10n.format("发现新版本 %@", latest.version.displayString), color: SettingsPalette.accent)
        case .downloading(_, let progress, _, _):
            statusPill(L10n.format("下载中 %@%", String(Int((progress * 100).rounded()))), color: SettingsPalette.accent)
        case .verifying:
            statusPill(L10n.tr("校验中…"), color: SettingsPalette.accent)
        case .installing:
            statusPill(L10n.tr("安装中…"), color: SettingsPalette.accent)
        case .failed:
            statusPill(L10n.tr("检查失败"), color: .orange)
        case .idle:
            EmptyView()
        }
    }

    private func statusPill(_ text: String, color: Color) -> some View {
        let ov = themeManager.resolvedOverride(elementID: "status:aboutUpdate", role: "statusBadge", pageID: "about")
        return Text(text)
            .font(.system(size: 11 * CGFloat(ov?.fontScale ?? 1.0), weight: .medium))
            .foregroundStyle(ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(
                ov?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) } ?? color.opacity(0.12),
                in: RoundedRectangle(cornerRadius: CGFloat(ov?.cornerRadius ?? 999), style: .continuous)
            )
            .liveCanvasTarget(id: "status:aboutUpdate", kind: .statusBadge, label: L10n.tr("状态徽章"))
    }

    private var aboutUpdateActionTitle: String {
        switch updateCoordinator.state {
        case .checking:
            return L10n.tr("检查中…")
        case .updateAvailable:
            return L10n.tr("立即更新")
        default:
            return L10n.tr("检查更新")
        }
    }
}

struct AppearanceSettingsView: View {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system.rawValue
    @ObservedObject private var plugins = FeaturePluginRegistry.shared
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let headerOv = themeManager.resolvedOverride(elementID: "sectionHeader:appearance:mode", role: "sectionHeader", pageID: "appearance")
        VStack(spacing: 0) {
            SettingsCard(elementID: "card:appearance:mode", canvasLabel: L10n.tr("外观模式卡片")) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.tr("外观"))
                        .font(OneBoardFontResolver.font(size: 13 * style.fontScale * (headerOv?.fontScale ?? 1.0), weight: .semibold, style: style))
                        .foregroundStyle(headerOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)
                        .opacity(headerOv?.isHidden == true ? 0.25 : (headerOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: "sectionHeader:appearance:mode", kind: .sectionHeader, label: L10n.tr("分组标题"))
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
                            .buttonStyle(SettingsActionStyle(prominent: appearance == item.rawValue, elementID: "btn:appearance:\(item.rawValue)"))
                            .accessibilityAddTraits(appearance == item.rawValue ? .isSelected : [])
                        }
                    }
                }
                .padding(18)
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            if plugins.isActive(SettingsView.themePluginID) {
                PluginSlotHostView(pluginID: SettingsView.themePluginID, slot: "settings.themeStudio", fillsViewport: true)
            } else {
                Spacer(minLength: 0)
            }
        }
        .onAppear { DispatchQueue.main.async { AppearanceReveal.warmUp() } }
    }
}

struct AppManagerSettingsView: View {
    @ObservedObject private var plugins = FeaturePluginRegistry.shared

    var body: some View {
        SettingsForm {
            if plugins.isActive(OneBoardPluginID.appUninstaller) {
                Section {
                    PluginSlotHostView(pluginID: OneBoardPluginID.appUninstaller, slot: "file.cleanupCard")
                }
            }
        }
    }
}
