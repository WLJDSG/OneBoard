import AppKit
import Foundation
import SwiftUI

@objc(OneBoardLauncherPluginEntry)
public final class OneBoardLauncherPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public required override init() {
        super.init()
    }

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor
    public func activate() {
        LauncherCoordinator.shared.startIfNeeded()
    }

    @MainActor
    public func deactivate() {
        LauncherCoordinator.shared.stop()
    }

    @MainActor
    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "settings.launcher":
            return NSHostingController(rootView: LauncherSettingsView())
        default:
            return nil
        }
    }

    @MainActor
    public func receiveEvent(topic: String, payloadJSON: String?) {
        switch topic {
        case "application.uninstalled":
            InstalledAppIndex.shared.refreshNow()
        case "config.synced":
            LauncherCoordinator.shared.reloadFromSync()
        default:
            break
        }
    }

    @MainActor
    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "receivePaletteResults":
            if let payloadJSON { CommandPaletteWindowController.shared.receivePaletteResults(payloadJSON) }
            return nil
        case "openCommandPalette":
            LauncherCoordinator.shared.openCommandPalette()
            return "{\"ok\":true}"
        case "toggleCommandPalette":
            LauncherCoordinator.shared.toggleCommandPalette()
            return "{\"ok\":true}"
        case "openLaunchpad":
            LauncherCoordinator.shared.openLaunchpad()
            return "{\"ok\":true}"
        case "toggleLaunchpad":
            LauncherCoordinator.shared.toggleLaunchpad()
            return "{\"ok\":true}"
        case "restoreLayout":
            _ = try? LauncherStore.shared.restoreLayoutFromCloudIfAvailable()
            return "{\"ok\":true}"
        default:
            return nil
        }
    }
}
