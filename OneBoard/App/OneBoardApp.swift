import SwiftUI
import AppKit
import KeyboardShortcuts

// 入口点已移至 App_minimal/main.swift（模块隔离架构）
// 此文件仅保留设置窗口相关类型

public enum SettingsTab: String, CaseIterable, Identifiable {
    case history
    case schedule
    // 兼容旧深链和已保存的 selected_settings_tab；不再出现在侧边栏。
    case general
    case screenshotHistory
    case appSettings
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
    case todo
    case calendar
    case mouseScrolling
    case macStatus
    case launcher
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
        default:
            return SettingsTab(rawValue: rawValue) ?? .history
        }
    }

    var title: String {
        switch self {
        case .appSettings: return L10n.tr("App 设置")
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
        case .files: return L10n.tr("文件与 Finder")
        case .todo: return L10n.tr("待办")
        case .mouseScrolling: return L10n.tr("鼠标滚动")
        case .calendar: return L10n.tr("日历")
        case .macStatus: return L10n.tr("Mac 状态")
        case .launcher: return L10n.tr("启动器")
        case .storage: return L10n.tr("数据与备份")
        case .iCloud: return L10n.tr("iCloud 备份")
        case .about: return L10n.tr("关于")
        }
    }

    var subtitle: String {
        switch self {
        case .appSettings: return L10n.tr("调整外观与界面语言。")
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
        case .files: return L10n.tr("暂存常用文件，配置 Finder 右键新建类型。")
        case .todo: return L10n.tr("管理待办提醒、历史保留和面板收起行为。")
        case .mouseScrolling: return L10n.tr("调整鼠标滚轮的平滑效果、方向和步长。")
        case .calendar: return L10n.tr("设置月历的周起始日和菜单栏入口。")
        case .macStatus: return L10n.tr("选择菜单栏显示的图标与实时指标。")
        case .launcher: return L10n.tr("配置快捷搜索、全屏启动台与触控板捏合手势。")
        case .storage: return L10n.tr("查看本机占用，把设置备份到 iCloud。")
        case .iCloud: return L10n.tr("备份 OneBoard 配置，在重装后恢复。")
        case .about: return L10n.tr("一个轻巧、专注的 macOS 效率工具。")
        }
    }

    var systemImage: String {
        switch self {
        case .appSettings: return "slider.horizontal.3"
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
        case .todo: return "checklist"
        case .mouseScrolling: return "computermouse.fill"
        case .calendar: return "calendar"
        case .macStatus: return "cpu.fill"
        case .launcher: return "square.grid.3x3.fill"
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
        case .hotkeys: return .purple
        case .authorization: return .blue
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

    private var window: NSWindow?
    private var auxiliaryObserver: Any?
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
    }

    /// 快捷键唤起独立浮窗（剪贴板/回想/启动器等）时，收起后台或最小化的设置窗口，避免被 NSApp.activate 一并拉到前台。
    public func hideIfInactiveForAuxiliaryWindow() {
        guard let window else { return }
        if (window.isVisible || window.isMiniaturized) && (!NSApp.isActive || !window.isKeyWindow) {
            window.orderOut(nil)
        }
    }

    public func show(selectedTab: SettingsTab = .history) {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        let resolvedTab: SettingsTab
        switch selectedTab {
        case .codexAccounts:
            UserDefaults.standard.set(AIAccountPlatform.codex.rawValue, forKey: AIAccountPlatform.selectedPlatformKey)
            resolvedTab = .aiAccounts
        case .claudeAccounts:
            UserDefaults.standard.set(AIAccountPlatform.claude.rawValue, forKey: AIAccountPlatform.selectedPlatformKey)
            resolvedTab = .aiAccounts
        case .geminiAccounts:
            UserDefaults.standard.set(AIAccountPlatform.gemini.rawValue, forKey: AIAccountPlatform.selectedPlatformKey)
            resolvedTab = .aiAccounts
        case .deepseekAccounts:
            UserDefaults.standard.set(AIAccountPlatform.deepseek.rawValue, forKey: AIAccountPlatform.selectedPlatformKey)
            resolvedTab = .aiAccounts
        default:
            resolvedTab = selectedTab
        }
        UserDefaults.standard.set(resolvedTab.rawValue, forKey: Constants.UserDefaultsKeys.selectedSettingsTab)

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

    public func bringToFront() {
        // 测试等无 AppKit 运行环境时跳过，避免访问未初始化的 NSApp 崩溃。
        guard NSApp != nil else { return }
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        if let window { window.makeKeyAndOrderFront(nil) }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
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
    @AppStorage(Constants.UserDefaultsKeys.ocrServiceType) private var ocrServiceType = "apple"
    @AppStorage(Constants.UserDefaultsKeys.ocrAIProviderID) private var ocrProviderID = ""
    @AppStorage(Constants.UserDefaultsKeys.todoShowNotifications) private var todoShowNotifications = true
    @StateObject private var systemCapabilities = SystemCapabilityViewModel.shared
    @StateObject private var gatewayViewModel = GatewayViewModel.shared
    @StateObject private var updateCoordinator = AppUpdateCoordinator.shared
    @State private var showingChangelogSheet = false
    @Namespace private var sidebarNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                WorkspaceSidebarBrand()

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        navigationGroup(L10n.tr("日常工具"), tabs: [.history, .translation, .schedule, .files])
                        navigationGroup(L10n.tr("系统增强"), tabs: [.launcher, .mouseScrolling, .macStatus, .gateway])
                        navigationGroup(L10n.tr("AI 中心"), tabs: [.aiModels, .aiAccounts, .intelligence])
                        navigationGroup(L10n.tr("应用"), tabs: [.appSettings, .hotkeys, .authorization, .storage, .about])
                    }
                }.scrollIndicators(.hidden)
                Spacer(minLength: 12)
            }
            .padding(14)
            .padding(.top, 14)
            .frame(width: 214)
            .featureCardStyle()
            .padding(.leading, 18)
            .padding(.top, 18)
            .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    SettingsBadgeIcon(symbol: selectedSettingsTab.systemImage, color: selectedSettingsTab.iconColor, size: 28)
                    Text(selectedSettingsTab.title)
                        .font(.system(size: 24, weight: .semibold))
                    Spacer()
                }
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .padding(.bottom, 20)

                selectedSettingsContent
                    .id(selectedSettingsTab)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.trailing, 10)
        }
        .frame(minWidth: 960, minHeight: 680)
        .background(SettingsBackdrop())
        .environment(\.locale, Locale(identifier: L10n.language))
        .tint(SettingsPalette.accent)
        .onAppear {
            systemCapabilities.refresh()
            gatewayViewModel.refreshHelperStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in systemCapabilities.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .permissionFlowCompleted)) { _ in systemCapabilities.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .systemCapabilityStatusDidChange)) { _ in systemCapabilities.refresh(); gatewayViewModel.refreshHelperStatus() }
    }

    private var selectedSettingsTab: SettingsTab {
        SettingsTab.resolve(selectedTabRawValue)
    }

    private func navigationGroup(_ title: String, tabs: [SettingsTab]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 13).padding(.top, 10).padding(.bottom, 5)
            ForEach(tabs) { tab in
                SettingsNavigationItem(tab: tab, selected: tab == selectedSettingsTab, namespace: sidebarNamespace) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                        selectedTabRawValue = tab.rawValue
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var selectedSettingsContent: some View {
        switch selectedSettingsTab {
        case .appSettings:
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
            GatewaySettingsView()
        case .aiModels:
            AIModelSettingsView()
        case .aiAccounts, .codexAccounts, .claudeAccounts, .geminiAccounts, .deepseekAccounts:
            AIAccountsHubView()
        case .intelligence:
            LocalIntelligenceSettingsView()
        case .recognition, .translation:
            TranslationSettingsView()
        case .files:
            FileSettingsView()
        case .mouseScrolling:
            MouseScrollSettingsView()
        case .macStatus:
            MacStatusSettingsView()
        case .launcher:
            LauncherSettingsView()
        case .storage:
            StorageManagementSettingsView()
        case .iCloud:
            // 旧深链（iCloud 同步）已并入“数据与备份”，保留分支只做兼容跳转。
            StorageManagementSettingsView()
        case .about:
            aboutView
        }
    }

    private var authorizationSettings: some View {
        SettingsForm {
            Section {
                permissionRow(title: L10n.tr("辅助功能"), icon: "accessibility", iconColor: .blue, description: "", isGranted: systemCapabilities.accessibilityGranted, isRequesting: systemCapabilities.permissionRequestingKind == .accessibility, onRequest: { systemCapabilities.setAccessibilityEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .accessibility) })
                permissionRow(title: L10n.tr("屏幕录制"), icon: "record.circle", iconColor: .indigo, description: "", isGranted: systemCapabilities.screenRecordingGranted, isRequesting: systemCapabilities.permissionRequestingKind == .screenRecording, onRequest: { systemCapabilities.setScreenRecordingEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .screenRecording) })
                permissionRow(title: L10n.tr("通知"), icon: "bell.fill", iconColor: .red, description: "", isGranted: systemCapabilities.notificationGranted, isRequesting: systemCapabilities.permissionRequestingKind == .notifications, onRequest: { todoShowNotifications = true; systemCapabilities.setNotificationEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .notifications) })
                permissionRow(title: L10n.tr("日历"), icon: "calendar", iconColor: .red, description: "", isGranted: systemCapabilities.calendarGranted, isRequesting: systemCapabilities.permissionRequestingKind == .calendar, onRequest: { systemCapabilities.setCalendarEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .calendar) })
                permissionRow(title: L10n.tr("提醒事项"), icon: "checklist", iconColor: .orange, description: "", isGranted: systemCapabilities.remindersGranted, isRequesting: systemCapabilities.permissionRequestingKind == .reminders, onRequest: { systemCapabilities.setRemindersEnabled(true) }, onRevoke: { PermissionManager.shared.openPrivacySetting(for: .reminders) })
                permissionRow(title: L10n.tr("完全磁盘访问权限"), icon: "internaldrive", iconColor: .gray, description: "", isGranted: systemCapabilities.fullDiskAccessGranted, isRequesting: false, onRequest: { PermissionManager.shared.openFullDiskAccessSettings() }, onRevoke: { PermissionManager.shared.openFullDiskAccessSettings() })
                appManagementRow
            } header: { Text(L10n.tr("隐私权限")) }

            Section {
                capabilityRow(title: L10n.tr("网关安全 Helper"), iconColor: .cyan, description: L10n.tr("免密切换网关"), isGranted: systemCapabilities.gatewayHelperInstalled, onEnable: { systemCapabilities.setGatewayHelperEnabled(true) }, onDisable: { systemCapabilities.setGatewayHelperEnabled(false) })
                finderExtensionRow
                FolderPreviewAuthorizationRow()
                if let error = systemCapabilities.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } header: { Text(L10n.tr("系统能力")) }
        }
    }

    private var appManagementRow: some View {
        let capability = OneBoardSystemManagedCapability.appManagement
        let granted = systemCapabilities.appManagementGranted
        let status = granted == true ? "已授权" : (granted == false ? "未授权" : "系统管理")
        let needsAction = granted == false
        return AuthorizationRow(
            title: capability.title,
            icon: capability.icon,
            iconColor: .teal,
            detail: capability.detail,
            status: status,
            connected: granted == true
        ) {
            Button(L10n.tr(needsAction ? "开启" : "管理")) {
                PermissionManager.shared.openSystemCapability(capability)
            }
            .buttonStyle(SettingsActionStyle(prominent: needsAction))
        }
    }

    private var finderExtensionRow: some View {
        let capability = OneBoardSystemManagedCapability.finderExtension
        let enabled = systemCapabilities.finderExtensionEnabled
        return AuthorizationRow(
            title: capability.title,
            icon: capability.icon,
            iconColor: .blue,
            detail: capability.detail,
            status: enabled ? "已启用" : "未启用",
            connected: enabled
        ) {
            Button(L10n.tr(enabled ? "管理" : "开启")) {
                PermissionManager.shared.openSystemCapability(capability)
            }
            .buttonStyle(SettingsActionStyle(prominent: !enabled))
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
    private func capabilityRow(title: String, iconColor: Color? = nil, description: String, isGranted: Bool, onEnable: @escaping () -> Void, onDisable: @escaping () -> Void) -> some View {
        AuthorizationRow(title: title, icon: "network", iconColor: iconColor, detail: description, status: isGranted ? "已安装" : "未安装", connected: isGranted) {
            Button(L10n.tr(isGranted ? "卸载..." : "安装")) { isGranted ? onDisable() : onEnable() }
        }
    }

    private var hotkeySettings: some View {
        SettingsForm {
            Section { QuickLaunchSettingsView() } header: { Text(L10n.tr("可视化快捷启动")) }
        }
    }

    private var ocrSettings: some View {
        SettingsForm {
            Section {
                SettingsDropdownPicker(
                    title: L10n.tr("OCR 服务"),
                    selection: $ocrServiceType,
                    options: [
                        SettingsPickerOption("apple", L10n.tr("Apple Vision（离线免费）")),
                        SettingsPickerOption("third_party", L10n.tr("AI 服务")),
                    ]
                )
                if ocrServiceType == "third_party" {
                    AIConfiguredModelPicker(selection: $ocrProviderID)

                }
                SettingsDropdownPicker(
                    title: L10n.tr("识别语言"),
                    selection: Binding(
                        get: { UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.ocrLanguage) ?? "zh-Hans" },
                        set: { UserDefaults.standard.set($0, forKey: Constants.UserDefaultsKeys.ocrLanguage) }
                    ),
                    options: [
                        SettingsPickerOption("zh-Hans", L10n.tr("中文（简体）")),
                        SettingsPickerOption("zh-Hant", L10n.tr("中文（繁体）")),
                        SettingsPickerOption("en-US", L10n.tr("英文")),
                        SettingsPickerOption("ja-JP", L10n.tr("日文")),
                        SettingsPickerOption("ko-KR", L10n.tr("韩文")),
                    ]
                )
            } header: { Text(L10n.tr("OCR 文字识别")) }
        }
    }

    private var aboutView: some View {
        SettingsForm {
            Section {
                VStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                        .resizable()
                        .frame(width: 76, height: 76)

                    Text(Constants.appName)
                        .font(.system(size: 26, weight: .bold))

                    HStack(spacing: 8) {
                        Text(updateCoordinator.currentVersion.displayString)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(SettingsPalette.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(SettingsPalette.accent.opacity(0.08), in: Capsule())

                        aboutUpdateStatusBadge
                    }

                    if case .failed(let message) = updateCoordinator.state {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }

                    HStack(spacing: 10) {
                        Button(aboutUpdateActionTitle) {
                            if updateCoordinator.availableRelease != nil {
                                UpdatePromptWindowController.shared.show(coordinator: updateCoordinator)
                            } else {
                                Task { await updateCoordinator.checkForUpdates(manual: true) }
                            }
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        .disabled(updateCoordinator.state.isBusy)

                        Button(L10n.tr("更新日志")) {
                            showingChangelogSheet = true
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                    .padding(.top, 8)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)

                Toggle(
                    L10n.tr("自动检查更新"),
                    isOn: $updateCoordinator.autoCheckEnabled
                )
            }
        }
        .sheet(isPresented: $showingChangelogSheet) {
            ChangelogSheetView(coordinator: updateCoordinator)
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
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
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
