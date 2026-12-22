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
        let layout = MenuPanelLayout.current(layoutData)
        let hasTools = PanelTool.registered.contains { $0.available(plugins) }
        let grid = layout.tools(.grid).filter { $0.available(plugins) }
        let list = layout.tools(.list).filter { $0.available(plugins) }
        let more = layout.tools(.more).filter { $0.available(plugins) }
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
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(FeaturePalette.text)
                            Text(secureInput.state.compactSubtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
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
                            DesktopCreationTile()
                        } else {
                            PopoverQuickTile(title: tool.info.title,
                                subtitle: tool == .todo && !preview ? pendingTodoSubtitle : tool.info.detail,
                                icon: tool.info.icon, color: tool.info.tint) { tool.run() }
                        }
                    }
                }.padding(12)
                if !list.isEmpty || !more.isEmpty { Divider().opacity(0.45).padding(.horizontal, 12) }
            }
            if !list.isEmpty || !more.isEmpty {
                VStack(spacing: 2) {
                    ForEach(list) { tool in
                        if tool == .newFile {
                            SubmenuTriggerRow(title: tool.info.title, icon: tool.info.icon, detail: nil,
                                isActive: !preview && submenu.activeLevel2 == .desktopNewFile) { anchor in
                                if !preview { MenuBarManager.shared.popupDesktopNewFileMenu(from: anchor) }
                            }
                        } else {
                            PopoverActionRow(title: tool.info.title, icon: tool.info.icon,
                                detail: tool == .gateway && !preview ? activeGatewayTitle : nil,
                                shortcut: shortcut(tool)) { tool.run() }
                                .onHover { if $0 && !preview { submenu.closeAll() } }
                        }
                    }
                    if !more.isEmpty {
                        SubmenuTriggerRow(title: PanelZone.more.title, icon: "ellipsis.circle", detail: nil,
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
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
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
                PopoverFooterButton(title: L10n.tr("设置"), icon: "gearshape", shortcut: nil) {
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
            .background(FeaturePalette.hover)
            .overlay(Rectangle().fill(FeaturePalette.border).frame(height: 1), alignment: .top)
        }
        .frame(width: MainMenuPopoverLayout.size.width)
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
    @State private var anchor: NSView?
    var body: some View {
        PopoverQuickTile(title: L10n.tr("在桌面新建"), subtitle: L10n.tr("新建文件类型"),
                         icon: PanelTool.newFile.info.icon, color: .orange) {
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
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                SettingsBadgeIcon(symbol: icon, color: color, size: 28)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(FeaturePalette.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(hovered ? FeaturePalette.accent.opacity(0.38) : FeaturePalette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}

private struct PopoverActionRow: View {
    let title: String
    let icon: String
    let detail: String?
    let shortcut: String?
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(FeaturePalette.text)
                Spacer(minLength: 6)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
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
            .background(hovered ? FeaturePalette.hover : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
    var isActive: Bool = false
    let onOpen: (NSView) -> Void

    @State private var hovered = false
    @State private var anchorView: NSView?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if let anchorView { onOpen(anchorView) }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isActive ? FeaturePalette.accent : .secondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? FeaturePalette.accent : FeaturePalette.text)
                Spacer(minLength: 6)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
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
    let shortcut: String?
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(hovered ? FeaturePalette.text : .secondary)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if let anchorView { onOpen(anchorView) }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                .foregroundStyle((hovered || isActive) ? FeaturePalette.text : .secondary)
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
