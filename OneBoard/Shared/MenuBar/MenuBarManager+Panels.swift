import AppKit
import SwiftUI
import LaunchAtLogin


extension MenuBarManager {
    // MARK: - 网关切换窗口

    @MainActor
    func toggleGatewaySwitcherPanel() {
        if let gatewayPanel, gatewayPanel.isVisible {
            closeGatewaySwitcherPanel()
        } else {
            showGatewaySwitcherPanel()
        }
    }

    @MainActor
    func showGatewaySwitcherPanel() {
        if let gatewayPanel, gatewayPanel.isVisible {
            gatewayPanel.makeKeyAndOrderFront(nil)
            return
        }

        let size = GatewaySwitcherPanelLayout.size(for: GatewayViewModel.shared.profiles.count)
        let hostingView = NSHostingView(rootView: GatewaySwitcherPanelView())
        hostingView.wantsLayer = true
        hostingView.layer?.cornerRadius = 20
        hostingView.layer?.masksToBounds = true

        let panel = ClipboardPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = hostingView

        FloatingWindowManager.positionAtTopRight(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        gatewayPanel = panel

        gatewayAppDeactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard !GatewayViewModel.shared.isSwitching else { return }
                self?.closeGatewaySwitcherPanel()
            }
        }

        gatewayGlobalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            guard let self, let panel = self.gatewayPanel, panel.isVisible else { return }
            guard !GatewayViewModel.shared.isSwitching else { return }
            if !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.closeGatewaySwitcherPanel()
            }
        }
    }

    func closeGatewaySwitcherPanel() {
        gatewayPanel?.close()
        gatewayPanel = nil
        if let monitor = gatewayGlobalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            gatewayGlobalMouseMonitor = nil
        }
        if let observer = gatewayAppDeactivateObserver {
            NotificationCenter.default.removeObserver(observer)
            gatewayAppDeactivateObserver = nil
        }
    }

    // MARK: - 浮动剪贴板窗口

    @MainActor
    func showClipboardAsFloatingWindow() {
        if TopAcrylicClipboardWindowManager.shared.isVisible {
            closeClipboardFloatingWindow()
            return
        }
        let frontmostApplication = NSWorkspace.shared.frontmostApplication
        let isOwnApplication = frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        clipboardLocalPasteTarget = isOwnApplication ? ClipboardLocalPasteTarget(window: NSApp.keyWindow) : nil
        clipboardTargetApplication = isOwnApplication ? nil : frontmostApplication

        TopAcrylicClipboardWindowManager.shared.show { [weak self] in
            self?.closeClipboardFloatingWindow()
        }

        clipboardAppDeactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.closeClipboardFloatingWindow()
        }

        clipboardGlobalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            guard let self, TopAcrylicClipboardWindowManager.shared.isVisible else { return }
            let clickLocation = NSEvent.mouseLocation
            if !TopAcrylicClipboardWindowManager.shared.panelContains(clickLocation) {
                self.closeClipboardFloatingWindow()
            }
        }
    }

    func closeClipboardFloatingWindow() {
        clipboardLocalPasteTarget = nil
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                TopAcrylicClipboardWindowManager.shared.close(notify: false)
            }
        } else {
            Task { @MainActor in
                TopAcrylicClipboardWindowManager.shared.close(notify: false)
            }
        }
        clipboardFloatingWindow?.close()
        clipboardFloatingWindow = nil
        if let monitor = clipboardGlobalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            clipboardGlobalMouseMonitor = nil
        }
        if let observer = clipboardAppDeactivateObserver {
            NotificationCenter.default.removeObserver(observer)
            clipboardAppDeactivateObserver = nil
        }
    }

    @MainActor
    func localActionForClipboardPaste() -> (() -> Void)? {
        guard let target = clipboardLocalPasteTarget else { return nil }
        return { target.paste() }
    }

    func targetApplicationForClipboardPaste() -> NSRunningApplication? {
        if let clipboardTargetApplication, !clipboardTargetApplication.isTerminated {
            return clipboardTargetApplication
        }
        return NSWorkspace.shared.runningApplications.first { app in
            app.isActive && app.bundleIdentifier != Bundle.main.bundleIdentifier
        }
    }

    // MARK: - 授权管理

    @MainActor
    func clearPrivacyAuthorizationsFromMenu() {
        clearPrivacyAuthorizations()
    }

    @objc func clearPrivacyAuthorizations() {
        let confirm = NSAlert()
        confirm.messageText = L10n.tr("清除 OneBoard 授权？")
        confirm.informativeText = L10n.tr("可以仅清除辅助功能和屏幕录制，也可以同时卸载网关免密 Helper 并关闭开机自启。普通配置和网关 Profile 不会被删除。")
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: L10n.tr("仅清除隐私权限"))
        confirm.addButton(withTitle: L10n.tr("清除全部授权"))
        confirm.addButton(withTitle: L10n.tr("取消"))

        let choice = confirm.runModal()
        guard choice != .alertThirdButtonReturn else { return }

        var failures: [String] = []
        do {
            try PermissionManager.shared.resetPrivacyAuthorizations()
            plistCleanHelper()
        } catch {
            failures.append(error.localizedDescription)
        }

        if choice == .alertSecondButtonReturn {
            do {
                try OneBoardGatewayHelper().uninstall()
            } catch {
                failures.append(L10n.format("网关 Helper 卸载失败：%@", String(describing: error.localizedDescription)))
            }
            LaunchAtLogin.isEnabled = false
            UserDefaults.standard.set(false, forKey: Constants.UserDefaultsKeys.launchAtLogin)
        }

        PermissionManager.shared.syncStoredPermissionStates()
        Task { @MainActor in
            SystemCapabilityViewModel.shared.refresh()
            GatewayViewModel.shared.refreshHelperStatus()
            NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
        }

        if failures.isEmpty {
            showPrivacyResetResult(
                title: L10n.tr("已清除 OneBoard 授权"),
                message: choice == .alertSecondButtonReturn
                    ? L10n.tr("隐私权限、网关免密 Helper 和开机自启已清理。")
                    : L10n.tr("辅助功能和屏幕录制授权记录已清除。")
            )
        } else {
            showPrivacyResetResult(title: L10n.tr("部分授权清除失败"), message: failures.joined(separator: "\n"))
        }
    }

    func showPrivacyResetResult(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.tr("好"))
        alert.runModal()
    }
}

