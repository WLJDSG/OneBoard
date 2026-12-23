import AppKit
import Foundation

/// 网络抓包原生 `.bundle` 插件入口（由宿主 `NativeBundlePluginRuntime` 动态加载）。
@MainActor
@objc(OneBoardNetworkCapturePluginEntry)
public final class OneBoardNetworkCapturePluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public static var pluginBundleURL: URL {
        Bundle(for: OneBoardNetworkCapturePluginEntry.self).bundleURL
    }

    public override init() {
        super.init()
    }

    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    public func activate() {
        PluginHostBridge.log(level: "info", "NetworkCapture native plugin activated")
    }

    public func deactivate() {
        Task { @MainActor in
            await CaptureWindowManager.shared.shutdown()
        }
        PluginHostBridge.log(level: "info", "NetworkCapture native plugin deactivated")
    }

    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "show":
            CaptureWindowManager.shared.show()
            return "{\"ok\":true}"
        case "toggleFromShortcut":
            CaptureWindowManager.shared.toggleFromShortcut()
            return "{\"ok\":true}"
        case "isActive":
            let active = CaptureWindowManager.shared.model != nil
            return "{\"active\":\(active ? "true" : "false")}"
        case "shutdown":
            Task { @MainActor in
                await CaptureWindowManager.shared.shutdown()
            }
            return "{\"ok\":true}"
        default:
            return nil
        }
    }
}
