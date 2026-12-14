import Foundation
import Testing
@testable import OneBoardDesignSystem

@Suite("主题引擎与样式令牌")
@MainActor
struct ThemeEngineTests {
    private func makeManager() throws -> (OneBoardThemeManager, UserDefaults, String, URL) {
        let suiteName = "com.oneboard.tests.theme.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ob-themes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let manager = OneBoardThemeManager(userDefaults: defaults, themesDirectoryURL: tempDir, updatesSharedSnapshot: false)
        return (manager, defaults, suiteName, tempDir)
    }

    @Test("内置 4 套主题预设与样式覆写")
    func builtinPresetsAndOverrides() throws {
        let (manager, defaults, suiteName, tempDir) = try makeManager()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        #expect(manager.availableThemes.count == 4)
        #expect(manager.activeThemeID == OneBoardThemePresets.defaultID)

        manager.selectTheme(id: "oneboard.graphite")
        #expect(manager.activeTheme.name == "石墨极客")
        #expect(manager.resolvedStyle.density == .compact)
        #expect(manager.resolvedStyle.cornerStyle == .sharp)

        manager.styleOverrides.surfaceMaterial = .translucent
        #expect(manager.resolvedStyle.surfaceMaterial == .translucent)
        #expect(manager.resolvedStyle.density == .compact)

        manager.resetStyleOverrides()
        #expect(manager.resolvedStyle.surfaceMaterial == .solid)
    }

    @Test("JSON 主题导入、导出、删除与广播通知")
    func importExportDeleteAndNotification() throws {
        let (manager, defaults, suiteName, tempDir) = try makeManager()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let exportDir = FileManager.default.temporaryDirectory.appendingPathComponent("ob-themes-io-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: exportDir) }

        let exportURL = exportDir.appendingPathComponent("exported.json")
        try manager.exportCurrentTheme(to: exportURL)
        #expect(FileManager.default.fileExists(atPath: exportURL.path))

        let customJSON = """
        {
          "schemaVersion": 1,
          "id": "com.test.custom-mint",
          "name": "测试薄荷",
          "light": {
            "accent": "#10A37F",
            "onAccent": "#FFFFFF",
            "canvas": "#F4F8F6",
            "surface": "#FFFFFF",
            "border": "#00000014",
            "hover": "#0000000A"
          },
          "dark": {
            "accent": "#4AD295",
            "onAccent": "#000000",
            "canvas": "#161B18",
            "surface": "#1F2622",
            "border": "#FFFFFF14",
            "hover": "#FFFFFF0C"
          },
          "style": {
            "density": "comfortable",
            "cornerStyle": "rounded",
            "surfaceMaterial": "translucent",
            "sidebarIconStyle": "monochrome"
          }
        }
        """
        let importSource = exportDir.appendingPathComponent("mint.json")
        try Data(customJSON.utf8).write(to: importSource)

        var notified = false
        let token = NotificationCenter.default.addObserver(forName: .oneBoardThemeDidChange, object: nil, queue: nil) { _ in
            notified = true
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let imported = try manager.importTheme(from: importSource)
        #expect(imported.id == "com.test.custom-mint")
        #expect(manager.activeThemeID == "com.test.custom-mint")
        #expect(manager.resolvedStyle.sidebarIconStyle == .monochrome)
        #expect(notified == true)

        let jsonStr = manager.serializedEffectiveThemeJSON()
        #expect(jsonStr?.contains("com.test.custom-mint") == true)

        try manager.deleteCustomTheme(id: "com.test.custom-mint")
        #expect(manager.activeThemeID == OneBoardThemePresets.defaultID)
        #expect(manager.availableThemes.count == 4)
    }

    @Test("主色派生、草稿实时预览与 .obtheme.zip 一键导出导入")
    func paletteGenerationDraftAndZipSharePackage() throws {
        let (manager, defaults, suiteName, tempDir) = try makeManager()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let generated = OneBoardPaletteGenerator.generate(fromAccentHex: "#7C3AED")
        #expect(generated.light.accent.hasPrefix("#"))
        #expect(generated.dark.accent.hasPrefix("#"))

        // 草稿预览与取消还原
        manager.beginEditingDraft(basedOn: OneBoardThemePresets.defaultNeutral)
        var draft = manager.effectiveTheme
        draft.name = "紫韵工坊"
        draft.light = generated.light
        draft.dark = generated.dark
        draft.layout.sidebarPosition = .right
        draft.layout.contentLayout = .twoColumn
        draft.style.cardStyle = .elevated
        draft.style.buttonStyle = .pill
        draft.customIcons["app.menubar"] = OneBoardCustomIconSpec(kind: .emoji, value: "🎨")
        manager.updateDraft(draft)

        #expect(manager.effectiveTheme.layout.sidebarPosition == .right)
        manager.cancelDraft()
        #expect(manager.effectiveTheme.layout.sidebarPosition == .left)

        // 再次草稿并保存，随后导出 .obtheme.zip 并由另一实例一键导入
        manager.beginEditingDraft(basedOn: OneBoardThemePresets.defaultNeutral)
        draft.name = "紫韵分享包"
        manager.updateDraft(draft)
        let saved = try manager.saveDraft(name: "紫韵分享包", createCopy: true)
        #expect(manager.activeThemeID == saved.id)

        let shareDir = FileManager.default.temporaryDirectory.appendingPathComponent("ob-share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: shareDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shareDir) }

        let zipURL = shareDir.appendingPathComponent("purple.obtheme.zip")
        try manager.exportThemePackage(themeID: saved.id, to: zipURL)
        #expect(FileManager.default.fileExists(atPath: zipURL.path))

        // 模拟另一台电脑一键导入
        let (receiver, receiverDefaults, receiverSuite, receiverDir) = try makeManager()
        defer {
            receiverDefaults.removePersistentDomain(forName: receiverSuite)
            try? FileManager.default.removeItem(at: receiverDir)
        }
        let imported = try receiver.importTheme(from: zipURL)
        #expect(imported.name == "紫韵分享包")
        #expect(receiver.activeThemeID == imported.id)
        #expect(receiver.effectiveTheme.layout.contentLayout == .twoColumn)
        #expect(receiver.effectiveTheme.style.buttonStyle == .pill)
        #expect(receiver.customIcon(for: "app.menubar")?.value == "🎨")
    }
}
