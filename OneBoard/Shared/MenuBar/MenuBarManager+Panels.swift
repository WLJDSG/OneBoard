import AppKit
import SwiftUI
import LaunchAtLogin


extension MenuBarManager {
    // MARK: - 网关切换窗口

    @MainActor
    func toggleGatewaySwitcherPanel() {
        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.gateway, action: "toggle")
    }

    @MainActor
    func showGatewaySwitcherPanel() {
        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.gateway, action: "show")
    }

    @MainActor
    func closeGatewaySwitcherPanel() {
        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.gateway, action: "close")
    }

    // MARK: - 浮动剪贴板窗口

    @MainActor
    func showClipboardAsFloatingWindow() {
        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.clipboard, action: "toggleTopClipboard")
    }

    func closeClipboardFloatingWindow() {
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
        nil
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

    @MainActor @objc func clearPrivacyAuthorizations() {
        #if !ONEBOARD_MAC_APP_STORE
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
            if let result = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.gateway, action: "uninstallHelper"),
               let data = result.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let ok = obj["ok"] as? Bool, !ok,
               let message = obj["error"] as? String {
                failures.append(L10n.format("网关 Helper 卸载失败：%@", message))
            }
            LaunchAtLogin.isEnabled = false
            UserDefaults.standard.set(false, forKey: Constants.UserDefaultsKeys.launchAtLogin)
        }

        PermissionManager.shared.syncStoredPermissionStates()
        Task { @MainActor in
            SystemCapabilityViewModel.shared.refresh()
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.gateway, action: "refreshHelperStatus")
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
        #endif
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

