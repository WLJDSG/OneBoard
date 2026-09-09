import XCTest
import AppKit
import SwiftUI
@testable import OneBoardKit

final class MenuBarOrganizerRenderTests: XCTestCase {
    @MainActor
    func testStylesInBothAppearancesWhenRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["ONEBOARD_ORGANIZER_RENDER"] else {
            throw XCTSkip("显式设置菜单栏样式渲染输出目录")
        }
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let name = "OrganizerRender." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let items = ["wifi", "headphones", "cloud", "battery.75percent", "display"].enumerated().map { index, symbol in
            OrganizedMenuItem(id: UInt32(index + 1), pid: 0, bundleID: "preview", title: symbol, applicationName: "Preview",
                              frame: CGRect(x: 0, y: 0, width: 24, height: 24),
                              image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil))
        }
        for dark in [false, true] {
            try render(ToolResultContent(tool: .timestamp,
                output: "本地时间：2026-09-09 00:50:06（UTC+08:00）\nUTC 时间：2026-09-08 16:50:06（UTC+00:00）\n秒时间戳：1788886206\n毫秒时间戳：1788886206000", showSource: false)
                .background(Color(nsColor: .textBackgroundColor)), size: CGSize(width: 560, height: 180), dark: dark,
                path: "\(path)/timestamp-\(dark ? "dark" : "light").png")
            let model = MenuBarOrganizer(defaults: defaults, initialItems: items)
            model.preferences.hiddenKeys = Set(items.compactMap(\.stableKey))
            for style in OrganizerStyle.allCases {
                model.preferences.style = style.rawValue
                let width = items.reduce(CGFloat(0)) { $0 + $1.displayWidth + 4 } + 43 + style.padding * 2
                try render(OrganizerBarView(model: model), size: CGSize(width: width, height: 30 + style.padding * 2), dark: dark,
                           path: "\(path)/bar-\(style.rawValue)-\(dark ? "dark" : "light").png")
            }
            for count in 0...2 {
                model.preferences.hiddenKeys = Set(items.prefix(count).compactMap(\.stableKey))
                try render(OrganizerBarView(model: model), size: model.panelContentSize, dark: dark,
                           path: "\(path)/bar-count-\(count)-\(dark ? "dark" : "light").png")
            }
            model.preferences.hiddenKeys = Set(items.compactMap(\.stableKey))
            try render(MenuBarOrganizerSettingsView(model: model).background(SettingsBackdrop()), size: CGSize(width: 750, height: 620), dark: dark,
                       path: "\(path)/settings-\(dark ? "dark" : "light").png")
            try render(MouseScrollSettingsView().background(SettingsBackdrop()), size: CGSize(width: 750, height: 620), dark: dark,
                       path: "\(path)/mouse-\(dark ? "dark" : "light").png")
            try render(CloudSyncSettingsView().background(SettingsBackdrop()), size: CGSize(width: 750, height: 450), dark: dark,
                       path: "\(path)/cloud-\(dark ? "dark" : "light").png")
            try render(SettingsForm {
                AuthorizationRow(title: "Accessibility", icon: "accessibility", detail: "Auto-paste and selected text", status: "Connected", connected: true) {
                    Button("Manage") {}
                }
                AuthorizationRow(title: "Screen Recording", icon: "record.circle", detail: "Screenshots and OCR", status: "Not connected") {
                    Button("Enable") {}.buttonStyle(SettingsActionStyle(prominent: true))
                }
                AuthorizationRow(title: "iCloud Drive", icon: "icloud", detail: "Configuration backup", status: "Connected", connected: true) {
                    Button("Change") {}
                    Button("Disconnect") {}
                }
            }.background(SettingsBackdrop()), size: CGSize(width: 750, height: 350), dark: dark,
                       path: "\(path)/authorization-\(dark ? "dark" : "light").png")


        }
    }

    @MainActor private func render<V: View>(_ view: V, size: CGSize, dark: Bool, path: String) throws {
        let appearance = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = hosting
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
        XCTAssertEqual(bitmap.pixelsWide, Int(size.width * window.backingScaleFactor))
        window.close()
    }
}
