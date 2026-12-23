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
                let titleID = "themeStudio:workshop:title"
                let subID = "themeStudio:workshop:subtitle"
                let titleOv = pluginResolvedOverride(elementID: titleID, role: "cardTitle", pageID: "themeStudio")
                let subOv = pluginResolvedOverride(elementID: subID, role: "cardSubtitle", pageID: "themeStudio")
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(PluginHostBridge.localize("实时主题画布"))
                            .font(.system(size: 13.5 * CGFloat(titleOv?.fontScale ?? 1.0), weight: .semibold))
                            .foregroundStyle(titleOv?.textColorHex.map { Color(nsColor: parseHex($0, fallback: .labelColor)) } ?? Color.primary)
                            .opacity(titleOv?.resolvedIsHidden == true ? 0.25 : (titleOv?.opacity ?? 1.0))
                            .pluginCanvasTarget(id: titleID, kind: "cardTitle", label: PluginHostBridge.localize("卡片标题"))
                        Text(PluginHostBridge.localize("直接在当前窗口拖拽侧栏方位与宽度，并在右侧停靠面板实时编辑属性与 CSS 代码。"))
                            .font(.system(size: 11.5 * CGFloat(subOv?.fontScale ?? 1.0)))
                            .foregroundStyle(subOv?.textColorHex.map { Color(nsColor: parseHex($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                            .opacity(subOv?.resolvedIsHidden == true ? 0.25 : (subOv?.opacity ?? 1.0))
                            .pluginCanvasTarget(id: subID, kind: "cardSubtitle", label: PluginHostBridge.localize("说明文字"))
                    }
                    Spacer()
                    Button(PluginHostBridge.localize(vm.liveCanvasEnabled ? "关闭主题画布" : "开启主题画布")) {
                        vm.toggleLiveCanvas()
                    }
                    .buttonStyle(PluginActionStyle(prominent: true, elementID: "themeStudio:workshop:toggleBtn"))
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
                        .buttonStyle(PluginActionStyle(elementID: "themeStudio:action:import"))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                        Button(PluginHostBridge.localize("导出分享包…")) {
                            exportThemePanel(themeID: nil)
                        }
                        .buttonStyle(PluginActionStyle(elementID: "themeStudio:action:export"))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                        Button(PluginHostBridge.localize("主题目录")) {
                            vm.openThemesFolder()
                        }
                        .buttonStyle(PluginActionStyle(elementID: "themeStudio:action:openDir"))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                        Button(PluginHostBridge.localize("重新扫描")) {
                            vm.reloadThemes()
                        }
                        .buttonStyle(PluginActionStyle(elementID: "themeStudio:action:rescan"))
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
        let swatchID = "\(presetID):swatch"
        let titleID = "\(presetID):title"
        let subtitleID = "\(presetID):subtitle"
        let checkID = "\(presetID):check"
        let exportBtnID = "\(presetID):export"
        let deleteBtnID = "\(presetID):delete"

        let ov = pluginResolvedOverride(elementID: presetID, role: "themeSwatchCard", pageID: "themeStudio")
        let swatchOv = pluginResolvedOverride(elementID: swatchID, role: "swatchPreview", pageID: "themeStudio")
        let titleOv = pluginResolvedOverride(elementID: titleID, role: "cardTitle", pageID: "themeStudio")
        let subtitleOv = pluginResolvedOverride(elementID: subtitleID, role: "cardSubtitle", pageID: "themeStudio")
        let checkOv = pluginResolvedOverride(elementID: checkID, role: "icon", pageID: "themeStudio")
        let exportOv = pluginResolvedOverride(elementID: exportBtnID, role: "iconButton", pageID: "themeStudio")
        let deleteOv = pluginResolvedOverride(elementID: deleteBtnID, role: "iconButton", pageID: "themeStudio")

        let baseBg = ov?.backgroundHex.map { Color(nsColor: parseHex($0, fallback: .controlBackgroundColor)) }
            ?? (selected ? PluginPalette.accent.opacity(0.08) : PluginPalette.hover.opacity(0.55))
        let endBg = ov?.backgroundEndHex.map { Color(nsColor: parseHex($0, fallback: .controlBackgroundColor)) }
        let customRadius = ov?.cornerRadius.map { CGFloat($0) } ?? 10
        let customBorder = ov?.borderColorHex.map { Color(nsColor: parseHex($0, fallback: .separatorColor)) }
            ?? (selected ? PluginPalette.accent : PluginPalette.border)
        let borderWidth = CGFloat(ov?.borderWidth ?? (selected ? 1.5 : 1.0))
        let pad = CGFloat(10) * CGFloat(ov?.paddingScale ?? 1.0)
        let cardOpacity = ov?.resolvedIsHidden == true ? 0.25 : (ov?.opacity ?? 1.0)
        let shadowOpacity = ov?.shadowOpacity ?? 0.0
        let shadowRadius = CGFloat(ov?.shadowRadius ?? 0.0)
        let topAccent = ov?.topAccentHex.map { Color(nsColor: parseHex($0, fallback: .systemBlue)) }
        let badge = ov?.cornerBadge?.trimmingCharacters(in: .whitespacesAndNewlines)

        return Button {
            vm.selectTheme(theme.id)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    swatch(canvasHex: theme.light.canvas, surfaceHex: theme.light.surface, accentHex: theme.light.accent)
                    swatch(canvasHex: theme.dark.canvas, surfaceHex: theme.dark.surface, accentHex: theme.dark.accent)
                }
                .padding(swatchOv?.backgroundHex != nil ? 3 : 0)
                .background(
                    swatchOv?.backgroundHex.map { Color(nsColor: parseHex($0, fallback: .clear)) } ?? Color.clear,
                    in: RoundedRectangle(cornerRadius: CGFloat(swatchOv?.cornerRadius ?? 8), style: .continuous)
                )
                .opacity(swatchOv?.resolvedIsHidden == true ? 0.25 : (swatchOv?.opacity ?? 1.0))
                .pluginCanvasTarget(id: swatchID, kind: "swatchPreview", label: PluginHostBridge.localize("色块预览"))

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PluginHostBridge.localize(theme.name))
                            .font(.system(size: 13 * CGFloat(titleOv?.fontScale ?? 1.0), weight: .semibold))
                            .foregroundStyle(titleOv?.textColorHex.map { Color(nsColor: parseHex($0, fallback: .labelColor)) } ?? (ov?.textColorHex.map { Color(nsColor: parseHex($0, fallback: .labelColor)) } ?? Color.primary))
                            .opacity(titleOv?.resolvedIsHidden == true ? 0.25 : (titleOv?.opacity ?? 1.0))
                            .pluginCanvasTarget(id: titleID, kind: "cardTitle", label: PluginHostBridge.localize("卡片标题"))
                        Text(PluginHostBridge.localize(theme.summary ?? theme.author ?? theme.id))
                            .font(.system(size: 11 * CGFloat(subtitleOv?.fontScale ?? 1.0)))
                            .foregroundStyle(subtitleOv?.textColorHex.map { Color(nsColor: parseHex($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                            .lineLimit(1)
                            .opacity(subtitleOv?.resolvedIsHidden == true ? 0.25 : (subtitleOv?.opacity ?? 1.0))
                            .pluginCanvasTarget(id: subtitleID, kind: "cardSubtitle", label: PluginHostBridge.localize("说明文字"))
                    }
                    Spacer(minLength: 4)
                    if isCustom {
                        Button {
                            exportThemePanel(themeID: theme.id)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 11 * CGFloat(exportOv?.fontScale ?? 1.0)))
                                .foregroundStyle((exportOv?.accentHex ?? exportOv?.textColorHex).map { Color(nsColor: parseHex($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                        }
                        .buttonStyle(.plain)
                        .opacity(exportOv?.resolvedIsHidden == true ? 0.25 : (exportOv?.opacity ?? 1.0))
                        .pluginCanvasTarget(id: exportBtnID, kind: "iconButton", label: PluginHostBridge.localize("图标按钮"))

                        Button {
                            vm.deleteTheme(theme.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11 * CGFloat(deleteOv?.fontScale ?? 1.0)))
                                .foregroundStyle((deleteOv?.accentHex ?? deleteOv?.textColorHex).map { Color(nsColor: parseHex($0, fallback: .secondaryLabelColor)) } ?? .secondary)
                        }
                        .buttonStyle(.plain)
                        .opacity(deleteOv?.resolvedIsHidden == true ? 0.25 : (deleteOv?.opacity ?? 1.0))
                        .pluginCanvasTarget(id: deleteBtnID, kind: "iconButton", label: PluginHostBridge.localize("图标按钮"))
                    }
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15 * CGFloat(checkOv?.fontScale ?? 1.0)))
                            .foregroundStyle((checkOv?.accentHex ?? checkOv?.textColorHex).map { Color(nsColor: parseHex($0, fallback: .systemBlue)) } ?? PluginPalette.accent)
                            .opacity(checkOv?.resolvedIsHidden == true ? 0.25 : (checkOv?.opacity ?? 1.0))
                            .pluginCanvasTarget(id: checkID, kind: "icon", label: PluginHostBridge.localize("图标"))
                    }
                }
            }
            .padding(pad)
            .background {
                if let endBg {
                    RoundedRectangle(cornerRadius: customRadius, style: .continuous)
                        .fill(LinearGradient(colors: [baseBg, endBg], startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    RoundedRectangle(cornerRadius: customRadius, style: .continuous)
                        .fill(baseBg)
                }
            }
            .overlay(alignment: .top) {
                if let topAccent {
                    topAccent.frame(height: 3).frame(maxWidth: .infinity).allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: customRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: customRadius, style: .continuous)
                    .strokeBorder(borderWidth > 0 ? customBorder : .clear, lineWidth: borderWidth)
            )
            .overlay(alignment: .topTrailing) {
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(topAccent ?? PluginPalette.accent, in: Capsule())
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: Color.black.opacity(shadowOpacity), radius: shadowRadius, y: 2)
            .opacity(cardOpacity)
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
