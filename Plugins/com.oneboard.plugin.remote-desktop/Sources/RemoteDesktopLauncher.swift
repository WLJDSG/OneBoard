import AppKit
import Security
import SwiftUI

/// Only the settings button can open the engine. There is no URL, script or plugin action entry point.
@MainActor
final class RemoteDesktopLauncher: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var launching = false
    @Published private(set) var error: String?
    private var running: Process?
    private var launchTask: Task<Void, Never>?
    private var bridgeToken: String?
    private var panelObservers: [NSObjectProtocol] = []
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
    private var bridgeObservers: [NSObjectProtocol] = []

    func enable() {
        enabled = true
        error = nil
        if StandbyRestoreCheck.shouldAutoLaunch {
            open(background: true)
        }
    }

    func disable() {
        enabled = false
        launchTask?.cancel()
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
    }

    func open(background: Bool = false) {
        guard enabled, launchTask == nil else { return }
        error = nil
        if let running, running.isRunning {
            guard !background else { return }
            let app = NSRunningApplication(processIdentifier: running.processIdentifier)
            app?.unhide()
            app?.activate(options: [.activateAllWindows])
            DistributedNotificationCenter.default().post(
                name: .init("com.oneboard.remote.showWindow"),
                object: String(running.processIdentifier)
            )
            return
        }
        launching = !background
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
                if !background { error = "请先退出独立运行的远程桌面，再从 OneBoard 打开。" }
                return
            }
            // Launch Services would make this a separate application for privacy attribution.
            // A direct child keeps OneBoard responsible. The child still preflights both grants.
            let token = Self.generateBridgeToken()
            guard let child = await engine.start(background: background, bridgeToken: token) else {
                if enabled && !Task.isCancelled && !background { error = "无法启动远程桌面，请重新打开。" }
                return
            }
            guard enabled, !Task.isCancelled else {
                if child.isRunning { child.terminate() }
                return
            }
            running = child
            installBridge(token: token, pid: child.processIdentifier)
        }
    }

    private static func generateBridgeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func installBridge(token: String, pid: pid_t) {
        teardownBridge()
        bridgeToken = token
        let center = DistributedNotificationCenter.default()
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
        bridgeObservers = [launchpadObs, stageObs]
    }

    private func teardownBridge() {
        let center = DistributedNotificationCenter.default()
        for observer in panelObservers { NotificationCenter.default.removeObserver(observer) }
        panelObservers.removeAll()
        sharedPanel = nil
        for obs in bridgeObservers { center.removeObserver(obs) }
        bridgeObservers.removeAll()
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

    func start(background: Bool = false, bridgeToken: String? = nil) async -> Process? {
        let child = Process()
        child.executableURL = url
        child.arguments = ["--oneboard-parent", String(getpid())] + (background ? ["--background-standby"] : [])
        if let bridgeToken {
            var env = ProcessInfo.processInfo.environment
            env["ONEBOARD_REMOTE_BRIDGE_TOKEN"] = bridgeToken
            child.environment = env
        }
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
