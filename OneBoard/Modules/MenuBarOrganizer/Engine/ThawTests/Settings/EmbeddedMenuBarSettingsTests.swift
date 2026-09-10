// OneBoard embedded settings regressions. GPL-3.0.
import AppKit
import SwiftUI
import Testing
@testable import Thaw

@MainActor
@Suite("Embedded menu bar settings", .serialized)
struct EmbeddedMenuBarSettingsTests {
    @Test("Rendering settings without captured icons preserves preferences", arguments: [false, true])
    func rendersWithoutCaptures(dark: Bool) throws {
        try withScratchDefaults { defaults in
            let state = AppState()
            defaults.set("capsule", forKey: "OneBoard.ExpandedBarStyle")
            let before = state.settings.displaySettings.configurations
            let template = state.settings.displaySettings.globalConfiguration
            let renderer = ImageRenderer(content: EmbeddedMenuBarSettings(state: state)
                .environment(\.colorScheme, dark ? .dark : .light)
                .frame(width: 900, height: 700)
                .background(dark ? Color(white: 0.12) : Color(white: 0.96)))
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            let data = try #require(image.tiffRepresentation)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: "/tmp/oneboard-menu-settings-\(dark ? "dark" : "light").png"))
            #expect(state.settings.displaySettings.configurations == before)
            #expect(state.settings.displaySettings.globalConfiguration == template)
            #expect(defaults.string(forKey: "OneBoard.ExpandedBarStyle") == "capsule")
        }
    }

    @Test("New divider choices survive reload without changing legacy identifiers")
    func dividerPersistence() throws {
        try withScratchDefaults { _ in
            #expect(SectionDividerStyle(rawValue: 0) == .noDivider)
            #expect(SectionDividerStyle(rawValue: 1) == .chevron)
            for style in [SectionDividerStyle.dot, .line] {
                let settings = AdvancedSettings()
                settings.sectionDividerStyle = style
                let restored = AdvancedSettings()
                restored.performSetup()
                #expect(restored.sectionDividerStyle == style)
            }
        }
    }
}
