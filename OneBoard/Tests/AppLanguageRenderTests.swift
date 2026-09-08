import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit

final class AppLanguageRenderTests: XCTestCase {
    @MainActor
    func testRenderPreferencesWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["ONEBOARD_PREFERENCES_RENDER"] else { throw XCTSkip("按需渲染应用设置") }
        _ = NSApplication.shared
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "OneBoard.PreferencesPreview")!
        defaults.set(SettingsTab.appSettings.rawValue, forKey: Constants.UserDefaultsKeys.selectedSettingsTab)
        defer { defaults.removePersistentDomain(forName: "OneBoard.PreferencesPreview") }
        for dark in [false, true] {
            let host = NSHostingView(rootView: SettingsView().defaultAppStorage(defaults).environment(\.colorScheme, dark ? .dark : .light))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = CGRect(x: 0, y: 0, width: 1060, height: 760)
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory + "/preferences-\(L10n.language)-\(dark).png"))
        }
    }
}
