import AppKit
import Foundation
import SwiftUI

/// 应用卸载残留清理原生 `.bundle` 插件入口（由宿主 `NativeBundlePluginRuntime` 动态加载）。
@MainActor
@objc(OneBoardAppUninstallerPluginEntry)
public final class OneBoardAppUninstallerPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public override init() {
        super.init()
    }

    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    public func activate() {
        AppTrashSentinel.shared.start()
        PluginHostBridge.log(level: "info", "AppUninstaller native plugin activated")
    }

    public func deactivate() {
        ApplicationManager.shared.close()
        AppTrashSentinel.shared.stop()
        PluginHostBridge.log(level: "info", "AppUninstaller native plugin deactivated")
    }

    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "toggleApplicationManager":
            ApplicationManager.shared.toggleFromShortcut()
            return "ok"
        case "openApplicationManager":
            if let payloadJSON {
                guard let payload = try? JSONDecoder().decode([String: String].self, from: Data(payloadJSON.utf8)),
                      let path = payload["path"], let id = payload["id"] else { return nil }
                ApplicationManager.shared.show(path: path, id: id)
            } else {
                ApplicationManager.shared.show()
            }
            return "ok"
        case "installHelperAsync":
            Task.detached(priority: .userInitiated) {
                let ok = OneBoardUninstallerHelper.install()
                await MainActor.run {
                    var info: [AnyHashable: Any] = [:]
                    if !ok { info["error"] = PluginHostBridge.localize("安装应用清理 Helper 失败") }
                    NotificationCenter.default.post(
                        name: Notification.Name("OneBoardUninstallerHelperOperationDidFinish"),
                        object: nil,
                        userInfo: info
                    )
                    NotificationCenter.default.post(
                        name: Notification.Name("OneBoardUninstallerHelperStateDidChange"),
                        object: nil
                    )
                }
            }
            return "ok"
        case "uninstallHelperAsync":
            Task.detached(priority: .userInitiated) {
                let ok = OneBoardUninstallerHelper.uninstall()
                await MainActor.run {
                    var info: [AnyHashable: Any] = [:]
                    if !ok { info["error"] = PluginHostBridge.localize("卸载应用清理 Helper 失败") }
                    NotificationCenter.default.post(
                        name: Notification.Name("OneBoardUninstallerHelperOperationDidFinish"),
                        object: nil,
                        userInfo: info
                    )
                    NotificationCenter.default.post(
                        name: Notification.Name("OneBoardUninstallerHelperStateDidChange"),
                        object: nil
                    )
                }
            }
            return "ok"
        default:
            return nil
        }
    }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "file.cleanupCard":
            return NSHostingController(rootView: AppUninstallerSettingsCard())
        case "settings.appUninstaller":
            return NSHostingController(rootView: AppUninstallerSettingsPage())
        default:
            return nil
        }
    }
}
