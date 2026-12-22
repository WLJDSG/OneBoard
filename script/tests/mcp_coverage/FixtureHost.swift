import Foundation

// No desktop, pasteboard, credential, network, notification or sync service is connected.
class FixtureHost: NSObject, OneBoardPluginHostContext {
    @MainActor private(set) var reloads = 0
    @MainActor func reloadWidgets() { reloads += 1 }
    func localize(_ key: String) -> String { key }
    func hasFullDiskAccess() -> Bool { false }
    func hasAccessibilityPermission() -> Bool { false }
    func hasScreenRecordingPermission() -> Bool { false }
    func log(level: String, message: String) {}
    func pluginDataDirectory(for pluginID: String) -> String { NSHomeDirectory() }
    func openFullDiskAccessSettings() { fatalError("NO_PRIVILEGES") }
    func promptAccessibilityPermission() { fatalError("NO_PRIVILEGES") }
    func openScreenRecordingSettings() { fatalError("NO_PRIVILEGES") }
    func readClipboardString() -> String { fatalError("NO_PASTEBOARD") }
    func writeClipboardString(_ text: String) { fatalError("NO_PASTEBOARD") }
}

