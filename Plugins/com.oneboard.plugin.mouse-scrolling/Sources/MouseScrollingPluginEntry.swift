import AppKit
import Foundation
import SwiftUI

/// 鼠标滚动原生 `.bundle` 插件入口（由宿主 `NativeBundlePluginRuntime` 动态加载）。
@MainActor
@objc(OneBoardMouseScrollingPluginEntry)
public final class OneBoardMouseScrollingPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public override init() {
        super.init()
    }

    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    public func activate() {
        MouseScrollService.shared.start()
        PluginHostBridge.log(level: "info", "MouseScrolling native plugin activated")
    }

    public func deactivate() {
        MouseScrollService.shared.stop()
        PluginHostBridge.log(level: "info", "MouseScrolling native plugin deactivated")
    }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "launcher.mouseScrolling", "settings.mouseScrolling":
            return NSHostingController(rootView: MouseScrollSettingsCard())
        default:
            return nil
        }
    }

    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "refresh":
            MouseScrollService.shared.refresh()
            return "{\"ok\":true}"
        default:
            return nil
        }
    }
}
