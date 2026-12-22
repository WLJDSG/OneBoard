// Loaded by the real NativeBundlePluginRuntime with the real host context and SDK.
import Foundation

@objc(LauncherRouteProbe)
final class LauncherRouteProbe: NSObject, OneBoardNativePluginEntryPoint {
    @MainActor private var recall = PaletteRecall()
    @MainActor func configure(host: OneBoardPluginHostContext) { PluginHostBridge.context = host }
    @MainActor func activate() {}
    @MainActor func deactivate() { recall.cancel() }

    @MainActor func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "start":
            recall.start(query: "fixture")
            return recall.activeID?.uuidString
        case "cancel":
            recall.cancel()
            return recall.activeID == nil ? "cancelled" : nil
        case "forward":
            return InstalledPluginStore.shared.performAction(forPluginID: "com.oneboard.plugin.todo",
                                                             action: "summary", payloadJSON: "{}")
        default: return nil
        }
    }
}
