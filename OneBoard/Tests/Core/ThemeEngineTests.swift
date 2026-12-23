import AppKit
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

    @Test("导入失败保留选择与草稿，外部主题不能删除插件目录")
    func invalidImportAndPluginOwnership() throws {
        let (manager, defaults, suite, root) = try makeManager()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let fixtures = root.appendingPathComponent(".fixtures")
        let fm = FileManager.default
        try fm.createDirectory(at: fixtures, withIntermediateDirectories: true)
        let json = fixtures.appendingPathComponent("theme.json")
        let css = fixtures.appendingPathComponent("broken.css")
        let selected = manager.activeThemeID
        let encoder = JSONEncoder()
        var theme = OneBoardThemePresets.defaultNeutral
        theme.id = "test.external"
        theme.isBuiltin = false
        manager.beginEditingDraft()
        defer { manager.cancelDraft() }
        try Data("sidebar { position:".utf8).write(to: css)
        #expect(throws: (any Error).self) { try manager.importTheme(from: css) }
        theme.schemaVersion = OneBoardThemeDefinition.currentSchemaVersion + 1
        try encoder.encode(theme).write(to: json)
        #expect(throws: (any Error).self) { try manager.importTheme(from: json) }
        #expect(manager.activeThemeID == selected)
        #expect(manager.draftTheme != nil)
        manager.cancelDraft()
        theme.id = "test.plugin"
        theme.schemaVersion = 1
        try encoder.encode(theme).write(to: json)
        manager.registerExternalThemePlugin(pluginID: "fixture", directoryURL: fixtures, themeEntry: "theme.json")
        manager.selectTheme(id: theme.id)
        #expect(manager.activeThemeID == theme.id)
        #expect(throws: (any Error).self) { try manager.deleteCustomTheme(id: theme.id) }
        #expect(fm.fileExists(atPath: json.path))
        manager.unregisterExternalThemePlugin(pluginID: "fixture")
        #expect(manager.activeThemeID == selected)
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

    @Test("局部覆写与自由贴纸持久化、样式覆写保留细粒度字段、拦截贴纸路径越界")
    func elementOverridesStickersAndSafety() throws {
        let (manager, defaults, suiteName, tempDir) = try makeManager()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        // OneBoardThemeStyleOverrides 不得丢失细粒度令牌
        var baseStyle = OneBoardThemeStyleTokens()
        baseStyle.cardDividerOpacity = 0.2
        baseStyle.customFontFamily = "Menlo"
        baseStyle.dropdownCornerRadius = 11
        var ov = OneBoardThemeStyleOverrides()
        ov.cardStyle = .glass
        let merged = ov.applying(to: baseStyle)
        #expect(merged.cardStyle == .glass)
        #expect(merged.cardDividerOpacity == 0.2)
        #expect(merged.customFontFamily == "Menlo")
        #expect(merged.dropdownCornerRadius == 11)

        // 草稿保存 elementOverrides 与 stickers
        manager.beginEditingDraft(basedOn: OneBoardThemePresets.defaultNeutral)
        var draft = manager.effectiveTheme
        draft.name = "局部精调主题"
        draft.elementOverrides["card:general:0"] = OneBoardElementStyleOverride(backgroundHex: "#123456", cornerRadius: 18)
        draft.stickers.append(OneBoardCanvasSticker(id: "s1", name: "Star", kind: .emoji, value: "⭐️"))
        manager.updateDraft(draft)
        let saved = try manager.saveDraft(name: "局部精调主题", createCopy: true)
        #expect(manager.elementOverride(for: "card:general:0")?.cornerRadius == 18)
        #expect(manager.effectiveTheme.stickers.count == 1)

        // 拦截贴纸图片路径越界
        var malicious = saved
        malicious.id = "com.test.bad-sticker"
        malicious.stickers = [OneBoardCanvasSticker(id: "bad", name: "Evil", kind: .image, value: "../secret.png")]
        let badJSON = tempDir.appendingPathComponent(".bad-sticker.json")
        try JSONEncoder().encode(malicious).write(to: badJSON)
        #expect(throws: (any Error).self) { try manager.importTheme(from: badJSON) }
    }

    @Test("4 级级联覆写优先级与命名样式类绑定")
    func fourLevelCascadeResolution() throws {
        let (manager, defaults, suiteName, tempDir) = try makeManager()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        manager.beginEditingDraft(basedOn: OneBoardThemePresets.defaultNeutral)
        var draft = manager.effectiveTheme
        draft.roleOverrides["button"] = OneBoardElementStyleOverride(cornerRadius: 6, borderWidth: 1.0)
        draft.roleOverrides["primaryButton"] = OneBoardElementStyleOverride(backgroundHex: "#112233")
        draft.pageOverrides["appearance"] = [
            "primaryButton": OneBoardElementStyleOverride(opacity: 0.9, cornerRadius: 14)
        ]
        draft.styleClasses["accent-pill"] = OneBoardThemeStyleClass(
            id: "accent-pill",
            name: "强调胶囊",
            override: OneBoardElementStyleOverride(cornerRadius: 20, textColorHex: "#FFFFFF")
        )
        draft.elementClassBindings["btn:appearance:light"] = "accent-pill"
        draft.elementOverrides["btn:appearance:light"] = OneBoardElementStyleOverride(backgroundHex: "#445566")
        manager.updateDraft(draft)

        let resolved = manager.resolvedOverride(
            elementID: "btn:appearance:light",
            role: "primaryButton",
            pageID: "appearance"
        )
        #expect(resolved?.borderWidth == 1.0)
        #expect(resolved?.opacity == 0.9)
        #expect(resolved?.cornerRadius == 20)
        #expect(resolved?.textColorHex == "#FFFFFF")
        #expect(resolved?.backgroundHex == "#445566")

        let otherPrimary = manager.resolvedOverride(
            elementID: "btn:other:save",
            role: "primaryButton",
            pageID: "general"
        )
        #expect(otherPrimary?.cornerRadius == 6)
        #expect(otherPrimary?.backgroundHex == "#112233")

        let jsonStr = manager.serializedEffectiveThemeJSON()
        #expect(jsonStr?.contains("roleOverrides") == true)
        #expect(jsonStr?.contains("styleClasses") == true)
    }

    @Test("最细颗粒度命中优先级与侧栏/页眉栏独立覆写隔离")
    func fineGrainedPriorityAndHeaderSidebarIsolation() throws {
        // 内层细粒度节点优先级必须高于外层容器
        #expect(LiveCanvasElementKind.icon.hitPriority > LiveCanvasElementKind.brandHeader.hitPriority)
        #expect(LiveCanvasElementKind.cardTitle.hitPriority > LiveCanvasElementKind.brandHeader.hitPriority)
        #expect(LiveCanvasElementKind.brandHeader.hitPriority > LiveCanvasElementKind.sidebarContainer.hitPriority)
        #expect(LiveCanvasElementKind.icon.hitPriority > LiveCanvasElementKind.sidebarItem.hitPriority)
        #expect(LiveCanvasElementKind.bodyText.hitPriority > LiveCanvasElementKind.sidebarItem.hitPriority)
        #expect(LiveCanvasElementKind.pageHeader.hitPriority > LiveCanvasElementKind.pageHeaderBar.hitPriority)
        #expect(LiveCanvasElementKind.icon.hitPriority > LiveCanvasElementKind.pageHeaderBar.hitPriority)
        #expect(LiveCanvasElementKind.icon.hitPriority > LiveCanvasElementKind.sidebarSearch.hitPriority)

        let (manager, defaults, suiteName, tempDir) = try makeManager()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        manager.beginEditingDraft(basedOn: OneBoardThemePresets.defaultNeutral)
        var draft = manager.effectiveTheme
        // L2 同类图标覆写统一生效
        draft.roleOverrides["icon"] = OneBoardElementStyleOverride(opacity: 0.9, cornerRadius: 8)
        // L4 页眉图标与侧栏图标独立 ID 互不干扰
        draft.elementOverrides["pageHeader:icon:appearance"] = OneBoardElementStyleOverride(accentHex: "#EF4444")
        draft.elementOverrides["sidebar:icon:appearance"] = OneBoardElementStyleOverride(accentHex: "#3B82F6")
        // 页眉栏与侧栏容器各自独立覆写
        draft.elementOverrides["pageHeader:bar:appearance"] = OneBoardElementStyleOverride(backgroundHex: "#F1F5F9")
        draft.elementOverrides["sidebar:container"] = OneBoardElementStyleOverride(backgroundHex: "#0F172A")
        manager.updateDraft(draft)

        let headerIconOv = manager.resolvedOverride(elementID: "pageHeader:icon:appearance", role: "icon", pageID: "appearance")
        let sidebarIconOv = manager.resolvedOverride(elementID: "sidebar:icon:appearance", role: "icon", pageID: "sidebar")
        #expect(headerIconOv?.accentHex == "#EF4444")
        #expect(headerIconOv?.cornerRadius == 8)
        #expect(sidebarIconOv?.accentHex == "#3B82F6")
        #expect(sidebarIconOv?.cornerRadius == 8)

        let headerBarOv = manager.resolvedOverride(elementID: "pageHeader:bar:appearance", role: "pageHeaderBar", pageID: "appearance")
        let sidebarContainerOv = manager.resolvedOverride(elementID: "sidebar:container", role: "sidebarContainer", pageID: "sidebar")
        #expect(headerBarOv?.backgroundHex == "#F1F5F9")
        #expect(sidebarContainerOv?.backgroundHex == "#0F172A")
    }

    @Test("菜单栏与插件图标 renderCustomIconImage 支持 emoji / sfSymbol / image 与回退")
    func renderCustomIconImageModesAndFallback() throws {
        let (manager, defaults, suiteName, tempDir) = try makeManager()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        // 未配置时返回 nil
        #expect(manager.renderCustomIconImage(for: "app.menubar.calendar", size: 18) == nil)

        // 准备测试 PNG
        let themeDir = tempDir.appendingPathComponent("custom.icon-test", isDirectory: true)
        let iconsDir = themeDir.appendingPathComponent("icons", isDirectory: true)
        try FileManager.default.createDirectory(at: iconsDir, withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 32,
            pixelsHigh: 32,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 28, height: 28)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let pngData = rep.representation(using: .png, properties: [:])!
        try pngData.write(to: iconsDir.appendingPathComponent("bell.png"))

        var custom = OneBoardThemePresets.defaultNeutral
        custom.id = "custom.icon-test"
        custom.name = "图标测试"
        custom.isBuiltin = false
        custom.customIcons["app.menubar.calendar"] = .init(kind: .image, value: "icons/bell.png")
        custom.customIcons["app.menubar.network"] = .init(kind: .sfSymbol, value: "antenna.radiowaves.left.and.right")
        custom.customIcons["app.menubar.macStatus"] = .init(kind: .emoji, value: "🔔")
        try JSONEncoder().encode(custom).write(to: themeDir.appendingPathComponent("theme.json"))

        manager.reloadCustomThemes()
        manager.selectTheme(id: custom.id)

        let imgIcon = manager.renderCustomIconImage(for: "app.menubar.calendar", size: 18)
        #expect(imgIcon != nil)
        #expect(imgIcon?.size == NSSize(width: 18, height: 18))
        #expect(imgIcon?.isTemplate == false)

        let sfIcon = manager.renderCustomIconImage(for: "app.menubar.network", size: 18)
        #expect(sfIcon != nil)
        #expect(sfIcon?.isTemplate == true)

        let emojiIcon = manager.renderCustomIconImage(for: "app.menubar.macStatus", size: 18)
        #expect(emojiIcon != nil)
        #expect(emojiIcon?.size == NSSize(width: 18, height: 18))
        #expect(emojiIcon?.isTemplate == false)

        #expect(manager.renderCustomIconImage(for: "menuTool.nonexistent", size: 18) == nil)
    }

    @Test("元素覆写浅/暗双色字段 JSON 往返与贴纸锚点持久化")
    func dualAppearanceOverrideAndStickerAnchorRoundTrip() throws {
        var theme = OneBoardThemePresets.defaultNeutral
        theme.id = "custom.dual-test"
        theme.pageOverrides["menuPopover"] = [
            "subCard": OneBoardElementStyleOverride(
                backgroundHex: "#FFFFFFD8",
                borderColorHex: "#009FE828",
                textColorHex: "#0F2438",
                darkBackgroundHex: "#132538D8",
                darkBorderColorHex: "#38BDF82E",
                darkTextColorHex: "#F0F8FF"
            )
        ]
        theme.stickers.append(
            OneBoardCanvasSticker(
                id: "corner-star",
                name: "角标",
                kind: .emoji,
                value: "⭐️",
                layer: .behindContent,
                anchor: .topRight,
                safeInset: 64
            )
        )

        let data = try JSONEncoder().encode(theme)
        let decoded = try JSONDecoder().decode(OneBoardThemeDefinition.self, from: data)
        let ov = decoded.pageOverrides["menuPopover"]?["subCard"]
        #expect(ov?.backgroundHex == "#FFFFFFD8")
        #expect(ov?.darkBackgroundHex == "#132538D8")
        #expect(ov?.darkBorderColorHex == "#38BDF82E")
        #expect(ov?.darkTextColorHex == "#F0F8FF")
        #expect(ov?.resolvedBackgroundHex(for: .light) == "#FFFFFFD8")
        #expect(ov?.resolvedBackgroundHex(for: .dark) == "#132538D8")
        #expect(ov?.resolvedBorderColorHex(for: .dark) == "#38BDF82E")
        #expect(ov?.resolvedTextColorHex(for: .dark) == "#F0F8FF")

        let sticker = decoded.stickers.first(where: { $0.id == "corner-star" })
        #expect(sticker?.anchor == .topRight)
        #expect(sticker?.safeInset == 64)

        let (manager, defaults, suiteName, tempDir) = try makeManager()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        manager.beginEditingDraft(basedOn: decoded)
        let lightOv = manager.resolvedOverride(role: "subCard", pageID: "menuPopover", isDark: false)
        let darkOv = manager.resolvedOverride(role: "subCard", pageID: "menuPopover", isDark: true)
        #expect(lightOv?.backgroundHex == "#FFFFFFD8")
        #expect(darkOv?.backgroundHex == "#132538D8")
        #expect(darkOv?.borderColorHex == "#38BDF82E")
        #expect(darkOv?.textColorHex == "#F0F8FF")
    }
}
