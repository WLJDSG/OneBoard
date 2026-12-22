import AppKit
import OneBoardCore

/// Each role runs the signed executable with its own main run loop, without AppDelegate
/// or any clipboard, capture-workbench, account, or menu-bar business services.
public enum BasicInteractionRuntime {
    enum Role: String, Codable { case screenshot }
    static var role: Role? {
        guard let index = CommandLine.arguments.firstIndex(of: "--interaction-runtime"),
              CommandLine.arguments.indices.contains(index + 1) else { return nil }
        return Role(rawValue: CommandLine.arguments[index + 1])
    }

    @MainActor public static func runIfRequested() -> Bool {
        guard let role else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let session = InteractionRuntimeSession(role: role)
        session.start()
        withExtendedLifetime(session) { app.run() }
        return true
    }

    /// 截图子进程缺少屏幕录制权限时交由宿主主进程弹出权限引导，确保重启接管与权限刷新生效。
    @MainActor static func requestScreenRecordingFromHost() {
        InteractionRuntimeSession.sendToHost(.init(command: "requestScreenRecording"))
    }
}

// The child can publish a count, never a general host action or a captured image.
struct StepGuideStatus: Codable {
    let count: Int?

    static func parse(pluginID: String, action: String, payload: String?) -> Self? {
        guard pluginID == OneBoardPluginID.fileStaging, action == "updateStepGuideStatus",
              let payload, let status = try? JSONDecoder().decode(Self.self, from: Data(payload.utf8)),
              (status.count ?? 0) >= 0 else { return nil }
        return status
    }

    @MainActor func publish() {
        guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.fileStaging),
              let data = try? JSONEncoder().encode(self) else { return }
        InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.fileStaging,
            action: "updateStepGuideStatus", payloadJSON: String(decoding: data, as: UTF8.self))
    }
}

struct InteractionRuntimeMessage: Codable {
    var command: String
    var screenshotKeys: [String]?
    var screenshotModifiers: UInt32?
    var aiHubEnabled: Bool?
    var guide: StepGuideStatus?
    var status: String?
    var appearance: String?
    var settingsTab: String?

    var screenshotSettingsDestination: SettingsTab? {
        guard command == "settings" else { return nil }
        guard let settingsTab else { return .history }
        // 老截图插件的历史按钮发送 history。无参数的应用菜单仍打开默认页。
        if settingsTab == "history" { return .screenshotHistory }
        switch SettingsTab.resolve(settingsTab) {
        case .screenshotHistory: return .screenshotHistory
        case .translation: return .translation
        default: return nil
        }
    }

    func line() -> Data? {
        guard var data = try? JSONEncoder().encode(self) else { return nil }
        data.append(10)
        return data
    }
}

/// Blocking pipe reads and writes never run on either application's main thread.
final class InteractionRuntimePipe: @unchecked Sendable {
    private let writer = DispatchQueue(label: "com.oneboard.interaction.pipe.write")
    static let outputPrefix = "ONEBOARD_RUNTIME "

    func send(_ message: InteractionRuntimeMessage, to handle: FileHandle) {
        guard let data = message.line() else { return }
        writer.async { try? handle.write(contentsOf: data) }
    }

    static func read(_ handle: FileHandle, prefix: String = "",
                     receive: @escaping @MainActor @Sendable (InteractionRuntimeMessage) -> Void,
                     ended: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var buffer = Data()
            defer { Task { @MainActor in ended() } }
            while true {
                let bytes = handle.availableData
                guard !bytes.isEmpty else { break }
                buffer.append(bytes)
                while let newline = buffer.firstIndex(of: 10) {
                    let line = String(decoding: buffer[..<newline], as: UTF8.self)
                    buffer.removeSubrange(...newline)
                    guard line.hasPrefix(prefix),
                          let message = try? JSONDecoder().decode(InteractionRuntimeMessage.self,
                            from: Data(line.dropFirst(prefix.count).utf8)) else { continue }
                    Task { @MainActor in receive(message) }
                }
                // Only short commands are accepted, never images, text, URLs, or credentials.
                if buffer.count > 65_536 { buffer.removeAll(keepingCapacity: true) }
            }
        }
    }
}

@MainActor private final class InteractionRuntimeSession: NSObject {
    let role: BasicInteractionRuntime.Role
    init(role: BasicInteractionRuntime.Role) { self.role = role; super.init() }

    func start() {
        AppAppearance.applySaved()
        installScreenshotMenu()
        // Screenshot translation uses the existing repository, without starting account scans.
        try? DatabaseManager.shared.initializeOneBoard()
        InstalledPluginStore.shared.nativeHostContext = ScreenshotRuntimeHostContext.shared
        InstalledPluginStore.shared.bootstrapOnly(pluginIDs: [OneBoardPluginID.screenshot])
        InteractionRuntimePipe.read(.standardInput, receive: { [weak self] in self?.receive($0) }, ended: { [weak self] in
            self?.shutdown()
        })
        Self.reply(.init(command: "ready"))
        if CGPreflightScreenCaptureAccess() {
            Self.reply(.init(command: "screenRecordingGranted"))
        }
    }

    private func receive(_ message: InteractionRuntimeMessage) {
        switch message.command {
        case "keys":
            ScreenshotRuntimeHostContext.shared.setAIEnabled(message.aiHubEnabled == true)
            QuickLaunchBindings.registerScreenshotRuntime(
                keys: message.screenshotKeys ?? [],
                modifiers: message.screenshotModifiers ?? QuickLaunchModifierPreset.current().carbonModifiers
            ) { [weak self] in self?.capture() }
            Self.reply(.init(command: "keysReady"))
        case "capture":
            capture()
        case "appearance":
            NSApp.appearance = (AppAppearance(rawValue: message.appearance ?? "") ?? .system).appearance
        case "ping": Self.reply(.init(command: "pong"))
        case "shutdown": shutdown()
        default: break
        }
    }

    private func capture() {
        // Dismiss the host's Option-hold hint without waiting for its UI thread.
        Self.reply(.init(command: "captureStarted"))
        if CGPreflightScreenCaptureAccess() {
            Self.reply(.init(command: "screenRecordingGranted"))
        }
        if !InstalledPluginStore.shared.isInstalled(OneBoardPluginID.screenshot) {
            InstalledPluginStore.shared.bootstrapOnly(pluginIDs: [OneBoardPluginID.screenshot])
        }
        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "startAreaCapture")
    }

    private func installScreenshotMenu() {
        let menu = NSMenu(), appItem = NSMenuItem(), appMenu = NSMenu()
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let settings = NSMenuItem(title: L10n.tr("设置…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 OneBoard", action: #selector(quitHost), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: ""), editMenu = NSMenu(title: "编辑")
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"),
                                    ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            editMenu.addItem(NSMenuItem(title: title, action: NSSelectorFromString(action), keyEquivalent: key))
        }
        editItem.submenu = editMenu
        menu.addItem(editItem)
        NSApp.mainMenu = menu
    }

    @objc private func openSettings() { Self.reply(.init(command: "settings")) }
    @objc private func quitHost() { Self.reply(.init(command: "quit")) }

    private func shutdown() {
        QuickLaunchBindings.registerScreenshotRuntime(keys: [])
        ScreenshotRuntimeHostContext.shared.setAIEnabled(false)
        InstalledPluginStore.shared.shutdownAllHelpers()
        NSApp.terminate(nil)
    }

    static func sendToHost(_ message: InteractionRuntimeMessage) {
        reply(message)
    }

    private static func reply(_ message: InteractionRuntimeMessage) {
        guard let line = message.line() else { return }
        var data = Data(InteractionRuntimePipe.outputPrefix.utf8)
        data.append(line)
        try? FileHandle.standardOutput.write(contentsOf: data)
    }
}

@MainActor final class BasicInteractionHost {
    static let shared = BasicInteractionHost()
    private final class Child {
        let process: Process
        let input: Pipe
        let output: Pipe
        var ready = false
        var aiHubEnabled: Bool?
        var showingGuide = false
        var keys: [String]?
        var screenshotModifiers: UInt32?
        var appearance: String?
        init(process: Process, input: Pipe, output: Pipe) {
            self.process = process; self.input = input; self.output = output
        }
    }
    private var children: [BasicInteractionRuntime.Role: Child] = [:]
    private let pipe = InteractionRuntimePipe()
    private var screenshotKeys: [String] = []
    private var capturePending = false
    private var stopped = false
    private var failures: [BasicInteractionRuntime.Role: [TimeInterval]] = [:]
    private var appearanceObserver: NSObjectProtocol?
    private var permissionObservers: [NSObjectProtocol] = []
    private var lastKnownScreenRecordingPermission = PermissionManager.shared.hasScreenRecordingPermission
    var screenshotReady: Bool { children[.screenshot]?.ready == true }

    func handlesScreenshotKey(_ key: String, modifiers: UInt32) -> Bool {
        guard let child = children[.screenshot], child.ready else { return false }
        return child.screenshotModifiers == modifiers && child.keys?.contains(key) == true
    }

    private init() {
        // JS plugins can write defaults while holding the JavaScriptCore lock.
        // Never synchronously wait for the main queue while delivering this notification.
        appearanceObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
            object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.syncAppearance() }
            }
        for name in [Notification.Name.permissionFlowCompleted, .systemCapabilityStatusDidChange, NSApplication.didBecomeActiveNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshScreenshotRuntimeAfterPermissionChange() }
            }
            permissionObservers.append(observer)
        }
    }

    private func refreshScreenshotRuntimeAfterPermissionChange() {
        let granted = PermissionManager.shared.hasScreenRecordingPermission
        let becameGranted = !lastKnownScreenRecordingPermission && granted
        lastKnownScreenRecordingPermission = granted
        guard becameGranted, children[.screenshot] != nil else { return }
        // 屏幕录制授权变更后重启截图子进程，避免子进程沿用启动时的旧 TCC 缓存。
        stop(.screenshot)
        start(.screenshot)
    }

    private func syncAppearance() {
        guard let child = children[.screenshot], child.ready else { return }
        let value = UserDefaults.standard.string(forKey: AppAppearance.storageKey) ?? AppAppearance.system.rawValue
        guard child.appearance != value else { return }
        child.appearance = value
        send(.init(command: "appearance", appearance: value), to: .screenshot)
    }

    func configureScreenshotKeys(
        _ keys: [String],
        modifiers: UInt32 = QuickLaunchModifierPreset.current().carbonModifiers,
        force: Bool = false
    ) {
        guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.screenshot),
              !keys.isEmpty || capturePending || (screenshotKeys.isEmpty && screenshotReady) else {
            screenshotKeys = []
            stop(.screenshot)
            return
        }
        screenshotKeys = keys.sorted()
        start(.screenshot)
        let aiEnabled = FeaturePluginRegistry.shared.isActive(OneBoardPluginID.aiHub)
        if let child = children[.screenshot], child.ready,
           (force || child.aiHubEnabled != aiEnabled || child.keys != screenshotKeys || child.screenshotModifiers != modifiers) {
            child.keys = screenshotKeys
            child.screenshotModifiers = modifiers
            child.aiHubEnabled = aiEnabled
            send(.init(command: "keys", screenshotKeys: screenshotKeys, screenshotModifiers: modifiers, aiHubEnabled: aiEnabled), to: .screenshot)
        }
        syncAppearance()
    }

    func capture() {
        guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.screenshot) else { return }
        if screenshotReady { send(.init(command: "capture"), to: .screenshot) }
        else {
            capturePending = true; start(.screenshot)
            if children[.screenshot] == nil {
                capturePending = false
                let alert = NSAlert()
                alert.messageText = L10n.tr("截图进程未能启动")
                alert.informativeText = L10n.tr("请重新打开 OneBoard 后重试。")
                alert.runModal()
            }
        }
    }

    func stop(_ role: BasicInteractionRuntime.Role) {
        capturePending = false
        guard let child = children.removeValue(forKey: role) else { return }
        if child.showingGuide { StepGuideStatus(count: nil).publish() }
        // EOF closes the session, including all screenshot windows.
        try? child.input.fileHandleForWriting.close()
        let process = child.process
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            if process.isRunning { process.terminate() }
        }
    }

    func stopAll() {
        stopped = true
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
        appearanceObserver = nil
        permissionObservers.forEach { NotificationCenter.default.removeObserver($0) }
        permissionObservers.removeAll()
        stop(.screenshot)
    }

    private func start(_ role: BasicInteractionRuntime.Role) {
        guard BasicInteractionRuntime.role == nil, !stopped, children[role] == nil,
              FeaturePluginRegistry.shared.isActive(OneBoardPluginID.screenshot),
              capturePending || !screenshotKeys.isEmpty,
              (failures[role] ?? []).filter({ ProcessInfo.processInfo.systemUptime - $0 < 60 }).count < 3,
              let executable = Bundle.main.executableURL,
              executable.lastPathComponent == "OneBoard" else { return }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.qualityOfService = .userInitiated
        process.arguments = ["--interaction-runtime", role.rawValue]
        process.standardInput = input; process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let child = Child(process: process, input: input, output: output)
        children[role] = child
        do { try process.run() }
        catch {
            children[role] = nil
            return
        }
        InteractionRuntimePipe.read(output.fileHandleForReading, prefix: InteractionRuntimePipe.outputPrefix,
            receive: { [weak self, weak child] message in
                guard let self, let child, self.children[role] === child else { return }
                if message.command == "ready" {
                    child.ready = true
                    // Parent releases its shortcut before the screenshot process registers it.
                    QuickLaunchBindings.register()
                    if self.capturePending { self.capturePending = false; self.capture() }
                } else if message.command == "stepGuideStatus", let guide = message.guide,
                          (guide.count ?? 0) >= 0, FeaturePluginRegistry.shared.isActive(OneBoardPluginID.screenshot) {
                    child.showingGuide = guide.count != nil
                    guide.publish()
                } else if message.command == "keysReady" {
                    QuickLaunchBindings.finishScreenshotHandoff()
                } else if message.command == "captureStarted" {
                    OptionHoldBindingsPanel.shared.shortcutTriggered()
                } else if let tab = message.screenshotSettingsDestination,
                          message.settingsTab == nil || FeaturePluginRegistry.shared.isActive(OneBoardPluginID.screenshot) {
                    SettingsWindowManager.shared.show(selectedTab: tab)
                } else if message.command == "requestScreenRecording" {
                    PermissionManager.shared.promptScreenRecordingPermission()
                } else if message.command == "screenRecordingGranted" {
                    PermissionManager.shared.markScreenRecordingGrantedInSession()
                    SystemCapabilityViewModel.shared.refresh()
                    NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
                } else if message.command == "quit" {
                    AppDelegate.shared?.requestTermination()
                }
            }, ended: { [weak self, weak child] in
                guard let self, let child, self.children[role] === child else { return }
                self.children[role] = nil
                if child.showingGuide { StepGuideStatus(count: nil).publish() }
                self.capturePending = false
                guard !self.stopped else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.failures[role] = (self.failures[role] ?? []).filter { now - $0 < 60 } + [now]
                QuickLaunchBindings.register()
                let shouldRestart = FeaturePluginRegistry.shared.isActive(OneBoardPluginID.screenshot) && !self.screenshotKeys.isEmpty
                if shouldRestart, self.failures[role, default: []].count <= 3 {
                    Task { try? await Task.sleep(for: .seconds(1)); self.start(role) }
                }
            })
    }

    private func send(_ message: InteractionRuntimeMessage, to role: BasicInteractionRuntime.Role) {
        guard let child = children[role], child.ready else { return }
        pipe.send(message, to: child.input.fileHandleForWriting)
    }
}

private final class ScreenshotRuntimeHostContext: NSObject, OneBoardPluginHostContext, @unchecked Sendable {
    static let shared = ScreenshotRuntimeHostContext()

    func localize(_ key: String) -> String {
        L10n.tr(key)
    }

    func hasFullDiskAccess() -> Bool {
        PermissionManager.shared.hasFullDiskAccessPermission
    }

    @MainActor
    func openFullDiskAccessSettings() {
        PermissionManager.shared.openFullDiskAccessSettings()
    }

    func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    @MainActor
    func promptAccessibilityPermission() {
        PermissionManager.shared.promptAccessibilityPermission()
    }

    func hasScreenRecordingPermission() -> Bool {
        PermissionManager.shared.hasScreenRecordingPermission
    }

    @MainActor
    func openScreenRecordingSettings() {
        BasicInteractionRuntime.requestScreenRecordingFromHost()
    }

    @MainActor
    func readClipboardString() -> String {
        NSPasteboard.general.string(forType: .string) ?? ""
    }

    @MainActor
    func writeClipboardString(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @MainActor
    func openSettings(tab: String) {
        let request = InteractionRuntimeMessage(command: "settings", settingsTab: tab)
        guard let target = request.screenshotSettingsDestination else { return }
        InteractionRuntimeSession.sendToHost(.init(command: "settings", settingsTab: target.rawValue))
    }

    func log(level: String, message: String) {
        AppLogger.screenshot.info("[ScreenshotRuntime/\(level)] \(message)")
    }

    func pluginDataDirectory(for pluginID: String) -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = appSupport.appendingPathComponent("OneBoard/PluginData/\(pluginID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }

    @MainActor private var aiEnabled = false
    @MainActor private var aiStore: InstalledPluginStore?

    @MainActor func setAIEnabled(_ enabled: Bool) {
        aiEnabled = enabled
        if !enabled {
            aiStore?.shutdownAllHelpers()
            aiStore = nil
        }
    }

    @MainActor
    func isPluginEnabled(_ pluginID: String) -> Bool {
        if pluginID == OneBoardPluginID.aiHub { return aiEnabled }
        return FeaturePluginRegistry.shared.isActive(pluginID)
    }

    @MainActor
    func performPluginAction(pluginID: String, action: String, payloadJSON: String?) -> String? {
        guard let guide = StepGuideStatus.parse(pluginID: pluginID, action: action, payload: payloadJSON) else {
            AppLogger.screenshot.warning("[ScreenshotRuntime] Unsupported cross-plugin action")
            return nil
        }
        InteractionRuntimeSession.sendToHost(.init(command: "stepGuideStatus", guide: guide))
        return nil
    }

    func readSelectedText(completion: @escaping @Sendable (String?) -> Void) {
        Task {
            let text = await SelectedTextReader.readSelectedText()
            completion(text)
        }
    }

    func completeAIWithAttachments(
        selection: String,
        prompt: String,
        attachmentsJSON: String?,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    ) {
        Task { @MainActor in
            // Reload persisted enablement after a disable/re-enable while the child stays alive.
            if self.aiEnabled && self.aiStore == nil {
                let store = InstalledPluginStore(registry: FeaturePluginRegistry())
                store.nativeHostContext = self
                store.bootstrapOnly(pluginIDs: [OneBoardPluginID.aiHub])
                if store.isInstalled(OneBoardPluginID.aiHub) { self.aiStore = store }
            }
            let handled = self.aiStore?.completeAIAsync(
                forPluginID: OneBoardPluginID.aiHub,
                selection: selection,
                prompt: prompt,
                attachmentsJSON: attachmentsJSON,
                bypassProxy: bypassProxy,
                completion: completion
            )
            if handled != true {
                completion(nil, L10n.tr("请先在插件市场安装并启用「AI 模型与账号中心」插件"))
            }
        }
    }

    @MainActor
    func openPermissionSettings(_ kind: String) {
        if kind == "screenRecording" {
            BasicInteractionRuntime.requestScreenRecordingFromHost()
        } else if kind == "accessibility" {
            PermissionManager.shared.openPrivacySetting(for: .accessibility)
        }
    }
}
