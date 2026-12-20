import SwiftUI
import AppKit
import EventKit
import KeyboardShortcuts
import OneBoardCore

// 入口点已移至 App_minimal/main.swift（模块隔离架构）
// 此文件仅保留设置窗口相关类型

public enum SettingsTab: String, CaseIterable, Identifiable {
    case history
    case schedule
    // 兼容旧深链和已保存的 selected_settings_tab；不再出现在侧边栏。
    case general
    case screenshotHistory
    case appSettings
    case appearance
    case authorization
    case hotkeys
    case gateway
    case aiModels
    case aiAccounts
    case intelligence
    case claudeAccounts
    case codexAccounts
    case geminiAccounts
    case deepseekAccounts
    case recognition
    case translation
    case files
    case contextMenu
    case todo
    case calendar
    case mouseScrolling
    case macStatus
    case launcher
    case plugins
    case storage
    case iCloud
    case about

    public var id: String { rawValue }

    /// 旧版本把剪贴板与截图历史拆成两个设置页，读取时统一落到历史记录页。
    static func resolve(_ rawValue: String) -> SettingsTab {
        switch rawValue {
        case "general", "screenshotHistory":
            return .history
        case "todo", "calendar":
            return .schedule
        case "folderPreview":
            return .authorization
        case "iCloud":
            return .storage
        case "contextMenu":
            return .files
        case "mouseScrolling":
            return .launcher
        case "about":
            return .appSettings
        default:
            return SettingsTab(rawValue: rawValue) ?? .history
        }
    }

    var title: String {
        switch self {
        case .appSettings: return L10n.tr("通用")
        case .appearance: return L10n.tr("外观与主题")
        case .history: return L10n.tr("历史记录")
        case .schedule: return L10n.tr("日程")
        case .general: return L10n.tr("剪贴板")
        case .screenshotHistory: return L10n.tr("截图历史")
        case .authorization: return L10n.tr("授权")
        case .hotkeys: return L10n.tr("快捷键")
        case .gateway: return L10n.tr("网关")
        case .aiModels: return L10n.tr("Agent 客户端")
        case .aiAccounts: return L10n.tr("供应商")
        case .intelligence: return L10n.tr("本地知识库")
        case .claudeAccounts: return L10n.tr("Claude Code 账号")
        case .codexAccounts: return L10n.tr("Codex 账号")
        case .geminiAccounts: return L10n.tr("Gemini 账号")
        case .deepseekAccounts: return L10n.tr("DeepSeek 账号")
        case .recognition: return L10n.tr("文字识别")
        case .translation: return L10n.tr("翻译与识图")
        case .files: return L10n.tr("文件与访达")
        case .contextMenu: return L10n.tr("右键菜单")
        case .todo: return L10n.tr("待办")
        case .mouseScrolling: return L10n.tr("鼠标滚动")
        case .calendar: return L10n.tr("日历")
        case .macStatus: return L10n.tr("Mac 状态")
        case .launcher: return L10n.tr("启动与交互")
        case .plugins: return L10n.tr("插件")
        case .storage: return L10n.tr("数据与备份")
        case .iCloud: return L10n.tr("iCloud 备份")
        case .about: return L10n.tr("关于")
        }
    }

    var subtitle: String {
        switch self {
        case .appSettings: return L10n.tr("调整界面语言、开机自启与版本更新。")
        case .appearance: return L10n.tr("自定义配色主题、界面密度、材质与侧边栏布局。")
        case .history: return L10n.tr("统一管理剪贴板、截图与录屏历史的保留周期和容量。")
        case .schedule: return L10n.tr("在一个面板里管理日历、倒数日与待办。")
        case .general: return L10n.tr("管理剪贴板历史容量和自动清理周期。")
        case .screenshotHistory: return L10n.tr("管理截图与录屏历史的保留天数与容量。")
        case .authorization: return L10n.tr("管理系统权限与扩展能力。")
        case .hotkeys: return L10n.tr("让常用操作，始终触手可及。")
        case .gateway: return L10n.tr("查看网络状态，快速切换连接配置。")
        case .aiModels: return L10n.tr("为 ChatGPT、Claude Code、Antigravity 与内置功能选择供应商和模型。")
        case .aiAccounts: return L10n.tr("统一添加并管理各厂商官方账号与 API 供应商，查看实时额度与余额。")
        case .intelligence: return L10n.tr("管理回想记录、本地模型、文件索引范围与隐私黑名单。")
        case .claudeAccounts: return L10n.tr("管理官方登录、切换账号与重新授权。")
        case .codexAccounts: return L10n.tr("统一管理账号、订阅和可用额度。")
        case .geminiAccounts: return L10n.tr("管理 Google 授权、订阅方案和模型额度。")
        case .deepseekAccounts: return L10n.tr("管理 DeepSeek API Key，实时查看账户余额与可用状态。")
        case .recognition: return L10n.tr("选择文字识别服务和默认识别语言。")
        case .translation: return L10n.tr("设置翻译与文字识别的默认语言。")
        case .files: return L10n.tr("管理访达右键菜单、新建文件类型、文件暂存与卸载残留清理。")
        case .contextMenu: return L10n.tr("管理访达右键菜单功能项与新建文件类型。")
        case .todo: return L10n.tr("管理待办提醒、历史保留和面板收起行为。")
        case .mouseScrolling: return L10n.tr("调整鼠标滚轮的平滑效果、方向和步长。")
        case .calendar: return L10n.tr("设置月历的周起始日和菜单栏入口。")
        case .macStatus: return L10n.tr("选择菜单栏显示的图标与实时指标。")
        case .launcher: return L10n.tr("配置快捷搜索、全屏启动台、触控板手势与鼠标滚轮平滑。")
        case .plugins: return L10n.tr("启用或停用内置功能模块，按需精简常驻服务与侧边栏。")
        case .storage: return L10n.tr("查看本机占用，把设置备份到 iCloud。")
        case .iCloud: return L10n.tr("备份 OneBoard 配置，在重装后恢复。")
        case .about: return L10n.tr("一个轻巧、专注的 macOS 效率工具。")
        }
    }

    var systemImage: String {
        switch self {
        case .appSettings: return "slider.horizontal.3"
        case .appearance: return "paintbrush.fill"
        case .history: return "clock.arrow.circlepath"
        case .schedule: return "calendar.badge.clock"
        case .general: return "doc.on.clipboard.fill"
        case .screenshotHistory: return "clock.arrow.circlepath"
        case .authorization: return "lock.shield.fill"
        case .hotkeys: return "keyboard.fill"
        case .gateway: return "network"
        case .aiModels: return "sparkles.rectangle.stack.fill"
        case .aiAccounts: return "square.stack.3d.up.fill"
        case .intelligence: return "books.vertical.fill"
        case .claudeAccounts: return "bubble.left.and.text.bubble.right.fill"
        case .codexAccounts: return "terminal.fill"
        case .geminiAccounts: return "sparkles"
        case .deepseekAccounts: return "creditcard.fill"
        case .recognition: return "text.viewfinder"
        case .translation: return "character.bubble.fill"
        case .files: return "tray.full.fill"
        case .contextMenu: return "contextualmenu.and.cursorarrow"
        case .todo: return "checklist"
        case .mouseScrolling: return "computermouse.fill"
        case .calendar: return "calendar"
        case .macStatus: return "cpu.fill"
        case .launcher: return "square.grid.3x3.fill"
        case .plugins: return "puzzlepiece.extension.fill"
        case .storage: return "externaldrive.badge.icloud"
        case .iCloud: return "icloud.fill"
        case .about: return "info.circle.fill"
        }
    }

    var iconColor: Color {
        switch self {
        case .history: return .indigo
        case .schedule: return .red
        case .general: return .indigo
        case .screenshotHistory: return .blue
        case .recognition: return .blue
        case .translation: return .teal
        case .todo: return .green
        case .calendar: return .red
        case .files: return .orange
        case .contextMenu: return .teal
        case .mouseScrolling: return .blue
        case .macStatus: return .purple
        case .launcher: return .indigo
        case .gateway: return .cyan
        case .aiModels: return .indigo
        case .aiAccounts: return .blue
        case .intelligence: return .purple
        case .codexAccounts: return .green
        case .claudeAccounts: return .orange
        case .geminiAccounts: return .blue
        case .deepseekAccounts: return .cyan
        case .appSettings: return .gray
        case .appearance: return .pink
        case .hotkeys: return .purple
        case .authorization: return .blue
        case .plugins: return .purple
        case .storage: return .blue
        case .iCloud: return .cyan
        case .about: return .gray
        }
    }
}

/// 设置窗口管理器
@MainActor
public final class SettingsWindowManager: NSObject, NSWindowDelegate {
    public static let shared = SettingsWindowManager()

    public var isWindowVisible: Bool { window?.isVisible == true }

    private var window: NSWindow?
    private var auxiliaryObserver: Any?
    private var bringToFrontObserver: Any?
    private var deferredReleaseTask: Task<Void, Never>?

    private override init() {
        super.init()
        auxiliaryObserver = NotificationCenter.default.addObserver(
            forName: .oneBoardWillActivateAuxiliaryWindow,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hideIfInactiveForAuxiliaryWindow()
            }
        }
        bringToFrontObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("OneBoardBringSettingsToFrontIfVisible"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.bringToFrontIfVisible(afterSystemDialog: true)
            }
        }
    }

    /// 快捷键唤起独立浮窗（剪贴板/回想/启动器等）时，收起后台或最小化的设置窗口，避免被 NSApp.activate 一并拉到前台。
    public func hideIfInactiveForAuxiliaryWindow() {
        guard let window else { return }
        if (window.isVisible || window.isMiniaturized) && (!NSApp.isActive || !window.isKeyWindow) {
            window.orderOut(nil)
            syncActivationPolicy(forSettingsVisible: false)
        }
    }

    public func show(selectedTab: SettingsTab = .history) {
        let resolvedTab: SettingsTab
        switch selectedTab {
        case .codexAccounts:
            UserDefaults.standard.set("codex", forKey: "settings.selectedAIAccountPlatform")
            resolvedTab = .aiAccounts
        case .claudeAccounts:
            UserDefaults.standard.set("claude", forKey: "settings.selectedAIAccountPlatform")
            resolvedTab = .aiAccounts
        case .geminiAccounts:
            UserDefaults.standard.set("gemini", forKey: "settings.selectedAIAccountPlatform")
            resolvedTab = .aiAccounts
        case .deepseekAccounts:
            UserDefaults.standard.set("deepseek", forKey: "settings.selectedAIAccountPlatform")
            resolvedTab = .aiAccounts
        default:
            resolvedTab = selectedTab
        }
        show(pageID: resolvedTab.rawValue)
    }

    public func show(pageID: String) {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        syncActivationPolicy(forSettingsVisible: true)
        NSApp.activate(ignoringOtherApps: true)
        UserDefaults.standard.set(pageID, forKey: Constants.UserDefaultsKeys.selectedSettingsTab)

        if let window {
            window.center()
            window.makeKeyAndOrderFront(nil)
            return
        }

        let hostingView = NSHostingView(rootView: SettingsView())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.identifier = NSUserInterfaceItemIdentifier("SettingsWindow")
        window.title = L10n.tr("OneBoard 设置")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 960, height: 680)
        Self.configureDragging(window)
        window.contentView = hostingView
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    static func configureDragging(_ window: NSWindow) {
        window.isMovableByWindowBackground = false
    }

    private func syncActivationPolicy(forSettingsVisible visible: Bool) {
        guard NSApp != nil else { return }
        let target: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        if NSApp.activationPolicy() != target {
            NSApp.setActivationPolicy(target)
        }
    }

    public func bringToFront(afterSystemDialog: Bool = false) {
        // 测试等无 AppKit 运行环境时跳过，避免访问未初始化的 NSApp 崩溃。
        guard NSApp != nil else { return }
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        if let window, window.isVisible {
            syncActivationPolicy(forSettingsVisible: true)
            if !NSApp.isActive || !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    public func bringToFrontIfVisible(afterSystemDialog: Bool = false) {
        guard NSApp != nil, let window, window.isVisible else { return }
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        syncActivationPolicy(forSettingsVisible: true)
        if !NSApp.isActive || !window.isKeyWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        NotificationCenter.default.post(name: Notification.Name("OneBoardSettingsWindowDidHide"), object: nil)
        sender.orderOut(nil)
        syncActivationPolicy(forSettingsVisible: false)
        scheduleDeferredRelease()
        return false
    }

    private func scheduleDeferredRelease() {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.window?.isVisible != true else { return }
            self.window?.delegate = nil
            self.window?.contentView = nil
            self.window = nil
            self.deferredReleaseTask = nil
        }
    }

    public func windowWillClose(_ notification: Notification) {}
}

struct SettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.selectedSettingsTab) private var selectedTabRawValue = SettingsTab.history.rawValue
    @AppStorage(Constants.UserDefaultsKeys.todoShowNotifications) private var todoShowNotifications = true
    @State private var pluginSectionTab: PluginsSectionTab = .installed
    @State private var isEditingSidebar = false
    @State private var isLiveThemeCanvasActive = false
    @State private var liveCanvasSelectedNode: LiveCanvasNode = .sidebar
    @State private var isDraggingSidebarDock = false
    @State private var hoveredDockZone: OneBoardSidebarPosition? = nil
    @State private var liveCanvasSize: CGSize = .zero
    @StateObject private var pluginsToolbarBridge = PluginsToolbarBridge()
    @StateObject private var systemCapabilities = SystemCapabilityViewModel.shared
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    @ObservedObject private var pluginStore = InstalledPluginStore.shared
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @ObservedObject private var layoutStore = SettingsLayoutStore.shared
    @Namespace private var sidebarNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let _ = themeManager.revision
        let descriptors = allPageDescriptors
        let resolvedGroups = layoutStore.resolvedGroups(from: descriptors, includeHidden: isEditingSidebar)
        let activePage = resolveSelectedPage(in: descriptors)
        let layoutTokens = themeManager.resolvedLayout

        HStack(spacing: 0) {
            GeometryReader { canvasGeo in
                ZStack {
                    Group {
                        switch layoutTokens.sidebarPosition {
                        case .left:
                            HStack(spacing: 0) {
                                verticalSidebar(resolvedGroups: resolvedGroups, descriptors: descriptors, width: layoutTokens.sidebarWidth)
                                    .padding(.leading, 18)
                                    .padding(.vertical, 16)
                                mainContentPane(activePage: activePage, descriptors: descriptors)
                                    .padding(.trailing, 10)
                            }
                        case .right:
                            HStack(spacing: 0) {
                                mainContentPane(activePage: activePage, descriptors: descriptors)
                                    .padding(.leading, 10)
                                verticalSidebar(resolvedGroups: resolvedGroups, descriptors: descriptors, width: layoutTokens.sidebarWidth)
                                    .padding(.trailing, 18)
                                    .padding(.vertical, 16)
                            }
                        case .top:
                            VStack(spacing: 0) {
                                topNavigationBar(resolvedGroups: resolvedGroups, descriptors: descriptors, activePage: activePage)
                                    .padding(.horizontal, 18)
                                    .padding(.top, 14)
                                mainContentPane(activePage: activePage, descriptors: descriptors)
                                    .padding(.horizontal, 6)
                            }
                        }
                    }
                    .background(SettingsBackdrop())
                    .overlay {
                        SettingsMascotOverlay(targetPlacement: nil)
                    }

                    if isLiveThemeCanvasActive && liveCanvasSelectedNode == .background {
                        LiveCanvasWindowSelectionOverlay()
                    }

                    if isLiveThemeCanvasActive && isDraggingSidebarDock {
                        liveCanvasDockZonesOverlay(highlighted: hoveredDockZone)
                    }
                }
                .coordinateSpace(name: "LiveCanvasRoot")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: isLiveThemeCanvasActive) { _, active in
                    if !active {
                        isDraggingSidebarDock = false
                        hoveredDockZone = nil
                    }
                }
                .onAppear {
                    liveCanvasSize = canvasGeo.size
                }
                .onChange(of: canvasGeo.size) { _, newSize in
                    liveCanvasSize = newSize
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isLiveThemeCanvasActive {
                LiveThemeCanvasDockView(
                    allPageDescriptors: descriptors,
                    selectedNode: $liveCanvasSelectedNode
                ) {
                    isLiveThemeCanvasActive = false
                    isDraggingSidebarDock = false
                    hoveredDockZone = nil
                    NotificationCenter.default.post(
                        name: .oneBoardLiveThemeCanvasToggle,
                        object: nil,
                        userInfo: ["enabled": false]
                    )
                }
            }
        }
        .frame(minWidth: isLiveThemeCanvasActive ? 1140 : 960, minHeight: 680)
        .fontDesign(themeManager.resolvedStyle.fontDesign.swiftUIDesign)
        .foregroundStyle(SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
        .environment(\.locale, Locale(identifier: L10n.language))
        .tint(SettingsPalette.accent)
        .onReceive(NotificationCenter.default.publisher(for: .oneBoardLiveThemeCanvasToggle)) { notification in
            let next = (notification.userInfo?["enabled"] as? Bool) ?? !isLiveThemeCanvasActive
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                isLiveThemeCanvasActive = next
            }
        }
        .onAppear {
            systemCapabilities.refresh()
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.gateway, action: "refreshHelperStatus")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in systemCapabilities.scheduleDebouncedRefresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in systemCapabilities.scheduleDebouncedRefresh() }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in systemCapabilities.scheduleDebouncedRefresh() }
        .onReceive(NotificationCenter.default.publisher(for: .permissionFlowCompleted)) { _ in systemCapabilities.scheduleDebouncedRefresh() }
        .onReceive(NotificationCenter.default.publisher(for: .systemCapabilityStatusDidChange)) { _ in
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.gateway, action: "refreshHelperStatus")
        }
        .onReceive(NotificationCenter.default.publisher(for: .oneBoardPluginsDidChange)) { _ in
            systemCapabilities.scheduleDebouncedRefresh()
        }
        .onChange(of: selectedTabRawValue) { _, _ in
            pluginsToolbarBridge.dismissAllSheets()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("OneBoardSettingsWindowDidHide"))) { _ in
            pluginsToolbarBridge.dismissAllSheets()
        }
    }

    @ViewBuilder
    private func verticalSidebar(
        resolvedGroups: [ResolvedSettingsGroup],
        descriptors: [SettingsPageDescriptor],
        width: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceSidebarBrand()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(resolvedGroups) { group in
                        navigationGroup(group, allDescriptors: descriptors)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .hideAppKitScrollIndicators()

            Divider().opacity(0.45).padding(.top, 6)

            sidebarOrganizeBar
                .padding(.horizontal, 6)
                .padding(.top, 8)
        }
        .padding(14)
        .padding(.top, 10)
        .frame(width: CGFloat(width))
        .sidebarSurfaceStyle()
        .overlay {
            SettingsMascotOverlay(targetPlacement: .sidebarBottom)
        }
        .overlay {
            if isLiveThemeCanvasActive && liveCanvasSelectedNode == .sidebar {
                LiveCanvasSidebarSelectionOverlay(
                    sidebarPosition: themeManager.resolvedLayout.sidebarPosition,
                    width: width,
                    onWidthChange: { nextWidth in
                        if var draft = themeManager.draftTheme {
                            draft.layout.sidebarWidth = nextWidth
                            themeManager.updateDraft(draft)
                        }
                    },
                    onDragDockChanged: { location in
                        isDraggingSidebarDock = true
                        hoveredDockZone = resolvedDockZone(for: location)
                    },
                    onDragDockEnded: { location in
                        let target = resolvedDockZone(for: location)
                        if let target, var draft = themeManager.draftTheme {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                                draft.layout.sidebarPosition = target
                                themeManager.updateDraft(draft)
                            }
                        }
                        isDraggingSidebarDock = false
                        hoveredDockZone = nil
                    },
                    onSelectSidebar: {
                        liveCanvasSelectedNode = .sidebar
                    }
                )
            }
        }
        .onTapGesture {
            if isLiveThemeCanvasActive {
                liveCanvasSelectedNode = .sidebar
            }
        }
    }

    private func resolvedDockZone(for point: CGPoint) -> OneBoardSidebarPosition? {
        let size = liveCanvasSize
        guard size.width > 0, size.height > 0 else { return nil }
        if point.y < 110 {
            return .top
        }
        if point.x < size.width * 0.35 {
            return .left
        }
        if point.x > size.width * 0.65 {
            return .right
        }
        return nil
    }

    @ViewBuilder
    private func liveCanvasDockZonesOverlay(highlighted: OneBoardSidebarPosition?) -> some View {
        let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)
        ZStack {
            VStack {
                dockZoneBadge(
                    title: L10n.tr("松手切换为顶部导航栏"),
                    symbol: "dock.rectangle",
                    active: highlighted == .top,
                    figmaBlue: figmaBlue
                )
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .padding(.horizontal, 180)
                .padding(.top, 16)
                Spacer()
            }

            HStack {
                dockZoneBadge(
                    title: L10n.tr("左侧栏"),
                    symbol: "sidebar.left",
                    active: highlighted == .left,
                    figmaBlue: figmaBlue,
                    vertical: true
                )
                .frame(width: 110)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 84)
                .padding(.leading, 18)

                Spacer()

                dockZoneBadge(
                    title: L10n.tr("右侧栏"),
                    symbol: "sidebar.right",
                    active: highlighted == .right,
                    figmaBlue: figmaBlue,
                    vertical: true
                )
                .frame(width: 110)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 84)
                .padding(.trailing, 18)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func dockZoneBadge(
        title: String,
        symbol: String,
        active: Bool,
        figmaBlue: Color,
        vertical: Bool = false
    ) -> some View {
        Group {
            if vertical {
                VStack(spacing: 6) {
                    Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                    Text(title).font(.system(size: 11.5, weight: .semibold))
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                    Text(title).font(.system(size: 12, weight: .semibold))
                }
            }
        }
        .foregroundStyle(active ? Color.white : figmaBlue)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            (active ? figmaBlue.opacity(0.82) : figmaBlue.opacity(0.10)),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(figmaBlue, style: active ? StrokeStyle(lineWidth: 2) : StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        )
    }

    @ViewBuilder
    private func topNavigationBar(
        resolvedGroups: [ResolvedSettingsGroup],
        descriptors: [SettingsPageDescriptor],
        activePage: SettingsPageDescriptor
    ) -> some View {
        HStack(spacing: 10) {
            OneBoardCustomIconView(
                targetID: "app.brand",
                defaultSymbol: "square.stack.3d.up.fill",
                defaultColor: SettingsPalette.accent,
                size: 28
            )
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(resolvedGroups) { group in
                        ForEach(group.pages) { page in
                            let selected = page.id == activePage.id
                            Button {
                                openSettingsPage(page, duration: 0.25)
                            } label: {
                                HStack(spacing: 5) {
                                    OneBoardCustomIconView(
                                        targetID: page.id,
                                        defaultSymbol: page.systemImage,
                                        defaultColor: Self.resolvedIconColor(page.iconColorName),
                                        size: 16
                                    )
                                    Text(page.title)
                                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? SettingsPalette.accent.opacity(0.14) : SettingsPalette.hover.opacity(0.45),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .foregroundStyle(selected ? SettingsPalette.accent : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .hideAppKitScrollIndicators()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .sidebarSurfaceStyle()
        .overlay {
            if isLiveThemeCanvasActive && liveCanvasSelectedNode == .sidebar {
                LiveCanvasTopBarSelectionOverlay(
                    onDragDockChanged: { location in
                        isDraggingSidebarDock = true
                        hoveredDockZone = resolvedDockZone(for: location)
                    },
                    onDragDockEnded: { location in
                        let target = resolvedDockZone(for: location)
                        if let target, var draft = themeManager.draftTheme {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                                draft.layout.sidebarPosition = target
                                themeManager.updateDraft(draft)
                            }
                        }
                        isDraggingSidebarDock = false
                        hoveredDockZone = nil
                    },
                    onSelectSidebar: {
                        liveCanvasSelectedNode = .sidebar
                    }
                )
            }
        }
        .onTapGesture {
            if isLiveThemeCanvasActive {
                liveCanvasSelectedNode = .sidebar
            }
        }
    }

    private var sidebarMutedTextColor: Color {
        let sidebar = themeManager.effectiveTheme.sidebar
        if sidebar.useIndependentStyle,
           let hex = colorScheme == .dark ? sidebar.darkTextHex : sidebar.lightTextHex,
           !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .white)).opacity(0.72)
        }
        return SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme)
    }

    private var sidebarOrganizeBar: some View {
        HStack(spacing: 6) {
            if isEditingSidebar {
                Button(L10n.tr("恢复默认")) {
                    layoutStore.resetToDefault()
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(sidebarMutedTextColor)
                .buttonStyle(.plain)

                Spacer()

                Button(L10n.tr("完成")) {
                    isEditingSidebar = false
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .controlSize(.small)
            } else {
                Button {
                    isEditingSidebar = true
                } label: {
                    Label(L10n.tr("整理"), systemImage: "line.3.horizontal.decrease")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(sidebarMutedTextColor)
                }
                .buttonStyle(.plain)
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func mainContentPane(
        activePage: SettingsPageDescriptor,
        descriptors: [SettingsPageDescriptor]
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                SettingsBadgeIcon(
                    symbol: activePage.systemImage,
                    color: Self.resolvedIconColor(activePage.iconColorName),
                    size: 28,
                    targetID: activePage.id
                )
                Text(activePage.title)
                    .font(.system(size: 24, weight: .semibold))
                Spacer()
                if activePage.id == SettingsTab.plugins.rawValue {
                    HStack(spacing: 8) {
                        SettingsSegmentedPicker(
                            selection: $pluginSectionTab,
                            options: PluginsSectionTab.primaryTabs.map { SettingsPickerOption($0, $0.title) },
                            compact: true
                        )
                        Menu {
                            Button(L10n.tr("刷新当前源")) {
                                pluginsToolbarBridge.triggerRefresh()
                            }
                            Button(L10n.tr("管理市场源…")) {
                                pluginsToolbarBridge.showSourcesSheet = true
                            }
                            Button(L10n.tr("导入三方插件…")) {
                                pluginsToolbarBridge.showAddThirdPartySheet = true
                            }
                            Divider()
                            Button(L10n.tr("开发者工具")) {
                                pluginsToolbarBridge.showDeveloperSheet = true
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .background(Color.primary.opacity(0.05), in: Circle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(L10n.tr("更多选项与开发者工具"))
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)
            .padding(.bottom, 16)

            if pluginStore.starterSeedingActive || pluginStore.starterSeedingError != nil {
                HStack(spacing: 8) {
                    if pluginStore.starterSeedingActive {
                        ProgressView().controlSize(.small)
                        Text(L10n.format(
                            "正在安装基础插件（%@/%@）…",
                            String(pluginStore.starterSeedingCompleted),
                            String(pluginStore.starterSeedingTotal)
                        ))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Text(L10n.tr("部分基础插件安装失败，请检查网络后重试"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !pluginStore.starterSeedingActive && pluginStore.starterSeedingError != nil {
                        Button(L10n.tr("重试")) {
                            pluginStore.seedDefaultStarterPluginsIfNeeded(forceRetry: true)
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)

                        Button {
                            pluginStore.dismissStarterSeedingError()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .featureCardStyle()
                .padding(.horizontal, 28)
                .padding(.bottom, 10)
            }

            pageContent(for: activePage, allDescriptors: descriptors)
                .id(activePage.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay {
                    if isLiveThemeCanvasActive && liveCanvasSelectedNode == .card {
                        LiveCanvasCardSelectionOverlay(
                            cardStyle: themeManager.resolvedStyle.cardStyle,
                            cornerStyle: themeManager.resolvedStyle.cornerStyle,
                            contentLayout: themeManager.resolvedLayout.contentLayout,
                            onChangeCardStyle: { style in
                                if var draft = themeManager.draftTheme {
                                    draft.style.cardStyle = style
                                    themeManager.updateDraft(draft)
                                }
                            },
                            onChangeContentLayout: { layout in
                                if var draft = themeManager.draftTheme {
                                    draft.layout.contentLayout = layout
                                    themeManager.updateDraft(draft)
                                }
                            }
                        )
                    }
                }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isLiveThemeCanvasActive && liveCanvasSelectedNode != .card {
                liveCanvasSelectedNode = .card
            }
        }
    }

    private static let coreLockedBuiltinTabs: Set<SettingsTab> = [.appSettings, .plugins]

    private static let managerPageID = "appUninstaller.manager"

    private func openSettingsPage(_ page: SettingsPageDescriptor, duration: Double) {
        withAnimation(reduceMotion ? nil : .spring(response: duration, dampingFraction: 0.85)) {
            selectedTabRawValue = page.id
        }
    }

    private var allPageDescriptors: [SettingsPageDescriptor] {
        let builtinSpec: [(SettingsGroupID, [SettingsTab])] = [
            (.dailyTools, [.history, .translation, .schedule, .files]),
            (.system, [.launcher, .macStatus, .gateway]),
            (.aiHub, [.aiModels, .aiAccounts, .intelligence]),
            (.app, [.appSettings, .hotkeys, .authorization, .plugins, .storage]),
        ]
        var list: [SettingsPageDescriptor] = []
        for (group, tabs) in builtinSpec {
            for tab in tabs where isTabVisible(tab) {
                list.append(SettingsPageDescriptor(
                    id: tab.rawValue,
                    title: tab.title,
                    subtitle: tab.subtitle,
                    systemImage: tab.systemImage,
                    iconColorName: Self.colorName(for: tab),
                    defaultGroup: group,
                    isCoreLocked: Self.coreLockedBuiltinTabs.contains(tab),
                    source: .builtin(tab.rawValue)
                ))
            }
        }
        if pluginRegistry.isActive(OneBoardPluginID.appUninstaller) {
            list.append(SettingsPageDescriptor(
                id: Self.managerPageID, title: L10n.tr("应用管理"),
                systemImage: "square.grid.2x2.fill", iconColorName: "teal", defaultGroup: .dailyTools,
                source: .nativePlugin(pluginID: OneBoardPluginID.appUninstaller, slot: "settings.appUninstaller")
            ))
        }
        for entry in pluginStore.activePluginSettingsPages() {
            let page = entry.page
            let pageID = SettingsPageDescriptor.pluginPageID(pluginID: entry.pluginID, pageID: page.id)
            let source: SettingsPageSource
            if entry.kind == .nativeBundle, let slot = page.slot, !slot.isEmpty {
                source = .nativePlugin(pluginID: entry.pluginID, slot: slot)
            } else {
                source = .jsSchemaPlugin(pluginID: entry.pluginID, page: page)
            }
            list.append(SettingsPageDescriptor(
                id: pageID,
                title: page.title,
                subtitle: page.subtitle ?? "",
                systemImage: page.icon ?? "puzzlepiece.extension.fill",
                iconColorName: page.iconColor ?? "purple",
                defaultGroup: SettingsGroupID.resolve(page.group),
                isCoreLocked: false,
                source: source
            ))
        }
        return list
    }

    private func resolveSelectedPage(in descriptors: [SettingsPageDescriptor]) -> SettingsPageDescriptor {
        if let direct = descriptors.first(where: { $0.id == selectedTabRawValue }),
           direct.isCoreLocked || !layoutStore.isHidden(direct.id) {
            return direct
        }
        let resolvedBuiltin = SettingsTab.resolve(selectedTabRawValue)
        if let mapped = descriptors.first(where: { $0.id == resolvedBuiltin.rawValue }),
           mapped.isCoreLocked || !layoutStore.isHidden(mapped.id) {
            return mapped
        }
        if let pluginsPage = descriptors.first(where: { $0.id == SettingsTab.plugins.rawValue }) {
            return pluginsPage
        }
        return descriptors.first ?? SettingsPageDescriptor(
            id: SettingsTab.plugins.rawValue,
            title: SettingsTab.plugins.title,
            subtitle: SettingsTab.plugins.subtitle,
            systemImage: SettingsTab.plugins.systemImage,
            iconColorName: "purple",
            defaultGroup: .app,
            isCoreLocked: true,
            source: .builtin(SettingsTab.plugins.rawValue)
        )
    }

    private static func colorName(for tab: SettingsTab) -> String {
        switch tab {
        case .history, .general, .launcher, .aiModels: return "indigo"
        case .schedule, .calendar: return "red"
        case .screenshotHistory, .recognition, .aiAccounts, .geminiAccounts, .authorization, .storage, .mouseScrolling: return "blue"
        case .translation, .contextMenu: return "teal"
        case .todo, .codexAccounts: return "green"
        case .files, .claudeAccounts: return "orange"
        case .macStatus, .intelligence, .hotkeys, .plugins: return "purple"
        case .gateway, .deepseekAccounts, .iCloud: return "cyan"
        case .appearance: return "pink"
        case .appSettings, .about: return "gray"
        }
    }

    private static func resolvedIconColor(_ name: String) -> Color {
        switch name.lowercased() {
        case "indigo": return .indigo
        case "red": return .red
        case "blue": return .blue
        case "teal": return .teal
        case "green": return .green
        case "orange": return .orange
        case "purple": return .purple
        case "cyan": return .cyan
        case "pink": return .pink
        case "gray": return .gray
        default:
            if name.hasPrefix("#") {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: name, fallback: .systemPurple))
            }
            return .purple
        }
    }

    private func isTabVisible(_ tab: SettingsTab) -> Bool {
        switch tab {
        case .history, .general, .screenshotHistory:
            return pluginRegistry.isActive(OneBoardPluginID.clipboard)
                || pluginRegistry.isActive(OneBoardPluginID.screenshot)
                || pluginRegistry.isActive(OneBoardPluginID.screenRecording)
        case .translation, .recognition:
            return pluginRegistry.isActive(OneBoardPluginID.ocr)
                || pluginRegistry.isActive(OneBoardPluginID.translation)
        case .schedule, .todo, .calendar:
            return pluginRegistry.isActive(OneBoardPluginID.todo)
                || pluginRegistry.isActive(OneBoardPluginID.calendar)
        case .files, .contextMenu:
            return pluginRegistry.isActive(OneBoardPluginID.fileStaging)
                || pluginRegistry.isActive(OneBoardPluginID.finderEnhancements)
                || pluginRegistry.isActive(OneBoardPluginID.appUninstaller)
        case .launcher, .mouseScrolling:
            return pluginRegistry.isActive(OneBoardPluginID.launcher)
                || pluginRegistry.isActive(OneBoardPluginID.mouseScrolling)
        case .macStatus:
            return pluginRegistry.isActive(OneBoardPluginID.systemStatus)
        case .gateway:
            return pluginRegistry.isActive(OneBoardPluginID.gateway)
        case .aiModels:
            return pluginRegistry.isActive(OneBoardPluginID.aiModels)
        case .aiAccounts, .codexAccounts, .claudeAccounts, .geminiAccounts, .deepseekAccounts:
            return pluginRegistry.isActive(OneBoardPluginID.aiAccounts)
        case .intelligence:
            return pluginRegistry.isActive(OneBoardPluginID.localIntelligence)
        case .authorization:
            return !pluginRegistry.activeSystemPermissions().isEmpty
        case .appSettings, .appearance, .hotkeys, .plugins, .storage, .iCloud, .about:
            return true
        }
    }

    @ViewBuilder
    private func navigationGroup(_ group: ResolvedSettingsGroup, allDescriptors: [SettingsPageDescriptor]) -> some View {
        let useMonochrome = themeManager.resolvedStyle.sidebarIconStyle == .monochrome
        let resolvedSelectedID = resolveSelectedPage(in: allDescriptors).id
        VStack(alignment: .leading, spacing: 3) {
            Text(group.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(sidebarMutedTextColor)
                .padding(.horizontal, 13)
                .padding(.top, 10)
                .padding(.bottom, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dropDestination(for: String.self) { items, _ in
                    guard isEditingSidebar, let draggedID = items.first else { return false }
                    layoutStore.movePage(draggedID, toGroup: group.id, before: nil, allDescriptors: allDescriptors)
                    return true
                }

            ForEach(group.pages) { page in
                if isEditingSidebar {
                    let isHidden = layoutStore.isHidden(page.id)
                    HStack(spacing: 6) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                        Image(systemName: page.systemImage)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(useMonochrome ? Color.secondary : Self.resolvedIconColor(page.iconColorName))
                            .frame(width: 16)
                        Text(page.title)
                            .font(.system(size: 12.5))
                            .foregroundStyle(isHidden ? .tertiary : .primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if page.isCoreLocked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                                .help(L10n.tr("核心页面不可隐藏"))
                        } else {
                            Button {
                                layoutStore.setHidden(!isHidden, for: page.id, isCoreLocked: false)
                            } label: {
                                Image(systemName: isHidden ? "eye.slash" : "eye")
                                    .font(.system(size: 11))
                                    .foregroundStyle(isHidden ? Color.secondary : SettingsPalette.accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        SettingsPalette.hover.opacity(page.id == resolvedSelectedID ? 0.9 : 0.45),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .draggable(page.id)
                    .dropDestination(for: String.self) { items, _ in
                        guard let draggedID = items.first, draggedID != page.id else { return false }
                        layoutStore.movePage(draggedID, toGroup: group.id, before: page.id, allDescriptors: allDescriptors)
                        return true
                    }
                } else {
                    WorkspaceNavigationItem(
                        title: page.title,
                        icon: page.systemImage,
                        iconColor: Self.resolvedIconColor(page.iconColorName),
                        targetID: page.id,
                        selected: page.id == resolvedSelectedID,
                        namespace: sidebarNamespace
                    ) {
                        openSettingsPage(page, duration: 0.28)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func pageContent(for page: SettingsPageDescriptor, allDescriptors: [SettingsPageDescriptor]) -> some View {
        switch page.source {
        case .nativePlugin(let pluginID, let slot):
            PluginSlotHostView(pluginID: pluginID, slot: slot, fillsViewport: true)
        case .jsSchemaPlugin(let pluginID, let pageManifest):
            PluginSchemaSettingsView(pluginID: pluginID, page: pageManifest)
        case .builtin(let rawTab):
            builtinSettingsContent(for: SettingsTab.resolve(rawTab), allDescriptors: allDescriptors)
        }
    }

    @ViewBuilder
    private func builtinSettingsContent(for tab: SettingsTab, allDescriptors: [SettingsPageDescriptor]) -> some View {
        switch tab {
        case .appSettings, .about, .appearance:
            AppPreferencesView()
        case .history, .general, .screenshotHistory:
            HistorySettingsView()
        case .schedule, .todo, .calendar:
            ScheduleSettingsView()
        case .authorization:
            authorizationSettings
        case .hotkeys:
            hotkeySettings
        case .gateway:
            PluginSlotHostView(pluginID: OneBoardPluginID.gateway, slot: "settings.gateway", fillsViewport: true)
        case .aiModels:
            PluginSlotHostView(pluginID: OneBoardPluginID.aiHub, slot: "settings.aiModels", fillsViewport: true)
        case .aiAccounts, .codexAccounts, .claudeAccounts, .geminiAccounts, .deepseekAccounts:
            PluginSlotHostView(pluginID: OneBoardPluginID.aiHub, slot: "settings.aiAccounts", fillsViewport: true)
        case .intelligence:
            PluginSlotHostView(pluginID: OneBoardPluginID.localIntelligence, slot: "settings.intelligence", fillsViewport: true)
        case .recognition, .translation:
            PluginSlotHostView(pluginID: OneBoardPluginID.screenshot, slot: "settings.translation", fillsViewport: true)
        case .files, .contextMenu:
            FileSettingsView()
        case .macStatus:
            PluginSlotHostView(pluginID: OneBoardPluginID.systemStatus, slot: "settings.macStatus", fillsViewport: true)
        case .launcher, .mouseScrolling:
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if pluginRegistry.isActive(OneBoardPluginID.launcher) {
                        PluginSlotHostView(pluginID: OneBoardPluginID.launcher, slot: "settings.launcher")
                    }
                    if pluginRegistry.isActive(OneBoardPluginID.mouseScrolling) {
                        PluginSlotHostView(pluginID: OneBoardPluginID.mouseScrolling, slot: "launcher.mouseScrolling")
                    }
                }
                .padding(.horizontal, InterfaceMetrics.pageInset)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .hideAppKitScrollIndicators()
        case .plugins:
            BuiltinPluginsSettingsView(selectedSection: $pluginSectionTab, toolbarBridge: pluginsToolbarBridge)
        case .storage:
            StorageManagementSettingsView()
        case .iCloud:
            // 旧深链（iCloud 同步）已并入“数据与备份”，保留分支只做兼容跳转。
            StorageManagementSettingsView()
        }
    }

    private var authorizationSettings: some View {
        let activePermissions = pluginRegistry.activeSystemPermissions()
        let privacyPermissions = activePermissions.filter { $0.kind.isPrivacyPermission }
        let systemCapPermissions = activePermissions.filter { !$0.kind.isPrivacyPermission }

        return SettingsForm {
            if activePermissions.isEmpty {
                Section {
                    Text(L10n.tr("当前已启用的插件无需额外系统权限。"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }
            }

            if !privacyPermissions.isEmpty {
                Section {
                    ForEach(privacyPermissions) { item in
                        dynamicPrivacyPermissionRow(item)
                    }
                } header: { Text(L10n.tr("隐私权限")) }
            }

            if !systemCapPermissions.isEmpty {
                Section {
                    ForEach(systemCapPermissions) { item in
                        dynamicSystemCapabilityRow(item)
                    }
                    if let error = systemCapabilities.errorMessage {
                        HStack(spacing: 6) {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                            Spacer()
                            Button {
                                systemCapabilities.errorMessage = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .task(id: error) {
                            try? await Task.sleep(for: .seconds(4))
                            if systemCapabilities.errorMessage == error {
                                systemCapabilities.errorMessage = nil
                            }
                        }
                    }
                } header: { Text(L10n.tr("系统能力")) }
            }
        }
        .onAppear { systemCapabilities.errorMessage = nil }
        .onDisappear { systemCapabilities.errorMessage = nil }
    }

    @ViewBuilder
    private func dynamicPrivacyPermissionRow(_ item: AggregatedSystemPermission) -> some View {
        let summary = item.consumerSummary
        switch item.kind {
        case .accessibility:
            permissionRow(title: L10n.tr("辅助功能"), icon: "accessibility", iconColor: .blue, description: summary, isGranted: systemCapabilities.accessibilityGranted, isRequesting: systemCapabilities.permissionRequestingKind == .accessibility, onRequest: { systemCapabilities.setAccessibilityEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .accessibility) })
        case .screenRecording:
            permissionRow(title: L10n.tr("屏幕录制"), icon: "record.circle", iconColor: .indigo, description: summary, isGranted: systemCapabilities.screenRecordingGranted, isRequesting: systemCapabilities.permissionRequestingKind == .screenRecording, onRequest: { systemCapabilities.setScreenRecordingEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .screenRecording) })
        case .notifications:
            permissionRow(title: L10n.tr("通知"), icon: "bell.fill", iconColor: .red, description: summary, isGranted: systemCapabilities.notificationGranted, isRequesting: systemCapabilities.permissionRequestingKind == .notifications, onRequest: { todoShowNotifications = true; systemCapabilities.setNotificationEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .notifications) })
        case .calendar:
            permissionRow(title: L10n.tr("日历"), icon: "calendar", iconColor: .red, description: summary, isGranted: systemCapabilities.calendarGranted, isRequesting: systemCapabilities.permissionRequestingKind == .calendar, onRequest: { systemCapabilities.setCalendarEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .calendar) })
        case .location:
            WeatherLocationAuthorizationRow()
        case .reminders:
            permissionRow(title: L10n.tr("提醒事项"), icon: "checklist", iconColor: .orange, description: summary, isGranted: systemCapabilities.remindersGranted, isRequesting: systemCapabilities.permissionRequestingKind == .reminders, onRequest: { systemCapabilities.setRemindersEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .reminders) })
        case .fullDiskAccess:
            permissionRow(title: L10n.tr("完全磁盘访问权限"), icon: "internaldrive", iconColor: .gray, description: summary, isGranted: systemCapabilities.fullDiskAccessGranted, isRequesting: false, onRequest: { PermissionManager.shared.openFullDiskAccessSettings() }, onRevoke: { PermissionManager.shared.openFullDiskAccessSettings() })
        case .automation:
            automationPermissionRow(detail: summary)
        case .gatewayHelper, .uninstallerHelper, .finderExtension, .folderPreview, .appManagement:
            EmptyView()
        }
    }

    @ViewBuilder
    private func dynamicSystemCapabilityRow(_ item: AggregatedSystemPermission) -> some View {
        let summary = item.consumerSummary
        switch item.kind {
        case .gatewayHelper:
            capabilityRow(
                title: L10n.tr("网关安全 Helper"),
                iconColor: .cyan,
                description: summary,
                isGranted: systemCapabilities.gatewayHelperInstalled,
                operation: systemCapabilities.gatewayHelperOperation,
                onEnable: { systemCapabilities.setGatewayHelperEnabled(true) },
                onDisable: { systemCapabilities.setGatewayHelperEnabled(false) }
            )
        case .uninstallerHelper:
            capabilityRow(
                title: L10n.tr("应用清理 Helper"),
                iconColor: .teal,
                description: summary,
                isGranted: systemCapabilities.uninstallerHelperInstalled,
                operation: systemCapabilities.uninstallerHelperOperation,
                onEnable: { systemCapabilities.setUninstallerHelperEnabled(true) },
                onDisable: { systemCapabilities.setUninstallerHelperEnabled(false) }
            )
        case .finderExtension:
            finderExtensionRow(detail: summary)
        case .folderPreview:
            FolderPreviewAuthorizationRow()
        case .appManagement:
            appManagementRow(detail: summary)
        case .accessibility, .screenRecording, .notifications, .calendar, .location, .reminders, .fullDiskAccess, .automation:
            EmptyView()
        }
    }

    private func appManagementRow(detail: String) -> some View {
        let capability = OneBoardSystemManagedCapability.appManagement
        return AuthorizationRow(
            title: capability.title,
            icon: capability.icon,
            iconColor: .orange,
            detail: detail,
            status: "按需授权",
            connected: false
        ) {
            Button(L10n.tr("管理")) {
                PermissionManager.shared.openSystemCapability(capability)
            }
            .buttonStyle(SettingsActionStyle())
        }
    }

    private func finderExtensionRow(detail: String) -> some View {
        let capability = OneBoardSystemManagedCapability.finderExtension
        let enabled = systemCapabilities.finderExtensionEnabled
        return AuthorizationRow(
            title: capability.title,
            icon: capability.icon,
            iconColor: .blue,
            detail: detail,
            status: enabled ? "已启用" : "未启用",
            connected: enabled
        ) {
            Button(L10n.tr(enabled ? "管理" : "开启")) {
                PermissionManager.shared.openSystemCapability(capability)
            }
            .buttonStyle(SettingsActionStyle(prominent: !enabled))
        }
    }

    private func automationPermissionRow(detail: String) -> some View {
        let isGranted = !systemCapabilities.browserAutomationGrantedNames.isEmpty
        let status = isGranted ? "已授权" : (systemCapabilities.browserAutomationHasDenied ? "已拒绝" : "按需授权")
        return AuthorizationRow(
            title: L10n.tr("自动化"),
            icon: "gearshape.2",
            iconColor: .teal,
            detail: detail,
            status: status,
            connected: isGranted
        ) {
            Button(L10n.tr("管理")) {
                PermissionManager.shared.openAutomationSettings()
            }
            .buttonStyle(SettingsActionStyle())
        }
    }

    /// 按钮式权限行：状态 + 操作 分离
    private func permissionRow(title: String, icon: String, iconColor: Color? = nil, description: String, isGranted: Bool, isRequesting: Bool, onRequest: @escaping () -> Void, onRevoke: @escaping () -> Void) -> some View {
        AuthorizationRow(title: title, icon: icon, iconColor: iconColor, detail: description,
                         status: isGranted ? "已授权" : isRequesting ? "等待授权" : "未授权", connected: isGranted) {
            Button(L10n.tr(isGranted ? "管理" : "开启")) { isGranted ? onRevoke() : onRequest() }
                .buttonStyle(SettingsActionStyle(prominent: !isGranted)).disabled(isRequesting)
        }
    }

    /// 系统能力行
    private func capabilityRow(
        title: String,
        iconColor: Color? = nil,
        description: String,
        isGranted: Bool,
        operation: GatewayHelperOperation? = nil,
        onEnable: @escaping () -> Void,
        onDisable: @escaping () -> Void
    ) -> some View {
        let statusText: String = switch operation {
        case .installing: "安装中"
        case .uninstalling: "卸载中"
        case nil: isGranted ? "已安装" : "未安装"
        }
        let buttonTitle: String = switch operation {
        case .installing: "安装中"
        case .uninstalling: "卸载中"
        case nil: isGranted ? "卸载" : "安装"
        }
        return AuthorizationRow(
            title: title,
            icon: "network",
            iconColor: iconColor,
            detail: description,
            status: statusText,
            connected: isGranted
        ) {
            Button(L10n.tr(buttonTitle)) {
                isGranted ? onDisable() : onEnable()
            }
            .buttonStyle(SettingsActionStyle(prominent: !isGranted && operation == nil))
            .disabled(operation != nil)
        }
    }

    private var hotkeySettings: some View {
        SettingsForm {
            Section { QuickLaunchSettingsView() }
        }
    }

}


@MainActor
private struct WeatherLocationAuthorizationRow: View {
    @ObservedObject private var location = LocationAuthorization.shared

    var body: some View {
        AuthorizationRow(title: "定位服务", icon: "location.fill", iconColor: .blue,
                         detail: "日历天气 · 自动识别所在城市",
                         status: location.granted ? "已授权" : location.canRequest ? "未请求" : "未授权",
                         connected: location.granted) {
            Button(location.canRequest ? L10n.tr("申请授权") : L10n.tr("管理")) {
                location.requestOrManage()
            }.buttonStyle(SettingsActionStyle(prominent: !location.granted))
        }
    }
}
