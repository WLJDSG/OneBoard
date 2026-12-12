import AppKit
import Combine
import OneBoardCore

/// Each role runs the signed executable with its own main run loop, without AppDelegate
/// or any clipboard, capture-workbench, account, or menu-bar business services.
public enum BasicInteractionRuntime {
    enum Role: String, Codable { case scroll, screenshot }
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

struct InteractionRuntimeMessage: Codable {
    var command: String
    var mouse: MouseScrollConfiguration?
    var screenshotKeys: [String]?
    var screenshotModifiers: UInt32?
    var status: String?
    var appearance: String?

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
        DispatchQueue(label: "com.oneboard.interaction.pipe.read").async {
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
    private var statusSubscription: AnyCancellable?
    init(role: BasicInteractionRuntime.Role) { self.role = role; super.init() }

    func start() {
        if role == .screenshot {
            AppAppearance.applySaved()
            installScreenshotMenu()
            // Screenshot translation uses the existing repository, without starting account scans.
            try? DatabaseManager.shared.initializeOneBoard()
        } else {
            statusSubscription = MouseScrollService.shared.$status.sink { value in
                Self.reply(.init(command: "status", status: value))
            }
        }
        InteractionRuntimePipe.read(.standardInput, receive: { [weak self] in self?.receive($0) }, ended: { [weak self] in
            self?.shutdown()
        })
        Self.reply(.init(command: "ready"))
    }

    private func receive(_ message: InteractionRuntimeMessage) {
        switch message.command {
        case "mouse" where role == .scroll:
            if let value = message.mouse { MouseScrollService.shared.applyRuntimeConfiguration(value) }
        case "refresh" where role == .scroll: MouseScrollService.shared.refresh()
        case "keys" where role == .screenshot:
            QuickLaunchBindings.registerScreenshotRuntime(
                keys: message.screenshotKeys ?? [],
                modifiers: message.screenshotModifiers ?? QuickLaunchModifierPreset.current().carbonModifiers
            ) { [weak self] in self?.capture() }
            Self.reply(.init(command: "keysReady"))
        case "capture" where role == .screenshot:
            capture()
        case "appearance" where role == .screenshot:
            NSApp.appearance = (AppAppearance(rawValue: message.appearance ?? "") ?? .system).appearance
        case "ping": Self.reply(.init(command: "pong"))
        case "shutdown": shutdown()
        default: break
        }
    }

    private func capture() {
        // Dismiss the host's Option-hold hint without waiting for its UI thread.
        Self.reply(.init(command: "captureStarted"))
        Task { await ScreenshotViewModel.shared.startCapture() }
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
        if role == .scroll { MouseScrollService.shared.stop() }
        else { QuickLaunchBindings.registerScreenshotRuntime(keys: []) }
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
        var keys: [String]?
        var screenshotModifiers: UInt32?
        var mouse: MouseScrollConfiguration?
        var appearance: String?
        init(process: Process, input: Pipe, output: Pipe) {
            self.process = process; self.input = input; self.output = output
        }
    }
    private var children: [BasicInteractionRuntime.Role: Child] = [:]
    private let pipe = InteractionRuntimePipe()
    private var mouse = MouseScrollConfiguration.load()
    private var screenshotKeys: [String] = []
    private var capturePending = false
    private var stopped = false
    private var failures: [BasicInteractionRuntime.Role: [TimeInterval]] = [:]
    private var appearanceObserver: NSObjectProtocol?
    private var permissionObservers: [NSObjectProtocol] = []
    private var lastKnownScreenRecordingPermission = PermissionManager.shared.hasScreenRecordingPermission
    var screenshotReady: Bool { children[.screenshot]?.ready == true }

    private init() {
        appearanceObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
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

    func configureMouse(_ configuration: MouseScrollConfiguration) {
        mouse = configuration.validated
        if !mouse.enabled { stop(.scroll); return }
        start(.scroll)
        if let child = children[.scroll], child.ready {
            if child.mouse == mouse { send(.init(command: "refresh"), to: .scroll) }
            else { child.mouse = mouse; send(.init(command: "mouse", mouse: mouse), to: .scroll) }
        }
    }

    func configureScreenshotKeys(
        _ keys: [String],
        modifiers: UInt32 = QuickLaunchModifierPreset.current().carbonModifiers,
        force: Bool = false
    ) {
        guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.screenshot), !keys.isEmpty else {
            screenshotKeys = []
            stop(.screenshot)
            return
        }
        screenshotKeys = keys.sorted()
        start(.screenshot)
        if let child = children[.screenshot], child.ready,
           (force || child.keys != screenshotKeys || child.screenshotModifiers != modifiers) {
            child.keys = screenshotKeys
            child.screenshotModifiers = modifiers
            send(.init(command: "keys", screenshotKeys: screenshotKeys, screenshotModifiers: modifiers), to: .screenshot)
        }
        syncAppearance()
    }

    func capture() {
        guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.screenshot) else { return }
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
        guard let child = children.removeValue(forKey: role) else { return }
        // EOF closes the session, including all screenshot windows and wheel animation.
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
        stop(.scroll); stop(.screenshot)
    }

    private func start(_ role: BasicInteractionRuntime.Role) {
        guard BasicInteractionRuntime.role == nil, !stopped, children[role] == nil,
              (failures[role] ?? []).filter({ ProcessInfo.processInfo.systemUptime - $0 < 60 }).count < 3,
              let executable = Bundle.main.executableURL,
              executable.lastPathComponent == "OneBoard" else { return }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.qualityOfService = role == .scroll ? .userInteractive : .userInitiated
        process.arguments = ["--interaction-runtime", role.rawValue]
        process.standardInput = input; process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let child = Child(process: process, input: input, output: output)
        children[role] = child
        do { try process.run() }
        catch {
            children[role] = nil
            if role == .scroll { MouseScrollService.shared.reportRuntimeStatus("滚轮进程启动失败") }
            return
        }
        InteractionRuntimePipe.read(output.fileHandleForReading, prefix: InteractionRuntimePipe.outputPrefix,
            receive: { [weak self, weak child] message in
                guard let self, let child, self.children[role] === child else { return }
                if message.command == "ready" {
                    child.ready = true
                    if role == .scroll {
                        child.mouse = self.mouse
                        self.send(.init(command: "mouse", mouse: self.mouse), to: role)
                    }
                    else {
                        // Parent releases its shortcut before the screenshot process registers it.
                        QuickLaunchBindings.register()
                        if self.capturePending { self.capturePending = false; self.capture() }
                    }
                } else if message.command == "status", role == .scroll, let status = message.status {
                    MouseScrollService.shared.reportRuntimeStatus(status)
                } else if message.command == "keysReady", role == .screenshot {
                    QuickLaunchBindings.finishScreenshotHandoff()
                } else if message.command == "captureStarted", role == .screenshot {
                    OptionHoldBindingsPanel.shared.shortcutTriggered()
                } else if message.command == "settings", role == .screenshot {
                    SettingsWindowManager.shared.show()
                } else if message.command == "requestScreenRecording", role == .screenshot {
                    PermissionManager.shared.promptScreenRecordingPermission()
                } else if message.command == "quit", role == .screenshot {
                    AppDelegate.shared?.requestTermination()
                }
            }, ended: { [weak self, weak child] in
                guard let self, let child, self.children[role] === child else { return }
                self.children[role] = nil
                guard !self.stopped else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.failures[role] = (self.failures[role] ?? []).filter { now - $0 < 60 } + [now]
                if role == .screenshot { QuickLaunchBindings.register() }
                let shouldRestart: Bool = {
                    if role == .screenshot {
                        return FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.screenshot) && !self.screenshotKeys.isEmpty
                    }
                    return FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.mouseScrolling)
                }()
                if shouldRestart, self.failures[role, default: []].count <= 3 {
                    Task { try? await Task.sleep(for: .seconds(1)); self.start(role) }
                } else if role == .scroll { MouseScrollService.shared.reportRuntimeStatus("滚轮进程异常，请重新启用") }
            })
    }

    private func send(_ message: InteractionRuntimeMessage, to role: BasicInteractionRuntime.Role) {
        guard let child = children[role], child.ready else { return }
        pipe.send(message, to: child.input.fileHandleForWriting)
    }
}
