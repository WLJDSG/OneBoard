import AppKit
import SwiftUI

@objc(RemoteDesktopPlugin)
public final class RemoteDesktopPlugin: NSObject, OneBoardNativePluginEntryPoint {
    @MainActor private lazy var launcher = RemoteDesktopLauncher()

    public required override init() { super.init() }

    @MainActor public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor public func activate() { launcher.enable() }

    @MainActor public func deactivate() { launcher.disable() }

    @MainActor public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "settings.remoteDesktop" else { return nil }
        return NSHostingController(rootView: RemoteDesktopSettingsView(launcher: launcher))
    }
}
