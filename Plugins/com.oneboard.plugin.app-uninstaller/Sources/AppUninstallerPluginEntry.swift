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
        guard action == "openApplicationManager" else { return nil }
        if let payloadJSON {
            guard let payload = try? JSONDecoder().decode([String: String].self, from: Data(payloadJSON.utf8)),
                  let path = payload["path"], let id = payload["id"] else { return nil }
            ApplicationManager.shared.show(path: path, id: id)
        } else {
            ApplicationManager.shared.show()
        }
        return "ok"
    }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "file.cleanupCard" else { return nil }
        return NSHostingController(rootView: AppUninstallerSettingsCard())
    }
}
