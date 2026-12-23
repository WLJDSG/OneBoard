import AppKit
import OneBoardCore
import SwiftUI

enum MainMenuPopoverLayout {
    static let size = CGSize(width: 310, height: 336)
}

/// 菜单栏主图标点击弹出的精致浮窗菜单。
struct MainMenuPopoverView: View {
    var preview = false
    @AppStorage(MenuPanelLayout.key) private var layoutData = Data()
    @ObservedObject private var submenu = MenuBarSubmenuCoordinator.shared
    @ObservedObject private var secureInput = SecureInputMonitor.shared
    @ObservedObject private var plugins = FeaturePluginRegistry.shared
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(QuickLaunchModifierPreset.storageKey) private var modifierPresetRaw = QuickLaunchModifierPreset.option.rawValue

    private var activeGatewayTitle: String? {
        guard let raw = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.gateway, action: "activeProfileTitle"),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = obj["title"] as? String, !title.isEmpty else { return nil }
        return title
    }

    private var modifierSymbol: String {
        (QuickLaunchModifierPreset(rawValue: modifierPresetRaw) ?? .option).symbol
    }

    private var pendingTodoSubtitle: String {
        guard let raw = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.todo, action: "summary"),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let count = obj["activeCount"] as? Int else {
            return L10n.tr("快速查看")
        }
        return count > 0 ? L10n.format("%@ 项待办", String(count)) : L10n.tr("快速查看")
    }

    var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let layout = MenuPanelLayout.current(layoutData)
        let hasTools = PanelTool.registered.contains { $0.available(plugins) }
        let grid = layout.tools(.grid).filter { $0.available(plugins) }
        let list = layout.tools(.list).filter { $0.available(plugins) }
        let more = layout.tools(.more).filter { $0.available(plugins) }
        let dividerOv = themeManager.resolvedOverride(role: "divider", pageID: "menuPopover")
        let footerOv = themeManager.resolvedOverride(elementID: "menuPopover:footer", role: "pageHeaderBar", pageID: "menuPopover")
        let settingsIconTarget: String? = themeManager.customIcon(for: "menuTool.settings") != nil
            ? "menuTool.settings"
            : (themeManager.customIcon(for: "appSettings") != nil ? "appSettings" : nil)
        VStack(spacing: 0) {
            if !preview && secureInput.state.isLocked {
                Button {
                    secureInput.activateOwnerApplication()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L10n.tr("全局快捷键已暂停"))
                                .font(OneBoardFontResolver.font(size: 11.5 * style.fontScale, weight: .semibold, style: style))
                                .foregroundStyle(SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                            Text(secureInput.state.compactSubtitle)
                                .font(OneBoardFontResolver.font(size: 10.5 * style.fontScale, style: style))
                                .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.top, 10)
            }

            if !grid.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    ForEach(grid) { tool in
                        if tool == .newFile {
                            DesktopCreationTile(targetID: tool.resolvedThemeIconTargetID(using: themeManager))
                        } else {
                            PopoverQuickTile(
                                title: tool.info.title,
                                subtitle: tool == .todo && !preview ? pendingTodoSubtitle : tool.info.detail,
                                icon: tool.info.icon,
                                color: tool.info.tint,
                                targetID: tool.resolvedThemeIconTargetID(using: themeManager)
                            ) { tool.run() }
                        }
                    }
                }.padding(12)
                if !list.isEmpty || !more.isEmpty {
                    Divider()
                        .opacity(dividerOv?.isHidden == true ? 0 : (dividerOv?.opacity ?? style.cardDividerOpacity))
                        .padding(.horizontal, 12)
                }
            }
            if !list.isEmpty || !more.isEmpty {
                VStack(spacing: 2) {
                    ForEach(list) { tool in
                        let targetID = tool.resolvedThemeIconTargetID(using: themeManager)
                        if tool == .newFile {
                            SubmenuTriggerRow(title: tool.info.title, icon: tool.info.icon, detail: nil,
                                targetID: targetID, tint: tool.info.tint,
                                isActive: !preview && submenu.activeLevel2 == .desktopNewFile) { anchor in
                                if !preview { MenuBarManager.shared.popupDesktopNewFileMenu(from: anchor) }
                            }
                        } else {
                            PopoverActionRow(title: tool.info.title, icon: tool.info.icon,
                                targetID: targetID, tint: tool.info.tint,
                                detail: tool == .gateway && !preview ? activeGatewayTitle : nil,
                                shortcut: shortcut(tool)) { tool.run() }
                                .onHover { if $0 && !preview { submenu.closeAll() } }
                        }
                    }
                    if !more.isEmpty {
                        SubmenuTriggerRow(title: PanelZone.more.title, icon: "ellipsis.circle", detail: nil,
                            targetID: "menuTool.more", tint: FeaturePalette.accent,
                            isActive: !preview && submenu.activeLevel2 == .more) { anchor in
                            if !preview { submenu.openLevel2(.more, anchor: anchor) }
                        }
                    }
                }.padding(8)
            } else if grid.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 22))
                        .foregroundStyle(FeaturePalette.accent)
                    Text(hasTools ? L10n.tr("已隐藏全部工具") : L10n.tr("尚未安装功能插件，请前往插件市场按需启用"))
                        .font(OneBoardFontResolver.font(size: 12 * style.fontScale, style: style))
                        .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                        .multilineTextAlignment(.center)
                    Button(hasTools ? L10n.tr("自定义菜单栏") : L10n.tr("前往插件市场")) {
                        MenuBarManager.shared.closeMainMenuPanel()
                        SettingsWindowManager.shared.show(selectedTab: hasTools ? .menuLayout : .plugins)
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
            }

            HStack(spacing: 6) {
                PopoverFooterButton(title: L10n.tr("设置"), icon: "gearshape", targetID: settingsIconTarget, shortcut: nil) {
                    MenuBarManager.shared.openSettingsFromPopover()
                }
                .onHover { if $0 { submenu.closeAll() } }
                Spacer()
                SubmenuFooterButton(title: L10n.tr("维护"), isActive: submenu.activeLevel2 == .maintenance) { anchor in
                    MenuBarManager.shared.popupMaintenanceMenu(from: anchor)
                }
                PopoverFooterButton(title: L10n.tr("退出"), icon: nil, shortcut: nil) {
                    MenuBarManager.shared.quitFromPopover()
                }
                .onHover { if $0 { submenu.closeAll() } }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background {
                let footerBlur = min(24.0, max(0.0, footerOv?.blur ?? 0.0))
                let footerMat: Material = footerBlur >= 14 ? .regularMaterial : (footerBlur >= 6 ? .thinMaterial : .ultraThinMaterial)
                ZStack {
                    if footerBlur > 0.5 { Rectangle().fill(footerMat) }
                    if let bgHex = footerOv?.resolvedBackgroundHex(for: colorScheme), !bgHex.isEmpty {
                        let startC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear))
                        if let endHex = footerOv?.resolvedBackgroundEndHex(for: colorScheme), !endHex.isEmpty {
                            let endC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: endHex, fallback: .clear))
                            Rectangle().fill(LinearGradient(colors: [startC, endC], startPoint: .leading, endPoint: .trailing))
                        } else {
                            Rectangle().fill(startC)
                        }
                    } else {
                        Rectangle().fill(FeaturePalette.hover)
                    }
                }
            }
            .overlay(Rectangle().fill(FeaturePalette.border).frame(height: max(0.5, CGFloat(footerOv?.borderWidth ?? 0.8))), alignment: .top)
        }
        .frame(width: MainMenuPopoverLayout.size.width)
        .environment(\.liveCanvasPageID, "menuPopover")
        .featurePanelStyle()
        .onAppear {
            guard !preview else { return }
            secureInput.beginObserving(token: "MainMenuPopoverView")
        }
        .onDisappear {
            guard !preview else { return }
            secureInput.endObserving(token: "MainMenuPopoverView")
        }
        .allowsHitTesting(!preview)
        .accessibilityHidden(preview)
        .contextMenu {
            if !preview {
                Button(L10n.tr("自定义菜单栏")) {
                    MenuBarManager.shared.closeMainMenuPanel()
                    SettingsWindowManager.shared.show(selectedTab: .menuLayout)
                }
            }
        }
        .onHover { hovering in
            guard !preview else { return }
            if hovering {
                submenu.cancelScheduledClose()
            } else {
                submenu.scheduleClose()
            }
        }
    }

    private func shortcut(_ tool: PanelTool) -> String? {
        switch tool {
        case .history: return QuickLaunchBindings.shortcutLabel(forTool: "screenshotHistory") ?? modifierSymbol + "H"
        case .search: return UserDefaults.standard.bool(forKey: "launcher.replaceSpotlight") ? "⌘Space" : (QuickLaunchBindings.shortcutLabel(forTool: "commandPalette") ?? modifierSymbol + "Space")
        case .launchpad: return QuickLaunchBindings.shortcutLabel(forTool: "launchpad") ?? modifierSymbol + "L"
        case .gateway: return QuickLaunchBindings.shortcutLabel(forTool: "gateway") ?? modifierSymbol + "G"
        default:
            guard let entry = QuickLaunchBindings.catalog.panels[tool.id], entry.shortcut else { return nil }
            return QuickLaunchBindings.shortcutLabel(forTool: entry.id)
        }
    }
}

private struct DesktopCreationTile: View {
    var targetID: String? = nil
    @State private var anchor: NSView?
    var body: some View {
        PopoverQuickTile(title: L10n.tr("在桌面新建"), subtitle: L10n.tr("新建文件类型"),
                         icon: PanelTool.newFile.info.icon, color: .orange, targetID: targetID) {
            if let anchor { MenuBarManager.shared.popupDesktopNewFileMenu(from: anchor) }
        }
        .background(PopoverAnchorResolver { view in
            if anchor !== view { DispatchQueue.main.async { anchor = view } }
        })
    }
}

private struct PopoverQuickTile: View {
    let title: String
    let subtitle: String
    let icon: String
    let color: Color
    var targetID: String? = nil
    let action: () -> Void

    @State private var hovered = false
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let ov = themeManager.resolvedOverride(elementID: "menuTile:\(targetID ?? title)", role: "subCard", pageID: "menuPopover")
        let radius = CGFloat(min(16.0, max(8.0, ov?.cornerRadius ?? style.cardCornerRadius ?? 12.0)))
        let tileOpacity = min(1.0, max(0.2, ov?.opacity ?? style.cardOpacity))
        let tileBlur = min(24.0, max(0.0, ov?.blur ?? style.cardBlur))
        let tileMaterial: Material = tileBlur >= 16 ? .regularMaterial : (tileBlur >= 8 ? .thinMaterial : .ultraThinMaterial)
        let borderWidth = CGFloat(min(2.5, max(0.0, ov?.borderWidth ?? style.cardBorderWidth)))
        let borderColor: Color = {
            if hovered { return FeaturePalette.accent.opacity(0.45) }
            if let hex = ov?.resolvedBorderColorHex(for: colorScheme) ?? style.cardBorderColorHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .separatorColor))
            }
            return FeaturePalette.border
        }()
        let fillColor: Color = {
            if let hex = ov?.resolvedBackgroundHex(for: colorScheme), !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .windowBackgroundColor))
            }
            return SettingsPalette.resolved(\.surface, colorScheme: colorScheme, fallback: colorScheme == .dark ? NSColor(white: 0.18, alpha: 1) : .white)
        }()
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        Button(action: action) {
            HStack(spacing: 9) {
                SettingsBadgeIcon(symbol: icon, color: color, size: 28, targetID: targetID)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(OneBoardFontResolver.font(size: 12.5 * style.fontScale, weight: .semibold, style: style))
                        .foregroundStyle(ov?.resolvedTextColorHex(for: colorScheme).flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(OneBoardFontResolver.font(size: 10.5 * style.fontScale * style.captionScale, style: style))
                        .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    if tileBlur > 0.5 { shape.fill(tileMaterial) }
                    shape.fill(fillColor.opacity(tileOpacity))
                }
            }
            .overlay(alignment: .top) {
                if style.cardInnerHighlightOpacity > 0.01 {
                    LinearGradient(colors: [Color.white.opacity(style.cardInnerHighlightOpacity), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 12)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth))
            .shadow(
                color: Color.black.opacity(hovered ? min(0.22, style.cardShadowOpacity * 1.4) : style.cardShadowOpacity * 0.65),
                radius: hovered ? 8 : 4,
                y: hovered ? 2 : 1
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}

private struct PopoverActionRow: View {
    let title: String
    let icon: String
    var targetID: String? = nil
    var tint: Color = FeaturePalette.accent
    let detail: String?
    let shortcut: String?
    let action: () -> Void

    @State private var hovered = false
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let ov = themeManager.resolvedOverride(role: "cardRow", pageID: "menuPopover")
        let hasCustomIcon = targetID.flatMap { themeManager.customIcon(for: $0) } != nil
        Button(action: action) {
            HStack(spacing: 9) {
                if hasCustomIcon, let targetID {
                    OneBoardCustomIconView(targetID: targetID, defaultSymbol: icon, defaultColor: tint, size: 18)
                        .frame(width: 18)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                        .frame(width: 18)
                }
                Text(title)
                    .font(OneBoardFontResolver.font(size: 12.5 * style.fontScale, weight: .medium, style: style))
                    .foregroundStyle(ov?.resolvedTextColorHex(for: colorScheme).flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                Spacer(minLength: 6)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(OneBoardFontResolver.font(size: 11 * style.fontScale, style: style))
                        .foregroundStyle(FeaturePalette.accent)
                        .lineLimit(1)
                }
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(hovered ? FeaturePalette.hover : .clear, in: RoundedRectangle(cornerRadius: CGFloat(ov?.cornerRadius ?? 8), style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: CGFloat(ov?.cornerRadius ?? 8), style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}

private struct SubmenuTriggerRow: View {
    let title: String
    let icon: String
    let detail: String?
    var targetID: String? = nil
    var tint: Color = FeaturePalette.accent
    var isActive: Bool = false
    let onOpen: (NSView) -> Void

    @State private var hovered = false
    @State private var anchorView: NSView?
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let hasCustomIcon = targetID.flatMap { themeManager.customIcon(for: $0) } != nil
        Button {
            if let anchorView { onOpen(anchorView) }
        } label: {
            HStack(spacing: 9) {
                if hasCustomIcon, let targetID {
                    OneBoardCustomIconView(targetID: targetID, defaultSymbol: icon, defaultColor: tint, size: 18)
                        .frame(width: 18)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isActive ? FeaturePalette.accent : SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                        .frame(width: 18)
                }
                Text(title)
                    .font(OneBoardFontResolver.font(size: 12.5 * style.fontScale, weight: isActive ? .semibold : .medium, style: style))
                    .foregroundStyle(isActive ? FeaturePalette.accent : SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                Spacer(minLength: 6)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(OneBoardFontResolver.font(size: 11 * style.fontScale, style: style))
                        .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background((hovered || isActive) ? FeaturePalette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(PopoverAnchorResolver { view in
            if anchorView !== view {
                DispatchQueue.main.async { anchorView = view }
            }
        })
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { isHovering in
            hovered = isHovering
            if isHovering, let anchorView {
                onOpen(anchorView)
            } else if !isHovering {
                MenuBarSubmenuCoordinator.shared.scheduleClose()
            }
        }
    }
}

private struct PopoverFooterButton: View {
    let title: String
    let icon: String?
    var targetID: String? = nil
    let shortcut: String?
    let action: () -> Void

    @State private var hovered = false
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let hasCustomIcon = targetID.flatMap { themeManager.customIcon(for: $0) } != nil
        Button(action: action) {
            HStack(spacing: 4) {
                if hasCustomIcon, let targetID {
                    OneBoardCustomIconView(targetID: targetID, defaultSymbol: icon ?? "gearshape", defaultColor: FeaturePalette.accent, size: 15)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .medium))
                }
                Text(title)
                    .font(OneBoardFontResolver.font(size: 11.5 * style.fontScale, weight: .medium, style: style))
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(hovered ? SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme) : SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(hovered ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}

private struct SubmenuFooterButton: View {
    let title: String
    var isActive: Bool = false
    let onOpen: (NSView) -> Void

    @State private var hovered = false
    @State private var anchorView: NSView?
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        Button {
            if let anchorView { onOpen(anchorView) }
        } label: {
            Text(title)
                .font(OneBoardFontResolver.font(size: 11.5 * style.fontScale, weight: isActive ? .semibold : .medium, style: style))
                .foregroundStyle((hovered || isActive) ? SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme) : SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background((hovered || isActive) ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(PopoverAnchorResolver { view in
            if anchorView !== view {
                DispatchQueue.main.async { anchorView = view }
            }
        })
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { isHovering in
            hovered = isHovering
            if isHovering, let anchorView {
                onOpen(anchorView)
            } else if !isHovering {
                MenuBarSubmenuCoordinator.shared.scheduleClose()
            }
        }
    }
}

private struct PopoverAnchorResolver: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        onResolve(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        onResolve(nsView)
    }
}
