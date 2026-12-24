import AppKit
import Combine
import SwiftUI
import ServiceManagement

@main
enum OneBoardRemoteMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = RemoteAppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class RemoteAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    static let session = RemoteSession()
    static let isEmbeddedUI = ProcessInfo.processInfo.arguments.contains(RemoteBridgeLimits.embeddedUIArg)

    private let hostInput = FileHandle.standardInput
    private var parent: DispatchSourceProcess?
    private var expiry: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []
    private var homeWindow: NSWindow?
    private var viewerWindow: NSWindow?
    private var statusItem: NSStatusItem?

    func applicationWillFinishLaunching(_ notification: Notification) {
        if Self.isEmbeddedUI {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
        }
        installMainMenu()
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        let stopItem = NSMenuItem(
            title: "停止远程桌面",
            action: #selector(stopRemoteFromMenu),
            keyEquivalent: "."
        )
        stopItem.keyEquivalentModifierMask = [.command, .shift]
        stopItem.target = self
        appMenu.addItem(stopItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "退出远程桌面",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }

    private func updateStatusItem(connected: Bool) {
        let shouldShow = !Self.isEmbeddedUI || connected
        if shouldShow {
            let item: NSStatusItem
            if let existing = statusItem {
                item = existing
            } else {
                let created = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                let menu = NSMenu()
                menu.delegate = self
                created.menu = menu
                statusItem = created
                item = created
            }
            if let button = item.button {
                let symbol = connected ? "rectangle.connected.to.line.below" : "display.2"
                button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: connected ? "远程桌面连接中" : "远程桌面")
                button.image?.isTemplate = true
                button.toolTip = connected ? "远程桌面连接中" : "远程桌面"
            }
        } else if let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
            statusItem = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let session = Self.session
        let statusTitle: String
        if session.connected {
            statusTitle = session.hosting
                ? "正在共享 · \(session.links.filter(\.connected).count) 台设备"
                : "正在远程观看"
        } else {
            statusTitle = session.waiting ? "待命中" : "未连接"
        }
        let header = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let openItem = NSMenuItem(title: "打开远程桌面", action: #selector(openFromStatusMenu), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        if session.controller != nil {
            let revokeItem = NSMenuItem(title: "收回操作权限", action: #selector(revokeFromStatusMenu), keyEquivalent: "")
            revokeItem.target = self
            menu.addItem(revokeItem)
        }
        if session.connected || session.hosting || session.connecting {
            let stopItem = NSMenuItem(title: "停止共享并断开", action: #selector(stopRemoteFromMenu), keyEquivalent: "")
            stopItem.target = self
            menu.addItem(stopItem)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出远程桌面", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    @objc private func openFromStatusMenu() {
        if Self.isEmbeddedUI {
            RemoteBridgeAgent.shared.sendOpenSettingsEvent()
        } else {
            showMainWindowIfNeeded()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func revokeFromStatusMenu() {
        Self.session.revoke()
    }

    @objc private func stopRemoteFromMenu() {
        Self.session.pauseStandby(userInitiated: true)
        Self.session.stop()
    }

    func showMainWindowIfNeeded() {
        if Self.isEmbeddedUI {
            if Self.session.connected && !Self.session.hosting {
                showViewerWindowIfNeeded()
            } else {
                RemoteBridgeAgent.shared.sendOpenSettingsEvent()
            }
            return
        }
        if let window = homeWindow {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "远程桌面"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 500)
        window.contentViewController = NSHostingController(rootView: RemoteWindowHost(session: Self.session))
        window.delegate = self
        window.center()
        homeWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    private func showViewerWindowIfNeeded() {
        if let window = viewerWindow {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 690),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = Self.session.viewer?.name ?? "远程桌面"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 750, height: 480)
        window.contentViewController = NSHostingController(rootView: NativeDesktop(session: Self.session))
        window.delegate = self
        window.center()
        viewerWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closeViewerWindow() {
        guard let window = viewerWindow else { return }
        viewerWindow = nil
        window.delegate = nil
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === viewerWindow {
            viewerWindow = nil
            if Self.session.connected && !Self.session.hosting {
                Self.session.stop()
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        Self.session.releaseAll()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if !Self.isEmbeddedUI {
            showMainWindowIfNeeded()
        } else if Self.session.connected && !Self.session.hosting {
            showViewerWindowIfNeeded()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindowIfNeeded() }
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let session = Self.session
        updateStatusItem(connected: session.connected)

        session.$connected
            .combineLatest(session.$hosting)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] connected, hosting in
                guard let self else { return }
                self.updateStatusItem(connected: connected)
                if connected && !hosting {
                    self.showViewerWindowIfNeeded()
                } else {
                    self.closeViewerWindow()
                }
            }
            .store(in: &cancellables)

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
                if !Self.isEmbeddedUI {
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
        Self.session.revokeRegistration = { try await PersonalServiceDevices.revoke($0) }
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--oneboard-parent") {
            guard args.indices.contains(index + 1), let pid = Int32(args[index + 1]), pid == getppid(),
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier == "com.oneboard.mac", !app.isTerminated else {
                NSApp.terminate(nil)
                return
            }
            let watch = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            watch.setEventHandler { NSApp.terminate(nil) }
            parent = watch
            watch.resume()
            guard getppid() == pid else { NSApp.terminate(nil); return }
            if !args.contains("--background-standby") && !Self.isEmbeddedUI {
                NSApp.activate(ignoringOtherApps: true)
            }
        }

        if Self.isEmbeddedUI {
            RemoteBridgeAgent.shared.start(session: Self.session)
        } else {
            showMainWindowIfNeeded()
        }

        // Always load paired devices so the UI displays them immediately, even when standby is paused.
        let model = Self.session
        model.vaultTask?.cancel()
        model.vaultTask = Task {
            do {
                let saved = try await RemoteVault.shared.list()
                guard !Task.isCancelled else { return }
                model.savedPeers = saved
                guard !UserDefaults.standard.bool(forKey: "remote.standbyPaused") else { return }
                // Relaunching the plugin is distinct from enabling a system login item.
                let login = UserDefaults.standard.bool(forKey: "remote.resumeAfterLogin") &&
                    SMAppService.mainApp.status == .enabled
                guard !model.connected, !model.connecting, model.expires == nil,
                      saved.contains(where: { $0.host && $0.access?.live == true &&
                          (login || $0.access?.resumeOnLaunch == true) }) else { return }
                model.stopBrowsing()
                model.hosting = true
                model.resumeStandby()
                if let device = model.savedPeers.first(where: { $0.host && $0.access?.preventIdle == true && $0.access?.awayDeadline != nil }),
                   let end = device.access?.awayDeadline {
                    model.keepAwake(owner: device.id, until: end)
                }
            } catch {
                model.status = "无法恢复待命，请检查钥匙串。"
            }
        }

        expiry = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .minutesForIdle)
                guard !Task.isCancelled else { return }
                let model = Self.session
                let uiActive = Self.isEmbeddedUI && RemoteBridgeAgent.shared.hostUIVisible
                if !uiActive && !model.connected && !model.connecting && !model.waiting && model.links.isEmpty &&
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
        if let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
            statusItem = nil
        }
        RemoteBridgeAgent.shared.stop()
        Self.session.privacyCurtain.hide()
        Self.session.stop()
    }
}

private extension Duration {
    static var minutesForIdle: Duration { .seconds(180) }
}

@MainActor private struct RemoteWindowHost: View {
    @ObservedObject var session: RemoteSession

    var body: some View {
        RemoteHome(session: session)
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                session.releaseAll()
            }
    }
}
