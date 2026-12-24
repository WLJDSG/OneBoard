import AppKit
import Darwin
import Security
import SwiftUI

/// Launches the signed `OneBoardRemote.app` helper as a direct child process
/// (preserving privacy attribution) and hosts a private `0600` Unix Domain
/// Socket server for the embedded OneBoard Settings UI.
@MainActor
final class RemoteDesktopLauncher: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var launching = false
    @Published private(set) var error: String?
    @Published private(set) var connectedToEngine = false
    @Published private(set) var snapshot: RemoteEngineSnapshot?
    @Published var deferredConnectPrompt: DeferredConnectRequest?
    @Published var transientNotice: String = ""

    struct DeferredConnectRequest: Identifiable, Equatable {
        let id: String
        let peerName: String
    }

    private var running: Process?
    private var launchTask: Task<Void, Never>?
    private var bridgeToken: String?
    private var socketPath: String?
    private var listenFD: Int32 = -1
    private var clientFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var readTask: Task<Void, Never>?
    private var settingsUIVisible = false
    private var pendingCommands: [RemoteBridgeCommand] = []
    private var noticeTask: Task<Void, Never>?
    private let writeQueue = DispatchQueue(label: "com.oneboard.remote.host.write")

    private var panelObservers: [NSObjectProtocol] = []
    private var bridgeObservers: [NSObjectProtocol] = []
    private weak var sharedPanel: NSWindow?

    private func publishPanel(_ window: NSWindow, closing: Bool = false) {
        let typeName = String(describing: type(of: window))
        guard typeName == "CommandPalettePanel",
              let child = running, child.isRunning, let pipe = child.standardInput as? Pipe else { return }
        if closing {
            guard sharedPanel === window else { return }
        } else {
            guard window.isVisible, window.windowNumber > 0, window.windowNumber < Int(Int32.max) else { return }
        }
        let flag: UInt32 = 0x80000000
        var number = closing ? UInt32(0) : (UInt32(window.windowNumber) | flag).littleEndian
        let writer = pipe.fileHandleForWriting
        let flags = fcntl(writer.fileDescriptor, F_GETFL)
        guard flags >= 0, fcntl(writer.fileDescriptor, F_SETFL, flags | O_NONBLOCK) == 0 else { return }
        do {
            try writer.write(contentsOf: Data(bytes: &number, count: 4))
            sharedPanel = closing ? nil : window
        } catch { return }
    }

    func enable() {
        enabled = true
        error = nil
        if StandbyRestoreCheck.shouldAutoLaunch {
            open(background: true)
        }
    }

    func disable() {
        enabled = false
        settingsUIVisible = false
        launchTask?.cancel()
        launchTask = nil
        pendingCommands.removeAll()
        teardownBridge()
        if let running, running.isRunning {
            // Give the app delegate a chance to release held keys and stop sharing.
            if let app = NSRunningApplication(processIdentifier: running.processIdentifier) {
                if !app.terminate(), running.isRunning { running.terminate() }
            } else if running.isRunning {
                running.terminate()
            }
        }
        running = nil
        connectedToEngine = false
        snapshot = nil
    }

    func setSettingsUIVisible(_ visible: Bool) {
        settingsUIVisible = visible
        if visible {
            if running?.isRunning == true {
                if connectedToEngine {
                    sendEnvelope(.hostUIState(visible: true))
                    send(.refresh)
                }
            } else {
                open(background: true)
            }
        } else if connectedToEngine {
            sendEnvelope(.hostUIState(visible: false))
        }
    }

    func send(_ command: RemoteBridgeCommand) {
        guard enabled else { return }
        if running?.isRunning == true && connectedToEngine && clientFD >= 0 {
            sendEnvelope(.command(command))
            return
        }
        pendingCommands.append(command)
        if running?.isRunning != true {
            open(background: true)
        }
    }

    func open(background: Bool = false) {
        guard enabled, launchTask == nil else { return }
        error = nil
        if let running, running.isRunning {
            guard !background else { return }
            PluginHostBridge.openSettings(tab: "remoteDesktop")
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        launching = true
        launchTask = Task { @MainActor in
            defer {
                launchTask = nil
                launching = false
            }
            let engine = await RemoteEngineSignature.verifiedEngine()
            guard enabled, !Task.isCancelled else { return }
            guard let engine else {
                error = "远程桌面组件缺失或签名校验失败，请重新安装插件。"
                return
            }
            let matching = NSRunningApplication.runningApplications(
                withBundleIdentifier: RemoteEngineSignature.identifier
            ).contains { !$0.isTerminated }
            guard !matching else {
                error = "请先退出独立运行的远程桌面，再在 OneBoard 中使用。"
                return
            }

            let token = Self.generateBridgeToken()
            guard let sockPath = startSocketServer(token: token) else {
                error = "无法建立本地通信通道，请重试。"
                return
            }

            guard let child = await engine.start(
                background: background,
                bridgeToken: token,
                socketPath: sockPath
            ) else {
                teardownSocketServer()
                if enabled && !Task.isCancelled {
                    error = "无法启动远程桌面服务，请重试。"
                }
                return
            }
            guard enabled, !Task.isCancelled else {
                teardownSocketServer()
                if child.isRunning { child.terminate() }
                return
            }
            running = child
            child.terminationHandler = { [weak self, weak child] _ in
                Task { @MainActor in
                    guard let self, self.running === child else { return }
                    self.running = nil
                    self.connectedToEngine = false
                    self.teardownBridge()
                }
            }
            installBridge(token: token, pid: child.processIdentifier)
        }
    }

    private func showNotice(_ text: String) {
        transientNotice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            self?.transientNotice = ""
        }
    }

    private static func generateBridgeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Private Unix Domain Socket Server

    private func makeSocketPath() -> String {
        var bytes = [UInt8](repeating: 0, count: 6)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let suffix = bytes.map { String(format: "%02x", $0) }.joined()
        let name = "ob-rem-\(getpid())-\(suffix).sock"
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(name).path
        if temp.utf8.count < 100 { return temp }
        return "/tmp/\(name)"
    }

    private func startSocketServer(token: String) -> String? {
        teardownSocketServer()
        let path = makeSocketPath()
        unlink(path)

        let sock = socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { return nil }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let utf8 = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard utf8.count <= maxLen else {
            Darwin.close(sock)
            return nil
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.baseAddress?.copyMemory(from: utf8, byteCount: utf8.count)
            raw[utf8.count] = 0
        }

        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            Darwin.close(sock)
            return nil
        }
        chmod(path, 0o600)
        guard listen(sock, 2) == 0 else {
            Darwin.close(sock)
            unlink(path)
            return nil
        }

        listenFD = sock
        socketPath = path
        bridgeToken = token

        let source = DispatchSource.makeReadSource(fileDescriptor: sock, queue: .main)
        source.setEventHandler { [weak self] in
            self?.acceptClient()
        }
        source.resume()
        acceptSource = source
        return path
    }

    private func acceptClient() {
        guard listenFD >= 0 else { return }
        let accepted = accept(listenFD, nil, nil)
        guard accepted >= 0 else { return }

        guard let expectedPID = running?.processIdentifier,
              let expectedToken = bridgeToken else {
            Darwin.close(accepted)
            return
        }

        var peerPID: pid_t = 0
        var len = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(accepted, SOL_LOCAL, LOCAL_PEERPID, &peerPID, &len) == 0,
              peerPID == expectedPID else {
            Darwin.close(accepted)
            return
        }

        var nosigpipe: Int32 = 1
        setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

        closeClient()
        clientFD = accepted

        readTask = Task.detached(priority: .userInitiated) { [weak self] in
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            var authenticated = false
            while !Task.isCancelled {
                let count = recv(accepted, &chunk, chunk.count, 0)
                if count <= 0 { break }
                buffer.append(contentsOf: chunk[0..<count])
                if buffer.count > RemoteBridgeLimits.maxFrameBytes * 2 {
                    break
                }
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    guard let envelope = RemoteBridgeCodec.decode(line) else {
                        if !authenticated { break }
                        continue
                    }
                    if !authenticated {
                        guard case .hello(let token, let pid) = envelope,
                              token == expectedToken, pid == expectedPID else {
                            Darwin.close(accepted)
                            return
                        }
                        authenticated = true
                        await MainActor.run { [weak self] in
                            self?.handleAuthenticatedClient(accepted)
                        }
                        continue
                    }
                    await MainActor.run { [weak self] in
                        self?.handle(envelope)
                    }
                }
            }
            await MainActor.run { [weak self] in
                guard let self, self.clientFD == accepted else { return }
                self.closeClient()
                self.connectedToEngine = false
            }
        }
    }

    private func handleAuthenticatedClient(_ fd: Int32) {
        guard clientFD == fd else { return }
        connectedToEngine = true
        sendEnvelope(.hostUIState(visible: settingsUIVisible))
        if !pendingCommands.isEmpty {
            let queued = pendingCommands
            pendingCommands.removeAll()
            for cmd in queued {
                sendEnvelope(.command(cmd))
            }
        }
    }

    private func handle(_ envelope: RemoteBridgeEnvelope) {
        switch envelope {
        case .snapshot(let snap):
            snapshot = snap
        case .uiEvent(let event):
            switch event {
            case .pendingApprovalArrived, .openSettings:
                PluginHostBridge.openSettings(tab: "remoteDesktop")
                NSApp.activate(ignoringOtherApps: true)
            case .deferredConnectConfirm(let peerID, let peerName):
                deferredConnectPrompt = DeferredConnectRequest(id: peerID, peerName: peerName)
            case .notice(let text):
                showNotice(text)
            }
        default:
            break
        }
    }

    private func sendEnvelope(_ envelope: RemoteBridgeEnvelope) {
        let current = clientFD
        guard current >= 0, let data = RemoteBridgeCodec.encode(envelope) else { return }
        writeQueue.async {
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var offset = 0
                while offset < data.count {
                    let written = Darwin.send(current, base.advanced(by: offset), data.count - offset, 0)
                    if written <= 0 { break }
                    offset += written
                }
            }
        }
    }

    private func closeClient() {
        readTask?.cancel()
        readTask = nil
        let current = clientFD
        clientFD = -1
        if current >= 0 {
            Darwin.close(current)
        }
    }

    private func teardownSocketServer() {
        closeClient()
        acceptSource?.cancel()
        acceptSource = nil
        let server = listenFD
        listenFD = -1
        if server >= 0 {
            Darwin.close(server)
        }
        if let path = socketPath {
            unlink(path)
            socketPath = nil
        }
    }

    // MARK: - Distributed Host Action Bridge

    private func installBridge(token: String, pid: pid_t) {
        teardownBridgeObservers()
        bridgeToken = token
        let center = DistributedNotificationCenter.default()
        let openObs = center.addObserver(
            forName: RemoteBridgeLimits.openSettingsNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  info["token"] as? String == token,
                  info["pid"] as? Int == Int(pid) else { return }
            Task { @MainActor in
                guard self?.bridgeToken == token else { return }
                PluginHostBridge.openSettings(tab: "remoteDesktop")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        let launchpadObs = center.addObserver(
            forName: .init("com.oneboard.remote.hostAction.openLaunchpad"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  info["token"] as? String == token,
                  info["pid"] as? Int == Int(pid) else { return }
            let search = info["search"] as? Bool == true
            Task { @MainActor in
                guard self?.bridgeToken == token,
                      let context = PluginHostBridge.context,
                      context.isPluginEnabled?("com.oneboard.plugin.launcher") == true else { return }
                _ = context.performPluginAction?(
                    pluginID: "com.oneboard.plugin.launcher",
                    action: search ? "openCommandPalette" : "openLaunchpad",
                    payloadJSON: nil
                )
                guard search else { return }
                let panel = "CommandPalettePanel"
                if let window = NSApp.windows.first(where: { $0.isVisible && String(describing: type(of: $0)) == panel }) {
                    self?.publishPanel(window)
                }
            }
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            panelObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let window = note.object as? NSWindow else { return }
                MainActor.assumeIsolated {
                    self?.publishPanel(window, closing: name != NSWindow.didBecomeKeyNotification)
                }
            })
        }
        let stageObs = center.addObserver(
            forName: .init("com.oneboard.remote.hostAction.stageFile"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  info["token"] as? String == token,
                  info["pid"] as? Int == Int(pid),
                  let path = info["path"] as? String else { return }
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
            let allowedRoot = downloads
                .appendingPathComponent("OneBoard Remote", isDirectory: true)
                .standardizedFileURL
                .resolvingSymlinksInPath()
            let target = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
            let prefix = allowedRoot.path.hasSuffix("/") ? allowedRoot.path : allowedRoot.path + "/"
            guard target.path.hasPrefix(prefix), target.path.count > prefix.count else { return }
            Task { @MainActor in
                guard self?.bridgeToken == token,
                      let context = PluginHostBridge.context,
                      context.isPluginEnabled?("com.oneboard.plugin.file-staging") == true,
                      let json = try? JSONSerialization.data(withJSONObject: ["paths": [target.path]]),
                      let payload = String(data: json, encoding: .utf8) else { return }
                _ = context.performPluginAction?(
                    pluginID: "com.oneboard.plugin.file-staging",
                    action: "stageFiles",
                    payloadJSON: payload
                )
            }
        }
        bridgeObservers = [openObs, launchpadObs, stageObs]
    }

    private func teardownBridgeObservers() {
        let center = DistributedNotificationCenter.default()
        for observer in panelObservers { NotificationCenter.default.removeObserver(observer) }
        panelObservers.removeAll()
        sharedPanel = nil
        for obs in bridgeObservers { center.removeObserver(obs) }
        bridgeObservers.removeAll()
    }

    private func teardownBridge() {
        teardownBridgeObservers()
        teardownSocketServer()
        bridgeToken = nil
    }
}

private struct RemoteEngineSignature: Sendable {
    static let identifier = "com.oneboard.remote.engine"
    let url: URL
    private let signature: Data

    /// Verify the same fixed path the signed bundle seals. File and signature I/O runs off the UI actor.
    static func verifiedEngine() async -> Self? {
        let plugin = Bundle(for: RemoteDesktopPlugin.self).bundleURL.resolvingSymlinksInPath()
        let engine = plugin.appendingPathComponent("Contents/Helpers/OneBoardRemote.app", isDirectory: true)
        let executable = engine.appendingPathComponent("Contents/MacOS/OneBoardRemote")
        guard executable.resolvingSymlinksInPath().path == executable.path,
              let host = verifiedCode(at: Bundle.main.bundleURL, id: "com.oneboard.mac"),
              let package = verifiedCode(at: plugin, id: "com.oneboard.plugin.remote-desktop"),
              let helper = verifiedCode(at: engine, id: identifier),
              let packageTeam = package[kSecCodeInfoTeamIdentifier as String] as? String,
              !packageTeam.isEmpty, host[kSecCodeInfoTeamIdentifier as String] as? String == packageTeam,
              helper[kSecCodeInfoTeamIdentifier as String] as? String == packageTeam,
              let signature = helper[kSecCodeInfoUnique as String] as? Data, !signature.isEmpty
        else { return nil }
        return Self(url: executable, signature: signature)
    }

    func start(background: Bool = false, bridgeToken: String? = nil, socketPath: String? = nil) async -> Process? {
        let child = Process()
        child.executableURL = url
        var args = ["--oneboard-parent", String(getpid()), RemoteBridgeLimits.embeddedUIArg]
        if background { args.append("--background-standby") }
        child.arguments = args
        var env = ProcessInfo.processInfo.environment
        if let bridgeToken { env[RemoteBridgeLimits.tokenEnvKey] = bridgeToken }
        if let socketPath { env[RemoteBridgeLimits.socketEnvKey] = socketPath }
        child.environment = env
        child.standardInput = Pipe()
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        guard !Task.isCancelled else { return nil }
        do { try child.run() } catch { return nil }
        guard child.isRunning, await matches(pid: child.processIdentifier),
              !Task.isCancelled, child.isRunning else {
            if child.isRunning { child.terminate() }
            return nil
        }
        return child
    }

    func matches(pid: pid_t) async -> Bool {
        guard pid > 0 else { return false }
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var guest: SecCode?
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, SecCSFlags(), &guest) == errSecSuccess,
              let guest, SecCodeCheckValidity(guest, SecCSFlags(), nil) == errSecSuccess,
              SecCodeCopyStaticCode(guest, SecCSFlags(), &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess,
              let values = info as? [String: Any] else { return false }
        return values[kSecCodeInfoUnique as String] as? Data == signature
    }

    private static func verifiedCode(at url: URL, id: String) -> [String: Any]? {
        var code: SecStaticCode?
        var info: CFDictionary?
        let options = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, options, nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess,
              let values = info as? [String: Any],
              values[kSecCodeInfoIdentifier as String] as? String == id else { return nil }
        return values
    }
}
