import AppKit
import OneBoardCore
import SwiftUI

enum MainMenuPopoverLayout {
    static let size = CGSize(width: 310, height: 336)
}

/// 菜单栏主图标点击弹出的精致浮窗菜单。
struct MainMenuPopoverView: View {
    @ObservedObject private var todos = TodoListViewModel.shared
    @ObservedObject private var gateway = GatewayViewModel.shared
    @ObservedObject private var history = ScreenshotHistoryStore.shared
    @ObservedObject private var recording = ScreenRecordingEngine.shared
    @ObservedObject private var submenu = MenuBarSubmenuCoordinator.shared
    @ObservedObject private var secureInput = SecureInputMonitor.shared
    @ObservedObject private var plugins = FeaturePluginRegistry.shared
    @AppStorage(QuickLaunchModifierPreset.storageKey) private var modifierPresetRaw = QuickLaunchModifierPreset.option.rawValue

    private var modifierSymbol: String {
        (QuickLaunchModifierPreset(rawValue: modifierPresetRaw) ?? .option).symbol
    }

    private var pendingTodoSubtitle: String {
        let count = todos.calendarItems.filter { !$0.isCompleted }.count
        return count > 0 ? L10n.format("%@ 项待办", String(count)) : L10n.tr("快速查看")
    }

    var body: some View {
        VStack(spacing: 0) {
            if secureInput.state.isLocked {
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

            if hasVisibleQuickTile {
                quickGrid
                    .padding(12)

                Divider().opacity(0.45).padding(.horizontal, 12)
            }

            VStack(spacing: 2) {
                if plugins.isEnabled(OneBoardPluginID.finderEnhancements) {
                    SubmenuTriggerRow(
                        title: L10n.tr("在桌面新建文件"),
                        icon: "doc.badge.plus",
                        detail: nil,
                        isActive: submenu.activeLevel2 == .desktopNewFile
                    ) { anchor in
                        MenuBarManager.shared.popupDesktopNewFileMenu(from: anchor)
                    }
                }

                if plugins.isEnabled(OneBoardPluginID.screenshot) || plugins.isEnabled(OneBoardPluginID.screenRecording) {
                    PopoverActionRow(
                        title: L10n.tr("截图历史"),
                        icon: "clock.arrow.circlepath",
                        detail: history.records.isEmpty ? nil : L10n.format("%@ 条", String(history.records.count)),
                        shortcut: QuickLaunchBindings.shortcutLabel(forTool: "screenshotHistory") ?? "\(modifierSymbol)H"
                    ) {
                        MenuBarManager.shared.openScreenshotHistoryFromPopover()
                    }
                    .onHover { if $0 { submenu.closeAll() } }
                }

                if plugins.isEnabled(OneBoardPluginID.launcher), LauncherCoordinator.shared.isCommandPaletteEnabled {
                    PopoverActionRow(
                        title: L10n.tr("快捷搜索"),
                        icon: "magnifyingglass",
                        detail: nil,
                        shortcut: UserDefaults.standard.bool(forKey: LauncherDefaultsKeys.replaceSpotlight) ? "⌘Space" : (QuickLaunchBindings.shortcutLabel(forTool: "commandPalette") ?? "\(modifierSymbol)Space")
                    ) {
                        MenuBarManager.shared.openCommandPaletteFromPopover()
                    }
                    .onHover { if $0 { submenu.closeAll() } }
                }

                if plugins.isEnabled(OneBoardPluginID.launcher), LauncherCoordinator.shared.isLaunchpadEnabled {
                    PopoverActionRow(
                        title: L10n.tr("启动台"),
                        icon: "square.grid.3x3.fill",
                        detail: nil,
                        shortcut: QuickLaunchBindings.shortcutLabel(forTool: "launchpad") ?? "\(modifierSymbol)L"
                    ) {
                        MenuBarManager.shared.openLaunchpadFromPopover()
                    }
                    .onHover { if $0 { submenu.closeAll() } }
                }

                if plugins.isEnabled(OneBoardPluginID.gateway) {
                    PopoverActionRow(
                        title: L10n.tr("网关切换"),
                        icon: "network",
                        detail: gateway.activeProfile?.title,
                        shortcut: QuickLaunchBindings.shortcutLabel(forTool: "gateway") ?? "\(modifierSymbol)G"
                    ) {
                        MenuBarManager.shared.openGatewayFromPopover()
                    }
                    .onHover { if $0 { submenu.closeAll() } }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)

            HStack(spacing: 6) {
                PopoverFooterButton(title: L10n.tr("设置…"), icon: "gearshape", shortcut: "⌘,") {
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
            secureInput.beginObserving(token: "MainMenuPopoverView")
        }
        .onDisappear {
            secureInput.endObserving(token: "MainMenuPopoverView")
        }
        .onHover { hovering in
            if hovering {
                submenu.cancelScheduledClose()
            } else {
                submenu.scheduleClose()
            }
        }
    }

    private var hasVisibleQuickTile: Bool {
        plugins.isEnabled(OneBoardPluginID.clipboard)
            || plugins.isEnabled(OneBoardPluginID.todo)
            || plugins.isEnabled(OneBoardPluginID.textTools)
            || plugins.isEnabled(OneBoardPluginID.networkCapture)
    }

    private var quickGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            if plugins.isEnabled(OneBoardPluginID.clipboard) {
                PopoverQuickTile(
                    title: L10n.tr("剪贴板"),
                    subtitle: L10n.tr("历史与收藏"),
                    icon: "doc.on.clipboard.fill",
                    color: .indigo
                ) {
                    MenuBarManager.shared.openClipboardFromPopover()
                }
            }

            if plugins.isEnabled(OneBoardPluginID.todo) {
                PopoverQuickTile(
                    title: L10n.tr("待办列表"),
                    subtitle: pendingTodoSubtitle,
                    icon: "checklist",
                    color: .green
                ) {
                    MenuBarManager.shared.openTodoFromPopover()
                }
            }

            if plugins.isEnabled(OneBoardPluginID.textTools) {
                PopoverQuickTile(
                    title: L10n.tr("工具箱"),
                    subtitle: L10n.tr("文本与加密"),
                    icon: "curlybraces",
                    color: .gray
                ) {
                    MenuBarManager.shared.openTextToolsFromPopover()
                }
            }

            if plugins.isEnabled(OneBoardPluginID.networkCapture) {
                PopoverQuickTile(
                    title: L10n.tr("网络抓包"),
                    subtitle: L10n.tr("工作台"),
                    icon: "globe",
                    color: .cyan
                ) {
                    MenuBarManager.shared.openNetworkCaptureFromPopover()
                }
            }
        }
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
