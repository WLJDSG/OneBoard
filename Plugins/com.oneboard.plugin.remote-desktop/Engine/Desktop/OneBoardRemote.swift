import AppKit
import SwiftUI
import ServiceManagement

@MainActor
final class RemoteAppDelegate: NSObject, NSApplicationDelegate {
    static let session = RemoteSession()
    static var openMainWindow: (() -> Void)?
    private let hostInput = FileHandle.standardInput
    private var parent: DispatchSourceProcess?
    private var expiry: Task<Void,Never>?
    private var wakeObserver: NSObjectProtocol?

    func showMainWindowIfNeeded() {
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
            return
        }
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isMiniaturized }) {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
            return
        }
        Self.openMainWindow?()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        showMainWindowIfNeeded()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindowIfNeeded() }
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment[RemoteHostBridge.tokenEnvKey] != nil {
            hostInput.readabilityHandler = { file in
                guard let data = try? file.read(upToCount: 4), data.count == 4 else {
                    file.readabilityHandler = nil
                    return
                }
                let number = UInt32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
                Task { @MainActor in
                    let session = Self.session
                    guard let link = session.links.first(where: { $0.id == session.controller }),
                          session.desktopAllowed(link), let display = session.display else { return }
                    if number == 0 {
                        session.capture.clearPanel()
                        link.send(.init(kind: .searchRegion, epoch: link.epoch))
                        return
                    }
                    guard session.mayFollowSpace(link), let until = link.panelDeadline, ContinuousClock.now < until else { return }
                    if number & 0x80000000 == 0 { link.send(.init(kind: .searchRegion, epoch: link.epoch)) }
                    let epoch = link.epoch
                    session.capture.includeLauncher(number & 0x7fffffff, on: display) { [weak link] area in
                        guard let link, number & 0x80000000 != 0, link.epoch == epoch,
                              session.controller == link.id, session.desktopAllowed(link) else { return }
                        link.send(.init(kind: .searchRegion, epoch: epoch, region: area))
                    }
                }
            }
        }
        wakeObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("com.oneboard.remote.showWindow"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard notification.object as? String == String(getpid()) else { return }
            Task { @MainActor in
                self?.showMainWindowIfNeeded()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        Self.session.revokeRegistration = { try await PersonalServiceDevices.revoke($0) }
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--oneboard-parent") {
            guard args.indices.contains(index + 1), let pid = Int32(args[index+1]), pid == getppid(),
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier == "com.oneboard.mac", !app.isTerminated else {
                NSApp.terminate(nil)
                return
            }
            let watch = DispatchSource.makeProcessSource(identifier:pid,eventMask:.exit,queue:.main)
            watch.setEventHandler { NSApp.terminate(nil) }
            parent = watch
            watch.resume()
            guard getppid() == pid else { NSApp.terminate(nil); return }
            if !args.contains("--background-standby") {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        if !UserDefaults.standard.bool(forKey:"remote.standbyPaused") {
            // Relaunching the plugin is distinct from enabling a system login item.
            let login = UserDefaults.standard.bool(forKey:"remote.resumeAfterLogin") &&
                SMAppService.mainApp.status == .enabled
            let model = Self.session
            model.vaultTask?.cancel()
            model.vaultTask = Task {
                do {
                    let saved = try await RemoteVault.shared.list()
                    guard !Task.isCancelled else { return }
                    model.savedPeers = saved
                    guard !model.connected, !model.connecting, model.expires == nil,
                          !UserDefaults.standard.bool(forKey:"remote.standbyPaused"),
                          saved.contains(where: { $0.host && $0.access?.live == true &&
                              (login || $0.access?.resumeOnLaunch == true) }) else { return }
                    model.stopBrowsing()
                    model.hosting = true
                    model.resumeStandby()
                    if let device = model.savedPeers.first(where:{ $0.host && $0.access?.preventIdle == true && $0.access?.awayDeadline != nil }),
                       let end = device.access?.awayDeadline {
                        model.keepAwake(owner:device.id,until:end)
                    }
                } catch { model.status = "无法恢复待命，请检查钥匙串。" }
            }
        }
        expiry = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for:.minutesForIdle)
                guard !Task.isCancelled else { return }
                let model = Self.session
                if !model.connected && !model.connecting && !model.waiting && model.links.isEmpty &&
                    !NSApp.windows.contains(where: { $0.isVisible || $0.isMiniaturized }) {
                    NSApp.terminate(nil)
                    return
                }
            }
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let wakeObserver {
            DistributedNotificationCenter.default().removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        expiry?.cancel()
        parent?.cancel()
        Self.session.privacyCurtain.hide()
        Self.session.stop()
    }
}

@main
struct OneBoardRemote: App {
    @NSApplicationDelegateAdaptor(RemoteAppDelegate.self) private var delegate
    @ObservedObject private var session = RemoteAppDelegate.session
    var body: some Scene {
        Window("远程桌面", id:"remote") {
            RemoteWindowHost(session: session)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 780, height: 560)
        .commands {
            CommandGroup(after:.windowArrangement) {
                Button("停止远程桌面") { session.pauseStandby(userInitiated: true); session.stop() }.keyboardShortcut(".",modifiers:[.command,.shift])
            }
        }
        MenuBarExtra {
            RemoteStatus(session:session)
        } label: {
            Label(session.connected ? "远程桌面连接中" : "远程桌面",
                  systemImage:session.connected ? "rectangle.connected.to.line.below" : "display.2")
        }
    }
}

private extension Duration {
    static var minutesForIdle: Duration { .seconds(180) }
}

@MainActor private struct RemoteWindowHost: View {
    @ObservedObject var session: RemoteSession
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        RemoteHome(session: session)
            .onAppear {
                RemoteAppDelegate.openMainWindow = { openWindow(id: "remote") }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                session.releaseAll()
            }
    }
}

@MainActor private struct RemoteStatus: View {
    @ObservedObject var session: RemoteSession
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Text(session.connected ? (session.hosting ? "正在共享 · \(session.links.filter(\.connected).count) 台设备" : "正在远程观看")
             : (session.waiting ? "正在待命" : "未连接"))
        Button("打开远程桌面") {
            openWindow(id:"remote")
            NSApp.activate(ignoringOtherApps:true)
        }
        if session.controller != nil { Button("收回操作权限") { session.revoke() } }
        if session.connected || session.hosting || session.connecting {
            Button("断开全部连接并停止待命",role:.destructive) { session.pauseStandby(userInitiated:true); session.stop() }
        }
        Divider()
        Button("退出远程桌面") { NSApp.terminate(nil) }
    }
}
