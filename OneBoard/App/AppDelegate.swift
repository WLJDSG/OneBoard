import AppKit
import LaunchAtLogin
import OneBoardCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public static private(set) weak var shared: AppDelegate?
    private var isTerminating = false
    private var userRequestedTermination = false
    private var configurationSyncObserver: NSObjectProtocol?
    private var notificationCapabilityObserver: NSObjectProtocol?
    private var workspaceWakeObserver: NSObjectProtocol?
    private var appActiveObserver: NSObjectProtocol?
    private var backgroundActivity: NSObjectProtocol?
    // 重装监控：拖拽替换 /Applications 里的 OneBoard.app 不会终止旧进程，
    // 菜单栏图标和功能会一直是旧版本。定期对比磁盘上的 Info.plist，
    // 发现被替换后提示用户一键重启到新版本。
    private var launchedBundleVersion: String?
    private var reinstallWatchdogTimer: Timer?
    private var didPromptReinstallRestart = false

    public func applicationWillFinishLaunching(_ notification: Notification) {
        // 尽早设置 activation policy，避免 SwiftUI App 初始化覆盖
        UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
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
            OneBoardPluginsBootstrap.registerAll()
            try DatabaseManager.shared.initializeOneBoard()
            AppLogger.app.notice("[AppDelegate] 数据库初始化成功")
        } catch {
            AppLogger.app.error("[AppDelegate] 数据库初始化失败: \(error)")
        }

        let plugins = FeaturePluginRegistry.shared
        plugins.startEnabledPlugins()

        HotkeyManager.registerAll()
        if plugins.isEnabled(OneBoardPluginID.launcher) {
            LauncherCoordinator.shared.startIfNeeded()
        }
        if plugins.isEnabled(OneBoardPluginID.clipboard) {
            setupPasteboardObserver()
        }
        // 菜单栏应用在后台会被 App Nap 节流，持有活动令牌保证设备电量与小组件定时任务不被推迟。
        if plugins.isEnabled(OneBoardPluginID.systemStatus) {
            updateBackgroundActivityAssertion(enabled: true)
        }
        setupWidgetRefreshObservers()
        setupDefaultSettings()
        configurationSyncObserver = NotificationCenter.default.addObserver(forName: .oneBoardConfigurationDidSync, object: nil, queue: .main) { _ in
            Task { @MainActor in
                if plugins.isEnabled(OneBoardPluginID.aiModels) {
                    AIModelSwitcherViewModel.shared.reload()
                }
                if plugins.isEnabled(OneBoardPluginID.aiAccounts) {
                    CodexAccountViewModel.shared.refreshState()
                    GeminiAccountViewModel.shared.refreshState()
                }
                MenuBarManager.shared.updateCalendarStatusItemVisibility()
                MenuBarManager.shared.updateMacStatusItemVisibility()
                QuickLaunchBindings.register(forceScreenshotSync: true)
                LauncherCoordinator.shared.reloadFromSync()
                if plugins.isEnabled(OneBoardPluginID.todo) {
                    TodoReminderService.shared.cancelDisabledTodoReminders()
                    await TodoListViewModel.shared.rescheduleActiveReminders()
                }
            }
        }
        notificationCapabilityObserver = NotificationCenter.default.addObserver(forName: .systemCapabilityStatusDidChange, object: nil, queue: .main) { _ in
            Task { @MainActor in
                if plugins.isEnabled(OneBoardPluginID.todo) {
                    TodoReminderService.shared.cancelDisabledTodoReminders()
                    await TodoListViewModel.shared.rescheduleActiveReminders()
                }
            }
        }
        Task { @MainActor in CloudSyncViewModel.shared.startIfEnabled() }

        // Cmd+Q 修复：设置隐藏主菜单
        setupHiddenMainMenu()

        Task { @MainActor in
            if plugins.isEnabled(OneBoardPluginID.screenshot) || plugins.isEnabled(OneBoardPluginID.screenRecording) {
                ScreenshotHistoryStore.shared.prewarmThumbnails()
            }
        }

        Task {
            let clipboardEnabled = await MainActor.run { FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.clipboard) }
            let todoEnabled = await MainActor.run { FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.todo) }
            if clipboardEnabled {
                await ClipboardRepository().applyRetentionPolicy()
            }
            if todoEnabled {
                await TodoRepository().applyRetentionPolicy()

                // 检查过期待办
                let overdue = try? await TodoRepository().fetchOverdue()
                if let overdue, !overdue.isEmpty {
                    await MainActor.run {
                        TodoReminderService.shared.notifyOverdue(items: overdue)
                    }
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

        startReinstallWatchdog()
        AppUpdateCoordinator.shared.startBackgroundScheduler()

        AppLogger.app.notice("[AppDelegate] OneBoard 启动完成")
    }

    // MARK: - 小组件后台刷新

    /// 睡眠唤醒和应用激活时补一次小组件重载。WidgetKit 的前台重载通常不计入后台预算，
    /// 可立即反映休眠期间积压的最后一次快照变化。
    private func setupWidgetRefreshObservers() {
        workspaceWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                await DeviceBatteryMonitor.shared.refreshNow()
                WidgetSnapshotPublisher.shared.publishQuotas()
                WidgetSnapshotPublisher.shared.publishSchedule(from: TodoListViewModel.shared.calendarItems, immediate: false)
                WidgetSnapshotPublisher.shared.reloadWidgetsIfNeeded()
            }
        }
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                WidgetSnapshotPublisher.shared.reloadWidgetsIfNeeded()
            }
        }
    }

    // MARK: - 重装后版本漂移监控

    private func startReinstallWatchdog() {
        launchedBundleVersion = Self.onDiskBundleVersion(bundlePath: Bundle.main.bundlePath)
        reinstallWatchdogTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkReinstallVersionDrift() }
        }
        reinstallWatchdogTimer?.tolerance = 5.0
    }

    /// 直接读取磁盘上的 Info.plist，绕过 Bundle 的启动期缓存。
    private nonisolated static func onDiskBundleVersion(bundlePath: String) -> String? {
        let url = URL(fileURLWithPath: bundlePath)
            .appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        let short = plist["CFBundleShortVersionString"] as? String ?? ""
        let build = plist["CFBundleVersion"] as? String ?? ""
        return "\(short)|\(build)"
    }

    private func checkReinstallVersionDrift() {
        guard !isTerminating, !didPromptReinstallRestart, !userRequestedTermination else { return }
        guard let launched = launchedBundleVersion else { return }
        let bundlePath = Bundle.main.bundlePath
        Task { @MainActor [weak self] in
            let current = await Task.detached(priority: .utility) {
                Self.onDiskBundleVersion(bundlePath: bundlePath)
            }.value
            guard let self,
                  let current,
                  current != launched,
                  !self.isTerminating,
                  !self.didPromptReinstallRestart,
                  !self.userRequestedTermination
            else { return }
            self.didPromptReinstallRestart = true
            let alert = NSAlert()
            alert.messageText = L10n.tr("OneBoard 已更新")
            alert.informativeText = L10n.tr("检测到应用已被替换为新版本。重启 OneBoard 后，菜单栏图标和新功能才会生效。")
            alert.alertStyle = .informational
            alert.addButton(withTitle: L10n.tr("立即重启"))
            alert.addButton(withTitle: L10n.tr("稍后"))
            if alert.runModal() == .alertFirstButtonReturn {
                self.scheduleRelaunch()
                self.requestTermination()
            }
        }
    }

    public func suppressReinstallWatchdogForSelfUpdate() {
        didPromptReinstallRestart = true
        reinstallWatchdogTimer?.invalidate()
        reinstallWatchdogTimer = nil
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 即使系统暂时不显示主图标，用户重新打开应用仍可进入设置。
        SettingsWindowManager.shared.show()
        return false
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        let plugins = FeaturePluginRegistry.shared
        for url in urls {
            if let request = FinderTerminalRequest(commandURL: url) {
                guard plugins.isEnabled(OneBoardPluginID.finderEnhancements) else { continue }
                FinderTerminalOpener.open(directoryURL: request.directoryURL, terminal: request.terminal)
                continue
            }
            if let request = FinderOCRRequest(commandURL: url) {
                let requiredPlugin = request.mode == .translate ? OneBoardPluginID.translation : OneBoardPluginID.ocr
                guard plugins.isEnabled(requiredPlugin) else { continue }
                ScreenshotViewModel.shared.openImageFileFromFinder(
                    request.fileURL,
                    translate: request.mode == .translate
                )
                continue
            }
            if let request = FinderKnowledgeBaseRequest(commandURL: url) {
                guard plugins.isEnabled(OneBoardPluginID.localIntelligence) else { continue }
                ScreenMemoryFileIndexer.addFromFinder(urls: request.urls, autoIndex: request.autoIndex)
                AppLogger.app.info("[AppDelegate] 已将 \(request.urls.count) 个项目加入本地知识库")
                continue
            }
            guard plugins.isEnabled(OneBoardPluginID.finderEnhancements),
                  let request = FinderFileCreationRequest(commandURL: url) else { continue }
            do {
                let fileURL = try FinderFileCreator.create(kind: request.kind, in: request.directoryURL)
                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                AppLogger.app.info("[AppDelegate] 已创建文件: \(fileURL.path)")
            } catch {
                let alert = NSAlert()
                alert.messageText = L10n.tr("OneBoard 新建文件失败")
                alert.informativeText = L10n.format("无法在“%@”中新建文件。", request.directoryURL.lastPathComponent) + "\n\n\(error.localizedDescription)"
                alert.alertStyle = .warning
                alert.addButton(withTitle: L10n.tr("好"))
                alert.runModal()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        AntigravityGeminiProxyServer.shared.stop()
        stopInputAndMenuBarHooks()
        CodexTextBridge.cancel()
        if let configurationSyncObserver { NotificationCenter.default.removeObserver(configurationSyncObserver) }
        if let notificationCapabilityObserver { NotificationCenter.default.removeObserver(notificationCapabilityObserver) }
        if let appActiveObserver { NotificationCenter.default.removeObserver(appActiveObserver) }
        if let workspaceWakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceWakeObserver) }
        updateBackgroundActivityAssertion(enabled: false)
        AppTrashSentinel.shared.stop()
        PasteboardMonitor.shared.stop()
        ScreenMemoryCaptureScheduler.shared.stop()
        IdleIntelligenceScheduler.shared.stop()
        StepGuideRecorder.shared.stopRecording()
        InstalledPluginStore.shared.shutdownAllHelpers()
        AppUpdateCoordinator.shared.stopBackgroundScheduler()
        AppLogger.app.notice("[AppDelegate] OneBoard 已退出")
    }

    private func updateBackgroundActivityAssertion(enabled: Bool) {
        if enabled {
            guard backgroundActivity == nil else { return }
            backgroundActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "保持设备电量与小组件快照后台轮询"
            )
        } else if let activity = backgroundActivity {
            ProcessInfo.processInfo.endActivity(activity)
            backgroundActivity = nil
        }
    }

    public func requestTermination() {
        prepareForUserTermination()
        RunLoop.main.perform(inModes: [.default]) {
            MainActor.assumeIsolated {
                NSApp.terminate(nil)
            }
        }
    }

    private func stopInputAndMenuBarHooks() {
        LauncherCoordinator.shared.stop()
        MouseScrollService.shared.stop()
        BasicInteractionHost.shared.stopAll()
        DragDetector.shared.stop()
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
        stopInputAndMenuBarHooks()

        let relaunch = shouldRelaunchAfterTermination
        if CaptureWindowManager.shared.model == nil && !AIProxyCoordinator.shared.isRunning {
            if relaunch { scheduleRelaunch() }
            return .terminateNow
        }

        let coordinator = TerminationReplyCoordinator {
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    if relaunch { self.scheduleRelaunch() }
                    sender.reply(toApplicationShouldTerminate: true)
                }
            }
        }

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 3) {
            coordinator.finishOnce()
        }

        // 代理的请求排空和尾部计数不能阻塞主线程；完成后交还系统退出流程。
        Task { @MainActor in
            await CaptureWindowManager.shared.shutdown()
            await Task.detached(priority: .userInitiated) { AIProxyCoordinator.shared.stop() }.value
            coordinator.finishOnce()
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
            title: L10n.tr("退出 OneBoard"),
            action: #selector(handleQuitFromMainMenu),
            keyEquivalent: "q"
        )
        quitItem.target = self
        appMenu.addItem(quitItem)

        let editItem = NSMenuItem(title: L10n.tr("编辑"), action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: L10n.tr("编辑"))
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"),
                                     ("复制", "copy:", "c"), ("粘贴", "paste:", "v"),
                                     ("全选", "selectAll:", "a")] {
            editMenu.addItem(NSMenuItem(title: L10n.tr(title), action: NSSelectorFromString(action), keyEquivalent: key))
        }
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
        AppLogger.app.info("[AppDelegate] 隐藏主菜单已设置（Cmd+Q 修复）")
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
        ) { _ in AppLogger.app.debug("[AppDelegate] 剪贴板内容已更新") }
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

private final class TerminationReplyCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private var replied = false
    private let onFinish: @Sendable () -> Void

    init(onFinish: @escaping @Sendable () -> Void) {
        self.onFinish = onFinish
    }

    func finishOnce() {
        let shouldFinish = lock.withLock {
            guard !replied else { return false }
            replied = true
            return true
        }
        if shouldFinish {
            onFinish()
        }
    }
}
