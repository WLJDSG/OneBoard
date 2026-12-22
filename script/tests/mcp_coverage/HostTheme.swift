import AppKit
import Foundation
@testable import OneBoardDesignSystem

extension Scenarios {
    static func exerciseTheme(_ c: Checks) async throws {
        let fm = FileManager.default
        let profile = UserDefaults(suiteName: UUID().uuidString)!
        let themes = c.home.appendingPathComponent("Themes", isDirectory: true)
        let scratch = c.home.appendingPathComponent("tmp", isDirectory: true)
        let selected = OneBoardThemeManager.currentSnapshot().theme.id
        func load(_ root: URL, _ defaults: UserDefaults) -> OneBoardThemeManager {
            let manager = OneBoardThemeManager(userDefaults: defaults, themesDirectoryURL: root)
            manager.stagingDirectory = scratch
            return manager
        }
        let m = load(themes, profile)
        let builtins = m.availableThemes.map(\.id)
        try c.require(builtins.count == 4 && m.activeThemeID == OneBoardThemePresets.defaultID, "theme_default")
        for id in builtins {
            m.selectTheme(id: id)
            try c.require(m.activeTheme.id == id && m.isBuiltinTheme(id), "theme_select")
            try c.require((try? m.deleteCustomTheme(id: id)) == nil, "builtin_readonly")
        }
        let prev = m.effectiveTheme
        m.beginEditingDraft()
        var draft = m.effectiveTheme
        draft.layout.sidebarPosition = prev.layout.sidebarPosition == .left ? .right : .left
        draft.style.buttonStyle = .pill
        draft.name = "draft"
        m.updateDraft(draft)
        try c.require(m.activeTheme.id == prev.id && m.effectiveTheme.name == "draft" &&
                      m.resolvedLayout.sidebarPosition == draft.layout.sidebarPosition, "draft_preview")
        m.cancelDraft()
        try c.require(m.effectiveTheme == prev && m.draftTheme == nil, "draft_cancel")
        m.beginEditingDraft()
        let icon = c.home.appendingPathComponent("test.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        try rep.representation(using: .png, properties: [:])!.write(to: icon)
        let file = try m.stageDraftIconImage(from: icon, targetID: "menu")
        draft.customIcons["menu"] = OneBoardCustomIconSpec(kind: .image, value: file)
        m.updateDraft(draft)
        try c.require(m.loadAssetImage(relativePath: file) != nil, "draft_file")
        try c.require((try? m.saveDraft(name: "   ")) == nil && m.draftTheme != nil, "draft_invalid")
        let saved = try m.saveDraft(createCopy: true)
        try c.require(m.activeThemeID == saved.id && !builtins.contains(saved.id) &&
                      m.loadAssetImage(relativePath: file) != nil, "draft_save")
        m.beginEditingDraft()
        let updated = try m.saveDraft(name: "updated")
        try c.require(saved.id == updated.id && m.effectiveTheme.name == "updated", "replace_theme")
        let manager = load(themes, profile)
        try c.require(manager.activeThemeID == saved.id && manager.effectiveTheme == updated, "theme_restart")
        let zip = c.home.appendingPathComponent("valid.obtheme.zip")
        let json = c.home.appendingPathComponent("valid.json")
        let css = c.home.appendingPathComponent("valid.css")
        try manager.exportCurrentTheme(to: zip)
        try manager.exportCurrentTheme(to: json)
        try manager.exportCurrentTheme(to: css)
        let other = load(c.home.appendingPathComponent("Other"), UserDefaults(suiteName: UUID().uuidString)!)
        let imported = try other.importTheme(from: zip)
        try c.require(imported == updated && other.loadAssetImage(relativePath: file) != nil, "zip_roundtrip")
        try c.require(try other.importTheme(from: json) == updated, "json_roundtrip")
        let cssTheme = try other.importTheme(from: css)
        try c.require(cssTheme.layout.sidebarPosition == draft.layout.sidebarPosition &&
                      cssTheme.style.buttonStyle == .pill, "css_roundtrip")
        let package = c.home.appendingPathComponent("broken.zip")
        try Data("bad".utf8).write(to: package)
        try Data("sidebar { position: middle".utf8).write(to: css)
        manager.beginEditingDraft()
        let before = manager.revision
        try c.require((try? manager.importTheme(from: package)) == nil, "bad_package")
        try c.require((try? manager.importTheme(from: css)) == nil, "css_rejected")
        for path in ["../test.png", "/tmp/test.png", "assets/../../test.png"] {
            var bad = updated
            bad.background.wallpaperRelativePath = path
            try JSONEncoder().encode(bad).write(to: json)
            try c.require((try? manager.importTheme(from: json)) == nil && manager.resolveAssetURL(relativePath: path) == nil,
                          "path_refused")
        }
        try c.require(manager.draftTheme == updated && manager.activeThemeID == saved.id &&
                      manager.revision == before, "failure_keeps_draft")
        manager.cancelDraft()
        let entry = c.home.appendingPathComponent("ThemePlugin", isDirectory: true)
        try fm.createDirectory(at: entry, withIntermediateDirectories: false)
        var legacy = updated
        legacy.id = "fixture.external"
        legacy.schemaVersion = 1
        try JSONEncoder().encode(legacy).write(to: entry.appendingPathComponent("theme.json"))
        try fm.createSymbolicLink(at: entry.appendingPathComponent("link"), withDestinationURL: icon)
        manager.registerExternalThemePlugin(pluginID: "external", directoryURL: entry, themeEntry: "theme.json")
        manager.selectTheme(id: legacy.id)
        try c.require(manager.activeThemeID == legacy.id && manager.effectiveTheme.schemaVersion == 1, "theme_legacy")
        try c.require(manager.resolveAssetURL(relativePath: "link") == nil, "asset_escape")
        try c.require((try? manager.deleteCustomTheme(id: legacy.id)) == nil && fm.fileExists(atPath: entry.path), "plugin_owned")
        manager.unregisterExternalThemePlugin(pluginID: "external")
        try c.require(manager.activeThemeID == OneBoardThemePresets.defaultID &&
                      !manager.availableThemes.contains { $0.id == legacy.id }, "theme_stopped")
        try manager.deleteCustomTheme(id: saved.id)
        try c.require(manager.availableThemes.map(\.id) == builtins &&
                      OneBoardThemeManager.currentSnapshot().theme.id == selected, "theme_restore")
        let rest = try fm.contentsOfDirectory(atPath: scratch.path)
        try c.require(!rest.contains { $0.hasPrefix("oneboard-theme-") }, "theme_cleanup")
    }
}

