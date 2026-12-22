import AppKit
import XCTest
import OneBoardCore
@testable import OneBoardKit

final class WorkspaceNavigationTests: XCTestCase {
    @MainActor
    func testFilePluginLifecycleAndSettingsRoutes() throws {
        let finder = OneBoardPluginID.finderEnhancements
        let staging = OneBoardPluginID.fileStaging
        for f in [false, true] {
            for s in [false, true] {
                let suite = "files.lifecycle." + UUID().uuidString
                let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
                defer { defaults.removePersistentDomain(forName: suite) }
                func load() -> FeaturePluginRegistry {
                    let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults)
                    registry.registerDescriptor(.init(id: finder, displayName: finder))
                    registry.registerDescriptor(.init(id: staging, displayName: staging, providedCapabilities: [.fileStaging, .lanDrop]))
                    return registry
                }
                let initial = load()
                _ = initial.setEnabled(f, for: finder)
                _ = initial.setEnabled(s, for: staging)
                let registry = load()
                XCTAssertEqual(PanelTool.newFile.available(registry, defaults: defaults), f)
                XCTAssertEqual(PanelTool.staging.available(registry, defaults: defaults), s)
                XCTAssertEqual(registry.providers(for: .lanDrop).count, s ? 1 : 0)
                defaults.set(false, forKey: "lanDrop.enabled")
                XCTAssertFalse(PanelTool.transfer.available(registry, defaults: defaults))
                for key in ["接收位置", "扫码互传", "设备互传", "接收前询问"] {
                    XCTAssertEqual(FileSettingsDestination.match(L10n.tr(key), finder: f, staging: s), s ? .tools : nil)
                }
                XCTAssertEqual(FileSettingsDestination.match(L10n.tr("废纸篓"), finder: f, staging: s), f ? .trash : nil)
                registry.registerDescriptor(.init(id: staging, displayName: staging), replacingExternal: true)
                XCTAssertEqual(registry.isActive(staging), s)
                XCTAssertTrue(registry.unload(staging, preserveDisabledState: true))
                XCTAssertEqual(registry.isActive(finder), f)
                XCTAssertTrue(registry.providers(for: .lanDrop).isEmpty)
                registry.registerDescriptor(.init(id: staging, displayName: staging))
                XCTAssertEqual(registry.isActive(staging), s)
                XCTAssertFalse(PanelTool.transfer.available(registry, defaults: defaults))
            }
        }
    }

    @MainActor
    func testFinderSelectionRequiresExplicitPermissionAndUsesSnapshot() async throws {
        let suite = "files." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        let store = InstalledPluginStore(pluginsRootURL: root.appendingPathComponent("installed"),
                                         registry: registry, userDefaults: defaults)
        let dir = try store.createSampleDeveloperPlugin(in: root)
        let id = "dev.oneboard.sample-hello"
        let features: [OneBoardPluginFeatureManifest] = [
            .init(id: "files", title: "Receive", command: "receive", finderSelection: true),
            .init(id: "mixed", title: "Wrong", command: "receive", menu: true, finderSelection: true),
            .init(id: "invalid", title: "Wrong", command: "missing", finderSelection: true)
        ]
        func manifest(_ permissions: [OneBoardPluginPermission]) -> OneBoardPluginManifest {
            .init(id: id, name: "Receiver", version: "1.0.0", kind: .js, entry: "main.js",
                  permissions: permissions, commands: [.init(id: "receive", title: "Receive")], features: features)
        }
        XCTAssertTrue(QuickLaunchBindings.Catalog(QuickLaunchBindings.resolveFeatures([manifest([.launcherCommands])])).finder.isEmpty)
        let allowed = manifest([.launcherCommands, .filesystemSelected])
        try JSONEncoder().encode(allowed).write(to: dir.appendingPathComponent("manifest.json"))
        let script = """
        var received = [];
        oneboard.registerCommand('receive','Receive',function(input){received.push(JSON.parse(input).paths);return 'ok';});
        oneboard.registerCommand('read','Read',function(){return JSON.stringify(received);});
        """
        try Data(script.utf8).write(to: dir.appendingPathComponent("main.js"))
        _ = try store.linkDeveloperPlugin(at: dir)
        let catalog = QuickLaunchBindings.Catalog(QuickLaunchBindings.resolveFeatures(store.activeFeatureManifests()))
        XCTAssertEqual(catalog.finder.count, 1)
        let feature = try XCTUnwrap(catalog.finder.first)
        XCTAssertNil(catalog.byID[feature.id])
        XCTAssertNil(catalog.panels[feature.id])
        let services = FinderServices()
        XCTAssertTrue(services.responds(to: NSSelectorFromString("oneBoardAppendFinderFeatures:urls:")))
        let files = ["A 甲.txt", "B #2.txt"].map { root.appendingPathComponent($0) }
        for file in files { try Data().write(to: file) }
        func menu(_ urls: [URL]) -> NSMenu {
            let m = NSMenu()
            services.appendFinderFeatures(m, files: urls, store: store, tools: catalog.finder)
            return m
        }
        for invalid in [[], [URL(string: "https://example.org")!], Array(repeating: files[0], count: 513),
                        [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash/x")]] {
            XCTAssertTrue(menu(invalid).items.isEmpty)
        }
        let item = try XCTUnwrap(menu(files).items.first?.submenu?.items.first)
        let stale = try XCTUnwrap(menu(files).items.first?.submenu?.items.first)
        let staleAfterEnable = try XCTUnwrap(menu(files).items.first?.submenu?.items.first)
        XCTAssertEqual(try store.invokeCommand(pluginID: id, commandID: "read"), "[]")
        await services.performFinderFeature(item, store: store)
        await services.performFinderFeature(item, store: store)
        let result = try store.invokeCommand(pluginID: id, commandID: "read")
        XCTAssertEqual(try JSONDecoder().decode([[String]].self, from: Data(result.utf8)), [files.map(\.path)])
        XCTAssertTrue(registry.setEnabled(false, for: id))
        XCTAssertTrue(menu(files).items.isEmpty)
        await services.performFinderFeature(stale, store: store)
        XCTAssertTrue(registry.setEnabled(true, for: id))
        await services.performFinderFeature(staleAfterEnable, store: store)
        XCTAssertEqual(try store.invokeCommand(pluginID: id, commandID: "read"), "[]")
        try JSONEncoder().encode(manifest([.launcherCommands])).write(to: dir.appendingPathComponent("manifest.json"))
        _ = try store.reloadPlugin(id: id)
        XCTAssertTrue(registry.setEnabled(false, for: id))
        XCTAssertTrue(registry.setEnabled(true, for: id))
        XCTAssertTrue(QuickLaunchBindings.Catalog(QuickLaunchBindings.resolveFeatures(store.activeFeatureManifests())).finder.isEmpty)
        let remote = InstalledPluginStore(pluginsRootURL: root.appendingPathComponent("remote"),
            registry: FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "remote.disabled"),
            userDefaults: defaults, officialPublicKeyBase64: nil)
        try JSONEncoder().encode(allowed).write(to: dir.appendingPathComponent("manifest.json"))
        let preview = try await remote.fetchRemotePluginPreview(from: dir.appendingPathComponent("manifest.json"))
        _ = try await remote.installMarketplaceItemAsync(preview)
        let imported = QuickLaunchBindings.Catalog(QuickLaunchBindings.resolveFeatures(remote.activeFeatureManifests()))
        XCTAssertEqual(imported.finder.map(\.id), [feature.id])
        let native = OneBoardPluginManifest(id: "dev.plugin.native", name: "Native", version: "1", kind: .nativeBundle,
            entry: "Example.bundle", permissions: [.filesystemSelected],
            features: [.init(id: "files", title: "Files", action: "receive", finderSelection: true)])
        XCTAssertEqual(QuickLaunchBindings.Catalog(QuickLaunchBindings.resolveFeatures([native])).finder.first?.destination,
                       .action("receive"))
    }

    @MainActor
    func testDeveloperFeatureRegistrationAndDisable() async throws {
        let suite = "features." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        let store = InstalledPluginStore(pluginsRootURL: root.appendingPathComponent("installed"),
                                         registry: registry, userDefaults: defaults)
        let dir = try store.createSampleDeveloperPlugin(in: root)
        let file = dir.appendingPathComponent("manifest.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json["features"] = [
            ["id": "appManager", "title": "应用管理", "command": "greet", "menu": true, "shortcut": true],
            ["id": "bad", "title": "Invalid", "action": "openApplicationManager", "menu": true],
            ["id": "wrong", "title": "Invalid", "command": "undeclared", "shortcut": true]
        ]
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        let record = try store.linkDeveloperPlugin(at: dir)
        let id = "oneboard.feature:" + record.id + ":appManager"
        let catalog = QuickLaunchBindings.Catalog(QuickLaunchBindings.resolveFeatures(store.activeFeatureManifests()))
        XCTAssertEqual(catalog.extraPanels, [id])
        XCTAssertEqual(catalog.byID["appManager"]?.plugin, OneBoardPluginID.appUninstaller)
        XCTAssertEqual(catalog.panels["apps"]?.destination, .action("openApplicationManager"))
        let tool = try XCTUnwrap(catalog.byID[id])
        XCTAssertEqual(tool.destination, .command("greet"))
        XCTAssertEqual(catalog.panels[id]?.plugin, record.id)
        XCTAssertTrue(tool.available(in: store))
        XCTAssertNil(catalog.byID["oneboard.feature:" + record.id + ":wrong"])
        let result = try await store.invokeCommandAsync(pluginID: tool.plugin, commandID: "greet", input: "test")
        XCTAssertEqual(result, "Hello, test (#1)")
        let beforeDisable = try XCTUnwrap(tool.enqueueCommand(in: store))
        XCTAssertTrue(registry.setEnabled(false, for: record.id))
        XCTAssertTrue(store.activeFeatureManifests().isEmpty)
        XCTAssertFalse(tool.available(in: store))
        XCTAssertNil(tool.enqueueCommand(in: store))
        XCTAssertThrowsError(try store.invokeCommand(pluginID: tool.plugin, commandID: "greet"))
        XCTAssertTrue(registry.setEnabled(true, for: record.id))
        XCTAssertTrue(tool.available(in: store))
        await beforeDisable.value
        let beforeReload = try XCTUnwrap(tool.enqueueCommand(in: store))
        _ = try store.reloadPlugin(id: record.id)
        await beforeReload.value
        let current = try XCTUnwrap(tool.enqueueCommand(in: store))
        await current.value
        let after = try await store.invokeCommandAsync(pluginID: tool.plugin, commandID: "greet", input: "test")
        XCTAssertEqual(after, "Hello, test (#3)", "Only the command queued on the current runtime may execute")
        var layout = MenuPanelLayout.load(Data(), registeredIDs: [id, id])
        let panel = try XCTUnwrap(PanelTool(rawValue: id))
        XCTAssertEqual(layout.zone(panel), .more)
        XCTAssertTrue(layout.move(panel, to: .grid))
        layout.hidden.insert(id)
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(MenuPanelLayout.load(data), layout)
        XCTAssertEqual(MenuPanelLayout.load(data, registeredIDs: [id]), layout)
        defaults.set(data, forKey: MenuPanelLayout.key)
        MenuPanelLayout.recordUninstall([record.id], defaults: defaults)
        let restored = MenuPanelLayout.load(try XCTUnwrap(defaults.data(forKey: MenuPanelLayout.key)), registeredIDs: [id])
        XCTAssertEqual(restored.zone(panel), .more)
        XCTAssertTrue(restored.hidden.contains(id))
        XCTAssertFalse(QuickLaunchBindings.isToolEnabled(id))
    }

    @MainActor
    func testFeatureManifestValidationAndTemplate() throws {
        let plugins = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Plugins")
        let data = try Data(contentsOf: plugins.appendingPathComponent("_Templates/sample-js-plugin/manifest.json"))
        let js = try JSONDecoder().decode(OneBoardPluginManifest.self, from: data)
        let key = "oneboard.feature:" + js.id + ":"
        let app = try JSONDecoder().decode(OneBoardPluginManifest.self, from: Data(contentsOf:
            plugins.appendingPathComponent("com.oneboard.plugin.app-uninstaller/manifest.json")))
        let catalog = QuickLaunchBindings.Catalog(QuickLaunchBindings.resolveFeatures([js, app]))
        XCTAssertEqual(catalog.extraPanels, [key + "format"])
        XCTAssertEqual(catalog.byID[key + "preferences"]?.destination, .settings("main"))
        XCTAssertEqual(catalog.panels["apps"]?.detail, L10n.tr("卸载与清理"))
        XCTAssertEqual(catalog.shortcuts.filter { $0.id == "appManager" }.count, 1)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["permissions"] = []
        json["features"] = [
            ["id": "bad", "command": "formatClipboard", "menu": true, "title": "No grant"],
            ["id": "a", "settingsPage": "missing", "menu": true, "title": "Missing"],
            ["id": "b", "settingsPage": "main", "action": "other", "menu": true, "title": "Mixed"],
            ["id": "c", "settingsPage": "main", "menu": true, "title": "C"],
            ["id": "c", "settingsPage": "main", "menu": true, "title": "Duplicate"],
            ["id": "d:d", "settingsPage": "main", "menu": true, "title": "Bad key"],
            ["id": 4], ["id": "ok", "settingsPage": "main", "menu": true, "title": "Valid"]
        ]
        let manifest = try JSONDecoder().decode(OneBoardPluginManifest.self, from: JSONSerialization.data(withJSONObject: json))
        let filtered = QuickLaunchBindings.Catalog(QuickLaunchBindings.resolveFeatures([manifest]))
        XCTAssertEqual(filtered.extraPanels, [key + "ok"])
        XCTAssertNil(filtered.byID[key + "ok"])
    }

    @MainActor
    func testOfficialSettingsPagesAndLegacyThemeRoute() throws {
        let plugins = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Plugins")
        let folders = try FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("com.oneboard.plugin.") }
        let manifests = try folders.map { folder in
            try JSONDecoder().decode(OneBoardPluginManifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        }
        let entries = manifests.flatMap { manifest in
            (manifest.settingsPages ?? []).map { (pluginID: manifest.id, kind: manifest.kind, page: $0) }
        }
        let pages = SettingsView.pageDescriptors(pluginPages: entries, isTabVisible: { _ in true })
        XCTAssertEqual(Set(pages.map(\.title)).count, pages.count)
        XCTAssertEqual(Set(pages.map(\.id)).count, pages.count)
        XCTAssertTrue(entries.contains { $0.pluginID == SettingsView.themePluginID && $0.page.slot == "settings.themeStudio" })
        XCTAssertEqual(SettingsTab.resolve(SettingsView.themePageID), .appearance)
        XCTAssertEqual(pages.filter { $0.title == SettingsTab.appearance.title }.map(\.id), ["appearance"])
        let memory = try XCTUnwrap(pages.first { $0.source == .nativePlugin(pluginID: OneBoardPluginID.screenMemory, slot: "settings.screenMemory") })
        XCTAssertEqual(memory.defaultGroup, .aiHub)
        XCTAssertEqual(memory.title, L10n.tr("屏幕记忆"))
        for tab in [SettingsTab.screenshotHistory, .gateway, .intelligence, .appearance] {
            let page = try XCTUnwrap(pages.first { $0.id == tab.rawValue })
            XCTAssertEqual(page.sidebarTitle(language: "zh-Hant"), page.title)
            let label = page.sidebarTitle(language: "en")
            let width = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width
            XCTAssertLessThanOrEqual(width * 0.85, 112, label)
        }
        XCTAssertEqual(memory.id, "plugin:com.oneboard.plugin.local-intelligence:screenMemory")
        XCTAssertNotEqual(memory.id, SettingsPageDescriptor.pluginPageID(pluginID: "example.third.party", pageID: "screenMemory"))
        XCTAssertTrue(pages.contains { $0.id == "intelligence" })
        let remote = try XCTUnwrap(pages.first { $0.id == SettingsPageDescriptor.pluginPageID(pluginID: PanelTool.remoteID, pageID: "remoteDesktop") })
        XCTAssertEqual(remote.defaultGroup, .system)
        XCTAssertEqual(remote.title, L10n.tr("远程桌面"))
        XCTAssertTrue(SettingsView.matches(remote, query: L10n.tr("远程桌面设置"), appManagement: false))
        let other = SettingsView.pageDescriptors(pluginPages: entries.filter { $0.pluginID == PanelTool.remoteID }.map {
            (pluginID: "example.third.party", kind: $0.kind, page: $0.page)
        }, isTabVisible: { _ in false })
        let thirdParty = try XCTUnwrap(other.first)
        XCTAssertFalse(SettingsView.matches(thirdParty, query: L10n.tr("远程桌面设置"), appManagement: false))
        XCTAssertEqual(SettingsView.searchDestination(thirdParty, query: "OpenAI"), thirdParty.id)
        let inactive = SettingsView.pageDescriptors(pluginPages: [], isTabVisible: { $0 != .intelligence })
        XCTAssertTrue(inactive.contains { $0.id == "appearance" })
        XCTAssertFalse(inactive.contains { $0.id == memory.id || $0.id == remote.id || $0.id == "intelligence" })
        let suite = "sidebar.routing." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let layout = SettingsLayoutStore(userDefaults: defaults)
        layout.movePage(remote.id, toGroup: .app, allDescriptors: pages)
        layout.setHidden(true, for: memory.id, isCoreLocked: false)
        let restored = SettingsLayoutStore(userDefaults: defaults).resolvedGroups(from: pages, includeHidden: false)
        XCTAssertTrue(restored.contains { $0.id == .app && $0.pages.contains(remote) })
        XCTAssertFalse(restored.flatMap(\.pages).contains(memory))
    }

    @MainActor
    func testReturnUsesExactTitleThenVisibleOrderAndIgnoresEmptyResults() {
        let titles = ["OCR Tools", "OCR"]
        let pages = titles.map { SettingsPageDescriptor(id: $0, title: $0, systemImage: "star",
                                                        defaultGroup: .extensions, source: .builtin($0)) }
        XCTAssertEqual(SettingsView.submittedPage(query: " ocr ", matches: pages)?.id, "OCR")
        XCTAssertEqual(SettingsView.submittedPage(query: "oc", matches: pages)?.id, "OCR Tools")
        XCTAssertNil(SettingsView.submittedPage(query: "  ", matches: pages))
        XCTAssertNil(SettingsView.submittedPage(query: "missing", matches: []))
    }

    @MainActor
    func testSettingsSearchRoutesAndServiceBoundaries() throws {
        let pages = SettingsView.pageDescriptors(pluginPages: [], isTabVisible: { _ in true })
        func page(_ tab: SettingsTab) throws -> SettingsPageDescriptor {
            try XCTUnwrap(pages.first { $0.id == tab.rawValue })
        }
        for (tab, query) in [(SettingsTab.gateway, " dns "), (.screenshotHistory, L10n.tr("屏幕录制")),
                             (.translation, "Optical Character Recognition"), (.translation, L10n.tr("翻译服务")), (.intelligence, L10n.tr("本地模型"))] {
            let item = try page(tab)
            XCTAssertTrue(SettingsView.matches(item, query: query, appManagement: false))
            XCTAssertEqual(SettingsView.searchDestination(item, query: query), tab.rawValue)
        }
        let ai = try page(.aiModels)
        for query in [" OpenAI ", "anthropic", "DeepSeek", L10n.tr("API 供应商"), L10n.tr("AI 账号")] {
            XCTAssertTrue(SettingsView.matches(ai, query: query, appManagement: false))
            XCTAssertEqual(SettingsView.searchDestination(ai, query: query), "aiAccounts")
        }
        for query in ["", "AI", "Codex", "Claude Code", "Gemini CLI", L10n.tr("Agent 客户端")] {
            XCTAssertEqual(SettingsView.searchDestination(ai, query: query), "aiModels")
        }
        for (tab, query) in [(SettingsTab.hotkeys, L10n.tr("网络抓包")), (.storage, L10n.tr("抓包数据")),
                             (.authorization, L10n.tr("网关安全 Helper"))] {
            let item = try page(tab)
            XCTAssertFalse(SettingsView.matches(item, query: query, appManagement: false))
            XCTAssertTrue(SettingsView.matches(item, query: query, appManagement: false,
                                               gateway: tab == .authorization, capture: tab != .authorization))
            XCTAssertFalse(SettingsView.matches(try page(.gateway), query: query, appManagement: false))
        }
        for id in ["screenshot", "screenRecording"] { XCTAssertEqual(SettingsTab.resolve(id), .screenshotHistory) }
        for id in ["recognition", "ocr"] { XCTAssertEqual(SettingsTab.resolve(id), .translation) }
        for tab in [SettingsTab.aiAccounts, .codexAccounts, .geminiAccounts, .deepseekAccounts, .claudeAccounts] {
            XCTAssertTrue(SettingsTab.resolve(tab.rawValue).isProviderTab)
        }
    }

    @MainActor
    func testSettingsSearchUsesProviderAndContentKeywords() throws {
        let pages = SettingsView.pageDescriptors(pluginPages: [], isTabVisible: { _ in true })
        let appManager = try XCTUnwrap(pages.first { $0.id == SettingsTab.appManager.rawValue })
        for query in [L10n.tr("应用管理"), L10n.tr("卸载与残留清理"),
                      L10n.tr("应用移入废纸篓时自动扫描关联残留"), L10n.tr("包含系统目录残留（清理需管理员授权）"),
                      L10n.tr("同时扫描 /Library 系统级目录（清理需管理员授权）")] {
            XCTAssertTrue(SettingsView.matches(appManager, query: query, appManagement: true))
        }
        let translation = try XCTUnwrap(pages.first { $0.id == SettingsTab.translation.rawValue })
        XCTAssertTrue(SettingsView.matches(translation, query: " ocr ", appManagement: false))
    }

    @MainActor
    func testMenuProvidersAndLegacyShortcuts() throws {
        let suite = "menu.providers." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let ids = Set(PanelTool.allCases.map { $0.info.plugin } + [OneBoardPluginID.aiHub])
        let missing = FeaturePluginRegistry(userDefaults: defaults)
        for tool in PanelTool.allCases { XCTAssertFalse(tool.available(missing, defaults: defaults), tool.id) }
        for disabled in [false, true] {
            defaults.set(disabled ? Array(ids) : [], forKey: "oneboard.plugins.disabled_ids")
            let registry = FeaturePluginRegistry(userDefaults: defaults)
            for id in ids { registry.registerDescriptor(.init(id: id, displayName: id)) }
            for tool in PanelTool.allCases { XCTAssertEqual(tool.available(registry, defaults: defaults), !disabled, tool.id) }
            for id in [OneBoardPluginID.ocr, OneBoardPluginID.translation, OneBoardPluginID.screenRecording,
                       OneBoardPluginID.aiModels, OneBoardPluginID.aiAccounts, OneBoardPluginID.screenMemoryClipboard] {
                XCTAssertEqual(registry.isActive(id), !disabled, id)
            }
            for tool in ["translate", "screenRecording", "json", "launchpad", "fileProcessing", "todo"] {
                XCTAssertEqual(registry.isActive(try XCTUnwrap(QuickLaunchBindings.pluginID(forTool: tool))), !disabled)
            }
            if !disabled {
                defaults.set(false, forKey: "lanDrop.enabled")
                XCTAssertFalse(PanelTool.transfer.available(registry, defaults: defaults))
                XCTAssertTrue(PanelTool.staging.available(registry, defaults: defaults))
                defaults.removeObject(forKey: "lanDrop.enabled")
            }
        }
    }

    @MainActor
    func testDisabledProviderCannotBootstrapOrReceiveActions() throws {
        let suite = "plugin.lifecycle." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = OneBoardPluginID.fileStaging
        defaults.set([id], forKey: "oneboard.plugins.disabled_ids")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = FeaturePluginRegistry(userDefaults: defaults)
        registry.registerDescriptor(.init(id: id, displayName: id))
        let store = InstalledPluginStore(pluginsRootURL: root, registry: registry, userDefaults: defaults)
        store.bootstrapOnly(pluginIDs: [id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertNil(store.performAction(forPluginID: id, action: "openShelf"))
        XCTAssertNil(store.makeSettingsViewController(forPluginID: id, slot: "settings"))
        XCTAssertFalse(store.completeAIAsync(forPluginID: id, selection: "", prompt: "") { _, _ in XCTFail() })
    }

    @MainActor
    func testUninstallPlacementPreservesHiddenChoicesAndUnrelatedOrder() throws {
        let suite = "menu.reinstall." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var layout = MenuPanelLayout()
        layout.hidden.insert(PanelTool.launchpad.id)
        try defaults.set(JSONEncoder().encode(layout), forKey: MenuPanelLayout.key)
        MenuPanelLayout.recordUninstall([OneBoardPluginID.fileStaging, OneBoardPluginID.todo], defaults: defaults)
        XCTAssertEqual(MenuPanelLayout.load(try XCTUnwrap(defaults.data(forKey: MenuPanelLayout.key))), layout)
        MenuPanelLayout.recordUninstall([OneBoardPluginID.calendar], defaults: defaults)
        XCTAssertEqual(MenuPanelLayout.load(try XCTUnwrap(defaults.data(forKey: MenuPanelLayout.key))), layout)
        MenuPanelLayout.recordUninstall([OneBoardPluginID.launcher], defaults: defaults)
        let saved = MenuPanelLayout.load(try XCTUnwrap(defaults.data(forKey: MenuPanelLayout.key)))
        XCTAssertEqual(saved.zone(.search), .more)
        XCTAssertEqual(saved.zone(.launchpad), .more)
        XCTAssertEqual(saved.hidden, layout.hidden)
        XCTAssertEqual(Array(saved.order.dropLast(2)), layout.order.filter { !["search", "launchpad"].contains($0) })
    }

    @MainActor
    func testScheduleRoutingAcrossInstallStates() throws {
        let calendar = OneBoardPluginID.calendar
        let todo = OneBoardPluginID.todo
        let suite = "schedule.routing." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Recreate cold-start states without syncing test plugin IDs to the real App Group.
        func check(_ installed: [String], disabled: [String] = [], uninstalled: [String] = [],
                   unavailable: [String] = [], expected: [String], card: Bool, line: UInt = #line) {
            defaults.set(disabled, forKey: "oneboard.plugins.disabled_ids")
            defaults.set(uninstalled, forKey: "oneboard.plugins.uninstalled_ids")
            let registry = FeaturePluginRegistry(userDefaults: defaults)
            for id in installed { registry.registerDescriptor(.init(id: id, displayName: id)) }
            XCTAssertEqual(PanelTool.todo.available(registry), card, line: line)
            for action in ["show", "toggle"] {
                var calls: [String] = []
                MenuBarManager.routeSchedule(action, registry: registry) { id, command in
                    XCTAssertEqual(command, action, line: line)
                    calls.append(id)
                    return unavailable.contains(id) ? nil : "ok"
                }
                XCTAssertEqual(calls, expected, line: line)
            }
        }

        check([todo], expected: [todo], card: true)
        check([calendar], expected: [calendar], card: false)
        check([], expected: [], card: false)
        check([calendar, todo], expected: [calendar], card: true)
        check([calendar, todo], disabled: [calendar], expected: [todo], card: true)
        check([calendar, todo], disabled: [todo], expected: [calendar], card: false)
        check([calendar, todo], disabled: [calendar, todo], expected: [], card: false)
        check([calendar, todo], unavailable: [calendar], expected: [calendar, todo], card: true)
        check([todo], uninstalled: [calendar], expected: [todo], card: true)
        check([calendar], uninstalled: [todo], expected: [calendar], card: false)
        check([calendar, todo], expected: [calendar], card: true)
    }

    @MainActor
    func testDailyToolsAreReachableAndMaintenanceIsSeparate() {
        let menu = MenuBarManager.shared.makeMainMenu()
        for title in ["剪贴板历史…", "日程…", "网关切换…", "设置…"] {
            let item = menu.items.first { $0.title == title }
            XCTAssertNotNil(item, title)
            XCTAssertNotNil(item?.action, title)
            XCTAssertTrue(item?.target === MenuBarManager.shared, title)
        }
        XCTAssertNil(menu.items.first { $0.title == "文件暂存区…" })
        XCTAssertNil(menu.items.first { $0.title == "彻底卸载并清理残留…" })
        let maintenance = menu.items.first { $0.title == "维护" }?.submenu
        XCTAssertEqual(maintenance?.items.count, 2)
        XCTAssertNotNil(maintenance?.items.last?.action)
    }

    @MainActor
    func testDesktopCreationIsAvailableWithoutFinderExtensionMenu() throws {
        let menu = MenuBarManager.shared.makeMainMenu()
        let desktop = try XCTUnwrap(menu.items.first { $0.title == "在桌面新建文件" }?.submenu)
        let enabled = UserDefaults(suiteName: Constants.appGroupIdentifier)?.stringArray(forKey: Constants.UserDefaultsKeys.enabledFileTypes) ?? ["txt", "docx", "xlsx"]
        XCTAssertEqual(desktop.items.compactMap { $0.representedObject as? String },
                       FinderFileKind.allCases.map(\.rawValue).filter { enabled.contains($0) })
        for item in desktop.items {
            XCTAssertNotNil(item.action)
            XCTAssertTrue(item.target === MenuBarManager.shared)
        }
    }

    @MainActor
    func testMenuOmitsRedundantPanelsAndGroupsDeveloperTools() throws {
        let defaults = UserDefaults.standard
        let key = Constants.UserDefaultsKeys.calendarShowInMenuBar
        let previous = defaults.object(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        defaults.set(false, forKey: key)
        let menu = MenuBarManager.shared.makeMainMenu()
        for title in ["日历…", "截图…", "翻译…", "Mac 状态…"] {
            XCTAssertNil(menu.items.first { $0.title == title }, title)
        }
        XCTAssertNil(menu.items.first { $0.title == "AI 模型" })
        XCTAssertNil(menu.items.first { $0.title == "账号" })
        XCTAssertNil(menu.items.first { $0.title == "本机 IP 地址…" })
        let tools = try XCTUnwrap(menu.items.first { $0.title == "工具箱" })
        XCTAssertNil(tools.submenu)
        XCTAssertNotNil(tools.action)
        XCTAssertTrue(tools.target === MenuBarManager.shared)
        for title in ["在桌面新建文件", "维护"] {
            XCTAssertNotNil(menu.items.first { $0.title == title }?.image)
        }
    }

    func testPersistedSettingsDestinationsRemainValid() {
        XCTAssertEqual(SettingsTab(rawValue: "general"), .general)
        XCTAssertEqual(SettingsTab(rawValue: "recognition"), .recognition)
        XCTAssertEqual(SettingsTab(rawValue: "todo"), .todo)
        XCTAssertEqual(SettingsTab(rawValue: "schedule"), .schedule)
        XCTAssertNotEqual(SettingsTab.translation, .recognition)
        XCTAssertNotEqual(SettingsTab.files, .schedule)

        XCTAssertEqual(SettingsTab.resolve("general"), .history)
        XCTAssertEqual(SettingsTab.resolve("todo"), .schedule)
        XCTAssertEqual(SettingsTab.resolve("calendar"), .schedule)
        XCTAssertEqual(SettingsTab.resolve("screenshotHistory"), .screenshotHistory)
        XCTAssertEqual(SettingsTab.resolve("history"), .history)
        XCTAssertEqual(SettingsTab.resolve("folderPreview"), .authorization)
        XCTAssertEqual(SettingsTab.resolve("unknown"), .history)
        XCTAssertEqual(SettingsTab.history.title, "剪贴板")
        XCTAssertEqual(SettingsTab.schedule.title, "日历与待办")
    }

    func testMenuBarOrganizerTabRemoved() {
        XCTAssertNil(SettingsTab(rawValue: "menuBarOrganizer"))
    }
}

final class MenuPanelLayoutTests: XCTestCase {
    func testAllActionsHaveOneDefaultLocationAndStableIdentifiers() throws {
        let layout = MenuPanelLayout()
        let actions = PanelZone.allCases.flatMap { layout.tools($0) }
        XCTAssertEqual(actions, PanelTool.allCases)
        XCTAssertEqual(layout.tools(.grid).count, 6)
        XCTAssertEqual(layout.tools(.list).first, .newFile)
        XCTAssertEqual(MenuPanelLayout.load(Data([0xFF])), layout)
        var invalid = layout
        invalid.order = [":more",":grid"]
        XCTAssertEqual(MenuPanelLayout.load(try JSONEncoder().encode(invalid)), layout)
    }

    func testCrossSectionMovesAndCapacityAreAtomic() throws {
        var layout = MenuPanelLayout()
        XCTAssertTrue(layout.move(.remote, to: .grid))
        XCTAssertTrue(layout.move(.transfer, to: .grid))
        let full = layout
        XCTAssertFalse(layout.move(.history, to: .grid))
        XCTAssertEqual(layout, full)
        layout.hidden.insert(PanelTool.todo.id)
        XCTAssertTrue(layout.move(.history, to: .grid))
        XCTAssertFalse(layout.move(.todo, to: .grid))
        XCTAssertTrue(layout.move(.todo, to: .more))
        XCTAssertFalse(layout.hidden.contains(PanelTool.todo.id))
        XCTAssertEqual(MenuPanelLayout.load(try JSONEncoder().encode(layout)), layout)
    }

    func testReorderingOtherSectionsPreservesUnavailableAndHiddenSlotsOnReload() throws {
        var layout = MenuPanelLayout()
        layout.hidden.insert(PanelTool.todo.id)
        let original = layout.order
        let active = Set(PanelTool.allCases.map(\.id)).subtracting([PanelTool.files.id])
        var rows = original.filter { $0 != PanelTool.files.id && $0 != PanelTool.todo.id }
        rows.swapAt(try XCTUnwrap(rows.firstIndex(of: "history")), try XCTUnwrap(rows.firstIndex(of: "search")))
        XCTAssertTrue(layout.apply(rows, active: active))
        let restored = MenuPanelLayout.load(try JSONEncoder().encode(layout))
        XCTAssertEqual(restored.order.prefix(7), original.prefix(7))
        XCTAssertTrue(restored.hidden.contains(PanelTool.todo.id))
        XCTAssertEqual(restored.tools(.list).prefix(3), [.newFile, .search, .history])
    }

    func testDragKeepsHiddenAndUnavailableTools() {
        var layout = MenuPanelLayout()
        layout.hidden.insert(PanelTool.todo.id)
        let active = Set(PanelTool.allCases.map(\.id)).subtracting([PanelTool.gateway.id])
        var rows = layout.order.filter { $0 != PanelTool.gateway.id && $0 != PanelTool.todo.id && $0 != PanelTool.remote.id }
        rows.insert(PanelTool.remote.id, at: 1)
        XCTAssertTrue(layout.apply(rows, active: active))
        XCTAssertEqual(layout.tools(.grid).first, .remote)
        XCTAssertEqual(layout.zone(.gateway), .list)
        XCTAssertEqual(layout.zone(.todo), .grid)
        XCTAssertTrue(layout.hidden.contains(PanelTool.todo.id))
        XCTAssertFalse(layout.apply(rows + [PanelTool.remote.id], active: active))
        XCTAssertEqual(Set(layout.order), Set(MenuPanelLayout.initial))
    }

    func testLegacySettingsLinksAndNewPages() {
        XCTAssertEqual(SettingsTab.resolve("appUninstaller.manager"), .appSettings)
        XCTAssertEqual(SettingsTab.resolve("menuLayout"), .menuLayout)
        XCTAssertEqual(SettingsTab.resolve("contextMenu"), .files)
        XCTAssertEqual(SettingsTab.resolve("aiAccounts"), .aiAccounts)
    }
}
