import AppKit
import OneBoardCore
import OneBoardDesignSystem
import SwiftUI
import UniformTypeIdentifiers

enum LiveCanvasDockTab: String, CaseIterable, Identifiable {
    case properties = "属性"
    case css = "CSS 代码"
    var id: String { rawValue }
}

enum LiveCanvasNode: String, CaseIterable, Identifiable {
    case sidebar = "sidebar"
    case card = "card"
    case button = "button"
    case icon = "icon"
    case window = "window"
    var id: String { rawValue }
}

/// 真实窗口上的 Figma 蓝选中外框与可拖拽调宽手柄。
struct LiveCanvasSidebarSelectionOverlay: View {
    let width: Double
    let onWidthChange: (Double) -> Void
    let onSelectSidebar: () -> Void

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)
    @State private var dragStartWidth: Double?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous)
                .strokeBorder(figmaBlue, lineWidth: 1.5)
                .allowsHitTesting(false)

            // 四角锚点
            VStack {
                HStack {
                    anchorDot.offset(x: -3, y: -3)
                    Spacer()
                    anchorDot.offset(x: 3, y: -3)
                }
                Spacer()
                HStack {
                    anchorDot.offset(x: -3, y: 3)
                    Spacer()
                    anchorDot.offset(x: 3, y: 3)
                }
            }
            .allowsHitTesting(false)

            // 左上角节点标签
            VStack {
                HStack {
                    Text("sidebar · \(Int(width.rounded()))px")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(figmaBlue, in: Capsule())
                        .offset(x: 8, y: -11)
                    Spacer()
                }
                Spacer()
            }
            .allowsHitTesting(false)

            // 右缘拖拽调宽手柄
            HStack {
                Spacer()
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(figmaBlue)
                    .frame(width: 6, height: 38)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white, lineWidth: 1))
                    .offset(x: 3)
                    .contentShape(Rectangle().inset(by: -8))
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                onSelectSidebar()
                                let base = dragStartWidth ?? width
                                if dragStartWidth == nil { dragStartWidth = width }
                                let next = min(280, max(180, base + Double(value.translation.width)))
                                onWidthChange(next)
                            }
                            .onEnded { _ in
                                dragStartWidth = nil
                            }
                    )
            }
        }
    }

    private var anchorDot: some View {
        Rectangle()
            .fill(Color.white)
            .overlay(Rectangle().strokeBorder(figmaBlue, lineWidth: 1.25))
            .frame(width: 6, height: 6)
    }
}

/// 停靠在真实画布右侧的属性检查器与实时 CSS 覆写面板（不遮挡左侧真实 OneBoard 窗口）。
struct LiveThemeCanvasDockView: View {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    let allPageDescriptors: [SettingsPageDescriptor]
    @Binding var selectedNode: LiveCanvasNode
    @Binding var showDockZones: Bool
    let onClose: () -> Void

    @State private var dockTab: LiveCanvasDockTab = .properties
    @State private var draft: OneBoardThemeDefinition = OneBoardThemePresets.defaultNeutral
    @State private var editingDarkPalette = false
    @State private var cssText: String = ""
    @State private var diagnostics: [OneBoardCSSDiagnostic] = []
    @State private var suppressCSSSync = false
    @State private var cssDebounceTask: Task<Void, Never>?
    @State private var activeIconTarget: IconTargetItem?
    @State private var statusBanner: String?
    @State private var statusIsError = false

    private struct IconTargetItem: Identifiable, Hashable {
        let id: String
        let title: String
        let defaultSymbol: String
        let defaultColor: Color
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.45)

            SettingsSegmentedPicker(
                selection: $dockTab,
                options: LiveCanvasDockTab.allCases.map { SettingsPickerOption($0, L10n.tr($0.rawValue)) },
                compact: true
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.45)

            if dockTab == .properties {
                propertiesPane
            } else {
                cssEditorPane
            }

            Divider().opacity(0.45)
            footerBar
        }
        .frame(width: 320)
        .background(SettingsPalette.surface)
        .overlay(alignment: .leading) {
            Rectangle().fill(SettingsPalette.border).frame(width: 1)
        }
        .onAppear {
            let base = themeManager.effectiveTheme
            draft = base
            themeManager.beginEditingDraft(basedOn: base)
            cssText = OneBoardCSSCompiler.serialize(base)
            editingDarkPalette = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        .onChange(of: themeManager.draftTheme) { _, externalDraft in
            // 同步画布侧栏拖拽宽度的修改
            if let externalDraft, externalDraft != draft {
                draft = externalDraft
            }
        }
        .onChange(of: draft) { _, newValue in
            themeManager.updateDraft(newValue)
            if !suppressCSSSync {
                cssText = OneBoardCSSCompiler.serialize(newValue)
                diagnostics = []
            }
        }
        .popover(item: $activeIconTarget) { target in
            DockIconPickerPopover(
                title: target.title,
                currentSpec: draft.customIcons[target.id],
                onSelectSymbol: { symbol in
                    draft.customIcons[target.id] = OneBoardCustomIconSpec(kind: .sfSymbol, value: symbol)
                    activeIconTarget = nil
                },
                onSelectEmoji: { emoji in
                    draft.customIcons[target.id] = OneBoardCustomIconSpec(kind: .emoji, value: emoji)
                    activeIconTarget = nil
                },
                onPickImage: {
                    pickCustomIconImage(for: target.id)
                },
                onReset: {
                    draft.customIcons.removeValue(forKey: target.id)
                    activeIconTarget = nil
                }
            )
        }
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Color(red: 0.05, green: 0.60, blue: 1.0)).frame(width: 7, height: 7)
                Text(L10n.tr("Figma 实时画布"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                SettingsSegmentedPicker(
                    selection: $editingDarkPalette,
                    options: [
                        SettingsPickerOption(false, L10n.tr("浅色")),
                        SettingsPickerOption(true, L10n.tr("深色")),
                    ],
                    compact: true
                )
                .onChange(of: editingDarkPalette) { _, isDark in
                    NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                }
            }

            TextField(L10n.tr("主题名称"), text: $draft.name)
                .textFieldStyle(.roundedBorder)
        }
        .padding(12)
    }

    private var propertiesPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 节点选择器
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.tr("画布节点")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Toggle(L10n.tr("吸附热区"), isOn: $showDockZones)
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .font(.system(size: 11))
                    }
                    HStack(spacing: 4) {
                        ForEach(LiveCanvasNode.allCases) { node in
                            Button(node.rawValue) {
                                selectedNode = node
                            }
                            .buttonStyle(FeatureSelectionStyle(selected: selectedNode == node, horizontalPadding: 6))
                        }
                    }
                }

                Divider().opacity(0.4)

                // 布局与组件
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("窗口与内容布局")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    SettingsDropdownPicker(
                        title: L10n.tr("侧栏位置"),
                        selection: $draft.layout.sidebarPosition,
                        options: OneBoardSidebarPosition.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 130,
                        compact: true
                    )
                    if draft.layout.sidebarPosition != .top {
                        HStack {
                            Text(L10n.tr("侧栏宽度")).font(.system(size: 12))
                            Slider(value: $draft.layout.sidebarWidth, in: 180...280, step: 2)
                            Text("\(Int(draft.layout.sidebarWidth.rounded()))").font(.system(size: 11, design: .monospaced)).frame(width: 28)
                        }
                    }
                    SettingsDropdownPicker(
                        title: L10n.tr("内容布局"),
                        selection: $draft.layout.contentLayout,
                        options: OneBoardContentLayout.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 130,
                        compact: true
                    )
                    SettingsDropdownPicker(
                        title: L10n.tr("卡片风格"),
                        selection: $draft.style.cardStyle,
                        options: OneBoardCardStyle.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 130,
                        compact: true
                    )
                    SettingsDropdownPicker(
                        title: L10n.tr("按钮风格"),
                        selection: $draft.style.buttonStyle,
                        options: OneBoardButtonStyle.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 130,
                        compact: true
                    )
                    SettingsDropdownPicker(
                        title: L10n.tr("界面密度"),
                        selection: $draft.style.density,
                        options: OneBoardInterfaceDensity.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 130,
                        compact: true
                    )
                    SettingsDropdownPicker(
                        title: L10n.tr("圆角风格"),
                        selection: $draft.style.cornerStyle,
                        options: OneBoardCornerStyle.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 130,
                        compact: true
                    )
                }

                Divider().opacity(0.4)

                // 配色与背景
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("主色一键派生")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(["#385CE0", "#10A37F", "#BD612E", "#7C3AED", "#DB2777", "#0EA5E9"], id: \.self) { hex in
                            Button {
                                applyGeneratedPalette(from: hex)
                            } label: {
                                Circle()
                                    .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue)))
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        ColorPicker("", selection: accentColorBinding, supportsOpacity: false).labelsHidden()
                        Button(L10n.tr("派生色板")) {
                            let hex = editingDarkPalette ? draft.dark.accent : draft.light.accent
                            applyGeneratedPalette(from: hex)
                        }
                        .controlSize(.small)
                    }

                    colorRow(L10n.tr("主强调色"), hex: paletteBinding(\.accent))
                    colorRow(L10n.tr("画布底色"), hex: paletteBinding(\.canvas))
                    colorRow(L10n.tr("卡片底色"), hex: paletteBinding(\.surface))
                    colorRow(L10n.tr("边框线"), hex: paletteBinding(\.border), supportsOpacity: true)

                    SettingsDropdownPicker(
                        title: L10n.tr("背景类型"),
                        selection: $draft.background.kind,
                        options: OneBoardBackgroundKind.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 130,
                        compact: true
                    )
                    if draft.background.kind == .gradient {
                        colorRow(
                            L10n.tr("渐变起始色"),
                            hex: Binding(
                                get: { editingDarkPalette ? (draft.background.darkGradientStartHex ?? draft.dark.canvas) : (draft.background.lightGradientStartHex ?? draft.light.canvas) },
                                set: { if editingDarkPalette { draft.background.darkGradientStartHex = $0 } else { draft.background.lightGradientStartHex = $0 } }
                            )
                        )
                        colorRow(
                            L10n.tr("渐变结束色"),
                            hex: Binding(
                                get: { editingDarkPalette ? (draft.background.darkGradientEndHex ?? draft.dark.surface) : (draft.background.lightGradientEndHex ?? draft.light.surface) },
                                set: { if editingDarkPalette { draft.background.darkGradientEndHex = $0 } else { draft.background.lightGradientEndHex = $0 } }
                            )
                        )
                    } else if draft.background.kind == .wallpaper {
                        HStack(spacing: 6) {
                            Button(L10n.tr("选择壁纸图片…")) { pickWallpaperImage() }.controlSize(.small)
                            if draft.background.wallpaperRelativePath != nil {
                                Button(L10n.tr("清除")) { draft.background.wallpaperRelativePath = nil }.controlSize(.small)
                            }
                        }
                        HStack {
                            Text(L10n.tr("壁纸模糊")).font(.system(size: 11.5))
                            Slider(value: $draft.background.wallpaperBlur, in: 0...40, step: 1)
                        }
                        HStack {
                            Text(L10n.tr("蒙层浓度")).font(.system(size: 11.5))
                            Slider(value: $draft.background.wallpaperDimOpacity, in: 0...0.85, step: 0.05)
                        }
                    }
                }

                Divider().opacity(0.4)

                // 图标工坊
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.tr("图标工坊")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        if !draft.customIcons.isEmpty {
                            Button(L10n.tr("全部还原")) { draft.customIcons.removeAll() }.controlSize(.small)
                        }
                    }
                    SettingsDropdownPicker(
                        title: L10n.tr("图标形态"),
                        selection: $draft.style.iconShape,
                        options: OneBoardIconShape.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 130,
                        compact: true
                    )
                    SettingsDropdownPicker(
                        title: L10n.tr("图标配色"),
                        selection: $draft.style.iconTintMode,
                        options: OneBoardIconTintMode.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 130,
                        compact: true
                    )
                    let iconTargets: [IconTargetItem] = [
                        IconTargetItem(id: "app.menubar", title: L10n.tr("菜单栏主图标"), defaultSymbol: "square.stack.3d.up", defaultColor: SettingsPalette.accent),
                        IconTargetItem(id: "app.brand", title: L10n.tr("左上角品牌图标"), defaultSymbol: "square.stack.3d.up.fill", defaultColor: SettingsPalette.accent),
                    ] + allPageDescriptors.map {
                        IconTargetItem(id: $0.id, title: $0.title, defaultSymbol: $0.systemImage, defaultColor: .indigo)
                    }
                    ForEach(iconTargets) { item in
                        Button {
                            activeIconTarget = item
                        } label: {
                            HStack(spacing: 8) {
                                OneBoardCustomIconView(targetID: item.id, defaultSymbol: item.defaultSymbol, defaultColor: item.defaultColor, size: 18)
                                Text(item.title).font(.system(size: 11.5)).lineLimit(1)
                                Spacer()
                                Text(draft.customIcons[item.id] != nil ? L10n.tr("已自定义") : L10n.tr("默认"))
                                    .font(.system(size: 10))
                                    .foregroundStyle(draft.customIcons[item.id] != nil ? SettingsPalette.accent : .secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(SettingsPalette.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
        }
        .hideAppKitScrollIndicators()
    }

    private var cssEditorPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("style.css").font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                Spacer()
                Button(L10n.tr("复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cssText, forType: .string)
                    showStatus(L10n.tr("已复制 CSS"), isError: false)
                }
                .controlSize(.small)
                Button(L10n.tr("导入 .css")) { importCSSAction() }.controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.45)

            TextEditor(text: $cssText)
                .font(.system(size: 11.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .onChange(of: cssText) { _, newCSS in
                    cssDebounceTask?.cancel()
                    cssDebounceTask = Task {
                        try? await Task.sleep(for: .milliseconds(160))
                        guard !Task.isCancelled else { return }
                        let parsed = OneBoardCSSCompiler.parse(newCSS, onto: draft)
                        diagnostics = parsed.diagnostics
                        suppressCSSSync = true
                        draft = parsed.theme
                        suppressCSSSync = false
                    }
                }

            Divider().opacity(0.45)

            HStack(spacing: 6) {
                Image(systemName: diagnostics.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(diagnostics.isEmpty ? Color.green : Color.orange)
                Text(diagnostics.isEmpty
                     ? L10n.tr("CSS 语法正常，已实时应用")
                     : L10n.format("第 %@ 行：%@", String(diagnostics[0].line), diagnostics[0].message))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var footerBar: some View {
        VStack(spacing: 8) {
            if let statusBanner {
                Text(statusBanner)
                    .font(.system(size: 11))
                    .foregroundStyle(statusIsError ? Color.red : SettingsPalette.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                Button(L10n.tr("导出分享包…")) { exportPackageAction() }.controlSize(.small)
                Spacer()
                Button(L10n.tr("取消")) {
                    themeManager.cancelDraft()
                    AppAppearance.applySaved()
                    onClose()
                }
                .controlSize(.small)
                if !themeManager.isBuiltinTheme(draft.id) {
                    Button(L10n.tr("另存为")) { saveAction(createCopy: true) }.controlSize(.small)
                }
                Button(L10n.tr("保存主题")) {
                    saveAction(createCopy: themeManager.isBuiltinTheme(draft.id))
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .controlSize(.small)
            }
        }
        .padding(12)
    }

    // MARK: - 辅助

    private var accentColorBinding: Binding<Color> {
        Binding(
            get: {
                let hex = editingDarkPalette ? draft.dark.accent : draft.light.accent
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
            },
            set: { newColor in
                let hex = OneBoardThemeColorParser.hexString(from: NSColor(newColor))
                if editingDarkPalette { draft.dark.accent = hex }
                else { draft.light.accent = hex }
            }
        )
    }

    private func paletteBinding(_ keyPath: WritableKeyPath<OneBoardThemePaletteTokens, String>) -> Binding<String> {
        Binding(
            get: { editingDarkPalette ? draft.dark[keyPath: keyPath] : draft.light[keyPath: keyPath] },
            set: { val in
                if editingDarkPalette { draft.dark[keyPath: keyPath] = val }
                else { draft.light[keyPath: keyPath] = val }
            }
        )
    }

    private func colorRow(_ label: String, hex: Binding<String>, supportsOpacity: Bool = false) -> some View {
        HStack {
            Text(label).font(.system(size: 11.5))
            Spacer()
            Text(hex.wrappedValue)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
            ColorPicker(
                "",
                selection: Binding(
                    get: { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex.wrappedValue, fallback: .gray)) },
                    set: { hex.wrappedValue = OneBoardThemeColorParser.hexString(from: NSColor($0), includeAlpha: supportsOpacity) }
                ),
                supportsOpacity: supportsOpacity
            )
            .labelsHidden()
        }
    }

    private func applyGeneratedPalette(from hex: String) {
        let generated = OneBoardPaletteGenerator.generate(fromAccentHex: hex)
        draft.light = generated.light
        draft.dark = generated.dark
        draft.background.lightGradientStartHex = generated.background.lightGradientStartHex
        draft.background.lightGradientEndHex = generated.background.lightGradientEndHex
        draft.background.darkGradientStartHex = generated.background.darkGradientStartHex
        draft.background.darkGradientEndHex = generated.background.darkGradientEndHex
    }

    private func pickWallpaperImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.title = L10n.tr("选择背景壁纸图片")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let rel = try themeManager.stageDraftWallpaper(from: url)
            draft.background.kind = .wallpaper
            draft.background.wallpaperRelativePath = rel
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func pickCustomIconImage(for targetID: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .svg, .image]
        panel.allowsMultipleSelection = false
        panel.title = L10n.tr("选择自定义图标图片")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let rel = try themeManager.stageDraftIconImage(from: url, targetID: targetID)
            draft.customIcons[targetID] = OneBoardCustomIconSpec(kind: .image, value: rel)
            activeIconTarget = nil
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func importCSSAction() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "css") ?? .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        cssText = text
    }

    private func exportPackageAction() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip, .json, UTType(filenameExtension: "css") ?? .plainText]
        panel.nameFieldStringValue = "\(draft.id).obtheme.zip"
        panel.title = L10n.tr("导出主题分享包 (.obtheme.zip)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try themeManager.exportThemePackage(themeID: nil, to: url)
            showStatus(L10n.tr("主题分享包已导出"), isError: false)
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func saveAction(createCopy: Bool) {
        do {
            _ = try themeManager.saveDraft(name: draft.name, createCopy: createCopy)
            AppAppearance.applySaved()
            onClose()
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func showStatus(_ message: String, isError: Bool) {
        statusBanner = message
        statusIsError = isError
    }
}

private struct DockIconPickerPopover: View {
    let title: String
    let currentSpec: OneBoardCustomIconSpec?
    let onSelectSymbol: (String) -> Void
    let onSelectEmoji: (String) -> Void
    let onPickImage: () -> Void
    let onReset: () -> Void

    @State private var symbolInput = ""
    @State private var emojiInput = ""

    private let curatedSymbols = [
        "sparkles", "star.fill", "heart.fill", "bolt.fill", "flame.fill", "leaf.fill",
        "moon.stars.fill", "sun.max.fill", "cloud.fill", "paperplane.fill", "folder.fill", "doc.text.fill",
        "terminal.fill", "curlybraces", "wand.and.stars", "paintbrush.fill", "slider.horizontal.3", "gearshape.fill",
        "cpu.fill", "network", "lock.shield.fill", "keyboard.fill", "tray.full.fill", "puzzlepiece.extension.fill",
    ]
    private let curatedEmojis = ["✨", "🚀", "🎨", "⚡️", "🔥", "🌿", "🧩", "🛠️", "📁", "📋", "🤖", "🌙"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                if currentSpec != nil {
                    Button(L10n.tr("恢复默认")) { onReset() }.controlSize(.small)
                }
            }
            HStack(spacing: 6) {
                TextField(L10n.tr("输入 SF Symbol 名称"), text: $symbolInput).textFieldStyle(.roundedBorder)
                Button(L10n.tr("应用")) {
                    let s = symbolInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty { onSelectSymbol(s) }
                }.controlSize(.small)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 6), spacing: 6) {
                ForEach(curatedSymbols, id: \.self) { sym in
                    Button { onSelectSymbol(sym) } label: {
                        Image(systemName: sym).font(.system(size: 12)).frame(width: 24, height: 24)
                            .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
            Divider().opacity(0.4)
            HStack(spacing: 6) {
                TextField(L10n.tr("输入 Emoji"), text: $emojiInput).textFieldStyle(.roundedBorder)
                Button(L10n.tr("应用")) {
                    let e = emojiInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !e.isEmpty { onSelectEmoji(e) }
                }.controlSize(.small)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 6), spacing: 6) {
                ForEach(curatedEmojis, id: \.self) { emoji in
                    Button { onSelectEmoji(emoji) } label: {
                        Text(emoji).font(.system(size: 14)).frame(width: 24, height: 24)
                            .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
            Divider().opacity(0.4)
            Button(L10n.tr("选择本地图片 (PNG / SVG)…")) { onPickImage() }.frame(maxWidth: .infinity)
        }
        .padding(12)
        .frame(width: 230)
    }
}
