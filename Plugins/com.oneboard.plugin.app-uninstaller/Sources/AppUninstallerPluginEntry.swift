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
        AppTrashSentinel.shared.stop()
        PluginHostBridge.log(level: "info", "AppUninstaller native plugin deactivated")
    }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "file.cleanupCard" else { return nil }
        return NSHostingController(rootView: AppUninstallerSettingsCard())
    }
}
