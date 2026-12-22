import AppKit
import SwiftUI

typealias SettingsPickerOption = PluginPickerOption
typealias SettingsSegmentedPicker = PluginSegmentedPicker
typealias SettingsPalette = PluginPalette
typealias InterfaceMetrics = PluginMetrics

@MainActor
enum FinderPluginSession {
    static var enabledIDs: [String] = []
    static var extensionEnabled = false
}

private struct Editor: View {
    @State var trash: Bool
    @State private var settings = FinderContextMenuSettings.load()

    var body: some View {
        FinderMenuSettings(settings: $settings, trash: $trash)
            .onChange(of: settings) { _, updated in
                guard updated != FinderContextMenuSettings.load() else { return }
                updated.save()
                NotificationCenter.default.post(name: FinderMenuSettings.changed, object: nil)
            }
            .onReceive(NotificationCenter.default.publisher(for: FinderMenuSettings.changed)) { _ in
                settings = .load()
            }
    }
}

/// Loading a signed bundle alone must never start a second event tap.
/// Only the host which owns the AppKit Services provider can hand over the menu.
@objc(OneBoardFinderEnhancementsEntry)
public final class FinderPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    @MainActor private let services = FinderServices()
    @MainActor private var active = false

    @MainActor public func configure(host: OneBoardPluginHostContext) { PluginHostBridge.context = host }
    @MainActor public func activate() { active = true }
    @MainActor public func deactivate() {
        active = false
        disconnect()
    }

    @MainActor private func disconnect() {
        FinderPluginSession.enabledIDs = []
        FinderPluginSession.extensionEnabled = false
        FinderMenuController.shared.stop()
    }

    @MainActor public func performAction(_ action: String, payloadJSON: String?) -> String? {
        guard active else { return nil }
        switch action {
        case "finder.protocol": return "1"
        case "finder.disconnect":
            disconnect()
            return "ok"
        case "finder.connect.v1":
            guard let payloadJSON, let features = try? JSONDecoder().decode(FinderMenuConnection.self, from: Data(payloadJSON.utf8)),
                  features.enabledIDs.contains("com.oneboard.plugin.finder-enhancements"),
                  PluginHostBridge.isPluginEnabled("com.oneboard.plugin.finder-enhancements") else { return nil }
            FinderPluginSession.enabledIDs = features.enabledIDs
            FinderPluginSession.extensionEnabled = features.finderSync
            FinderMenuController.shared.configure(services)
            return "ok"
        default: return nil
        }
    }

    @MainActor public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard active, slot == "finder.menu" || slot == "finder.menu.trash" else { return nil }
        return NSHostingController(rootView: Editor(trash: slot == "finder.menu.trash"))
    }
}
