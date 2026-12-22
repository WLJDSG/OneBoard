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
    private var servicesObserver: NSObjectProtocol?
    private let finderServices = FinderServices()
    private let toolAccess = OneBoardToolAccess()
    private let creationQueue = ResourceManager.BoundedTaskScheduler(capacity: 2)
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
        toolAccess.start()
        // Earlier todo bundles register their own provider on activation. AppKit has a single slot.
        finderServices.install()
        FinderMenuRuntime.shared.refresh(finderServices)
        servicesObserver = NotificationCenter.default.addObserver(
            forName: .oneBoardPluginsDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateBackgroundActivityAssertion(enabled: FeaturePluginRegistry.shared.isActive(OneBoardPluginID.systemStatus))
                self?.finderServices.install()
                FinderMenuRuntime.shared.refresh()
            }
        }

        HotkeyManager.registerAll()
        if plugins.isActive(OneBoardPluginID.clipboard) {
            setupPasteboardObserver()
        }
        // 菜单栏应用在后台会被 App Nap 节流，持有活动令牌保证设备电量与小组件定时任务不被推迟。
        if plugins.isActive(OneBoardPluginID.systemStatus) {
            updateBackgroundActivityAssertion(enabled: true)
        }
        setupWidgetRefreshObservers()
        setupDefaultSettings()
        configurationSyncObserver = NotificationCenter.default.addObserver(forName: .oneBoardConfigurationDidSync, object: nil, queue: .main) { _ in
            Task { @MainActor in
                InstalledPluginStore.shared.broadcastEvent(topic: "config.synced")
                FinderMenuRuntime.shared.refresh()
                QuickLaunchBindings.register(forceScreenshotSync: true)
            }
        }
        notificationCapabilityObserver = NotificationCenter.default.addObserver(forName: .systemCapabilityStatusDidChange, object: nil, queue: .main) { _ in
            Task { @MainActor in
                InstalledPluginStore.shared.broadcastEvent(topic: "capability.changed")
                FinderMenuRuntime.shared.refresh()
            }
        }
        Task { @MainActor in CloudSyncViewModel.shared.startIfEnabled() }

        // Cmd+Q 修复：设置隐藏主菜单
        setupHiddenMainMenu()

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

        Task { @MainActor in
            InstalledPluginStore.shared.seedDefaultStarterPluginsIfNeeded()
        }
        Task { @MainActor [weak self] in
            await WidgetExtensionRecovery.retireOutdatedExtension(in: Bundle.main.bundleURL)
            guard self?.isTerminating == false else { return }
            WidgetSnapshotPublisher.shared.finishStartup()
        }

        AppLogger.app.notice("[AppDelegate] OneBoard 启动完成")
    }

    // MARK: - 小组件后台刷新

    /// 睡眠唤醒或应用激活时重新读取快照，按各小组件的刷新预算补刷。
    private func setupWidgetRefreshObservers() {
        workspaceWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                InstalledPluginStore.shared.broadcastEvent(topic: "system.didWake")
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
                FinderMenuRuntime.shared.refresh()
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
                guard plugins.isActive(OneBoardPluginID.finderEnhancements) else { continue }
                FinderTerminalOpener.open(directoryURL: request.directoryURL, terminal: request.terminal)
                continue
            }
            if let request = FinderOCRRequest(commandURL: url) {
                let requiredPlugin = request.mode == .translate ? OneBoardPluginID.translation : OneBoardPluginID.ocr
                guard plugins.isActive(requiredPlugin) else { continue }
                if let data = try? JSONSerialization.data(withJSONObject: [
                    "path": request.fileURL.path,
                    "translate": request.mode == .translate
                ] as [String: Any]),
                   let json = String(data: data, encoding: .utf8) {
                    _ = InstalledPluginStore.shared.performAction(
                        forPluginID: OneBoardPluginID.screenshot,
                        action: "openImageFile",
                        payloadJSON: json
                    )
                }
                continue
            }
            if url.host == "finder-processing" {
                guard plugins.isActive(OneBoardPluginID.finderEnhancements),
                      plugins.isActive(OneBoardPluginID.fileProcessing),
                      let defaults = UserDefaults(suiteName: FinderContextMenuSettings.appGroupID),
                      let request = FinderProcessingRequest.consume(url, in: defaults),
                      FinderContextMenuSettings.load(from: defaults).allowsArchiveAction(request.operation),
                      let data = try? JSONEncoder().encode(request) else { continue }
                _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.fileProcessing,
                    action: "openFileProcessing", payloadJSON: String(decoding: data, as: UTF8.self))
                continue
            }
            if let request = FinderKnowledgeBaseRequest(commandURL: url) {
                guard plugins.isActive(OneBoardPluginID.localIntelligence) else { continue }
                let payload: [String: Any] = [
                    "paths": request.urls.map(\.path),
                    "autoIndex": request.autoIndex,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: payload),
                   let json = String(data: data, encoding: .utf8) {
                    _ = InstalledPluginStore.shared.performAction(
                        forPluginID: OneBoardPluginID.localIntelligence,
                        action: "addFileIndexFromFinder",
                        payloadJSON: json
                    )
                }
                AppLogger.app.info("[AppDelegate] 已将 \(request.urls.count) 个项目加入本地知识库")
                continue
            }
            guard plugins.isActive(OneBoardPluginID.finderEnhancements),
                  let request = FinderFileCreationRequest(commandURL: url) else { continue }
            createFinderFile(request)
        }
    }

    private func createFinderFile(_ request: FinderFileCreationRequest) {
        guard creationQueue.tryEnqueue(taskId: UUID().uuidString) else {
            NSSound.beep()
            return
        }
        Task { [creationQueue] in
            defer { _ = creationQueue.dequeue() }
            do {
                let revealTarget = try await Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try request.createFileForReveal()
                }.value
                if let revealTarget {
                    NSWorkspace.shared.activateFileViewerSelecting([revealTarget])
                } else {
                    AppLogger.app.debug("[FinderFile] desktop creation completed without reveal")
                }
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
        FinderMenuRuntime.shared.stop()
        if let servicesObserver { NotificationCenter.default.removeObserver(servicesObserver) }
        stopInputAndMenuBarHooks()
        if let configurationSyncObserver { NotificationCenter.default.removeObserver(configurationSyncObserver) }
        if let notificationCapabilityObserver { NotificationCenter.default.removeObserver(notificationCapabilityObserver) }
        if let appActiveObserver { NotificationCenter.default.removeObserver(appActiveObserver) }
        if let workspaceWakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceWakeObserver) }
        updateBackgroundActivityAssertion(enabled: false)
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
        BasicInteractionHost.shared.stopAll()
    }

    func prepareForUserTermination() {
        userRequestedTermination = true
        PermissionGuideWindowManager.shared.hide()
        PermissionManager.shared.clearSystemSettingsPermissionFlow()
    }

    var shouldRelaunchAfterTermination: Bool {
        !userRequestedTermination && (
            PermissionGuideWindowManager.shared.shouldRelaunchIfTerminated
                || PermissionManager.shared.isRecentlyInSystemSettingsPermissionFlow
        )
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        let flushingAccess = toolAccess.stop()
        stopInputAndMenuBarHooks()

        let relaunch = shouldRelaunchAfterTermination
        let captureActive: Bool = {
            guard let raw = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.networkCapture, action: "isActive"),
                  let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let active = obj["active"] as? Bool else { return false }
            return active
        }()
        if !captureActive && !flushingAccess {
            SingleInstanceLock.releaseProcessLock()
            if relaunch { scheduleRelaunch() }
            return .terminateNow
        }

        let coordinator = TerminationReplyCoordinator {
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    SingleInstanceLock.releaseProcessLock()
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
            if captureActive {
                _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.networkCapture, action: "shutdown")
            }
            if flushingAccess { await ToolAccessController.shared.flush() }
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
        let closeItem = NSMenuItem(title: L10n.tr("关闭"), action: #selector(closeKeyWindow), keyEquivalent: "w")
        closeItem.target = self
        appMenu.addItem(closeItem)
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

    @objc private func closeKeyWindow() {
        guard NSApp.isActive, let window = NSApp.keyWindow, window.isVisible,
              window.styleMask.contains(.closable), window.attachedSheet == nil,
              window.sheetParent == nil, NSApp.modalWindow == nil else { return }
        window.performClose(nil)
    }

    @objc private func handleSettingsFromMainMenu() {
        SettingsWindowManager.shared.show()
    }

    @objc private func handleQuitFromMainMenu() {
        requestTermination()
    }

    public func relaunchApplication() {
        scheduleRelaunch()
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

    private func setupPasteboardObserver() {}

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
        if defaults.object(forKey: keys.calendarWeekStart) == nil { defaults.set("monday", forKey: keys.calendarWeekStart) }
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
