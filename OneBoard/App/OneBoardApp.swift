import SwiftUI
import AppKit
import EventKit
import KeyboardShortcuts
import OneBoardCore

// 入口点已移至 App_minimal/main.swift（模块隔离架构）
// 此文件仅保留设置窗口相关类型

extension SettingsPageDescriptor {
    // Keep the full title for window headers, search, help and VoiceOver.
    func sidebarTitle(language: String = L10n.language) -> String {
        guard language == "en", case .builtin(let key) = source else { return title }
        let label: String
        switch SettingsTab(rawValue: key) {
        case .screenshotHistory: label = "屏幕捕捉"
        case .gateway: label = "网络"
        case .intelligence: label = "知识库"
        case .appearance: label = "外观"
        default: return title
        }
        return L10n.translate(label, language: language)
    }
}

public enum SettingsTab: String, CaseIterable, Identifiable {
    case history
    case schedule
    // 兼容旧深链和已保存的 selected_settings_tab；不再出现在侧边栏。
    case general
    case screenshotHistory
    case appSettings
    case appearance
    case menuLayout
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
    case appManager
    case plugins
    case storage
    case iCloud
    case about

    public var id: String { rawValue }

    /// 保留旧设置深链。
    static func resolve(_ rawValue: String) -> SettingsTab {
        switch rawValue {
        case "recognition", "ocr":
            return .translation
        case "screenshot", "screenRecording":
            return .screenshotHistory
        case "general":
            return .history
        case SettingsView.themePageID: return .appearance
        case "appUninstaller.manager": return .appSettings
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
        case .menuLayout: return L10n.tr("菜单栏")
        case .history: return L10n.tr("剪贴板")
        case .schedule: return L10n.tr("日历与待办")
        case .general: return L10n.tr("剪贴板")
        case .screenshotHistory: return L10n.tr("截图与录屏")
        case .authorization: return L10n.tr("授权")
        case .hotkeys: return L10n.tr("快捷键")
        case .gateway: return L10n.tr("网络与连接")
        case .aiModels: return L10n.tr("AI 中心")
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
        case .appManager: return L10n.tr("应用管理")
        case .plugins: return L10n.tr("插件市场")
        case .storage: return L10n.tr("数据与备份")
        case .iCloud: return L10n.tr("iCloud 备份")
        case .about: return L10n.tr("关于")
        }
    }

    var subtitle: String {
        switch self {
        case .appSettings: return L10n.tr("调整界面语言、开机自启与版本更新。")
        case .appearance: return L10n.tr("自定义配色主题、界面密度、材质与侧边栏布局。")
        case .menuLayout: return L10n.tr("快捷卡片、操作列表、更多工具与状态图标")
        case .history: return L10n.tr("管理剪贴板历史容量和自动清理周期。")
        case .schedule: return L10n.tr("在一个面板里管理日历、倒数日与待办。")
        case .general: return L10n.tr("管理剪贴板历史容量和自动清理周期。")
        case .screenshotHistory: return L10n.tr("管理截图与录屏历史的保留天数与容量。")
        case .authorization: return L10n.tr("管理系统权限与扩展能力。")
        case .hotkeys: return L10n.tr("让常用操作，始终触手可及。")
        case .gateway: return L10n.tr("查看网络状态，快速切换连接配置。")
        case .aiModels: return L10n.tr("为 ChatGPT、Claude Code、Antigravity 与内置功能选择供应商和模型。")
        case .aiAccounts: return L10n.tr("统一添加并管理各厂商官方账号与 API 供应商，查看实时额度与余额。")
        case .intelligence: return L10n.tr("管理本地模型和文件索引范围。")
        case .claudeAccounts: return L10n.tr("管理官方登录、切换账号与重新授权。")
        case .codexAccounts: return L10n.tr("统一管理账号、订阅和可用额度。")
        case .geminiAccounts: return L10n.tr("管理 Google 授权、订阅方案和模型额度。")
        case .deepseekAccounts: return L10n.tr("管理 DeepSeek API Key，实时查看账户余额与可用状态。")
        case .recognition: return L10n.tr("选择文字识别服务和默认识别语言。")
        case .translation: return L10n.tr("设置翻译与文字识别的默认语言。")
        case .files: return L10n.tr("管理访达右键菜单、新建文件类型、文件暂存与设备互传。")
        case .contextMenu: return L10n.tr("管理访达右键菜单功能项与新建文件类型。")
        case .todo: return L10n.tr("管理待办提醒、历史保留和面板收起行为。")
        case .mouseScrolling: return L10n.tr("调整鼠标滚轮的平滑效果、方向和步长。")
        case .calendar: return L10n.tr("设置月历的周起始日和菜单栏入口。")
        case .macStatus: return L10n.tr("选择菜单栏显示的图标与实时指标。")
        case .launcher: return L10n.tr("配置快捷搜索、全屏启动台、触控板手势与鼠标滚轮平滑。")
        case .appManager: return L10n.tr("管理已安装应用与卸载残留自动清理。")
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
        case .menuLayout: return "menubar.rectangle"
        case .history: return "doc.on.clipboard.fill"
        case .schedule: return "calendar.badge.clock"
        case .general: return "doc.on.clipboard.fill"
        case .screenshotHistory: return "viewfinder"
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
        case .appManager: return "trash.circle.fill"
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
        case .appManager: return .red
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
        case .menuLayout: return .blue
        case .hotkeys: return .purple
        case .authorization: return .blue
        case .plugins: return .purple
        case .storage: return .blue
        case .iCloud: return .cyan
        case .about: return .gray
        }
    }
}

/// 设置窗口：在浮窗会话期间阻止 AppKit 自动把后台设置窗口提升为 key/main 窗口，
/// 用户直接点击设置窗口时则在事件派发前解除抑制，确保首次点击立即生效。
final class SettingsWindow: OneBoardManagedWindow {}

/// 设置窗口管理器
@MainActor
public final class SettingsWindowManager: NSObject, NSWindowDelegate {
    public static let shared = SettingsWindowManager(useUnifiedCoordinator: true)

    enum ActivationMouseTarget {
        case settingsWindow
        case auxiliaryWindow
        case none
    }

    public var isWindowVisible: Bool { window?.isVisible == true }

    private var window: NSWindow?
    private let useUnifiedCoordinator: Bool
    private let notifications: NotificationCenter
    private let workspaceNotifications: NotificationCenter?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObserver: NSObjectProtocol?
    private var deferredReleaseTask: Task<Void, Never>?
    private(set) var preserveBackgroundForAuxiliarySession = false
    private var previousExternalApplication: NSRunningApplication?
    private var lastExternalApplication: NSRunningApplication?
    private var deferredClosePending = false
    private var closeGeneration: UInt64 = 0
    private let restoreFocusHandler: (NSRunningApplication) -> Void
    private let frontmostExternalAppProvider: () -> NSRunningApplication?
    private let hasVisibleAuxiliaryWindowProvider: (() -> Bool)?
    private let canRestoreFocusProvider: (() -> Bool)?
    private let activationMouseTargetProvider: (() -> ActivationMouseTarget)?

    private nonisolated static func isExternalApplication(_ app: NSRunningApplication) -> Bool {
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return false
        }
        if let bundleID = Bundle.main.bundleIdentifier, app.bundleIdentifier == bundleID {
            return false
        }
        return true
    }

    private nonisolated static func defaultRestoreFocus(to app: NSRunningApplication) {
        guard !app.isTerminated else { return }
        if NSApp != nil {
            NSApp.yieldActivation(to: app)
        }
        if !app.activate(from: .current, options: []) {
            app.activate(options: [])
        }
    }

    init(
        window: NSWindow? = nil,
        useUnifiedCoordinator: Bool = false,
        notifications: NotificationCenter = .default,
        workspaceNotifications: NotificationCenter? = NSWorkspace.shared.notificationCenter,
        restoreFocusHandler: @escaping (NSRunningApplication) -> Void = SettingsWindowManager.defaultRestoreFocus(to:),
        frontmostExternalAppProvider: @escaping () -> NSRunningApplication? = {
            guard let front = NSWorkspace.shared.frontmostApplication,
                  SettingsWindowManager.isExternalApplication(front) else {
                return nil
            }
            return front
        },
        hasVisibleAuxiliaryWindowProvider: (() -> Bool)? = nil,
        canRestoreFocusProvider: (() -> Bool)? = nil,
        activationMouseTargetProvider: (() -> ActivationMouseTarget)? = nil
    ) {
        self.window = window
        self.useUnifiedCoordinator = useUnifiedCoordinator
        self.notifications = notifications
        self.workspaceNotifications = workspaceNotifications
        self.restoreFocusHandler = restoreFocusHandler
        self.frontmostExternalAppProvider = frontmostExternalAppProvider
        self.hasVisibleAuxiliaryWindowProvider = hasVisibleAuxiliaryWindowProvider
        self.canRestoreFocusProvider = canRestoreFocusProvider
        self.activationMouseTargetProvider = activationMouseTargetProvider
        self.lastExternalApplication = frontmostExternalAppProvider()
        super.init()
        guard !useUnifiedCoordinator else { return }
        if let settingsWindow = window as? SettingsWindow {
            settingsWindow.onExplicitUserInteraction = { [weak self] in
                self?.clearAuxiliaryBackgroundHold()
            }
        }
        if let workspaceNotifications {
            workspaceObserver = workspaceNotifications.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: nil
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    guard let self, let app, Self.isExternalApplication(app) else { return }
                    self.lastExternalApplication = app
                }
            }
        }
        observers.append(notifications.addObserver(
            forName: Notification.Name("OneBoardBringSettingsToFrontIfVisible"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.bringToFrontIfVisible(afterSystemDialog: true)
            }
        })
        for auxName in ["OneBoardWillActivateAuxiliaryWindow", "com.oneboard.willActivateAuxiliaryWindow", "oneBoardWillActivateAuxiliaryWindow"] {
            observers.append(notifications.addObserver(
                forName: Notification.Name(auxName),
                object: nil,
                queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.prepareForAuxiliaryWindowActivation()
                }
            })
        }
        for closeName in ["OneBoardDidCloseAuxiliaryWindow", "com.oneboard.didCloseAuxiliaryWindow"] {
            observers.append(notifications.addObserver(
                forName: Notification.Name(closeName),
                object: nil,
                queue: nil
            ) { [weak self] note in
                let restoreFocus = (note.userInfo?["restoreFocus"] as? Bool) ?? true
                MainActor.assumeIsolated {
                    self?.handleAuxiliaryWindowDidClose(restoreFocus: restoreFocus)
                }
            })
        }
        observers.append(notifications.addObserver(
            forName: NSApplication.willBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleApplicationWillBecomeActive()
            }
        })
        observers.append(notifications.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleApplicationDidBecomeActive()
            }
        })
        observers.append(notifications.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleApplicationDidResignActive()
            }
        })
        observers.append(notifications.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let sender = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, sender !== self.window else { return }
                self.handleAuxiliaryWindowDidClose(restoreFocus: true, deferred: true)
            }
        })
        observers.append(notifications.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let sender = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, sender !== self.window else { return }
                if self.preserveBackgroundForAuxiliarySession,
                   let settingsWindow = self.window,
                   settingsWindow.isVisible,
                   !settingsWindow.isMiniaturized {
                    settingsWindow.orderBack(nil)
                }
                self.handleAuxiliaryWindowDidClose(restoreFocus: true, deferred: true)
            }
        })
    }

    deinit {
        for observer in observers {
            notifications.removeObserver(observer)
        }
        if let workspaceObserver, let workspaceNotifications {
            workspaceNotifications.removeObserver(workspaceObserver)
        }
    }

    private func validLastExternalApplication() -> NSRunningApplication? {
        guard let lastExternalApplication, !lastExternalApplication.isTerminated else { return nil }
        return lastExternalApplication
    }

    private func resolveActivationMouseTarget() -> ActivationMouseTarget {
        if let activationMouseTargetProvider {
            return activationMouseTargetProvider()
        }
        guard NSApp != nil, NSEvent.pressedMouseButtons != 0, let settingsWindow = window else {
            return .none
        }
        let hitNumber = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        if hitNumber == settingsWindow.windowNumber {
            return .settingsWindow
        }
        if hitNumber > 0 && NSApp.windows.contains(where: { $0 !== settingsWindow && $0.windowNumber == hitNumber }) {
            return .auxiliaryWindow
        }
        return .none
    }

    func clearAuxiliaryBackgroundHold() {
        preserveBackgroundForAuxiliarySession = false
        deferredClosePending = false
        closeGeneration &+= 1
        previousExternalApplication = nil
        (window as? SettingsWindow)?.suppressAutomaticKeyOrdering = false
    }

    /// 浮窗快捷键激活应用前，仅将非焦点设置窗口压回后台（不隐藏、不改 Dock 策略），
    /// 并在整个浮窗会话期间阻止 AppKit 自动提升设置窗口（含打开、关闭与焦点切换）。
    func prepareForAuxiliaryWindowActivation(force: Bool = false) {
        guard let window, window.isVisible, !window.isMiniaturized else { return }
        if force || NSApp == nil || !NSApp.isActive || !window.isKeyWindow {
            closeGeneration &+= 1
            deferredClosePending = false
            if let external = frontmostExternalAppProvider() ?? validLastExternalApplication() {
                previousExternalApplication = external
            }
            preserveBackgroundForAuxiliarySession = true
            (window as? SettingsWindow)?.suppressAutomaticKeyOrdering = true
            window.orderBack(nil)
            AppLogger.app.debug("[SettingsWindowManager] auxiliaryBackgroundHold.v2 engaged")
        }
    }

    func handleApplicationWillBecomeActive() {
        guard let window, window.isVisible, !window.isMiniaturized else { return }
        switch resolveActivationMouseTarget() {
        case .settingsWindow:
            clearAuxiliaryBackgroundHold()
        case .auxiliaryWindow:
            prepareForAuxiliaryWindowActivation(force: true)
        case .none:
            if preserveBackgroundForAuxiliarySession {
                window.orderBack(nil)
            }
        }
    }

    func handleApplicationDidBecomeActive() {
        guard preserveBackgroundForAuxiliarySession,
              let window, window.isVisible, !window.isMiniaturized else { return }
        window.orderBack(nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.preserveBackgroundForAuxiliarySession,
                  let window = self.window, window.isVisible, !window.isMiniaturized else { return }
            window.orderBack(nil)
        }
    }

    func handleApplicationDidResignActive() {
        if hasOtherVisibleInteractiveAuxiliaryWindow() {
            deferredClosePending = false
            closeGeneration &+= 1
            return
        }
        clearAuxiliaryBackgroundHold()
    }

    private func hasOtherVisibleInteractiveAuxiliaryWindow() -> Bool {
        if let provider = hasVisibleAuxiliaryWindowProvider {
            return provider()
        }
        guard NSApp != nil else { return false }
        return NSApp.windows.contains { win in
            guard win !== self.window,
                  win.isVisible,
                  !win.isMiniaturized,
                  win.alphaValue > 0.01,
                  win.canBecomeKey else { return false }
            let className = NSStringFromClass(type(of: win))
            return !className.contains("StatusBar") && !className.contains("CarbonMenu")
        }
    }

    func handleAuxiliaryWindowDidClose(restoreFocus: Bool, deferred: Bool = false) {
        guard preserveBackgroundForAuxiliarySession else { return }
        if !deferred && !restoreFocus {
            closeGeneration &+= 1
            deferredClosePending = false
            if let window, window.isVisible, !window.isMiniaturized {
                window.orderBack(nil)
            }
            return
        }
        func finishClose(expectedGeneration: UInt64?) {
            if let expectedGeneration, expectedGeneration != closeGeneration { return }
            deferredClosePending = false
            guard preserveBackgroundForAuxiliarySession else { return }
            if let window, window.isVisible, !window.isMiniaturized {
                window.orderBack(nil)
            }
            guard restoreFocus else { return }
            if let canRestoreFocusProvider {
                guard canRestoreFocusProvider() else { return }
            } else {
                guard NSApp == nil || (NSApp.isActive && NSApp.modalWindow == nil) else { return }
                if NSApp != nil,
                   let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                   frontPID != ProcessInfo.processInfo.processIdentifier {
                    return
                }
            }
            guard !hasOtherVisibleInteractiveAuxiliaryWindow() else { return }
            let target = (previousExternalApplication.flatMap { !$0.isTerminated ? $0 : nil })
                ?? validLastExternalApplication()
            if let target {
                previousExternalApplication = nil
                restoreFocusHandler(target)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.preserveBackgroundForAuxiliarySession,
                      let window = self.window, window.isVisible, !window.isMiniaturized else { return }
                window.orderBack(nil)
            }
        }
        if deferred {
            let generation = closeGeneration
            guard !deferredClosePending else { return }
            deferredClosePending = true
            DispatchQueue.main.async { [weak self] in
                guard self != nil else { return }
                finishClose(expectedGeneration: generation)
            }
        } else {
            closeGeneration &+= 1
            deferredClosePending = false
            finishClose(expectedGeneration: nil)
        }
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        guard preserveBackgroundForAuxiliarySession,
              (notification.object as? NSWindow) === window,
              let window, window.isVisible, !window.isMiniaturized else { return }
        window.orderBack(nil)
    }

    public func windowDidBecomeMain(_ notification: Notification) {
        guard preserveBackgroundForAuxiliarySession,
              (notification.object as? NSWindow) === window,
              let window, window.isVisible, !window.isMiniaturized else { return }
        window.orderBack(nil)
    }

    // 浮窗获得焦点不代表用户关闭设置。窗口显隐与 Dock 状态由设置自身的打开、关闭操作管理。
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
        clearAuxiliaryBackgroundHold()
        UserDefaults.standard.set(pageID, forKey: Constants.UserDefaultsKeys.selectedSettingsTab)

        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
                window.center()
            }
            WindowSessionCoordinator.shared.beginPresentation(for: window, role: .persistent, activateApp: true)
            return
        }

        let hostingView = NSHostingView(rootView: SettingsView())
        let window = SettingsWindow(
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
        self.window = window
        WindowSessionCoordinator.shared.register(window: window, role: .persistent, windowID: "SettingsWindow")
        WindowSessionCoordinator.shared.beginPresentation(for: window, role: .persistent, activateApp: true)
    }

    static func configureDragging(_ window: NSWindow) {
        window.isMovableByWindowBackground = false
    }

    private func syncActivationPolicy(forSettingsVisible visible: Bool) {
        guard NSApp != nil else { return }
        if WindowSessionCoordinator.shared.shouldUseRegularActivationPolicy {
            WindowSessionCoordinator.shared.syncDockActivationPolicy()
            return
        }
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
        clearAuxiliaryBackgroundHold()
        if let window, window.isVisible {
            if !NSApp.isActive || !window.isKeyWindow {
                WindowSessionCoordinator.shared.beginPresentation(for: window, role: .persistent, activateApp: true)
            }
        }
    }

    public func bringToFrontIfVisible(afterSystemDialog: Bool = false) {
        guard NSApp != nil, let window, window.isVisible else { return }
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        clearAuxiliaryBackgroundHold()
        if !NSApp.isActive || !window.isKeyWindow {
            WindowSessionCoordinator.shared.beginPresentation(for: window, role: .persistent, activateApp: true)
        }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        ToolAccessController.shared.dismissPrompt()
        ToolAccessController.shared.showingTools = false
        NotificationCenter.default.post(name: Notification.Name("OneBoardSettingsWindowDidHide"), object: nil)
        sender.orderOut(nil)
        WindowSessionCoordinator.shared.endPresentation(for: sender, restoreFocus: true)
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
            if let existing = self.window {
                WindowSessionCoordinator.shared.unregister(window: existing)
            }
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
    @State private var search = ""
    @FocusState private var sidebarSearchFocused: Bool
    @State private var fileSearch = ""
    @State private var showingTools = ToolAccessController.shared.showingTools
    @AppStorage("settings.collapsedGroups.v1") private var foldedGroups = ""
    @State private var isEditingSidebar = false
    @State private var isLiveThemeCanvasActive = false
    @State private var isLiveCanvasInteractiveMode = false
    @State private var isSpaceHeldInteractive = false
    @State private var isShowingCanvasShowcase = false
    @State private var liveCanvasSelectedNode: LiveCanvasNode = .sidebar
    @State private var liveCanvasEditScope: LiveCanvasEditScope = .element
    struct RawPluginCanvasTarget: Equatable {
        let id: String
        let kind: LiveCanvasElementKind
        let label: String
        let windowRect: CGRect
        let pageID: String
        let sequence: UInt64
    }

    @State private var liveCanvasTargets: [LiveCanvasTargetFrame] = []
    @State private var pluginWindowTargetsBySource: [String: [RawPluginCanvasTarget]] = [:]
    @State private var pluginReportSequence: UInt64 = 0
    @State private var canvasRootWindowOrigin: CGPoint = .zero
    @State private var canvasRootWindowHeight: CGFloat = 0
    @State private var hoveredCanvasTarget: LiveCanvasTargetFrame? = nil
    @State private var selectedCanvasTarget: LiveCanvasTargetFrame? = nil
    @State private var lastCanvasClickPoint: CGPoint? = nil
    @State private var selectedCanvasTargetIDs: Set<String> = []
    @State private var selectionBreadcrumbTargets: [LiveCanvasTargetFrame] = []
    @State private var selectedStickerID: String? = nil
    @State private var copiedStyleOverride: OneBoardElementStyleOverride? = nil
    @State private var editingStyleClassID: String? = nil
    @StateObject private var liveCanvasHistory = LiveCanvasHistoryStack()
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
        let sidebarTokens = themeManager.effectiveTheme.sidebar
        let effectiveInteractive = isLiveCanvasInteractiveMode || isSpaceHeldInteractive
        let isSelectingNow = isLiveThemeCanvasActive && !effectiveInteractive

        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if isLiveThemeCanvasActive {
                    LiveCanvasTopBar(
                        isInteractiveMode: $isLiveCanvasInteractiveMode,
                        isShowingShowcase: $isShowingCanvasShowcase,
                        isSpaceHeld: isSpaceHeldInteractive,
                        activePage: activePage,
                        allPages: descriptors,
                        breadcrumbs: selectionBreadcrumbTargets,
                        selectedElementID: selectedCanvasTarget?.id,
                        onSwitchPage: { pageID in
                            if let page = descriptors.first(where: { $0.id == pageID }) {
                                openSettingsPage(page, duration: 0.2)
                                selectedCanvasTarget = nil
                                lastCanvasClickPoint = nil
                                selectedCanvasTargetIDs = []
                                selectionBreadcrumbTargets = []
                                pluginWindowTargetsBySource = [:]
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                                    NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                                }
                            }
                        },
                        onAddStickerKind: addSticker(kind:),
                        onSelectBreadcrumb: { crumb in
                            selectedStickerID = nil
                            let resolved = combinedCanvasTargets.first(where: { $0.id == crumb.id }) ?? crumb
                            selectedCanvasTarget = resolved
                            lastCanvasClickPoint = nil
                            selectedCanvasTargetIDs = [resolved.id]
                            liveCanvasSelectedNode = mappedCanvasNode(for: resolved.kind)
                        }
                    )
                }

                GeometryReader { canvasGeo in
                ZStack {
                    SettingsBackdrop()

                    SettingsStickerLayerOverlay(layer: .behindContent, canvasSize: canvasGeo.size)

                    SettingsMascotOverlay(targetPlacement: nil)

                    Group {
                        switch layoutTokens.sidebarPosition {
                        case .left:
                            HStack(spacing: 0) {
                                verticalSidebar(resolvedGroups: resolvedGroups, descriptors: descriptors, width: layoutTokens.sidebarWidth)
                                    .padding(.leading, CGFloat(sidebarTokens.outerMargin))
                                    .padding(.vertical, CGFloat(sidebarTokens.outerMargin))
                                mainContentPane(activePage: activePage, descriptors: descriptors)
                                    .padding(.trailing, 10)
                            }
                        case .right:
                            HStack(spacing: 0) {
                                mainContentPane(activePage: activePage, descriptors: descriptors)
                                    .padding(.leading, 10)
                                verticalSidebar(resolvedGroups: resolvedGroups, descriptors: descriptors, width: layoutTokens.sidebarWidth)
                                    .padding(.trailing, CGFloat(sidebarTokens.outerMargin))
                                    .padding(.vertical, CGFloat(sidebarTokens.outerMargin))
                            }
                        case .top:
                            VStack(spacing: 0) {
                                topNavigationBar(resolvedGroups: resolvedGroups, descriptors: descriptors, activePage: activePage)
                                    .padding(.horizontal, CGFloat(sidebarTokens.outerMargin))
                                    .padding(.top, max(8, CGFloat(sidebarTokens.outerMargin) - 2))
                                mainContentPane(activePage: activePage, descriptors: descriptors)
                                    .padding(.horizontal, 6)
                            }
                        }
                    }

                    SettingsStickerLayerOverlay(layer: .aboveContent, canvasSize: canvasGeo.size)

                    if isLiveThemeCanvasActive && liveCanvasSelectedNode == .background && selectedCanvasTarget == nil && selectedStickerID == nil {
                        LiveCanvasWindowSelectionOverlay()
                    }

                    // 全窗口拦截层：使用 GeometryReader 对齐 LiveCanvasRoot 原点，透传滚轮与快捷键
                    if isSelectingNow {
                        GeometryReader { hitGeo in
                            let hitOrigin = hitGeo.frame(in: .named("LiveCanvasRoot")).origin
                            LiveCanvasHitInterceptorView(
                                rootOrigin: hitOrigin,
                                onHoverPoint: { rootPoint, fallbackTargets in
                                    guard let rootPoint else {
                                        hoveredCanvasTarget = nil
                                        return
                                    }
                                    hoveredCanvasTarget = Self.resolvedSelectableStack(
                                        from: hitTestCanvasStack(at: rootPoint, fallbackTargets: fallbackTargets)
                                    ).first
                                },
                                onClickPoint: { rootPoint, modifiers, clickCount, fallbackTargets in
                                    handleCanvasClick(
                                        at: rootPoint,
                                        modifiers: modifiers,
                                        clickCount: clickCount,
                                        descriptors: descriptors,
                                        fallbackTargets: fallbackTargets
                                    )
                                },
                                onSpaceHeldChanged: { held in
                                    isSpaceHeldInteractive = held
                                },
                                onUndo: performLiveCanvasUndo,
                                onRedo: performLiveCanvasRedo,
                                onCopyStyle: {
                                    if let target = selectedCanvasTarget {
                                        let resolvedPage = target.pageID.isEmpty ? activePage.id : target.pageID
                                        let ov = themeManager.resolvedOverride(elementID: target.id, role: target.kind.rawValue, pageID: resolvedPage)
                                        copiedStyleOverride = (ov?.isEmpty == false) ? ov : nil
                                    }
                                },
                                onPasteStyle: {
                                    guard let copied = copiedStyleOverride, let target = selectedCanvasTarget,
                                          var draft = themeManager.draftTheme else { return }
                                    let resolvedPage = target.pageID.isEmpty ? activePage.id : target.pageID
                                    switch liveCanvasEditScope {
                                    case .global:
                                        break
                                    case .role:
                                        draft.roleOverrides[target.kind.rawValue] = copied
                                    case .page:
                                        var map = draft.pageOverrides[resolvedPage] ?? [:]
                                        map[target.kind.rawValue] = copied
                                        draft.pageOverrides[resolvedPage] = map
                                    case .element:
                                        let ids = selectedCanvasTargetIDs.isEmpty ? Set([target.id]) : selectedCanvasTargetIDs
                                        for id in ids { draft.elementOverrides[id] = copied }
                                    }
                                    themeManager.updateDraft(draft)
                                },
                                onDeleteKey: deleteSelectedSticker,
                                onNudge: { delta in
                                    nudgeSelectedSticker(by: delta)
                                },
                                onEscape: {
                                    if selectedStickerID != nil {
                                        selectedStickerID = nil
                                    } else if let current = selectedCanvasTarget,
                                              let idx = selectionBreadcrumbTargets.firstIndex(where: { $0.id == current.id }),
                                              idx > 0 {
                                        let parent = selectionBreadcrumbTargets[idx - 1]
                                        selectedCanvasTarget = parent
                                        lastCanvasClickPoint = nil
                                        selectedCanvasTargetIDs = [parent.id]
                                        liveCanvasSelectedNode = mappedCanvasNode(for: parent.kind)
                                    } else {
                                        selectedCanvasTarget = nil
                                        lastCanvasClickPoint = nil
                                        selectedCanvasTargetIDs = []
                                        selectionBreadcrumbTargets = []
                                    }
                                },
                                onScrollWheel: {
                                    hoveredCanvasTarget = nil
                                    lastCanvasClickPoint = nil
                                }
                            )
                        }
                    }

                    // 仅在无具体目标且选中侧栏分类，或明确选中侧栏容器时显示侧栏拖放/调宽叠加层
                    let showsSidebarOverlay = Self.shouldShowSidebarOverlay(
                        isCanvasActive: isLiveThemeCanvasActive,
                        selectedStickerID: selectedStickerID,
                        selectedNode: liveCanvasSelectedNode,
                        selectedTargetKind: selectedCanvasTarget?.kind
                    )
                    let sidebarOverlayShowsFrame = (selectedCanvasTarget == nil)
                    if showsSidebarOverlay {
                        if layoutTokens.sidebarPosition == .top,
                           let barRect = liveCanvasTargets.first(where: { $0.id == "topbar:container" })?.rect {
                            LiveCanvasTopBarSelectionOverlay(
                                showsSelectionFrame: sidebarOverlayShowsFrame,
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
                            .frame(width: barRect.width, height: barRect.height)
                            .position(x: barRect.midX, y: barRect.midY)
                        } else if let sideRect = liveCanvasTargets.first(where: { $0.id == "sidebar:container" })?.rect {
                            LiveCanvasSidebarSelectionOverlay(
                                sidebarPosition: layoutTokens.sidebarPosition,
                                width: layoutTokens.sidebarWidth,
                                showsSelectionFrame: sidebarOverlayShowsFrame,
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
                            .frame(width: sideRect.width, height: sideRect.height)
                            .position(x: sideRect.midX, y: sideRect.midY)
                        }
                    }

                    if isSelectingNow && selectedStickerID == nil {
                        let displayedSelectedTarget = Self.resolvedLiveTarget(
                            for: selectedCanvasTarget,
                            in: combinedCanvasTargets
                        )
                        let parentTarget: LiveCanvasTargetFrame? = {
                            guard let current = selectedCanvasTarget,
                                  let idx = selectionBreadcrumbTargets.firstIndex(where: { $0.id == current.id }),
                                  idx > 0 else { return nil }
                            let rawParent = selectionBreadcrumbTargets[idx - 1]
                            return combinedCanvasTargets.first(where: { $0.id == rawParent.id }) ?? rawParent
                        }()
                        let multiTargets = combinedCanvasTargets.filter { selectedCanvasTargetIDs.contains($0.id) }
                        let siblingTargets: [LiveCanvasTargetFrame] = {
                            guard let current = selectedCanvasTarget,
                                  liveCanvasEditScope != .element,
                                  current.kind != .windowBackground else { return [] }
                            return combinedCanvasTargets.filter {
                                $0.kind == current.kind
                                    && $0.id != current.id
                                    && !selectedCanvasTargetIDs.contains($0.id)
                                    && (liveCanvasEditScope != .page || $0.pageID == current.pageID)
                            }
                        }()
                        let hasCurrentOverride: Bool = {
                            guard let target = selectedCanvasTarget else { return false }
                            let resolvedPage = target.pageID.isEmpty ? activePage.id : target.pageID
                            let theme = themeManager.effectiveTheme
                            switch liveCanvasEditScope {
                            case .global: return false
                            case .role: return theme.roleOverrides[target.kind.rawValue].map { !$0.isEmpty } ?? false
                            case .page: return theme.pageOverrides[resolvedPage]?[target.kind.rawValue].map { !$0.isEmpty } ?? false
                            case .element: return theme.elementOverrides[target.id].map { !$0.isEmpty } ?? false
                            }
                        }()
                        LiveCanvasFineSelectionOverlay(
                            hoveredTarget: hoveredCanvasTarget,
                            selectedTarget: displayedSelectedTarget,
                            affectedSiblingTargets: siblingTargets,
                            multiSelectedTargets: multiTargets,
                            parentTarget: parentTarget,
                            editScope: liveCanvasEditScope,
                            hasOverride: hasCurrentOverride,
                            onCycleScope: {
                                let all = LiveCanvasEditScope.allCases
                                if let idx = all.firstIndex(of: liveCanvasEditScope) {
                                    liveCanvasEditScope = all[(idx + 1) % all.count]
                                }
                            },
                            onSelectParent: {
                                if let parentTarget {
                                    let resolved = combinedCanvasTargets.first(where: { $0.id == parentTarget.id }) ?? parentTarget
                                    selectedCanvasTarget = resolved
                                    lastCanvasClickPoint = nil
                                    selectedCanvasTargetIDs = [resolved.id]
                                    liveCanvasSelectedNode = mappedCanvasNode(for: resolved.kind)
                                }
                            },
                            onClearOverride: {
                                guard let target = selectedCanvasTarget, var draft = themeManager.draftTheme else { return }
                                let resolvedPage = target.pageID.isEmpty ? activePage.id : target.pageID
                                switch liveCanvasEditScope {
                                case .global: break
                                case .role:
                                    draft.roleOverrides.removeValue(forKey: target.kind.rawValue)
                                case .page:
                                    draft.pageOverrides[resolvedPage]?.removeValue(forKey: target.kind.rawValue)
                                    if draft.pageOverrides[resolvedPage]?.isEmpty == true {
                                        draft.pageOverrides.removeValue(forKey: resolvedPage)
                                    }
                                case .element:
                                    let ids = selectedCanvasTargetIDs.isEmpty ? Set([target.id]) : selectedCanvasTargetIDs
                                    for id in ids { draft.elementOverrides.removeValue(forKey: id) }
                                }
                                themeManager.updateDraft(draft)
                            }
                        )
                    }

                    // 选中卡片时的 Figma 圆角直拖把手
                    if isSelectingNow, selectedStickerID == nil,
                       let target = Self.resolvedLiveTarget(for: selectedCanvasTarget, in: combinedCanvasTargets),
                       (target.kind == .settingsCard || target.kind == .subCard || target.kind == .themeSwatchCard),
                       target.rect.width > 40 {
                        let resolvedPage = target.pageID.isEmpty ? activePage.id : target.pageID
                        let currentRadius: Double = {
                            if let r = themeManager.resolvedOverride(elementID: target.id, role: target.kind.rawValue, pageID: resolvedPage)?.cornerRadius {
                                return r
                            }
                            return Double(InterfaceMetrics.cardRadius)
                        }()
                        LiveCanvasCardCornerHandleOverlay(cardRect: target.rect, currentRadius: currentRadius) { nextR in
                            guard var draft = themeManager.draftTheme else { return }
                            switch liveCanvasEditScope {
                            case .global:
                                draft.style.cardCornerRadius = nextR
                            case .role:
                                var ov = draft.roleOverrides[target.kind.rawValue] ?? OneBoardElementStyleOverride()
                                ov.cornerRadius = nextR
                                draft.roleOverrides[target.kind.rawValue] = ov
                            case .page:
                                var map = draft.pageOverrides[resolvedPage] ?? [:]
                                var ov = map[target.kind.rawValue] ?? OneBoardElementStyleOverride()
                                ov.cornerRadius = nextR
                                map[target.kind.rawValue] = ov
                                draft.pageOverrides[resolvedPage] = map
                            case .element:
                                let ids = selectedCanvasTargetIDs.isEmpty ? Set([target.id]) : selectedCanvasTargetIDs
                                for id in ids {
                                    var ov = draft.elementOverrides[id] ?? OneBoardElementStyleOverride()
                                    ov.cornerRadius = nextR
                                    draft.elementOverrides[id] = ov
                                }
                            }
                            themeManager.updateDraft(draft)
                        }
                    }

                    // 选中自由贴纸时的变换框（拖拽定位 + 50% 吸附线 + 缩放 + 旋转）
                    if isLiveThemeCanvasActive, let stickerID = selectedStickerID,
                       let idx = themeManager.effectiveTheme.stickers.firstIndex(where: { $0.id == stickerID }) {
                        let sticker = themeManager.effectiveTheme.stickers[idx]
                        LiveCanvasStickerTransformOverlay(
                            sticker: sticker,
                            canvasSize: canvasGeo.size,
                            onUpdate: { updated in
                                guard var draft = themeManager.draftTheme,
                                      let dIdx = draft.stickers.firstIndex(where: { $0.id == stickerID }) else { return }
                                draft.stickers[dIdx] = updated
                                themeManager.updateDraft(draft)
                            },
                            onDuplicate: {
                                duplicateSticker(id: stickerID)
                            },
                            onDelete: {
                                deleteSelectedSticker()
                            }
                        )
                    }

                    if isLiveThemeCanvasActive && isDraggingSidebarDock {
                        liveCanvasDockZonesOverlay(highlighted: hoveredDockZone)
                    }
                }
                .coordinateSpace(name: "LiveCanvasRoot")
                .environment(\.isLiveThemeCanvasSelecting, isSelectingNow)
                .environment(\.liveCanvasPageID, isShowingCanvasShowcase ? "showcase" : activePage.id)
                .onPreferenceChange(LiveCanvasTargetsPreferenceKey.self) { targets in
                    liveCanvasTargets = targets
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: isLiveThemeCanvasActive) { _, active in
                    if !active {
                        isDraggingSidebarDock = false
                        isLiveCanvasInteractiveMode = false
                        isSpaceHeldInteractive = false
                        isShowingCanvasShowcase = false
                        hoveredDockZone = nil
                        hoveredCanvasTarget = nil
                        selectedCanvasTarget = nil
                        lastCanvasClickPoint = nil
                        selectedCanvasTargetIDs = []
                        selectionBreadcrumbTargets = []
                        selectedStickerID = nil
                        editingStyleClassID = nil
                        liveCanvasTargets = []
                        pluginWindowTargetsBySource = [:]
                        liveCanvasEditScope = .element
                        liveCanvasHistory.reset()
                    }
                    let selecting = active && !isLiveCanvasInteractiveMode && !isSpaceHeldInteractive
                    themeManager.isLiveCanvasSelecting = selecting
                    NotificationCenter.default.post(
                        name: .oneBoardLiveCanvasSelectionState,
                        object: nil,
                        userInfo: ["selecting": selecting]
                    )
                    if active {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
                            NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.68) {
                            NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                        }
                    }
                }
                .onChange(of: isSelectingNow) { _, selecting in
                    themeManager.isLiveCanvasSelecting = selecting
                    NotificationCenter.default.post(
                        name: .oneBoardLiveCanvasSelectionState,
                        object: nil,
                        userInfo: ["selecting": selecting]
                    )
                    if !selecting {
                        hoveredCanvasTarget = nil
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
                            NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.68) {
                            NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .oneBoardLiveCanvasPluginTargetReport)) { notification in
                    guard let source = notification.userInfo?["source"] as? String,
                          let rawTargets = notification.userInfo?["targets"] as? [[String: Any]] else { return }
                    if rawTargets.isEmpty {
                        pluginWindowTargetsBySource.removeValue(forKey: source)
                        return
                    }
                    pluginReportSequence &+= 1
                    let seq = pluginReportSequence
                    let converted: [RawPluginCanvasTarget] = rawTargets.compactMap { dict in
                        guard let id = dict["id"] as? String,
                              let kindRaw = dict["kind"] as? String,
                              let label = dict["label"] as? String,
                              let x = dict["x"] as? Double,
                              let y = dict["y"] as? Double,
                              let w = dict["w"] as? Double,
                              let h = dict["h"] as? Double,
                              let kind = LiveCanvasElementKind(rawValue: kindRaw),
                              w > 1, h > 1,
                              x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return nil }
                        let targetPageID = (dict["pageID"] as? String) ?? activePage.id
                        return RawPluginCanvasTarget(
                            id: id,
                            kind: kind,
                            label: label,
                            windowRect: CGRect(x: x, y: y, width: w, height: h),
                            pageID: targetPageID,
                            sequence: seq
                        )
                    }
                    if converted.isEmpty {
                        pluginWindowTargetsBySource.removeValue(forKey: source)
                    } else {
                        pluginWindowTargetsBySource[source] = converted
                    }
                }
                .onChange(of: isLiveCanvasInteractiveMode) { _, interactive in
                    if interactive {
                        hoveredCanvasTarget = nil
                    }
                }
                .onAppear {
                    liveCanvasSize = canvasGeo.size
                    let winFrame = canvasGeo.frame(in: .global)
                    canvasRootWindowOrigin = winFrame.origin
                }
                .onChange(of: canvasGeo.size) { _, newSize in
                    liveCanvasSize = newSize
                    let winFrame = canvasGeo.frame(in: .global)
                    canvasRootWindowOrigin = winFrame.origin
                    NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                }
                .onChange(of: canvasGeo.frame(in: .global).origin) { _, newOrigin in
                    canvasRootWindowOrigin = newOrigin
                    NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isLiveThemeCanvasActive {
                LiveThemeCanvasDockView(
                    history: liveCanvasHistory,
                    allPageDescriptors: descriptors,
                    liveCanvasTargets: combinedCanvasTargets,
                    activePageID: isShowingCanvasShowcase ? "showcase" : activePage.id,
                    activePageTitle: isShowingCanvasShowcase ? L10n.tr("样本墙") : activePage.title,
                    selectedNode: $liveCanvasSelectedNode,
                    selectedTarget: $selectedCanvasTarget,
                    selectedTargetIDs: $selectedCanvasTargetIDs,
                    selectedStickerID: $selectedStickerID,
                    editScope: $liveCanvasEditScope,
                    copiedStyleOverride: $copiedStyleOverride,
                    editingStyleClassID: $editingStyleClassID,
                    onAddStickerKind: addSticker(kind:),
                    onSelectAllSameKind: {
                        guard let current = selectedCanvasTarget else { return }
                        let matches = combinedCanvasTargets.filter { $0.kind == current.kind }.map(\.id)
                        selectedCanvasTargetIDs = Set(matches)
                        liveCanvasEditScope = .element
                    },
                    onUndo: performLiveCanvasUndo,
                    onRedo: performLiveCanvasRedo
                ) {
                    isLiveThemeCanvasActive = false
                    isLiveCanvasInteractiveMode = false
                    isSpaceHeldInteractive = false
                    isShowingCanvasShowcase = false
                    isDraggingSidebarDock = false
                    hoveredDockZone = nil
                    hoveredCanvasTarget = nil
                    selectedCanvasTarget = nil
                    selectedCanvasTargetIDs = []
                    selectionBreadcrumbTargets = []
                    selectedStickerID = nil
                    editingStyleClassID = nil
                    liveCanvasEditScope = .element
                    themeManager.isLiveCanvasSelecting = false
                    NotificationCenter.default.post(
                        name: .oneBoardLiveThemeCanvasToggle,
                        object: nil,
                        userInfo: ["enabled": false]
                    )
                }
            }
        }
        .frame(minWidth: isLiveThemeCanvasActive ? 1160 : 960, minHeight: 680)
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
        .onReceive(ToolAccessController.shared.$showingTools.removeDuplicates()) { showingTools = $0 }
        .onChange(of: selectedTabRawValue) { previous, _ in
            if previous == SettingsTab.authorization.rawValue {
                ToolAccessController.shared.dismissPrompt()
                ToolAccessController.shared.showingTools = false
            }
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
            if !isEditingSidebar {
                let searchOv = themeManager.resolvedOverride(elementID: "sidebar:search", role: "sidebarSearch", pageID: "sidebar")
                let searchIconOv = themeManager.resolvedOverride(elementID: "sidebar:search:icon", role: "icon", pageID: "sidebar")
                let searchRadius = CGFloat(searchOv?.cornerRadius ?? 8)
                let searchPadScale = CGFloat(searchOv?.paddingScale ?? 1.0)
                let searchShadowOpacity = searchOv?.shadowOpacity ?? 0.0
                let searchShadowRadius = CGFloat(searchOv?.shadowRadius ?? (searchShadowOpacity > 0.005 ? 6 : 0))
                let searchTextColor = searchOv?.textColorHex.flatMap {
                    $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor))
                } ?? SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12 * CGFloat(searchIconOv?.fontScale ?? 1.0)))
                        .foregroundStyle(
                            (searchIconOv?.accentHex ?? searchIconOv?.textColorHex).flatMap {
                                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor))
                            } ?? .secondary
                        )
                        .opacity(searchIconOv?.isHidden == true ? 0.25 : (searchIconOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: "sidebar:search:icon", kind: .icon, label: L10n.tr("搜索图标"))
                    TextField(L10n.tr("搜索设置"), text: $search)
                        .textFieldStyle(.plain)
                        .foregroundStyle(searchTextColor)
                        .focused($sidebarSearchFocused)
                        .accessibilityIdentifier("settings.sidebar.search")
                        .onSubmit {
                            let results = resolvedGroups.flatMap(\.pages).filter {
                                $0.id != SettingsTab.plugins.rawValue && matches($0)
                            }
                            guard let page = Self.submittedPage(query: search, matches: results) else { return }
                            openSettingsPage(page, duration: 0.25)
                            // Return can reselect the field after SwiftUI has cleared its focus.
                            // End editing once the event has finished in this settings window.
                            DispatchQueue.main.async {
                                guard let window = NSApp.keyWindow, window.identifier?.rawValue == "SettingsWindow",
                                      let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
                                      editor.string.isEmpty else { return }
                                window.makeFirstResponder(nil)
                            }
                        }
                        .onExitCommand {
                            if search.isEmpty { sidebarSearchFocused = false } else { search = "" }
                        }
                    if !search.isEmpty {
                        Button {
                            search = ""
                            sidebarSearchFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 20, height: 22).contentShape(Rectangle())
                        }
                            .accessibilityLabel(L10n.tr("清空搜索"))
                            .buttonStyle(.plain).help(L10n.tr("清空搜索"))
                    }
                }
                .font(.system(size: 12 * CGFloat(searchOv?.fontScale ?? 1.0)))
                .padding(.horizontal, 9 * searchPadScale)
                .frame(height: max(24, 30 * searchPadScale))
                .background {
                    let startC = searchOv?.backgroundHex.flatMap {
                        $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear))
                    } ?? SettingsPalette.resolvedInputBackground(colorScheme: colorScheme)
                    if let endHex = searchOv?.backgroundEndHex, !endHex.isEmpty {
                        let endC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: endHex, fallback: .clear))
                        RoundedRectangle(cornerRadius: searchRadius, style: .continuous)
                            .fill(LinearGradient(colors: [startC, endC], startPoint: .leading, endPoint: .trailing))
                    } else {
                        RoundedRectangle(cornerRadius: searchRadius, style: .continuous)
                            .fill(startC)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: searchRadius, style: .continuous)
                        .strokeBorder(
                            searchOv?.borderColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) }
                                ?? (sidebarSearchFocused ? SettingsPalette.resolvedInputFocusBorder(colorScheme: colorScheme) : .clear),
                            lineWidth: CGFloat(searchOv?.borderWidth ?? 1.2)
                        )
                )
                .shadow(
                    color: Color.black.opacity(searchShadowOpacity),
                    radius: searchShadowOpacity > 0.005 ? searchShadowRadius : 0,
                    y: searchShadowOpacity > 0.005 ? 2 : 0
                )
                .opacity(searchOv?.isHidden == true ? 0.25 : (searchOv?.opacity ?? 1.0))
                .liveCanvasTarget(id: "sidebar:search", kind: .sidebarSearch, label: L10n.tr("侧栏搜索框"))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(resolvedGroups) { group in
                        let pages = group.pages.filter { $0.id != SettingsTab.plugins.rawValue && matches($0) }
                        if !pages.isEmpty {
                            navigationGroup(ResolvedSettingsGroup(id: group.id, title: group.title, pages: pages), allDescriptors: descriptors)
                        }
                    }
                    if !search.isEmpty && !isEditingSidebar {
                        Button {
                            pluginsToolbarBridge.marketQuery = search
                            pluginSectionTab = .market
                            selectedTabRawValue = SettingsTab.plugins.rawValue
                            search = ""
                        } label: {
                            Label(L10n.tr("在插件市场搜索"), systemImage: "magnifyingglass")
                                .font(.system(size: 12)).padding(10)
                        }.buttonStyle(.plain).foregroundStyle(SettingsPalette.accent)
                    }
                }
            }
            .liveCanvasScrollViewport()
            .scrollIndicators(.hidden)
            .hideAppKitScrollIndicators()

            let divOv = themeManager.resolvedOverride(elementID: "sidebar:divider", role: "divider", pageID: "sidebar")
            let divColor = (divOv?.borderColorHex ?? divOv?.backgroundHex).flatMap {
                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
            }
            Group {
                if let divColor {
                    Rectangle()
                        .fill(divColor)
                        .frame(height: max(0.5, CGFloat(divOv?.borderWidth ?? 1.0)))
                } else {
                    Divider()
                }
            }
            .opacity(divOv?.isHidden == true ? 0.0 : (divOv?.opacity ?? 0.45))
            .padding(.top, 6)
            .overlay {
                Color.clear.frame(height: 8)
                    .liveCanvasTarget(id: "sidebar:divider", kind: .divider, label: L10n.tr("侧栏分割线"))
            }

            if let market = descriptors.first(where: { $0.id == SettingsTab.plugins.rawValue }) {
                WorkspaceNavigationItem(title: market.title, icon: market.systemImage,
                    iconColor: Self.resolvedIconColor(market.iconColorName), targetID: market.id,
                    selected: resolveSelectedPage(in: descriptors).id == market.id, namespace: sidebarNamespace) {
                        openSettingsPage(market, duration: 0.25)
                    }
            }
            let orgOv = themeManager.resolvedOverride(elementID: "sidebar:organize", role: "button", pageID: "sidebar")
            let orgRadius = CGFloat(orgOv?.cornerRadius ?? 6)
            let orgBorderColor = orgOv?.borderColorHex.flatMap {
                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
            }
            let orgBorderWidth = CGFloat(orgOv?.borderWidth ?? (orgBorderColor != nil ? 1.0 : 0.0))
            let orgPadScale = CGFloat(orgOv?.paddingScale ?? 1.0)
            sidebarOrganizeBar
                .font(.system(size: 11.5 * CGFloat(orgOv?.fontScale ?? 1.0), weight: .medium))
                .foregroundStyle(
                    orgOv?.textColorHex.flatMap {
                        $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor))
                    } ?? sidebarMutedTextColor
                )
                .padding(.horizontal, 6 * orgPadScale)
                .padding(.vertical, (orgOv?.backgroundHex != nil || orgBorderWidth > 0) ? 4 * orgPadScale : 0)
                .background {
                    if let bgHex = orgOv?.backgroundHex, !bgHex.isEmpty {
                        RoundedRectangle(cornerRadius: orgRadius, style: .continuous)
                            .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear)))
                    }
                }
                .overlay {
                    if let orgBorderColor, orgBorderWidth > 0 {
                        RoundedRectangle(cornerRadius: orgRadius, style: .continuous)
                            .strokeBorder(orgBorderColor, lineWidth: orgBorderWidth)
                    }
                }
                .opacity(orgOv?.isHidden == true ? 0.25 : (orgOv?.opacity ?? 1.0))
                .padding(.top, 8)
                .liveCanvasTarget(id: "sidebar:organize", kind: .button, label: L10n.tr("侧栏整理栏"))
        }
        .padding(CGFloat(themeManager.effectiveTheme.sidebar.innerPadding))
        .padding(.top, 10)
        .frame(width: CGFloat(width))
        .sidebarSurfaceStyle()
        .liveCanvasTarget(id: "sidebar:container", kind: .sidebarContainer, label: L10n.tr("侧栏容器"))
        .overlay {
            SettingsMascotOverlay(targetPlacement: .sidebarBottom)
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
                size: 28,
                elementID: "topbar:brand:icon",
                canvasLabel: L10n.tr("品牌图标")
            )
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(resolvedGroups) { group in
                        ForEach(group.pages) { page in
                            let selected = page.id == activePage.id
                            let itemID = "topbar:item:\(page.id)"
                            let itemIconID = "topbar:icon:\(page.id)"
                            let itemTitleID = "topbar:item:title:\(page.id)"
                            let itemOv = themeManager.resolvedOverride(elementID: itemID, role: "sidebarItem", pageID: "sidebar")
                            let titleOv = themeManager.resolvedOverride(elementID: itemTitleID, role: "bodyText", pageID: "sidebar")
                            let itemRadius = CGFloat(itemOv?.cornerRadius ?? 8)
                            let itemPadScale = CGFloat(itemOv?.paddingScale ?? 1.0)
                            let itemBorderColor = itemOv?.borderColorHex.flatMap {
                                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
                            }
                            let itemBorderWidth = CGFloat(itemOv?.borderWidth ?? (itemBorderColor != nil ? 1.0 : 0.0))
                            let defaultFg = selected ? SettingsPalette.accent : Color.primary
                            let itemFg = itemOv?.textColorHex.flatMap {
                                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor))
                            } ?? defaultFg
                            let titleFg = titleOv?.textColorHex.flatMap {
                                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor))
                            } ?? itemFg
                            Button {
                                openSettingsPage(page, duration: 0.25)
                            } label: {
                                HStack(spacing: 5) {
                                    OneBoardCustomIconView(
                                        targetID: page.id,
                                        defaultSymbol: page.systemImage,
                                        defaultColor: Self.resolvedIconColor(page.iconColorName),
                                        size: 16,
                                        elementID: itemIconID,
                                        canvasLabel: "\(page.title) · \(L10n.tr("图标"))"
                                    )
                                    Text(page.title)
                                        .font(.system(
                                            size: 12 * CGFloat(itemOv?.fontScale ?? 1.0) * CGFloat(titleOv?.fontScale ?? 1.0),
                                            weight: selected ? .semibold : .medium
                                        ))
                                        .foregroundStyle(titleFg)
                                        .opacity(titleOv?.isHidden == true ? 0.25 : (titleOv?.opacity ?? 1.0))
                                        .lineLimit(1)
                                        .liveCanvasTarget(id: itemTitleID, kind: .bodyText, label: "\(page.title) · \(L10n.tr("文字"))")
                                }
                                .padding(.horizontal, 9 * itemPadScale)
                                .padding(.vertical, 6 * itemPadScale)
                                .background(
                                    itemOv?.backgroundHex.flatMap {
                                        $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear))
                                    } ?? (selected ? SettingsPalette.accent.opacity(0.14) : SettingsPalette.hover.opacity(0.45)),
                                    in: RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                                )
                                .overlay {
                                    if let itemBorderColor, itemBorderWidth > 0 {
                                        RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                                            .strokeBorder(itemBorderColor, lineWidth: itemBorderWidth)
                                    }
                                }
                                .foregroundStyle(itemFg)
                                .opacity(itemOv?.isHidden == true ? 0.25 : (itemOv?.opacity ?? 1.0))
                            }
                            .buttonStyle(.plain)
                            .liveCanvasTarget(id: itemID, kind: .sidebarItem, label: page.title)
                        }
                    }
                }
            }
            .hideAppKitScrollIndicators()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .sidebarSurfaceStyle(elementID: "topbar:container")
        .liveCanvasTarget(id: "topbar:container", kind: .sidebarContainer, label: L10n.tr("顶部导航栏"))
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
                    search = ""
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
        let headerOv = themeManager.resolvedOverride(elementID: "pageHeader:bar:\(activePage.id)", role: "pageHeaderBar", pageID: activePage.id)
        let headerRadius = CGFloat(headerOv?.cornerRadius ?? 0)
        let headerBlur = min(24.0, max(0.0, headerOv?.blur ?? 0.0))
        let headerMaterial: Material = headerBlur >= 16 ? .regularMaterial : (headerBlur >= 8 ? .thinMaterial : .ultraThinMaterial)
        let headerBorderColor = headerOv?.borderColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
        }
        let headerBorderWidth = CGFloat(headerOv?.borderWidth ?? (headerBorderColor != nil ? 1.0 : 0.0))
        let headerTopAccentColor = headerOv?.topAccentHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue))
        }
        let headerCornerBadge = headerOv?.cornerBadge?.trimmingCharacters(in: .whitespacesAndNewlines)
        let headerShadowOpacity = min(0.45, max(0.0, headerOv?.shadowOpacity ?? 0.0))
        let headerShadowRadius = CGFloat(min(28.0, max(0.0, headerOv?.shadowRadius ?? (headerShadowOpacity > 0.005 ? 8 : 0))))
        let headerShadowColor = headerOv?.shadowColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .black))
        } ?? Color.black
        let headerPadScale = CGFloat(headerOv?.paddingScale ?? 1.0)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                SettingsBadgeIcon(
                    symbol: activePage.systemImage,
                    color: Self.resolvedIconColor(activePage.iconColorName),
                    size: 28,
                    targetID: activePage.id,
                    elementID: "pageHeader:icon:\(activePage.id)",
                    canvasLabel: L10n.tr("页眉图标")
                )
                let hdrOv = themeManager.resolvedOverride(elementID: "pageHeader:\(activePage.id)", role: "pageHeader", pageID: activePage.id)
                let hdrRadius = CGFloat(hdrOv?.cornerRadius ?? 0)
                let hdrBorderColor = hdrOv?.borderColorHex.flatMap {
                    $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
                }
                let hdrBorderWidth = CGFloat(hdrOv?.borderWidth ?? (hdrBorderColor != nil ? 1.0 : 0.0))
                let hdrPadScale = CGFloat(hdrOv?.paddingScale ?? 1.0)
                let hdrShadowOpacity = min(0.45, max(0.0, hdrOv?.shadowOpacity ?? 0.0))
                let hdrShadowRadius = CGFloat(min(28.0, max(0.0, hdrOv?.shadowRadius ?? (hdrShadowOpacity > 0.005 ? 6 : 0))))
                Text(activePage.title)
                    .font(OneBoardFontResolver.font(
                        size: 24 * themeManager.resolvedStyle.fontScale * themeManager.resolvedStyle.pageTitleScale * (hdrOv?.fontScale ?? 1.0),
                        weight: themeManager.resolvedStyle.headingWeightBold ? .bold : .semibold
                    ))
                    .foregroundStyle(hdrOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                    .padding(.horizontal, (hdrOv?.backgroundHex != nil || hdrBorderWidth > 0) ? 6 * hdrPadScale : 0)
                    .padding(.vertical, (hdrOv?.backgroundHex != nil || hdrBorderWidth > 0) ? 2 * hdrPadScale : 0)
                    .background {
                        if let bgHex = hdrOv?.backgroundHex, !bgHex.isEmpty {
                            RoundedRectangle(cornerRadius: hdrRadius, style: .continuous)
                                .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear)))
                        }
                    }
                    .overlay {
                        if let hdrBorderColor, hdrBorderWidth > 0 {
                            RoundedRectangle(cornerRadius: hdrRadius, style: .continuous)
                                .strokeBorder(hdrBorderColor, lineWidth: hdrBorderWidth)
                        }
                    }
                    .shadow(
                        color: Color.black.opacity(hdrShadowOpacity),
                        radius: hdrShadowOpacity > 0.005 ? hdrShadowRadius : 0,
                        y: hdrShadowOpacity > 0.005 ? 2 : 0
                    )
                    .opacity(hdrOv?.isHidden == true ? 0.25 : (hdrOv?.opacity ?? 1.0))
                    .liveCanvasTarget(id: "pageHeader:\(activePage.id)", kind: .pageHeader, label: L10n.tr("页眉标题"))
                Spacer()
                if activePage.id == SettingsTab.plugins.rawValue {
                    let moreOv = themeManager.resolvedOverride(elementID: "pageHeader:moreButton", role: "iconButton", pageID: activePage.id)
                    let moreCorner = CGFloat(moreOv?.cornerRadius ?? 14)
                    let moreBorderColor = moreOv?.borderColorHex.flatMap {
                        $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
                    }
                    let moreBorderWidth = CGFloat(moreOv?.borderWidth ?? (moreBorderColor != nil ? 1.0 : 0.0))
                    let moreSize = 28 * CGFloat(moreOv?.paddingScale ?? 1.0)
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
                                .font(.system(size: 15 * CGFloat(moreOv?.fontScale ?? 1.0), weight: .medium))
                                .foregroundStyle(
                                    (moreOv?.accentHex ?? moreOv?.textColorHex).flatMap {
                                        $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor))
                                    } ?? .secondary
                                )
                                .frame(width: moreSize, height: moreSize)
                                .background(
                                    moreOv?.backgroundHex.flatMap {
                                        $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear))
                                    } ?? Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: moreCorner, style: .continuous)
                                )
                                .overlay {
                                    if let moreBorderColor, moreBorderWidth > 0 {
                                        RoundedRectangle(cornerRadius: moreCorner, style: .continuous)
                                            .strokeBorder(moreBorderColor, lineWidth: moreBorderWidth)
                                    }
                                }
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .opacity(moreOv?.isHidden == true ? 0.25 : (moreOv?.opacity ?? 1.0))
                        .help(L10n.tr("更多选项与开发者工具"))
                        .liveCanvasTarget(id: "pageHeader:moreButton", kind: .iconButton, label: L10n.tr("更多菜单按钮"))
                    }
                }
            }
            .padding(.horizontal, 28 * headerPadScale)
            .padding(.top, 20 * headerPadScale)
            .padding(.bottom, (activePage.id == SettingsTab.authorization.rawValue ? 12 : 16) * headerPadScale)
            .background {
                let headerShape = RoundedRectangle(cornerRadius: headerRadius, style: .continuous)
                ZStack {
                    if headerBlur > 0.5 {
                        headerShape.fill(headerMaterial)
                    }
                    if let bgHex = headerOv?.backgroundHex, !bgHex.isEmpty {
                        let startC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear))
                        if let endHex = headerOv?.backgroundEndHex, !endHex.isEmpty {
                            let endC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: endHex, fallback: .clear))
                            headerShape.fill(LinearGradient(colors: [startC, endC], startPoint: .leading, endPoint: .trailing))
                        } else {
                            headerShape.fill(startC)
                        }
                    }
                }
            }
            .overlay(alignment: .top) {
                if let headerTopAccentColor {
                    headerTopAccentColor
                        .frame(height: 3)
                        .frame(maxWidth: .infinity)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: headerRadius, style: .continuous))
            .overlay {
                if let headerBorderColor, headerBorderWidth > 0 {
                    RoundedRectangle(cornerRadius: headerRadius, style: .continuous)
                        .strokeBorder(headerBorderColor, lineWidth: headerBorderWidth)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let badge = headerCornerBadge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SettingsPalette.onAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(headerTopAccentColor ?? SettingsPalette.accent, in: Capsule())
                        .padding(.top, 6)
                        .padding(.trailing, 8)
                        .allowsHitTesting(false)
                }
            }
            .shadow(
                color: headerShadowColor.opacity(headerShadowOpacity),
                radius: headerShadowOpacity > 0.005 ? headerShadowRadius : 0,
                y: headerShadowOpacity > 0.005 ? 2 : 0
            )
            .opacity(headerOv?.isHidden == true ? 0.25 : (headerOv?.opacity ?? 1.0))
            .liveCanvasTarget(id: "pageHeader:bar:\(activePage.id)", kind: .pageHeaderBar, label: L10n.tr("页眉栏"))

            if activePage.id == SettingsTab.authorization.rawValue {
                SettingsSegmentedPicker(selection: Binding(get: { showingTools }, set: {
                    ToolAccessController.shared.showingTools = $0
                }), options: [SettingsPickerOption(false, L10n.tr("系统权限")),
                              SettingsPickerOption(true, L10n.tr("AI 工具访问"))], compact: true)
                .padding(.horizontal, 28)
                .padding(.bottom, 10)
            }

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

            if isShowingCanvasShowcase && isLiveThemeCanvasActive {
                LiveThemeCanvasShowcaseView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                pageContent(for: activePage, allDescriptors: descriptors)
                    .id(activePage.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .overlay {
            if isLiveThemeCanvasActive && liveCanvasSelectedNode == .card && selectedCanvasTarget == nil && selectedStickerID == nil {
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
                .padding(.top, 64)
            }
        }
        .contentShape(Rectangle())
    }

    static func isPlausiblePluginTargetRect(
        _ rect: CGRect,
        kind: LiveCanvasElementKind,
        canvasSize: CGSize,
        slotRects: [CGRect]
    ) -> Bool {
        guard rect.minX.isFinite, rect.minY.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.width > 1, rect.height > 1 else {
            return false
        }
        guard rect.minX >= -8, rect.minY >= -8 else {
            return false
        }
        if canvasSize.width > 100 && canvasSize.height > 100 {
            if rect.width >= canvasSize.width - 12 && rect.height >= canvasSize.height - 12 {
                return false
            }
        }
        if kind == .icon && (rect.width > 160 || rect.height > 160) {
            return false
        }
        if !slotRects.isEmpty {
            return slotRects.contains { $0.insetBy(dx: -12, dy: -12).contains(rect) }
        }
        return true
    }

    static func clippedPluginTargetRect(
        _ rect: CGRect,
        kind: LiveCanvasElementKind,
        canvasSize: CGSize,
        slotRects: [CGRect]
    ) -> CGRect? {
        guard rect.minX.isFinite, rect.minY.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.width > 1, rect.height > 1 else {
            return nil
        }
        if canvasSize.width > 100 && canvasSize.height > 100 {
            if rect.width >= canvasSize.width - 12 && rect.height >= canvasSize.height - 12 {
                return nil
            }
        }
        if kind == .icon && (rect.width > 160 || rect.height > 160) {
            return nil
        }
        if !slotRects.isEmpty {
            var bestRect: CGRect?
            var bestArea: CGFloat = 0
            for slot in slotRects {
                let intersected = rect.intersection(slot)
                guard !intersected.isNull, intersected.width > 1, intersected.height > 1 else { continue }
                let area = intersected.width * intersected.height
                if area > bestArea {
                    bestArea = area
                    bestRect = intersected
                }
            }
            return bestRect
        }
        guard rect.minX >= -8, rect.minY >= -8 else {
            return nil
        }
        return rect
    }

    static func resolvedLiveTarget(
        for selected: LiveCanvasTargetFrame?,
        in targets: [LiveCanvasTargetFrame]
    ) -> LiveCanvasTargetFrame? {
        guard let selected else { return nil }
        return targets.first(where: { $0.id == selected.id })
    }

    static func mergedCanvasTargets(
        hostTargets: [LiveCanvasTargetFrame],
        pluginTargetsBySource: [String: [RawPluginCanvasTarget]],
        rootOrigin: CGPoint,
        canvasSize: CGSize
    ) -> [LiveCanvasTargetFrame] {
        var seen = Set<String>()
        var result: [LiveCanvasTargetFrame] = []
        var slotRects: [CGRect] = []
        for item in hostTargets {
            if seen.insert(item.id).inserted { result.append(item) }
            if item.kind == .pluginSlot { slotRects.append(item.rect) }
        }
        let sortedPluginTargets = pluginTargetsBySource.values
            .flatMap { $0 }
            .sorted { $0.sequence > $1.sequence }
        for item in sortedPluginTargets {
            let localRect = CGRect(
                x: item.windowRect.minX - rootOrigin.x,
                y: item.windowRect.minY - rootOrigin.y,
                width: item.windowRect.width,
                height: item.windowRect.height
            )
            guard let clippedRect = clippedPluginTargetRect(
                localRect,
                kind: item.kind,
                canvasSize: canvasSize,
                slotRects: slotRects
            ) else { continue }
            if seen.insert(item.id).inserted {
                result.append(LiveCanvasTargetFrame(
                    id: item.id,
                    kind: item.kind,
                    label: item.label,
                    rect: clippedRect,
                    pageID: item.pageID
                ))
            }
        }
        return result
    }

    private var combinedCanvasTargets: [LiveCanvasTargetFrame] {
        Self.mergedCanvasTargets(
            hostTargets: liveCanvasTargets,
            pluginTargetsBySource: pluginWindowTargetsBySource,
            rootOrigin: canvasRootWindowOrigin,
            canvasSize: liveCanvasSize
        )
    }

    private func handleCanvasClick(
        at rootPoint: CGPoint,
        modifiers: NSEvent.ModifierFlags = [],
        clickCount: Int = 1,
        descriptors: [SettingsPageDescriptor] = [],
        fallbackTargets: [LiveCanvasTargetFrame] = []
    ) {
        let rawStack = hitTestCanvasStack(at: rootPoint, fallbackTargets: fallbackTargets)
        let isCommand = modifiers.contains(.command)
        let isShift = modifiers.contains(.shift)

        // ⌘+点击侧栏项：无需退出选择模式直接切页
        if isCommand, let navItem = rawStack.first(where: { $0.id.hasPrefix("sidebar:item:") || $0.id.hasPrefix("topbar:item:") }) {
            let prefix = navItem.id.hasPrefix("sidebar:item:") ? "sidebar:item:" : "topbar:item:"
            let targetPageID = String(navItem.id.dropFirst(prefix.count))
            if let page = descriptors.first(where: { $0.id == targetPageID }) {
                isShowingCanvasShowcase = false
                openSettingsPage(page, duration: 0.2)
                selectedCanvasTarget = nil
                lastCanvasClickPoint = nil
                selectedCanvasTargetIDs = []
                selectionBreadcrumbTargets = []
                pluginWindowTargetsBySource = [:]
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    NotificationCenter.default.post(name: .oneBoardLiveCanvasRequestRefresh, object: nil)
                }
                return
            }
        }

        if let first = rawStack.first, first.kind == .sticker, first.id.hasPrefix("sticker:") {
            let sid = String(first.id.dropFirst("sticker:".count))
            selectedStickerID = sid
            selectedCanvasTarget = nil
            lastCanvasClickPoint = nil
            selectedCanvasTargetIDs = []
            selectionBreadcrumbTargets = []
            return
        }
        selectedStickerID = nil
        editingStyleClassID = nil

        guard !rawStack.isEmpty else {
            selectedCanvasTarget = nil
            lastCanvasClickPoint = nil
            selectedCanvasTargetIDs = []
            selectionBreadcrumbTargets = []
            liveCanvasSelectedNode = .background
            return
        }

        // 悬停与点击共用同一套候选栈解析：仅当存在比 pluginSlot 更细的节点时才跳过 pluginSlot，避免被 windowBackground 反向吞掉。
        let finalStack = Self.resolvedSelectableStack(from: rawStack)

        // Shift+点击：多选切换并进入 L4 批量编辑
        if isShift, let top = finalStack.first {
            if selectedCanvasTargetIDs.contains(top.id) {
                selectedCanvasTargetIDs.remove(top.id)
                if selectedCanvasTarget?.id == top.id {
                    selectedCanvasTarget = combinedCanvasTargets.first(where: { selectedCanvasTargetIDs.contains($0.id) })
                }
            } else {
                selectedCanvasTargetIDs.insert(top.id)
                selectedCanvasTarget = top
            }
            lastCanvasClickPoint = nil
            liveCanvasEditScope = .element
            selectionBreadcrumbTargets = finalStack.reversed()
            if let sel = selectedCanvasTarget {
                liveCanvasSelectedNode = mappedCanvasNode(for: sel.kind)
            }
            return
        }

        // 更新面包屑（从外层到内层）
        selectionBreadcrumbTargets = finalStack.reversed()

        if let picked = Self.nextSelectedTarget(
            in: finalStack,
            currentTargetID: selectedCanvasTarget?.id,
            clickPoint: rootPoint,
            lastClickPoint: lastCanvasClickPoint,
            isCommand: isCommand
        ) {
            selectedCanvasTarget = picked
            selectedCanvasTargetIDs = [picked.id]
            liveCanvasSelectedNode = mappedCanvasNode(for: picked.kind)
            lastCanvasClickPoint = rootPoint
        }
    }

    static func resolvedSelectableStack(from rawStack: [LiveCanvasTargetFrame]) -> [LiveCanvasTargetFrame] {
        let hasFinerThanPluginSlot = rawStack.contains {
            $0.kind.hitPriority > LiveCanvasElementKind.pluginSlot.hitPriority
        }
        guard hasFinerThanPluginSlot else {
            return rawStack
        }
        let filtered = rawStack.filter { $0.kind != .pluginSlot }
        return filtered.isEmpty ? rawStack : filtered
    }

    static func nextSelectedTarget(
        in stack: [LiveCanvasTargetFrame],
        currentTargetID: String?,
        clickPoint: CGPoint,
        lastClickPoint: CGPoint?,
        isCommand: Bool,
        samePointTolerance: CGFloat = 4.0
    ) -> LiveCanvasTargetFrame? {
        guard !stack.isEmpty else { return nil }
        if isCommand {
            return stack[0]
        }
        let isSamePoint = lastClickPoint.map {
            hypot(clickPoint.x - $0.x, clickPoint.y - $0.y) <= samePointTolerance
        } ?? false
        if isSamePoint,
           let currentTargetID,
           let idx = stack.firstIndex(where: { $0.id == currentTargetID }),
           stack.count > 1 {
            return stack[(idx + 1) % stack.count]
        }
        return stack[0]
    }

    private func hitTestCanvasStack(at rootPoint: CGPoint, fallbackTargets: [LiveCanvasTargetFrame] = []) -> [LiveCanvasTargetFrame] {
        var pool = combinedCanvasTargets
        var seenIDs = Set(pool.map(\.id))
        let hasExplicitPluginTargets = !pluginWindowTargetsBySource.isEmpty
        for fb in fallbackTargets {
            // 若该插件已通过 SDK 精准上报，则仅用 AX 兜底补充未被覆盖的细小元素
            if !hasExplicitPluginTargets || fb.kind != .settingsCard {
                if seenIDs.insert(fb.id).inserted {
                    pool.append(fb)
                }
            }
        }
        let candidates = pool.filter { $0.rect.contains(rootPoint) }
        return candidates.sorted { lhs, rhs in
            if lhs.kind.hitPriority != rhs.kind.hitPriority {
                return lhs.kind.hitPriority > rhs.kind.hitPriority
            }
            let lhsArea = lhs.rect.width * lhs.rect.height
            let rhsArea = rhs.rect.width * rhs.rect.height
            return lhsArea < rhsArea
        }
    }

    static func shouldShowSidebarOverlay(
        isCanvasActive: Bool,
        selectedStickerID: String?,
        selectedNode: LiveCanvasNode,
        selectedTargetKind: LiveCanvasElementKind?
    ) -> Bool {
        guard isCanvasActive, selectedStickerID == nil else { return false }
        if let selectedTargetKind {
            return selectedTargetKind == .sidebarContainer
        }
        return selectedNode == .sidebar
    }

    static func mappedCanvasNode(for kind: LiveCanvasElementKind) -> LiveCanvasNode {
        switch kind {
        case .windowBackground, .pluginSlot, .statusBadge: return .background
        case .sidebarContainer, .sidebarItem, .sidebarGroupHeader, .brandHeader: return .sidebar
        case .settingsCard, .subCard, .cardRow, .divider, .themeSwatchCard, .swatchPreview: return .card
        case .sidebarSearch, .button, .primaryButton, .secondaryButton, .iconButton, .dropdown, .toggle, .input, .segmented, .control: return .controls
        case .pageHeaderBar, .pageHeader, .sectionHeader, .sectionFooter, .bodyText, .cardTitle, .cardSubtitle: return .typography
        case .icon, .sticker: return .icon
        }
    }

    private func mappedCanvasNode(for kind: LiveCanvasElementKind) -> LiveCanvasNode {
        Self.mappedCanvasNode(for: kind)
    }

    private func addSticker(kind: OneBoardCanvasSticker.Kind) {
        guard var draft = themeManager.draftTheme else { return }
        let sticker: OneBoardCanvasSticker
        switch kind {
        case .image:
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.png, .svg, .image]
            panel.allowsMultipleSelection = false
            panel.title = L10n.tr("选择贴纸图片 (PNG / SVG)")
            guard panel.runModal() == .OK, let url = panel.url,
                  let rel = try? themeManager.stageDraftStickerImage(from: url) else { return }
            sticker = OneBoardCanvasSticker(
                name: url.deletingPathExtension().lastPathComponent,
                kind: .image,
                value: rel,
                xRatio: 0.84,
                yRatio: 0.80,
                width: 132
            )
        case .emoji:
            sticker = OneBoardCanvasSticker(
                name: L10n.tr("Emoji 贴纸"),
                kind: .emoji,
                value: "✨",
                xRatio: 0.82,
                yRatio: 0.24,
                width: 68
            )
        case .sfSymbol:
            sticker = OneBoardCanvasSticker(
                name: L10n.tr("符号贴纸"),
                kind: .sfSymbol,
                value: "sparkles",
                xRatio: 0.80,
                yRatio: 0.30,
                width: 64,
                colorHex: draft.light.accent
            )
        case .text:
            sticker = OneBoardCanvasSticker(
                name: L10n.tr("文字标签"),
                kind: .text,
                value: "ONEBOARD",
                xRatio: 0.78,
                yRatio: 0.84,
                width: 128,
                colorHex: draft.light.onAccent,
                backgroundHex: draft.light.accent,
                cornerRadius: 10,
                shadowRadius: 4
            )
        }
        draft.stickers.append(sticker)
        themeManager.updateDraft(draft)
        selectedStickerID = sticker.id
        selectedCanvasTarget = nil
    }

    private func duplicateSticker(id: String) {
        guard var draft = themeManager.draftTheme,
              let original = draft.stickers.first(where: { $0.id == id }) else { return }
        var copy = original
        copy.id = UUID().uuidString
        copy.name = original.name + " 副本"
        copy.xRatio = min(0.95, original.xRatio + 0.04)
        copy.yRatio = min(0.95, original.yRatio + 0.04)
        draft.stickers.append(copy)
        themeManager.updateDraft(draft)
        selectedStickerID = copy.id
    }

    private func deleteSelectedSticker() {
        guard let sid = selectedStickerID, var draft = themeManager.draftTheme else { return }
        draft.stickers.removeAll { $0.id == sid }
        themeManager.updateDraft(draft)
        selectedStickerID = nil
    }

    private func nudgeSelectedSticker(by delta: CGSize) {
        guard let sid = selectedStickerID,
              liveCanvasSize.width > 1, liveCanvasSize.height > 1,
              var draft = themeManager.draftTheme,
              let idx = draft.stickers.firstIndex(where: { $0.id == sid }),
              !draft.stickers[idx].isLocked else { return }
        draft.stickers[idx].xRatio = min(1.0, max(0.0, draft.stickers[idx].xRatio + Double(delta.width / liveCanvasSize.width)))
        draft.stickers[idx].yRatio = min(1.0, max(0.0, draft.stickers[idx].yRatio + Double(delta.height / liveCanvasSize.height)))
        themeManager.updateDraft(draft)
    }

    private func performLiveCanvasUndo() {
        guard let current = themeManager.draftTheme,
              let prev = liveCanvasHistory.undo(current: current) else { return }
        themeManager.updateDraft(prev)
    }

    private func performLiveCanvasRedo() {
        guard let current = themeManager.draftTheme,
              let next = liveCanvasHistory.redo(current: current) else { return }
        themeManager.updateDraft(next)
    }

    private static let coreLockedBuiltinTabs: Set<SettingsTab> = [.appSettings, .plugins]

    private func matches(_ page: SettingsPageDescriptor) -> Bool {
        guard !search.isEmpty && !isEditingSidebar else { return true }
        return Self.matches(page, query: search, appManagement: pluginRegistry.isActive(OneBoardPluginID.appUninstaller),
                            finder: pluginRegistry.isActive(OneBoardPluginID.finderEnhancements),
                            staging: pluginRegistry.isActive(OneBoardPluginID.fileStaging),
                            gateway: pluginRegistry.isActive(OneBoardPluginID.gateway),
                            capture: pluginRegistry.isActive(OneBoardPluginID.networkCapture))
    }

    private var collapsed: Set<String> { Set(foldedGroups.split(separator: ",").map(String.init)) }


    private func openSettingsPage(_ page: SettingsPageDescriptor, duration: Double) {
        sidebarSearchFocused = false
        withAnimation(reduceMotion ? nil : .spring(response: duration, dampingFraction: 0.85)) {
            if page.id == SettingsTab.files.rawValue { fileSearch = search }
            if page.id == SettingsTab.authorization.rawValue, !search.isEmpty {
                ToolAccessController.shared.showingTools = Self.matchesToolAccess(search)
            }
            if let group = layoutStore.resolvedGroups(from: allPageDescriptors, includeHidden: false).first(where: { $0.pages.contains(page) }) {
                foldedGroups = collapsed.subtracting([group.id.rawValue]).sorted().joined(separator: ",")
            }
            selectedTabRawValue = Self.searchDestination(page, query: search)
            search = ""
        }
    }

    nonisolated static let themePluginID = "com.oneboard.plugin.theme-studio"
    nonisolated static let themePageID = SettingsPageDescriptor.pluginPageID(pluginID: themePluginID, pageID: "appearance")

    private var allPageDescriptors: [SettingsPageDescriptor] {
        Self.pageDescriptors(pluginPages: pluginStore.activePluginSettingsPages(), isTabVisible: isTabVisible)
    }

    static func pageDescriptors(
        pluginPages: [(pluginID: String, kind: OneBoardPluginKind, page: OneBoardPluginSettingsPageManifest)],
        isTabVisible: (SettingsTab) -> Bool
    ) -> [SettingsPageDescriptor] {
        let builtinSpec: [(SettingsGroupID, [SettingsTab])] = [
            (.dailyTools, [.history, .screenshotHistory, .translation, .schedule, .files]),
            (.system, [.launcher, .macStatus, .gateway, .appManager]),
            (.aiHub, [.aiModels, .intelligence]),
            (.app, [.appSettings, .appearance, .menuLayout, .hotkeys, .authorization, .storage, .plugins]),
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
        var registered = Set(list.map(\.id))
        for entry in pluginPages {
            let page = entry.page
            let pageID = SettingsPageDescriptor.pluginPageID(pluginID: entry.pluginID, pageID: page.id)
            // Only the official studio is embedded. Third-party titles are not identifiers.
            guard pageID != themePageID, registered.insert(pageID).inserted else { continue }
            let source: SettingsPageSource
            if entry.kind == .nativeBundle, let slot = page.slot, !slot.isEmpty {
                source = .nativePlugin(pluginID: entry.pluginID, slot: slot)
            } else {
                source = .jsSchemaPlugin(pluginID: entry.pluginID, page: page)
            }
            list.append(SettingsPageDescriptor(
                id: pageID,
                title: (entry.pluginID == OneBoardPluginID.screenMemory || entry.pluginID == PanelTool.remoteID)
                    ? L10n.tr(page.title) : page.title,
                subtitle: page.subtitle ?? "",
                systemImage: page.icon ?? "puzzlepiece.extension.fill",
                iconColorName: page.iconColor ?? "purple",
                defaultGroup: entry.pluginID == PanelTool.remoteID ? .system : SettingsGroupID.resolve(page.group),
                isCoreLocked: false,
                source: source
            ))
        }
        return list
    }

    private func resolveSelectedPage(in descriptors: [SettingsPageDescriptor]) -> SettingsPageDescriptor {
        if showingTools, selectedTabRawValue == SettingsTab.authorization.rawValue,
           let page = descriptors.first(where: { $0.id == selectedTabRawValue }) { return page }
        if let direct = descriptors.first(where: { $0.id == selectedTabRawValue }),
           direct.isCoreLocked || !layoutStore.isHidden(direct.id) {
            return direct
        }
        var resolvedBuiltin = SettingsTab.resolve(selectedTabRawValue)
        if resolvedBuiltin.isProviderTab { resolvedBuiltin = .aiModels }
        if resolvedBuiltin == .history && !isTabVisible(.history) { resolvedBuiltin = .screenshotHistory }
        if resolvedBuiltin == .screenshotHistory && !isTabVisible(.screenshotHistory) { resolvedBuiltin = .history }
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
        case .schedule, .calendar, .appManager: return "red"
        case .menuLayout, .screenshotHistory, .recognition, .aiAccounts, .geminiAccounts, .authorization, .storage, .mouseScrolling: return "blue"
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
        case .history, .general:
            return pluginRegistry.isActive(OneBoardPluginID.clipboard)
        case .screenshotHistory:
            return pluginRegistry.isActive(OneBoardPluginID.screenshot)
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
        case .launcher, .mouseScrolling:
            return pluginRegistry.isActive(OneBoardPluginID.launcher)
                || pluginRegistry.isActive(OneBoardPluginID.mouseScrolling)
        case .macStatus:
            return pluginRegistry.isActive(OneBoardPluginID.systemStatus)
        case .gateway:
            return pluginRegistry.isActive(OneBoardPluginID.gateway)
        case .appManager:
            return pluginRegistry.isActive(OneBoardPluginID.appUninstaller)
        case .aiModels:
            return pluginRegistry.isActive(OneBoardPluginID.aiModels) || pluginRegistry.isActive(OneBoardPluginID.aiAccounts)
        case .aiAccounts, .codexAccounts, .claudeAccounts, .geminiAccounts, .deepseekAccounts:
            return pluginRegistry.isActive(OneBoardPluginID.aiAccounts)
        case .intelligence:
            return pluginRegistry.isActive(OneBoardPluginID.localIntelligence)
        case .authorization:
            return true
        case .appSettings, .appearance, .menuLayout, .hotkeys, .plugins, .storage, .iCloud, .about:
            return true
        }
    }

    @ViewBuilder
    private func navigationGroup(_ group: ResolvedSettingsGroup, allDescriptors: [SettingsPageDescriptor]) -> some View {
        let useMonochrome = themeManager.resolvedStyle.sidebarIconStyle == .monochrome
        let resolvedSelectedID = resolveSelectedPage(in: allDescriptors).id
        VStack(alignment: .leading, spacing: 0) {
            let folded = collapsed.contains(group.id.rawValue) && !isEditingSidebar && search.isEmpty
            let grpID = "sidebar:group:\(group.id.rawValue)"
            let grpOv = themeManager.resolvedOverride(elementID: grpID, role: "sidebarGroupHeader", pageID: "sidebar")
            let chevronID = "sidebar:group:\(group.id.rawValue):chevron"
            let chevronOv = themeManager.resolvedOverride(elementID: chevronID, role: "icon", pageID: "sidebar")
            let grpRadius = CGFloat(grpOv?.cornerRadius ?? 0)
            let grpBorderColor = grpOv?.borderColorHex.flatMap {
                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
            }
            let grpBorderWidth = CGFloat(grpOv?.borderWidth ?? (grpBorderColor != nil ? 1.0 : 0.0))
            let grpPadScale = CGFloat(grpOv?.paddingScale ?? 1.0)
            Button {
                var ids = collapsed
                if folded { ids.remove(group.id.rawValue) } else { ids.insert(group.id.rawValue) }
                foldedGroups = ids.sorted().joined(separator: ",")
            } label: {
                HStack {
                    Text(group.title)
                    Spacer()
                    if !isEditingSidebar && search.isEmpty {
                        Image(systemName: folded ? "chevron.right" : "chevron.down")
                            .font(.system(size: 9 * CGFloat(chevronOv?.fontScale ?? 1.0)))
                            .foregroundStyle(
                                (chevronOv?.accentHex ?? chevronOv?.textColorHex).flatMap {
                                    $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor))
                                } ?? (grpOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? sidebarMutedTextColor)
                            )
                            .opacity(chevronOv?.isHidden == true ? 0.25 : (chevronOv?.opacity ?? 1.0))
                            .liveCanvasTarget(id: chevronID, kind: .icon, label: "\(group.title) · \(L10n.tr("折叠图标"))")
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(isEditingSidebar || !search.isEmpty)
                .font(.system(
                    size: 11 * CGFloat(grpOv?.fontScale ?? 1.0),
                    weight: .medium
                ))
                .foregroundStyle(
                    grpOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) }
                        ?? sidebarMutedTextColor
                )
                .padding(.horizontal, 13 * grpPadScale)
                .padding(.top, 10 * grpPadScale)
                .padding(.bottom, 5 * grpPadScale)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if let bgHex = grpOv?.backgroundHex, !bgHex.isEmpty {
                        RoundedRectangle(cornerRadius: grpRadius, style: .continuous)
                            .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear)))
                    }
                }
                .overlay {
                    if let grpBorderColor, grpBorderWidth > 0 {
                        RoundedRectangle(cornerRadius: grpRadius, style: .continuous)
                            .strokeBorder(grpBorderColor, lineWidth: grpBorderWidth)
                    }
                }
                .opacity(grpOv?.isHidden == true ? 0.25 : (grpOv?.opacity ?? 1.0))
                .liveCanvasTarget(id: grpID, kind: .sidebarGroupHeader, label: group.title)
                .dropDestination(for: String.self) { items, _ in
                    guard isEditingSidebar, items.count == 1, let draggedID = items.first,
                          draggedID != SettingsTab.plugins.rawValue,
                          allDescriptors.contains(where: { $0.id == draggedID }) else { return false }
                    layoutStore.movePage(draggedID, toGroup: group.id, before: nil, allDescriptors: allDescriptors)
                    return true
                }

            ForEach(folded ? [] : group.pages) { page in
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
                        Text(page.sidebarTitle())
                            .help(page.title)
                            .accessibilityLabel(page.title)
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
                            let action = isHidden ? L10n.format("显示侧栏中的%@页面", page.title)
                                : L10n.format("隐藏侧栏中的%@页面", page.title)
                            Button {
                                layoutStore.setHidden(!isHidden, for: page.id, isCoreLocked: false)
                            } label: {
                                Image(systemName: isHidden ? "eye.slash" : "eye")
                                    .font(.system(size: 11))
                                    .foregroundStyle(isHidden ? Color.secondary : SettingsPalette.accent)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(action)
                            .help(action)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(minHeight: 26)
                    .background(
                        SettingsPalette.hover.opacity(page.id == resolvedSelectedID ? 0.9 : 0.45),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .help(L10n.tr("拖拽调整顺序，也可右键上移或下移"))
                    .contextMenu {
                        if let index = group.pages.firstIndex(where: { $0.id == page.id }) {
                            Button(L10n.tr("上移")) {
                                layoutStore.movePage(page.id, onto: group.pages[index - 1].id, in: group, allDescriptors: allDescriptors)
                            }.disabled(index == 0)
                            Button(L10n.tr("下移")) {
                                layoutStore.movePage(page.id, onto: group.pages[index + 1].id, in: group, allDescriptors: allDescriptors)
                            }.disabled(index + 1 == group.pages.count)
                        }
                        Divider()
                        ForEach(SettingsGroupID.allCases.filter { $0 != group.id }) { target in
                            Button(L10n.format("移至%@", target.localizedTitle)) {
                                layoutStore.movePage(page.id, toGroup: target, allDescriptors: allDescriptors)
                            }
                        }
                    }
                    .draggable(page.id)
                    .dropDestination(for: String.self) { items, _ in
                        guard items.count == 1, let id = items.first, id != SettingsTab.plugins.rawValue else { return false }
                        return layoutStore.movePage(id, onto: page.id, in: group, allDescriptors: allDescriptors)
                    }
                } else {
                    WorkspaceNavigationItem(
                        title: page.sidebarTitle(),
                        icon: page.systemImage,
                        iconColor: Self.resolvedIconColor(page.iconColorName),
                        targetID: page.id,
                        selected: page.id == resolvedSelectedID,
                        namespace: sidebarNamespace, compact: true
                    ) {
                        openSettingsPage(page, duration: 0.28)
                    }
                    .accessibilityLabel(page.title)
                    .help(page.title)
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
        case .appSettings, .about:
            AppPreferencesView()
        case .appManager:
            AppManagerSettingsView()
        case .appearance:
            AppearanceSettingsView()
        case .menuLayout:
            MenuLayoutSettings()
        case .history, .general, .screenshotHistory:
            HistorySettingsView(recordings: tab == .screenshotHistory)
        case .schedule, .todo, .calendar:
            ScheduleSettingsView()
        case .authorization:
            if showingTools { ToolAccessPage(model: .shared) }
            else { authorizationSettings }
        case .hotkeys:
            hotkeySettings
        case .gateway:
            PluginSlotHostView(pluginID: OneBoardPluginID.gateway, slot: "settings.gateway", fillsViewport: true)
        case .aiModels, .aiAccounts, .codexAccounts, .claudeAccounts, .geminiAccounts, .deepseekAccounts:
            let clients = pluginRegistry.isActive(OneBoardPluginID.aiModels)
            let providers = pluginRegistry.isActive(OneBoardPluginID.aiAccounts)
            let accounts = !clients || (providers && SettingsTab.resolve(selectedTabRawValue).isProviderTab)
            VStack(alignment: .leading, spacing: 12) {
                if clients && providers {
                    SettingsSegmentedPicker(selection: $selectedTabRawValue, options: [
                        SettingsPickerOption(SettingsTab.aiModels.rawValue, L10n.tr("Agent 客户端")),
                        SettingsPickerOption(SettingsTab.aiAccounts.rawValue, L10n.tr("供应商"))
                    ]).padding(.horizontal, InterfaceMetrics.pageInset)
                }
                PluginSlotHostView(pluginID: OneBoardPluginID.aiHub,
                    slot: accounts ? "settings.aiAccounts" : "settings.aiModels", fillsViewport: true).id(accounts)
            }
        case .intelligence:
            PluginSlotHostView(pluginID: OneBoardPluginID.localIntelligence, slot: "settings.intelligence", fillsViewport: true)
        case .recognition, .translation:
            PluginSlotHostView(pluginID: OneBoardPluginID.screenshot, slot: "settings.translation", fillsViewport: true)
        case .files, .contextMenu:
            FileSettingsView(search: fileSearch)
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
