import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

private struct StudioThemeSummary: Codable, Identifiable {
    struct Palette: Codable {
        let accent: String
        let canvas: String
        let surface: String
    }

    let id: String
    let name: String
    let author: String?
    let summary: String?
    let isBuiltin: Bool?
    let light: Palette
    let dark: Palette
}

private struct StudioThemeListPayload: Codable {
    let activeThemeID: String
    let themes: [StudioThemeSummary]
}

@MainActor
private final class ThemeStudioViewModel: ObservableObject {
    @Published var activeThemeID: String = ""
    @Published var themes: [StudioThemeSummary] = []
    @Published var feedbackMessage: String?
    @Published var feedbackIsError = false
    @Published var liveCanvasEnabled = false

    private var observer: NSObjectProtocol?
    private var canvasToggleObserver: NSObjectProtocol?

    init() {
        refresh()
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("OneBoardThemeDidChange"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
        canvasToggleObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("OneBoardLiveThemeCanvasToggle"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let enabled = notification.userInfo?["enabled"] as? Bool
            MainActor.assumeIsolated {
                if let enabled {
                    self?.liveCanvasEnabled = enabled
                } else {
                    self?.liveCanvasEnabled.toggle()
                }
            }
        }
    }

    func refresh() {
        guard let ctx = PluginHostBridge.context,
              let json = ctx.listThemesJSON?(),
              let data = json.data(using: .utf8),
              let payload = try? JSONDecoder().decode(StudioThemeListPayload.self, from: data) else {
            return
        }
        activeThemeID = payload.activeThemeID
        themes = payload.themes
    }

    func selectTheme(_ id: String) {
        if PluginHostBridge.context?.selectTheme?(id: id) == true {
            activeThemeID = id
        }
    }

    func toggleLiveCanvas() {
        liveCanvasEnabled.toggle()
        PluginHostBridge.context?.setLiveThemeCanvasEnabled?(liveCanvasEnabled)
    }

    func importFile(at url: URL) {
        guard let raw = PluginHostBridge.context?.importThemeAtPath?(url.path),
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            showFeedback(PluginHostBridge.localize("导入失败"), isError: true)
            return
        }
        if (dict["ok"] as? Bool) == true {
            let name = (dict["name"] as? String) ?? ""
            showFeedback(PluginHostBridge.format("已导入并应用主题「%@」", name), isError: false)
            refresh()
        } else {
            let err = (dict["error"] as? String) ?? PluginHostBridge.localize("导入失败")
            showFeedback(err, isError: true)
        }
    }

    func exportPackage(themeID: String?, to url: URL) {
        guard let raw = PluginHostBridge.context?.exportTheme?(id: themeID, toPath: url.path),
              let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            showFeedback(PluginHostBridge.localize("导出失败"), isError: true)
            return
        }
        if (dict["ok"] as? Bool) == true {
            showFeedback(PluginHostBridge.localize("主题分享包已导出，可发给他人一键导入"), isError: false)
        } else {
            let err = (dict["error"] as? String) ?? PluginHostBridge.localize("导出失败")
            showFeedback(err, isError: true)
        }
    }

    func deleteTheme(_ id: String) {
        if PluginHostBridge.context?.deleteCustomTheme?(id: id) == true {
            refresh()
        }
    }

    func openThemesFolder() {
        PluginHostBridge.context?.openThemesDirectory?()
    }

    func reloadThemes() {
        PluginHostBridge.context?.reloadCustomThemes?()
        refresh()
        showFeedback(PluginHostBridge.localize("已重新扫描本地主题目录"), isError: false)
    }

    private func showFeedback(_ msg: String, isError: Bool) {
        feedbackMessage = msg
        feedbackIsError = isError
    }
}

private struct ThemeStudioSettingsView: View {
    @StateObject private var vm = ThemeStudioViewModel()
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @State private var isDropTargeted = false

    var body: some View {
        let _ = themeObserver.revision
        PluginSettingsForm(formID: "themeStudio") {
            Section {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(PluginHostBridge.localize("实时主题画布"))
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(PluginHostBridge.localize("直接在当前窗口拖拽侧栏方位与宽度，并在右侧停靠面板实时编辑属性与 CSS 代码。"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(PluginHostBridge.localize(vm.liveCanvasEnabled ? "关闭主题画布" : "开启主题画布")) {
                        vm.toggleLiveCanvas()
                    }
                    .buttonStyle(PluginActionStyle(prominent: true))
                    .fixedSize(horizontal: true, vertical: false)
                }
            } header: {
                Text(PluginHostBridge.localize("画布工坊"))
            }

            Section {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(vm.themes) { theme in
                            themeCard(theme)
                        }
                    }

                    Divider().opacity(0.45)

                    HStack(spacing: 8) {
                        Button(PluginHostBridge.localize("导入主题包…")) {
                            importThemePanel()
                        }
                        .buttonStyle(PluginActionStyle())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                        Button(PluginHostBridge.localize("导出分享包…")) {
                            exportThemePanel(themeID: nil)
                        }
                        .buttonStyle(PluginActionStyle())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                        Button(PluginHostBridge.localize("主题目录")) {
                            vm.openThemesFolder()
                        }
                        .buttonStyle(PluginActionStyle())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                        Button(PluginHostBridge.localize("重新扫描")) {
                            vm.reloadThemes()
                        }
                        .buttonStyle(PluginActionStyle())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                        Spacer(minLength: 0)
                    }

                    if let msg = vm.feedbackMessage {
                        Text(msg)
                            .font(.system(size: 11.5))
                            .foregroundStyle(vm.feedbackIsError ? Color.red : PluginPalette.accent)
                    }
                }
            } header: {
                Text(PluginHostBridge.localize("主题预设与分享包"))
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(PluginPalette.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(PluginPalette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
                return false
            }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    vm.importFile(at: url)
                }
            }
            return true
        }
    }

    private func themeCard(_ theme: StudioThemeSummary) -> some View {
        let selected = vm.activeThemeID == theme.id
        let isCustom = theme.isBuiltin != true
        let presetID = "themeStudio:preset:\(theme.id)"
        let customBg = pluginElementOverrideBackgroundHex(for: presetID).map { Color(nsColor: parseHex($0, fallback: .controlBackgroundColor)) }
        let customRadius = pluginElementOverrideCornerRadius(for: presetID) ?? 10
        let customBorder = pluginElementOverrideBorderHex(for: presetID).map { Color(nsColor: parseHex($0, fallback: .separatorColor)) }

        return Button {
            vm.selectTheme(theme.id)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    swatch(canvasHex: theme.light.canvas, surfaceHex: theme.light.surface, accentHex: theme.light.accent)
                    swatch(canvasHex: theme.dark.canvas, surfaceHex: theme.dark.surface, accentHex: theme.dark.accent)
                }
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PluginHostBridge.localize(theme.name))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(PluginHostBridge.localize(theme.summary ?? theme.author ?? theme.id))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if isCustom {
                        Button {
                            exportThemePanel(themeID: theme.id)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)

                        Button {
                            vm.deleteTheme(theme.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(PluginPalette.accent)
                    }
                }
            }
            .padding(10)
            .background(
                customBg ?? (selected ? PluginPalette.accent.opacity(0.08) : PluginPalette.hover.opacity(0.55)),
                in: RoundedRectangle(cornerRadius: customRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: customRadius, style: .continuous)
                    .strokeBorder(customBorder ?? (selected ? PluginPalette.accent : PluginPalette.border), lineWidth: selected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .pluginCanvasTarget(id: presetID, kind: "themeSwatchCard", label: PluginHostBridge.localize(theme.name))
    }

    private func swatch(canvasHex: String, surfaceHex: String, accentHex: String) -> some View {
        let canvas = Color(nsColor: parseHex(canvasHex, fallback: .windowBackgroundColor))
        let surface = Color(nsColor: parseHex(surfaceHex, fallback: .white))
        let accent = Color(nsColor: parseHex(accentHex, fallback: .controlAccentColor))
        return HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(surface).frame(width: 18, height: 22)
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(accent).frame(width: 22, height: 5)
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(surface.opacity(0.9)).frame(height: 8)
            }
            Spacer(minLength: 0)
        }
        .padding(5)
        .frame(maxWidth: .infinity)
        .background(canvas, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75))
    }

    private func importThemePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip, .json, UTType(filenameExtension: "css") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.title = PluginHostBridge.localize("选择主题包 (.obtheme.zip / .json / .css)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        vm.importFile(at: url)
    }

    private func exportThemePanel(themeID: String?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip, .json, UTType(filenameExtension: "css") ?? .plainText]
        panel.nameFieldStringValue = "\(themeID ?? vm.activeThemeID).obtheme.zip"
        panel.title = PluginHostBridge.localize("导出主题分享包 (.obtheme.zip)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        vm.exportPackage(themeID: themeID, to: url)
    }

    private func parseHex(_ hex: String, fallback: NSColor) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        var raw: UInt64 = 0
        guard !cleaned.isEmpty, Scanner(string: cleaned).scanHexInt64(&raw) else { return fallback }
        switch cleaned.count {
        case 6:
            return NSColor(srgbRed: CGFloat((raw & 0xFF0000) >> 16) / 255.0, green: CGFloat((raw & 0x00FF00) >> 8) / 255.0, blue: CGFloat(raw & 0x0000FF) / 255.0, alpha: 1)
        case 8:
            return NSColor(srgbRed: CGFloat((raw & 0xFF000000) >> 24) / 255.0, green: CGFloat((raw & 0x00FF0000) >> 16) / 255.0, blue: CGFloat((raw & 0x0000FF00) >> 8) / 255.0, alpha: CGFloat(raw & 0x000000FF) / 255.0)
        default:
            return fallback
        }
    }
}

@objc(OneBoardThemeStudioPluginEntry)
public final class OneBoardThemeStudioPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public required override init() {
        super.init()
    }

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor
    public func activate() {}

    @MainActor
    public func deactivate() {
        PluginHostBridge.context?.setLiveThemeCanvasEnabled?(false)
    }

    @MainActor
    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "settings.themeStudio" else { return nil }
        return NSHostingController(rootView: ThemeStudioSettingsView())
    }
}
