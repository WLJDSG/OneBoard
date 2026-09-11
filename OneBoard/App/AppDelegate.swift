import AppKit
import LaunchAtLogin

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public static private(set) weak var shared: AppDelegate?
    private var isTerminating = false
    private var userRequestedTermination = false
    private var configurationSyncObserver: NSObjectProtocol?

    public func applicationWillFinishLaunching(_ notification: Notification) {
        // 尽早设置 activation policy，避免 SwiftUI App 初始化覆盖
        NSApp.setActivationPolicy(.accessory)
        AppAppearance.applySaved()
    }

    override public init() {
        super.init()
        Self.shared = self
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // 确保菜单栏应用激活策略已设置（applicationWillFinishLaunching 已设置）
        NSApp.setActivationPolicy(.accessory)

        do {
            try DatabaseManager.shared.initialize()
            print("[AppDelegate] 数据库初始化成功")
        } catch {
            print("[AppDelegate] 数据库初始化失败: \(error)")
        }

        MouseScrollService.shared.start()
        HotkeyManager.registerAll()
        TodoServiceProvider.register()
        PasteboardMonitor.shared.start()
        setupPasteboardObserver()
        DragDetector.shared.start()
        _ = FileStagingViewModel.shared
        _ = GatewayProfileStore.shared.initializeDefaultsIfNeeded()
        Task { @MainActor in
            _ = CodexAccountViewModel.shared
            AIModelSwitcherViewModel.shared.resumeProxyIfNeeded()
        }
        setupDefaultSettings()
        configurationSyncObserver = NotificationCenter.default.addObserver(forName: .oneBoardConfigurationDidSync, object: nil, queue: .main) { _ in
            Task { @MainActor in
                AIModelSwitcherViewModel.shared.reload()
                CodexAccountViewModel.shared.refreshState()
                MenuBarManager.shared.updateCalendarStatusItemVisibility()
                MenuBarManager.shared.updateMacStatusItemVisibility()
                QuickLaunchBindings.register()
            }
        }
        Task { @MainActor in CloudSyncViewModel.shared.startIfEnabled() }

        // Cmd+Q 修复：设置隐藏主菜单
        setupHiddenMainMenu()

        // 待办面板仅通过快捷键或菜单触发，不再创建屏幕顶部透明触发区。
        _ = TodoListViewModel.shared

        Task {
            await ClipboardRepository().applyRetentionPolicy()
            await TodoRepository().applyRetentionPolicy()

            // 检查过期待办
            let overdue = try? await TodoRepository().fetchOverdue()
            if let overdue, !overdue.isEmpty {
                await MainActor.run {
                    TodoReminderService.shared.notifyOverdue(items: overdue)
                }
            }
        }

        // 文件与偏好服务检查不占用主线程；仅验证修复成功后刷新当前用户控制中心。
        Task { @MainActor in
            let repaired = await Task.detached(priority: .utility) { MenuBarStartupRecovery.run() }.value
            guard repaired, !isTerminating else { return }
            for controlCenter in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter") {
                _ = controlCenter.terminate()
            }
        }

        print("[AppDelegate] OneBoard 启动完成")
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 即使系统暂时不显示主图标，用户重新打开应用仍可进入设置。
        SettingsWindowManager.shared.show()
        return false
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let request = FinderTerminalRequest(commandURL: url) {
                FinderTerminalOpener.open(directoryURL: request.directoryURL)
                continue
            }
            guard let request = FinderFileCreationRequest(commandURL: url) else { continue }
            do {
                let fileURL = try FinderFileCreator.create(kind: request.kind, in: request.directoryURL)
                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                print("[AppDelegate] 已创建文件: \(fileURL.path)")
            } catch {
                let alert = NSAlert()
                alert.messageText = "OneBoard 新建文件失败"
                alert.informativeText = "无法在“\(request.directoryURL.lastPathComponent)”中新建文件。\n\n\(error.localizedDescription)"
                alert.alertStyle = .warning
                alert.addButton(withTitle: "好")
                alert.runModal()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        BasicInteractionHost.shared.stopAll()
        MenuBarOrganizerHost.shared.stop()
        MouseScrollService.shared.stop()
        CodexTextBridge.cancel()
        if let configurationSyncObserver { NotificationCenter.default.removeObserver(configurationSyncObserver) }
        PasteboardMonitor.shared.stop()
        DragDetector.shared.stop()
        print("[AppDelegate] OneBoard 已退出")
    }

    public func requestTermination() {
        prepareForUserTermination()
        NSApp.terminate(nil)
    }

    func prepareForUserTermination() {
        userRequestedTermination = true
        PermissionGuideWindowManager.shared.hide()
    }

    var shouldRelaunchAfterTermination: Bool {
        !userRequestedTermination && PermissionGuideWindowManager.shared.shouldRelaunchIfTerminated
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        let relaunch = shouldRelaunchAfterTermination
        // 代理的请求排空和尾部计数不能阻塞主线程；完成后交还系统退出流程。
        Task { @MainActor in
            await CaptureWindowManager.shared.shutdown()
            await Task.detached(priority: .userInitiated) { AIProxyCoordinator.shared.stop() }.value
            if relaunch { scheduleRelaunch() }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Cmd+Q 修复

    /// 设置隐藏主菜单，使 Cmd+Q 在应用活跃时正常工作
    /// macOS 仅在前台应用时才处理其主菜单快捷键，
    /// 因此当 OneBoard 未获得焦点时 Cmd+Q 仍由其他应用处理
    private func setupHiddenMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        let settingsItem = NSMenuItem(title: L10n.tr("设置…"), action: #selector(handleSettingsFromMainMenu), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 OneBoard",
            action: #selector(handleQuitFromMainMenu),
            keyEquivalent: "q"
        )
        quitItem.target = self
        appMenu.addItem(quitItem)

        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "编辑")
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"),
                                     ("复制", "copy:", "c"), ("粘贴", "paste:", "v"),
                                     ("全选", "selectAll:", "a")] {
            editMenu.addItem(NSMenuItem(title: title, action: NSSelectorFromString(action), keyEquivalent: key))
        }
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
        print("[AppDelegate] 隐藏主菜单已设置（Cmd+Q 修复）")
    }

    @objc private func handleSettingsFromMainMenu() {
        SettingsWindowManager.shared.show()
    }

    @objc private func handleQuitFromMainMenu() {
        requestTermination()
    }

    private func scheduleRelaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c",
            "sleep 1; /usr/bin/open -n \"$1\"",
            "oneboard-relaunch",
            Bundle.main.bundlePath,
        ]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
    }

    private func setupPasteboardObserver() {
        NotificationCenter.default.addObserver(
            forName: PasteboardMonitor.didDetectNewContent,
            object: nil, queue: .main
        ) { _ in print("[AppDelegate] 剪贴板内容已更新") }
    }

    private func setupDefaultSettings() {
        let defaults = UserDefaults.standard
        let keys = Constants.UserDefaultsKeys.self
        if defaults.object(forKey: keys.maxClipboardItems) == nil { defaults.set(Constants.defaultMaxClipboardItems, forKey: keys.maxClipboardItems) }
        if defaults.object(forKey: keys.retentionDays) == nil { defaults.set(Constants.defaultRetentionDays, forKey: keys.retentionDays) }
        if defaults.object(forKey: keys.ocrServiceType) == nil { defaults.set("apple", forKey: keys.ocrServiceType) }
        if defaults.object(forKey: keys.translationServiceType) == nil { defaults.set("google", forKey: keys.translationServiceType) }
        if defaults.object(forKey: keys.ocrLanguage) == nil { defaults.set("zh-Hans", forKey: keys.ocrLanguage) }
        if defaults.object(forKey: keys.translationSourceLanguage) == nil { defaults.set("", forKey: keys.translationSourceLanguage) }
        if defaults.object(forKey: keys.translationTargetLanguage) == nil { defaults.set("zh-Hans", forKey: keys.translationTargetLanguage) }
        defaults.set(PermissionManager.shared.hasAccessibilityPermission, forKey: keys.accessibilityPermissionEnabled)
        defaults.set(PermissionManager.shared.hasScreenRecordingPermission, forKey: keys.screenRecordingPermissionEnabled)
        defaults.set(LaunchAtLogin.isEnabled, forKey: keys.launchAtLogin)

        // 待办默认设置
        if defaults.object(forKey: keys.todoRetentionDays) == nil { defaults.set(-1, forKey: keys.todoRetentionDays) }
        if defaults.object(forKey: keys.todoAutoRetractDelay) == nil { defaults.set(1.0, forKey: keys.todoAutoRetractDelay) }
        if defaults.object(forKey: keys.todoShowNotifications) == nil { defaults.set(true, forKey: keys.todoShowNotifications) }
        if defaults.object(forKey: keys.calendarWeekStart) == nil { defaults.set(CalendarWeekStart.monday.rawValue, forKey: keys.calendarWeekStart) }
        if defaults.object(forKey: keys.calendarShowInMenuBar) == nil { defaults.set(true, forKey: keys.calendarShowInMenuBar) }
    }
}
