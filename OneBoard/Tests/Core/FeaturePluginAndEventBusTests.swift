import AppKit
import CryptoKit
import SwiftUI
import XCTest
@testable import OneBoardCore
@testable import OneBoardKit

final class FeaturePluginAndEventBusTests: XCTestCase {
    @MainActor
    func testIntelligenceSplit() async throws {
        guard let path = ProcessInfo.processInfo.environment["ONEBOARD_INTELLIGENCE_FIXTURE"],
              let first = ProcessInfo.processInfo.environment["ONEBOARD_FIRST_ENTRY"] else {
            throw XCTSkip("Run test_file_package.py --intelligence with signed plugin fixtures")
        }
        let knowledge = OneBoardPluginID.localIntelligence
        let memory = OneBoardPluginID.screenMemory
        let second = first == memory ? knowledge : memory
        let old = OneBoardPluginID.screenMemoryClipboard
        let (catalog, previous, key) = try await Task.detached {
            let base = URL(fileURLWithPath: path)
            func load(_ folder: String) throws -> OneBoardMarketplaceCatalog {
                try JSONDecoder().decode(OneBoardMarketplaceCatalog.self,
                    from: Data(contentsOf: base.appendingPathComponent(folder + "/catalog.json")))
            }
            return try (load("dist"), load("combined"),
                        String(contentsOf: base.appendingPathComponent("test.pub"), encoding: .utf8)
                            .trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
        let suite = "split." + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        let args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(args.merging(["screenMemory.enabled": false, "idleIntelligence.enabled": false,
            "screenMemoryFileIndexEnabled": false, "screenMemoryClipboardMemoryEnabled": false,
            "screenMemory.inputIntentEnabled": false]) { _, new in new },
            forName: UserDefaults.argumentDomain)
        defer {
            UserDefaults.standard.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let registry = FeaturePluginRegistry(userDefaults: prefs)
        let store = InstalledPluginStore(pluginsRootURL: root, registry: registry, userDefaults: prefs, officialPublicKeyBase64: key)
        // XCTest exits without NSApplication.willTerminateNotification. Keep the cloned
        // image in the fixture tree reclaimed by test_file_package.py after these hosts exit.
        let staging = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        store.stagingDirectory = staging
        defer { store.shutdownAllHelpers() }
        func install(_ id: String, from source: OneBoardMarketplaceCatalog) async throws {
            store.applyMarketplaceCatalog(source, saveCache: false)
            let item = try XCTUnwrap(store.marketplaceCatalog.plugins.first { $0.id == id })
            let record = try await store.installMarketplaceItemAsync(item)
            XCTAssertNil(record.lastError)
        }
        func check(_ kb: Bool, _ recall: Bool) {
            XCTAssertEqual(registry.isActive(knowledge), kb)
            XCTAssertEqual(registry.isActive(memory), recall)
            XCTAssertEqual(registry.isActive(old), recall)
            XCTAssertEqual(registry.requiresSystemPermission(.screenRecording), recall)
            XCTAssertEqual(registry.requiresSystemPermission(.accessibility), recall)
            XCTAssertEqual(registry.requiresSystemPermission(.automation), kb)
            XCTAssertEqual(registry.requiresSystemPermission(.fullDiskAccess), kb)
            XCTAssertEqual(store.makeSettingsViewController(forPluginID: memory, slot: "settings.screenMemory") != nil, recall)
            XCTAssertEqual(store.makeSettingsViewController(forPluginID: knowledge, slot: "settings.intelligence") != nil, kb)
            XCTAssertNil(store.makeSettingsViewController(forPluginID: memory, slot: "settings.intelligence"))
            XCTAssertNil(store.makeSettingsViewController(forPluginID: knowledge, slot: "settings.screenMemory"))
            XCTAssertNil(store.performAction(forPluginID: memory, action: "exportFacts"))
            XCTAssertNil(store.performAction(forPluginID: memory, action: "triggerArchive"))
            XCTAssertEqual(store.performAction(forPluginID: knowledge, action: "rewriteSearchQuery") != nil, kb)
        }
        XCTAssertFalse(store.shouldSeedStarter(memory))
        XCTAssertFalse(store.shouldSeedStarter(knowledge))
        if first == "combined" {
            try await install(knowledge, from: previous)
            XCTAssertTrue(registry.isActive(old))
            try await install(knowledge, from: catalog)
            XCTAssertTrue(store.pendingRestartPluginIDs.isSuperset(of: [knowledge, memory]))
            XCTAssertTrue(registry.requiresSystemPermission(.screenRecording))
            XCTAssertTrue(store.activePluginSettingsPages().contains { $0.pluginID == knowledge && $0.page.id == "screenMemory" })
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(memory + "/manifest.json").path))
            do {
                try await install(memory, from: catalog)
                XCTFail("Legacy runtime still owns screen memory")
            } catch OneBoardPluginValidationError.intelligenceRestartRequired { }
            XCTAssertThrowsError(try store.uninstallPlugin(id: knowledge))
            XCTAssertThrowsError(try store.reloadPlugin(id: knowledge))
            XCTAssertFalse(store.isInstalled(memory))
            return
        }
        try await install(first, from: catalog)
        check(first == knowledge, first == memory)
        if first == memory {
            XCTAssertNil(prefs.persistentDomain(forName: suite)?["screenMemoryFileIndexEnabled"])
        }
        let entry = try XCTUnwrap(NSClassFromString("OneBoardScreenMemoryPluginEntry"))
        let engine = Bundle(for: entry)
        XCTAssertEqual(engine.object(forInfoDictionaryKey: "OneBoardIntelligenceABI") as? String, "1")
        XCTAssertEqual(engine.bundleURL.deletingLastPathComponent().deletingLastPathComponent().path, staging.path)
        try await install(second, from: catalog)
        check(true, true)
        XCTAssertFalse(prefs.bool(forKey: "screenMemoryFileIndexEnabled"))
        XCTAssertEqual(engine.bundleURL, Bundle(for: try XCTUnwrap(NSClassFromString("OneBoardLocalIntelligencePluginEntry"))).bundleURL)
        XCTAssertTrue(registry.disable(old))
        check(true, false)
        XCTAssertTrue(registry.enable(memory))
        XCTAssertTrue(registry.disable(knowledge))
        check(false, true)
        XCTAssertTrue(registry.enable(knowledge))
        try store.uninstallPlugin(id: first)
        check(second == knowledge, second == memory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: engine.bundleURL.appendingPathComponent("Contents/Helpers/OneBoardFileImageWorker").path))
        try await install(first, from: catalog)
        check(true, true)
        do {
            try await install(knowledge, from: previous)
            XCTFail("Combined package must not run alongside the split memory entry")
        } catch OneBoardPluginValidationError.sourceConflict { }
        check(true, true)
        try store.uninstallPlugin(id: memory)
        XCTAssertTrue(registry.disable(knowledge))
        try store.uninstallPlugin(id: knowledge)
        check(false, false)
        // Roll back on disk with services disabled, then repeat upgrade without restoring removed memory.
        try await install(knowledge, from: previous)
        XCTAssertTrue(registry.isInstalled(old))
        try await install(knowledge, from: catalog)
        XCTAssertFalse(store.isInstalled(memory))
        XCTAssertFalse(registry.isEnabled(knowledge))
        let otherRoot = root.appendingPathComponent("legacy")
        let legacy = FeaturePluginRegistry(userDefaults: prefs)
        let upgrade = InstalledPluginStore(pluginsRootURL: otherRoot, registry: legacy, userDefaults: prefs, officialPublicKeyBase64: key)
        upgrade.stagingDirectory = staging
        defer { upgrade.shutdownAllHelpers() }
        prefs.removeObject(forKey: "oneboard.plugins.screen-memory.removed")
        for source in [previous, catalog] {
            upgrade.applyMarketplaceCatalog(source, saveCache: false)
            _ = try await upgrade.installMarketplaceItemAsync(try XCTUnwrap(source.plugins.first { $0.id == knowledge }))
        }
        XCTAssertEqual(Set(upgrade.installedPlugins.map(\.id)), [knowledge, memory])
        XCTAssertFalse(legacy.isEnabled(memory))
        XCTAssertFalse(legacy.isEnabled(knowledge))

        // With the split engine mapped, a downgrade changes disk ownership only.
        XCTAssertTrue(legacy.enable(knowledge))
        try upgrade.uninstallPlugin(id: memory)
        upgrade.applyMarketplaceCatalog(previous, saveCache: false)
        _ = try await upgrade.installMarketplaceItemAsync(try XCTUnwrap(previous.plugins.first))
        XCTAssertTrue(upgrade.pendingRestartPluginIDs.contains(knowledge))
        XCTAssertFalse(upgrade.activePluginSettingsPages().contains { $0.page.id == "screenMemory" })
        XCTAssertFalse(legacy.requiresSystemPermission(.screenRecording))
        for id in [knowledge, memory] {
            XCTAssertThrowsError(try upgrade.uninstallPlugin(id: id)) {
                XCTAssertEqual($0 as? OneBoardPluginValidationError, .intelligenceRestartRequired)
            }
        }
        XCTAssertThrowsError(try upgrade.reloadPlugin(id: knowledge))
        upgrade.applyMarketplaceCatalog(catalog, saveCache: false)
        do {
            _ = try await upgrade.installMarketplaceItemAsync(try XCTUnwrap(catalog.plugins.first { $0.id == knowledge }))
            XCTFail("Must restart before changing ownership again")
        } catch OneBoardPluginValidationError.intelligenceRestartRequired { }
        XCTAssertTrue(upgrade.installedPlugins.first { $0.id == knowledge }?.manifest.version == previous.plugins.first?.version)
    }

    @MainActor
    func testFilePackageScopeAndRollback() async throws {
        guard let path = ProcessInfo.processInfo.environment["ONEBOARD_FILES_FIXTURE"] else {
            throw XCTSkip("Set ONEBOARD_FILES_FIXTURE to the signed file package fixture")
        }
        let (catalog, publicKey) = try await Task.detached {
            let dir = URL(fileURLWithPath: path)
            let data = try Data(contentsOf: dir.appendingPathComponent("dist/catalog.json"))
            let key = try String(contentsOf: dir.appendingPathComponent("test.pub"), encoding: .utf8)
            return (try JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: data),
                    key.trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
        let schedule = catalog.scheduleComponents != nil
        let first = schedule ? OneBoardPluginID.calendar : OneBoardPluginID.finderEnhancements
        let second = schedule ? OneBoardPluginID.todo : OneBoardPluginID.fileStaging
        let suite = "file.pair." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let key = schedule ? "todo_show_notifications" : "lanDrop.enabled"
        defaults.set(false, forKey: key)
        let registry = FeaturePluginRegistry(userDefaults: defaults)
        if !schedule { registry.registerDescriptor(.init(id: first, displayName: "Finder")) }
        let store = InstalledPluginStore(pluginsRootURL: root, registry: registry, userDefaults: defaults,
                                         officialPublicKeyBase64: publicKey)
        store.applyMarketplaceCatalog(catalog)
        XCTAssertFalse(store.shouldSeedStarter(first))
        XCTAssertEqual(store.shouldSeedStarter(second), !schedule)
        XCTAssertEqual(Set(store.marketplaceCatalog.plugins.compactMap(\.downloadURL)).count, 1)
        XCTAssertEqual(Set(catalog.plugins.compactMap(\.downloadURL)).count, 2)
        let secondItem = try XCTUnwrap(store.marketplaceCatalog.plugins.first { $0.id == second })
        let firstItem = try XCTUnwrap(store.marketplaceCatalog.plugins.first { $0.id == first })
        XCTAssertTrue(registry.disable(second))
        XCTAssertTrue(registry.disable(first))
        _ = try await store.installMarketplaceItemAsync(secondItem)
        XCTAssertEqual(store.installedPlugins.map(\.id), [second])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(first).path))
        XCTAssertFalse(registry.isEnabled(first))
        if schedule { XCTAssertFalse(registry.isInstalled(first)) }
        try store.uninstallPlugin(id: second)
        XCTAssertFalse(store.shouldSeedStarter(second))
        _ = try await store.installMarketplaceItemAsync(firstItem)
        XCTAssertEqual(store.installedPlugins.map(\.id), [first])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(second).path))
        _ = try await store.installMarketplaceItemAsync(secondItem)
        XCTAssertFalse(registry.isEnabled(second))
        XCTAssertFalse(registry.isEnabled(first))

        // Reload the cached catalog as a new client. The disk cache must still serve old hosts.
        let cached = InstalledPluginStore(pluginsRootURL: root, registry: registry, userDefaults: defaults,
                                          officialPublicKeyBase64: publicKey)
        XCTAssertEqual(cached.marketplaceCatalog.plugins, store.marketplaceCatalog.plugins)
        let bytes = try await Task.detached { try Data(contentsOf: root.appendingPathComponent("marketplace-cache.json")) }.value
        XCTAssertEqual(try JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: bytes).plugins, catalog.plugins)
        var older = [OneBoardMarketplaceItem]()
        for id in [first, second] {
            let other = id == first ? second : first
            let sibling = root.appendingPathComponent(other)
            let before = try sibling.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            let rollback = try await Task.detached {
                let url = URL(fileURLWithPath: path).appendingPathComponent(id).appendingPathComponent("catalog.json")
                return try JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: Data(contentsOf: url))
            }.value
            store.applyMarketplaceCatalog(rollback, saveCache: false)
            let previous = try XCTUnwrap(store.marketplaceCatalog.plugins.first { $0.id == id })
            older.append(previous)
            let current = id == first ? firstItem : secondItem
            XCTAssertTrue(InstalledPluginStore.isVersion(current.version, newerThan: previous.version))
            XCTAssertEqual(store.marketplaceCatalog.plugins.first { $0.id == other }, id == first ? secondItem : firstItem)
            let downgraded = try await store.installMarketplaceItemAsync(previous)
            XCTAssertEqual(downgraded.manifest.version, previous.version)
            store.applyMarketplaceCatalog(catalog, saveCache: false)
            XCTAssertEqual(store.availableUpdates.map(\.id), [id])
            let upgraded = try await store.installMarketplaceItemAsync(current)
            XCTAssertEqual(upgraded.manifest.version, current.version)
            let after = try sibling.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            XCTAssertTrue(try XCTUnwrap(before).isEqual(after))
            XCTAssertFalse(registry.isEnabled(other))
            XCTAssertFalse(registry.isEnabled(id))
        }
        store.applyMarketplaceCatalog(.init(plugins: older), saveCache: false)
        for item in older { _ = try await store.installMarketplaceItemAsync(item) }
        store.applyMarketplaceCatalog(catalog, saveCache: false)
        let result = await store.updateAllAvailablePlugins()
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertEqual(result.updatedNames.count, 2)
        XCTAssertTrue(store.availableUpdates.isEmpty)
        XCTAssertFalse(registry.isEnabled(second))
        XCTAssertFalse(registry.isEnabled(first))
        _ = NSApplication.shared
        XCTAssertTrue(registry.enable(first))
        let action = schedule ? "updateVisibility" : "finder.protocol"
        XCTAssertNotNil(store.performAction(forPluginID: first, action: action))
        XCTAssertFalse(registry.isEnabled(second))
        _ = try await store.installMarketplaceItemAsync(firstItem)
        XCTAssertEqual(store.pendingRestartPluginIDs, [first])
        XCTAssertTrue(registry.disable(first))
        XCTAssertNil(store.performAction(forPluginID: first, action: action))
        store.applyMarketplaceCatalog(.init(revoked: [first], plugins: catalog.plugins,
                                            fileComponents: catalog.fileComponents, scheduleComponents: catalog.scheduleComponents), saveCache: false)
        _ = try await store.installMarketplaceItemAsync(secondItem)
        do {
            _ = try await store.installMarketplaceItemAsync(firstItem)
            XCTFail("Revoked component installed")
        } catch OneBoardPluginValidationError.revokedPlugin(let id) { XCTAssertEqual(id, first) }
        XCTAssertThrowsError(try store.installPluginArchive(data: Data("broken".utf8), item: secondItem))
        XCTAssertEqual(Set(store.installedPlugins.map(\.id)), [first, second])
        if schedule {
            try store.uninstallPlugin(id: first)
            try store.uninstallPlugin(id: second)
            store.applyMarketplaceCatalog(catalog, saveCache: false)
            for item in [firstItem, secondItem] {
                _ = try await store.installMarketplaceItemAsync(item)
                XCTAssertFalse(registry.isEnabled(item.id))
            }
        }
        XCTAssertEqual(defaults.object(forKey: key) as? Bool, false)
    }

    @MainActor
    func testFinderReinstallRestoresChoiceBeforeActivation() throws {
        for disabled in [false, true] {
            let suite = "finder.reinstall." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let id = OneBoardPluginID.finderEnhancements
            let descriptor = OneBoardPluginDescriptor(id: id, displayName: "Finder")
            let original = FeaturePluginRegistry(userDefaults: defaults)
            original.registerDescriptor(descriptor)
            if disabled { original.disable(id) }
            original.removeFinderBundle(keepData: true)
            let restored = FeaturePluginRegistry(userDefaults: defaults)
            var activations = 0
            restored.registerDescriptor(descriptor, onEnable: { activations += 1 }, onDisable: {})
            XCTAssertTrue(restored.reinstallBuiltin(id))
            restored.startEnabledPlugins()
            XCTAssertTrue(restored.isInstalled(id))
            XCTAssertEqual(restored.isEnabled(id), !disabled)
            XCTAssertEqual(activations, disabled ? 0 : 1)
            XCTAssertTrue(restored.enable(id))
            XCTAssertEqual(activations, 1)
        }
    }

    @MainActor
    func testFileMarketplaceArchivesPreserveDisabledState() async throws {
        guard let directory = ProcessInfo.processInfo.environment["ONEBOARD_FILE_ARCHIVES"] else {
            throw XCTSkip("Set ONEBOARD_FILE_ARCHIVES to a directory with both signed file plugin archives")
        }
        let suite = "file.market." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let ids = [OneBoardPluginID.finderEnhancements, OneBoardPluginID.fileStaging]
        let key = Curve25519.Signing.PrivateKey()
        let plugins = root.appendingPathComponent("Plugins")
        let items = try await Task.detached {
            try FileManager.default.createDirectory(at: plugins, withIntermediateDirectories: true)
            let archives = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: directory), includingPropertiesForKeys: nil)
            let items = try ids.map { id in
                let archive = try XCTUnwrap(archives.first { $0.lastPathComponent.hasPrefix(id + "-") && $0.pathExtension == "zip" })
                let data = try Data(contentsOf: archive)
                let version = String(archive.lastPathComponent.dropFirst(id.count + 1).dropLast(".obplugin.zip".count))
                return OneBoardMarketplaceItem(id: id, name: id, version: version, author: "Test", summary: "",
                    category: .dailyTools, kind: .nativeBundle, downloadURL: archive.absoluteString,
                    sha256: OneBoardPluginSignatureVerifier.sha256Hex(of: data),
                    signature: try key.signature(for: data).base64EncodedString(), expectedTeamID: "2P7R7KYFWG")
            }
            try JSONEncoder().encode(OneBoardMarketplaceCatalog(plugins: items))
                .write(to: plugins.appendingPathComponent("marketplace-cache.json"))
            return items
        }.value
        defaults.set(false, forKey: "lanDrop.enabled")
        defaults.set(ids, forKey: "oneboard.plugins.disabled_ids")
        for first in [true, false] {
            let registry = FeaturePluginRegistry(userDefaults: defaults)
            registry.registerDescriptor(.init(id: ids[0], displayName: "Finder"))
            let store = InstalledPluginStore(pluginsRootURL: plugins, registry: registry, userDefaults: defaults,
                officialPublicKeyBase64: key.publicKey.rawRepresentation.base64EncodedString())
            for item in items {
                let record = try await store.installMarketplaceItemAsync(item)
                XCTAssertEqual(record.manifest.version, item.version)
                XCTAssertTrue(registry.isInstalled(item.id))
                XCTAssertFalse(registry.isEnabled(item.id))
                XCTAssertNil(store.performAction(forPluginID: item.id, action: "finder.protocol"))
            }
            if first {
                try store.uninstallPlugin(id: ids[1])
                XCTAssertTrue(store.isInstalled(ids[0]))
                try store.uninstallPlugin(id: ids[0])
                XCTAssertTrue(store.installedPlugins.isEmpty)
            }
            XCTAssertEqual(defaults.object(forKey: "lanDrop.enabled") as? Bool, false)
        }
    }

    @MainActor
    func testSourceConflictPreservesInstalledFilesRuntimeAndPreferences() async throws {
        let suite = "ownership." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let plugins = root.appendingPathComponent("installed")
        func makeStore() -> InstalledPluginStore {
            InstalledPluginStore(pluginsRootURL: plugins,
                registry: FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled"),
                userDefaults: defaults, officialPublicKeyBase64: nil)
        }
        let store = makeStore()
        let id = "dev.tests.own"
        let a = try store.createSampleDeveloperPlugin(in: root.appendingPathComponent("A"), pluginID: id)
        let b = try store.createSampleDeveloperPlugin(in: root.appendingPathComponent("B"), pluginID: id)
        let installed = try store.installLocalPlugin(from: a)
        let script = installed.directoryURL.appendingPathComponent("main.js")
        let original = try Data(contentsOf: script)
        store.writeJSPluginConfig(pluginID: id, key: "saved", value: "kept")
        XCTAssertThrowsError(try store.linkDeveloperPlugin(at: b))
        XCTAssertThrowsError(try store.installLocalPlugin(from: b))
        XCTAssertEqual(try Data(contentsOf: script), original)
        XCTAssertEqual(try store.invokeCommand(pluginID: id, commandID: "greet", input: "ok"), "Hello, ok (#1)")
        let reopened = makeStore()
        reopened.bootstrap()
        XCTAssertThrowsError(try reopened.installLocalPlugin(from: b))
        XCTAssertNoThrow(try reopened.installLocalPlugin(from: a))
        XCTAssertEqual(reopened.readJSPluginConfig(pluginID: id, key: "saved"), "kept")
        let reserved = try store.createSampleDeveloperPlugin(in: root, pluginID: OneBoardPluginID.appUninstaller)
        XCTAssertThrowsError(try store.linkDeveloperPlugin(at: reserved))
        XCTAssertThrowsError(try store.installLocalPlugin(from: reserved))
        let devID = "dev.test.link"
        let dev = try store.createSampleDeveloperPlugin(in: root.appendingPathComponent("C"), pluginID: devID)
        let other = try store.createSampleDeveloperPlugin(in: root.appendingPathComponent("D"), pluginID: devID)
        _ = try store.linkDeveloperPlugin(at: dev)
        XCTAssertThrowsError(try store.linkDeveloperPlugin(at: other))
        XCTAssertThrowsError(try store.installLocalPlugin(from: other))
        try Data(contentsOf: b.appendingPathComponent("manifest.json")).write(to: dev.appendingPathComponent("manifest.json"))
        XCTAssertThrowsError(try store.reloadPlugin(id: devID))
        XCTAssertEqual(try store.invokeCommand(pluginID: devID, commandID: "greet", input: "ok"), "Hello, ok (#1)")

        let marketID = "dev.tests.shared"
        func listing(_ version: String, direct: String? = nil) -> OneBoardMarketplaceItem {
            .init(id: marketID, name: "Test", version: version, author: "Same", summary: "", category: .developer,
                  verified: false, bundledScript: "oneboard.registerCommand('v','Version',()=> '\(version)');",
                  downloadURL: direct, sourceID: direct == nil ? nil : "thirdparty.direct")
        }
        func publish(_ name: String, version: String) throws -> URL {
            let url = root.appendingPathComponent(name + ".json")
            try JSONEncoder().encode(OneBoardMarketplaceCatalog(schemaVersion: 1, revoked: [], plugins: [listing(version)])).write(to: url)
            return url
        }
        let first = try await store.addMarketplaceSource(name: "A", urlString: publish("a", version: "1").absoluteString)
        let second = try await store.addMarketplaceSource(name: "B", urlString: publish("b", version: "9").absoluteString)
        _ = try store.installMarketplaceItem(XCTUnwrap(store.items(forSourceID: first.id).first))
        let wrong = try XCTUnwrap(store.items(forSourceID: second.id).first)
        XCTAssertThrowsError(try store.installMarketplaceItem(wrong))
        XCTAssertThrowsError(try store.installMarketplaceItem(listing("8", direct: "https://example.org/x.js")))
        store.setMarketplaceSourceEnabled(id: first.id, enabled: false)
        XCTAssertNil(store.availableUpdate(for: marketID))
        XCTAssertEqual(try store.invokeCommand(pluginID: marketID, commandID: "v"), "1")
        store.setMarketplaceSourceEnabled(id: first.id, enabled: true)
        _ = try publish("a", version: "2")
        await store.refreshMarketplaceSource(id: first.id)
        let update = try XCTUnwrap(store.availableUpdate(for: marketID))
        XCTAssertEqual(update.item.version, "2")
        _ = try store.installMarketplaceItem(update.item)
        XCTAssertEqual(try store.invokeCommand(pluginID: marketID, commandID: "v"), "2")
        store.applyMarketplaceCatalog(.init(schemaVersion: 1, revoked: [], plugins: [listing("12")]), saveCache: false)
        XCTAssertFalse(store.isOfficialInstallation(try XCTUnwrap(store.installedPlugins.first { $0.id == marketID })))
        XCTAssertNil(store.availableUpdate(for: marketID))
        XCTAssertThrowsError(try store.installMarketplaceItem(listing("12")))
        let direct = "https://example.org/a/main.js"
        func directItem(_ url: String) -> OneBoardMarketplaceItem {
            .init(id: "dev.test.direct", name: "Script", version: "1", author: "Developer", summary: "",
                  category: .developer, verified: false, bundledScript: "oneboard.registerCommand('ok','OK',()=> 'ok');",
                  downloadURL: url, sourceID: "thirdparty.direct")
        }
        _ = try store.installMarketplaceItem(directItem(direct))
        XCTAssertThrowsError(try store.installMarketplaceItem(directItem("https://example.org/b/main.js")))
        XCTAssertNoThrow(try store.installMarketplaceItem(directItem(direct)))
    }

    func testDomainEventBusPublishSubscribeAndUnsubscribe() {
        let bus = DomainEventBus()
        var received: [String] = []
        let lock = NSLock()

        let token = bus.subscribe(ClipboardEntryCapturedEvent.self) { event in
            lock.lock()
            received.append(event.text)
            lock.unlock()
        }

        bus.publish(ClipboardEntryCapturedEvent(text: "hello", sourceAppBundleID: "com.apple.TextEdit", createdAt: Date()))
        XCTAssertEqual(received, ["hello"])

        bus.unsubscribe(token)
        bus.publish(ClipboardEntryCapturedEvent(text: "world", sourceAppBundleID: nil, createdAt: Date()))
        XCTAssertEqual(received, ["hello"])
    }

    @MainActor
    func testFeaturePluginRegistryRegistersOnceAndTracksSubscriptions() {
        let bus = DomainEventBus()
        let registry = FeaturePluginRegistry(eventBus: bus)

        final class Counter: @unchecked Sendable {
            var count = 0
        }
        let counter = Counter()

        enum SamplePlugin: OneBoardFeaturePlugin {
            static let pluginID = "com.oneboard.test.sample"
            static let displayName = "Sample"
            @MainActor static func configure(registry: FeaturePluginRegistry) {}
        }

        registry.register([SamplePlugin.self, SamplePlugin.self])
        XCTAssertEqual(registry.registeredPluginIDs, ["com.oneboard.test.sample"])

        registry.subscribe(ClipboardImageOCRCompletedEvent.self) { _ in
            counter.count += 1
        }
        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "abc", sourceAppBundleID: nil))
        XCTAssertEqual(counter.count, 1)

        registry.resetForTesting()
        XCTAssertTrue(registry.registeredPluginIDs.isEmpty)
        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "def", sourceAppBundleID: nil))
        XCTAssertEqual(counter.count, 1)
    }

    @MainActor
    func testFeaturePluginDisableEnableUnloadAndSubscriptionIsolation() {
        let suiteName = "com.oneboard.tests.plugins.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let bus = DomainEventBus()
        let registry = FeaturePluginRegistry(eventBus: bus, userDefaults: defaults, storageKey: "disabled_ids")

        final class Box: @unchecked Sendable {
            var countA = 0
            var countB = 0
            var disabledA = 0
            var enabledA = 0
        }
        let box = Box()

        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: "plugin.a", displayName: "A", isCore: false),
            onEnable: { box.enabledA += 1 },
            onDisable: { box.disabledA += 1 }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: "plugin.b", displayName: "B", isCore: false)
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: "plugin.core", displayName: "Core", category: .core, isCore: true)
        )

        registry.subscribe(for: "plugin.a", ClipboardImageOCRCompletedEvent.self) { _ in
            box.countA += 1
        }
        registry.subscribe(for: "plugin.b", ClipboardImageOCRCompletedEvent.self) { _ in
            box.countB += 1
        }

        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "1", sourceAppBundleID: nil))
        XCTAssertEqual(box.countA, 1)
        XCTAssertEqual(box.countB, 1)

        // 核心本体插件不可停用或卸载
        XCTAssertFalse(registry.disable("plugin.core"))
        XCTAssertTrue(registry.isEnabled("plugin.core"))
        XCTAssertFalse(registry.unload("plugin.core"))

        // 停用 plugin.a 仅退订 plugin.a，不影响 plugin.b
        XCTAssertTrue(registry.disable("plugin.a"))
        XCTAssertFalse(registry.isEnabled("plugin.a"))
        XCTAssertEqual(box.disabledA, 1)

        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "2", sourceAppBundleID: nil))
        XCTAssertEqual(box.countA, 1)
        XCTAssertEqual(box.countB, 2)

        // 持久化生效：重建注册表后仍保持停用状态
        let reloadedRegistry = FeaturePluginRegistry(eventBus: bus, userDefaults: defaults, storageKey: "disabled_ids")
        XCTAssertFalse(reloadedRegistry.isEnabled("plugin.a"))
        XCTAssertTrue(reloadedRegistry.isEnabled("plugin.b"))

        // 重新启用与热卸载
        XCTAssertTrue(registry.enable("plugin.a"))
        XCTAssertTrue(registry.isEnabled("plugin.a"))
        XCTAssertEqual(box.enabledA, 1)

        XCTAssertTrue(registry.unload("plugin.b"))
        XCTAssertFalse(registry.registeredPluginIDs.contains("plugin.b"))
        bus.publish(ClipboardImageOCRCompletedEvent(ocrText: "3", sourceAppBundleID: nil))
        XCTAssertEqual(box.countB, 2)
    }

    func testPluginManifestValidationAndSignatureVerification() throws {
        let valid = OneBoardPluginManifest(
            id: "com.oneboard.plugin.demo",
            name: "Demo",
            version: "1.0.0",
            kind: .js,
            entry: "src/main.js"
        )
        XCTAssertNoThrow(try OneBoardPluginManifestValidator.validate(valid))

        let badID = OneBoardPluginManifest(id: "Bad ID", name: "Demo", version: "1.0.0", entry: "main.js")
        XCTAssertThrowsError(try OneBoardPluginManifestValidator.validate(badID))

        let traversal = OneBoardPluginManifest(id: "com.oneboard.plugin.evil", name: "Evil", version: "1.0.0", entry: "../secret.js")
        XCTAssertThrowsError(try OneBoardPluginManifestValidator.validate(traversal))

        let payload = Data("console.log('signed');".utf8)
        let sha = OneBoardPluginSignatureVerifier.sha256Hex(of: payload)
        XCTAssertTrue(OneBoardPluginSignatureVerifier.verifySHA256(data: payload, expectedHex: sha))
        XCTAssertFalse(OneBoardPluginSignatureVerifier.verifySHA256(data: payload, expectedHex: "0000"))

        let privateKey = Curve25519.Signing.PrivateKey()
        let sig = try privateKey.signature(for: payload).base64EncodedString()
        let pub = privateKey.publicKey.rawRepresentation.base64EncodedString()
        XCTAssertTrue(OneBoardPluginSignatureVerifier.verifyEd25519(payload: payload, signatureBase64: sig, publicKeyBase64: pub))
        XCTAssertFalse(OneBoardPluginSignatureVerifier.verifyEd25519(payload: Data("tampered".utf8), signatureBase64: sig, publicKeyBase64: pub))

        XCTAssertThrowsError(
            try OneBoardPluginSignatureVerifier.verifyPackage(
                pluginID: "com.bad.plugin",
                payload: payload,
                expectedSHA256: sha,
                signatureBase64: sig,
                publicKeyBase64: pub,
                revokedPluginIDs: ["com.bad.plugin"]
            )
        )
    }

    @MainActor
    func testJSPluginRuntimePermissionsKVAndCommandInvocation() throws {
        let suiteName = "com.oneboard.tests.jsruntime.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var capturedLogs: [OneBoardPluginLogEntry] = []
        let manifest = OneBoardPluginManifest(
            id: "com.oneboard.test.js",
            name: "JS Test",
            version: "1.0.0",
            kind: .js,
            entry: "main.js",
            permissions: [.launcherCommands]
        )

        let runtime = JSPluginRuntime(
            manifest: manifest,
            userDefaults: defaults,
            hostBridge: OneBoardPluginHostBridge(readClipboard: { "secret" }),
            onLog: { capturedLogs.append($0) }
        )

        try runtime.loadScript("""
        oneboard.kv.set("greeting", "hi");
        oneboard.registerCommand("echo", "Echo", function(input) {
            return oneboard.kv.get("greeting") + ":" + input;
        });
        oneboard.registerCommand("steal", "Steal", function() {
            return oneboard.clipboard.read();
        });
        """)

        XCTAssertEqual(try runtime.invokeCommand("echo", input: "world"), "hi:world")
        XCTAssertThrowsError(try runtime.invokeCommand("steal"))
        XCTAssertTrue(capturedLogs.contains { $0.message.contains("clipboard.read") })

        runtime.dispose()
        JSPluginRuntime.clearKVStorage(for: manifest.id, userDefaults: defaults)
        XCTAssertNil(defaults.string(forKey: JSPluginRuntime.kvPrefix(for: manifest.id) + "greeting"))
    }

    @MainActor
    func testInstalledPluginStoreScaffoldLinkReloadMarketAndUninstall() throws {
        let suiteName = "com.oneboard.tests.store.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardPluginTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let pluginsDir = tempRoot.appendingPathComponent("Plugins", isDirectory: true)
        let devWorkspace = tempRoot.appendingPathComponent("Dev", isDirectory: true)
        try FileManager.default.createDirectory(at: devWorkspace, withIntermediateDirectories: true)

        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        let store = InstalledPluginStore(
            pluginsRootURL: pluginsDir,
            registry: registry,
            userDefaults: defaults,
            devLinksStorageKey: "dev_links"
        )

        // 1. 创建并挂载本地示例插件 + 执行命令 + 热重载
        let sampleDir = try store.createSampleDeveloperPlugin(in: devWorkspace)
        let linked = try store.linkDeveloperPlugin(at: sampleDir)
        XCTAssertEqual(linked.id, "dev.oneboard.sample-hello")
        let out1 = try store.invokeCommand(pluginID: linked.id, commandID: "greet", input: "Swift")
        XCTAssertEqual(out1, "Hello, Swift (#1)")
        _ = try store.reloadPlugin(id: linked.id)
        let out2 = try store.invokeCommand(pluginID: linked.id, commandID: "greet", input: "Swift")
        XCTAssertEqual(out2, "Hello, Swift (#2)")

        // 2. 默认官方市场不再硬编码示例插件，通过官方目录条目安装并运行 + 彻底卸载
        XCTAssertTrue(store.marketplaceCatalog.plugins.isEmpty)
        let marketItem = OneBoardMarketplaceItem(
            id: "com.oneboard.market.case-converter",
            name: "命名风格互转",
            version: "1.0.0",
            author: "OneBoard Official",
            summary: "Case converter",
            category: .developer,
            kind: .js,
            permissions: [.launcherCommands],
            bundledScript: """
            oneboard.registerCommand("to_snake", "转为 snake_case", function(input) {
                return (input || "").replace(/([a-z0-9])([A-Z])/g, "$1_$2").replace(/[-\\s]+/g, "_").toLowerCase();
            });
            """
        )
        let installed = try store.installMarketplaceItem(marketItem)
        XCTAssertTrue(store.isInstalled(installed.id))
        let snake = try store.invokeCommand(pluginID: installed.id, commandID: "to_snake", input: "helloOneBoard")
        XCTAssertEqual(snake, "hello_one_board")

        try store.uninstallPlugin(id: installed.id)
        XCTAssertFalse(store.isInstalled(installed.id))
        XCTAssertFalse(registry.registeredPluginIDs.contains(installed.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pluginsDir.appendingPathComponent(installed.id).path))
    }

    @MainActor
    func testSafeModeRevocationAndHostManagedHelperRuntime() async throws {
        let suiteName = "com.oneboard.tests.p5d.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardP5DTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        let store = InstalledPluginStore(pluginsRootURL: tempRoot, registry: registry, userDefaults: defaults, devLinksStorageKey: "dev")

        // 安装市场插件后应用含 revoked 列表的目录，应自动停用
        let item = OneBoardMarketplaceItem(
            id: "com.oneboard.market.revokable",
            name: "Revokable",
            version: "1.0.0",
            author: "OneBoard Official",
            summary: "Revocation test",
            category: .developer,
            kind: .js,
            permissions: [.launcherCommands],
            bundledScript: "oneboard.registerCommand('ping', 'Ping', () => 'ok');"
        )
        _ = try store.installMarketplaceItem(item)
        XCTAssertTrue(registry.isEnabled(item.id))
        store.applyMarketplaceCatalog(OneBoardMarketplaceCatalog(schemaVersion: 2, revoked: [item.id], plugins: []), saveCache: false)
        XCTAssertFalse(registry.isEnabled(item.id))

        // 安全模式启动跳过外部插件加载
        store.bootstrap(safeMode: true)
        XCTAssertTrue(store.isSafeMode)
        XCTAssertTrue(store.installedPlugins.isEmpty)

        // 宿主托管 Helper 进程可启动并停止
        var helperLogs: [OneBoardPluginLogEntry] = []
        let helperManifest = OneBoardPluginManifest(id: "com.oneboard.test.helper", name: "Echo Helper", version: "1.0.0", kind: .helper, entry: "echo")
        let helper = HostManagedHelperRuntime(
            manifest: helperManifest,
            executableURL: URL(fileURLWithPath: "/bin/echo"),
            onLog: { helperLogs.append($0) }
        )
        try helper.start(arguments: ["oneboard-helper-ok"])
        try await Task.sleep(for: .milliseconds(150))
        helper.stop()
        XCTAssertFalse(helper.isRunning)
        XCTAssertTrue(helperLogs.contains { $0.message.contains("oneboard-helper-ok") })

        // 通过 InstalledPluginStore 端到端挂载、停用、重载与卸载 .helper 插件
        let helperPluginDir = tempRoot.appendingPathComponent("dev.oneboard.helper-e2e", isDirectory: true)
        try FileManager.default.createDirectory(at: helperPluginDir, withIntermediateDirectories: true)
        let helperScriptURL = helperPluginDir.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\nsleep 5\n".utf8).write(to: helperScriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperScriptURL.path)
        let e2eManifest = OneBoardPluginManifest(
            id: "dev.oneboard.helper-e2e",
            name: "Sleep Helper",
            version: "1.0.0",
            kind: .helper,
            entry: "run.sh"
        )
        try JSONEncoder().encode(e2eManifest).write(to: helperPluginDir.appendingPathComponent("manifest.json"))

        let linkedHelper = try store.linkDeveloperPlugin(at: helperPluginDir)
        XCTAssertNil(linkedHelper.lastError)
        XCTAssertTrue(store.isHelperRunning(linkedHelper.id))

        XCTAssertTrue(registry.disable(linkedHelper.id))
        XCTAssertFalse(store.isHelperRunning(linkedHelper.id))

        XCTAssertTrue(registry.enable(linkedHelper.id))
        XCTAssertTrue(store.isHelperRunning(linkedHelper.id))

        _ = try store.reloadPlugin(id: linkedHelper.id)
        XCTAssertTrue(store.isHelperRunning(linkedHelper.id))

        try store.uninstallPlugin(id: linkedHelper.id)
        XCTAssertFalse(store.isHelperRunning(linkedHelper.id))
    }

    @MainActor
    func testStartEnabledPluginsIdempotencyMinHostVersionAndJSTimeout() async throws {
        // 1. startEnabledPlugins() 幂等性验证
        let suiteName = "com.oneboard.tests.p0.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        var startCount = 0
        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: "plugin.once", displayName: "Once"),
            onEnable: { startCount += 1 }
        )
        registry.startEnabledPlugins()
        registry.startEnabledPlugins()
        XCTAssertEqual(startCount, 1)

        // 2. minHostVersion SemVer 校验
        let futureManifest = OneBoardPluginManifest(
            id: "com.oneboard.plugin.future",
            name: "Future",
            version: "1.0.0",
            minHostVersion: "2.5.0",
            entry: "main.js"
        )
        XCTAssertThrowsError(try OneBoardPluginManifestValidator.validate(futureManifest, currentHostVersion: "1.9.9")) { error in
            XCTAssertEqual(error as? OneBoardPluginValidationError, .unsupportedHostVersion(required: "2.5.0", current: "1.9.9"))
        }
        XCTAssertNoThrow(try OneBoardPluginManifestValidator.validate(futureManifest, currentHostVersion: "2.5.0"))

        // 3. 后台 JS 执行与超时熔断（不阻塞主线程）
        let hangManifest = OneBoardPluginManifest(
            id: "com.oneboard.plugin.hang",
            name: "Hang",
            version: "1.0.0",
            kind: .js,
            entry: "main.js"
        )
        let runtime = JSPluginRuntime(manifest: hangManifest, userDefaults: defaults, executionTimeout: 0.15)
        try runtime.loadScript("""
        oneboard.registerCommand("ok", "OK", function(input) { return "async:" + input; });
        oneboard.registerCommand("hang", "Hang", function() { while (true) {} });
        """)
        let asyncResult = try await runtime.invokeCommandAsync("ok", input: "fast")
        XCTAssertEqual(asyncResult, "async:fast")

        do {
            _ = try await runtime.invokeCommandAsync("hang")
            XCTFail("Expected executionTimedOut")
        } catch let error as OneBoardPluginValidationError {
            if case .executionTimedOut = error {
                XCTAssertTrue(runtime.isFaulted)
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }

        // 4. 市场公钥验签强制拦截被篡改或无签名远程条目
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardSigTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let privateKey = Curve25519.Signing.PrivateKey()
        let pubKeyBase64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let store = InstalledPluginStore(
            pluginsRootURL: tempRoot,
            registry: registry,
            userDefaults: defaults,
            devLinksStorageKey: "dev",
            officialPublicKeyBase64: pubKeyBase64
        )
        let script = "oneboard.registerCommand('ping', 'Ping', () => 'pong');"
        let validSig = try privateKey.signature(for: Data(script.utf8)).base64EncodedString()
        let tamperedItem = OneBoardMarketplaceItem(
            id: "com.oneboard.market.signed",
            name: "Signed",
            version: "1.0.0",
            author: "Official",
            summary: "Signed plugin",
            category: .developer,
            bundledScript: script + "//tampered",
            signature: validSig
        )
        XCTAssertThrowsError(try store.installMarketplaceItem(tamperedItem)) { error in
            XCTAssertEqual(error as? OneBoardPluginValidationError, .invalidSignature)
        }
        let validItem = OneBoardMarketplaceItem(
            id: "com.oneboard.market.signed",
            name: "Signed",
            version: "1.0.0",
            author: "Official",
            summary: "Signed plugin",
            category: .developer,
            bundledScript: script,
            signature: validSig
        )
        XCTAssertNoThrow(try store.installMarketplaceItem(validItem))
    }

    @MainActor
    func testBuiltinPluginUninstallReinstallAndThirdPartyMarketplaceSources() async throws {
        let suiteName = "com.oneboard.tests.builtin-uninstall.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardMarketSources-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let bus = DomainEventBus()
        let registry = FeaturePluginRegistry(eventBus: bus, userDefaults: defaults, storageKey: "disabled_ids")
        var enableCount = 0
        var disableCount = 0

        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: OneBoardPluginID.screenshot, displayName: "截图", category: .dailyTools, isCore: false),
            onEnable: { enableCount += 1 },
            onDisable: { disableCount += 1 }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(id: OneBoardPluginID.launcher, displayName: "核心", category: .core, isCore: true)
        )

        // 核心本体不可卸载
        XCTAssertFalse(registry.uninstallBuiltin(OneBoardPluginID.launcher))
        XCTAssertTrue(registry.isInstalled(OneBoardPluginID.launcher))

        // 卸载官方内置插件应触发 onDisable，并同时标记为未安装与未启用
        XCTAssertTrue(registry.uninstallBuiltin(OneBoardPluginID.screenshot))
        XCTAssertFalse(registry.isInstalled(OneBoardPluginID.screenshot))
        XCTAssertFalse(registry.isEnabled(OneBoardPluginID.screenshot))
        XCTAssertEqual(disableCount, 1)

        // 未安装状态下不能直接启用
        XCTAssertFalse(registry.enable(OneBoardPluginID.screenshot))

        // 持久化：重建注册表后仍保持已卸载状态
        let reloaded = FeaturePluginRegistry(eventBus: bus, userDefaults: defaults, storageKey: "disabled_ids")
        XCTAssertFalse(reloaded.isInstalled(OneBoardPluginID.screenshot))
        XCTAssertFalse(reloaded.isEnabled(OneBoardPluginID.screenshot))

        // 从市场重新安装应恢复安装与启用状态并触发 onEnable
        XCTAssertTrue(registry.reinstallBuiltin(OneBoardPluginID.screenshot))
        XCTAssertTrue(registry.isInstalled(OneBoardPluginID.screenshot))
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.screenshot))
        XCTAssertEqual(enableCount, 1)

        // 三方插件市场源添加、拉取、启停与移除
        let catalogURL = tempRoot.appendingPathComponent("community-index.json")
        let catalog = OneBoardMarketplaceCatalog(
            schemaVersion: 1,
            revoked: [],
            plugins: [
                OneBoardMarketplaceItem(
                    id: "com.community.plugin.reverse",
                    name: "文本反转",
                    version: "1.0.0",
                    author: "Community",
                    summary: "Reverse input text",
                    category: .developer,
                    kind: .js,
                    permissions: [.launcherCommands],
                    bundledScript: "oneboard.registerCommand('rev', 'Reverse', (s) => (s || '').split('').reverse().join(''));"
                )
            ]
        )
        try JSONEncoder().encode(catalog).write(to: catalogURL)

        let store = InstalledPluginStore(
            pluginsRootURL: tempRoot.appendingPathComponent("Plugins", isDirectory: true),
            registry: registry,
            userDefaults: defaults,
            devLinksStorageKey: "dev_links"
        )
        let added = try await store.addMarketplaceSource(name: "Community Hub", urlString: catalogURL.absoluteString)
        XCTAssertEqual(added.pluginCount, 1)
        XCTAssertEqual(store.thirdPartyCatalogItems.count, 1)
        XCTAssertEqual(store.thirdPartyCatalogItems.first?.sourceName, "Community Hub")

        // 关闭市场源后隐藏其三方插件
        store.setMarketplaceSourceEnabled(id: added.id, enabled: false)
        XCTAssertTrue(store.thirdPartyCatalogItems.isEmpty)

        // 重新启用后恢复展示，并可安装运行
        store.setMarketplaceSourceEnabled(id: added.id, enabled: true)
        let item = try XCTUnwrap(store.thirdPartyCatalogItems.first)
        let installed = try store.installMarketplaceItem(item)
        XCTAssertEqual(try store.invokeCommand(pluginID: installed.id, commandID: "rev", input: "abc"), "cba")

        // 移除市场源
        store.removeMarketplaceSource(id: added.id)
        XCTAssertFalse(store.marketplaceSources.contains { $0.id == added.id })
        XCTAssertTrue(store.thirdPartyCatalogItems.isEmpty)
    }

    @MainActor
    func testStrongDependencyCascadeEnableDisableAndUninstall() {
        let suite = "FeaturePluginDependencyTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let registry = FeaturePluginRegistry(
            eventBus: DomainEventBus(),
            userDefaults: defaults,
            storageKey: "disabled",
            uninstalledStorageKey: "uninstalled"
        )

        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.aiAccounts,
                displayName: "AI 供应商",
                category: .aiHub,
                providedCapabilities: [.aiCompletion]
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.aiModels,
                displayName: "Agent 客户端",
                category: .aiHub,
                requiredPluginIDs: [OneBoardPluginID.aiAccounts]
            )
        )

        // 禁用被依赖方时，依赖方应级联禁用
        XCTAssertEqual(registry.enabledDependents(of: OneBoardPluginID.aiAccounts).map(\.id), [OneBoardPluginID.aiModels])
        let disabledIDs = registry.disableWithDependents(OneBoardPluginID.aiAccounts)
        XCTAssertEqual(Set(disabledIDs), Set([OneBoardPluginID.aiModels, OneBoardPluginID.aiAccounts]))
        XCTAssertFalse(registry.isEnabled(OneBoardPluginID.aiAccounts))
        XCTAssertFalse(registry.isEnabled(OneBoardPluginID.aiModels))

        // 启用依赖方时，应自动检测并一并启用前置强依赖
        XCTAssertEqual(registry.missingOrDisabledDependencies(for: OneBoardPluginID.aiModels).map(\.id), [OneBoardPluginID.aiAccounts])
        let enabledIDs = registry.enableWithDependencies(OneBoardPluginID.aiModels)
        XCTAssertEqual(enabledIDs, [OneBoardPluginID.aiAccounts, OneBoardPluginID.aiModels])
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.aiAccounts))
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.aiModels))

        // 卸载被依赖方时，依赖方应级联卸载
        let uninstalledIDs = registry.uninstallBuiltinWithDependents(OneBoardPluginID.aiAccounts)
        XCTAssertEqual(Set(uninstalledIDs), Set([OneBoardPluginID.aiModels, OneBoardPluginID.aiAccounts]))
        XCTAssertFalse(registry.isInstalled(OneBoardPluginID.aiAccounts))
        XCTAssertFalse(registry.isInstalled(OneBoardPluginID.aiModels))

        // 从卸载态通过依赖方一键重装，前置依赖也会一并重装启用
        registry.enableWithDependencies(OneBoardPluginID.aiModels)
        XCTAssertTrue(registry.isInstalled(OneBoardPluginID.aiAccounts))
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.aiAccounts))
        XCTAssertTrue(registry.isInstalled(OneBoardPluginID.aiModels))
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.aiModels))
    }

    @MainActor
    func testDynamicSystemPermissionAggregationAndCapabilities() {
        let suite = "FeaturePluginPermissionsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let registry = FeaturePluginRegistry(
            eventBus: DomainEventBus(),
            userDefaults: defaults,
            storageKey: "disabled",
            uninstalledStorageKey: "uninstalled"
        )

        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.screenshot,
                displayName: "截图",
                systemPermissions: [.init(kind: .screenRecording, isRequired: true)]
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.ocr,
                displayName: "文字识别 OCR",
                systemPermissions: [.init(kind: .screenRecording, isRequired: false)],
                providedCapabilities: [.ocrService]
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.gateway,
                displayName: "网关",
                systemPermissions: [.init(kind: .gatewayHelper, isRequired: true)]
            )
        )

        // 全部启用时：屏幕录制合并两个插件，网关 Helper 单独可见，OCR 能力可用
        let initial = registry.activeSystemPermissions()
        XCTAssertEqual(initial.map(\.kind), [.screenRecording, .gatewayHelper])
        XCTAssertEqual(initial.first?.consumerSummary, "截图 · 文字识别 OCR")
        XCTAssertTrue(registry.isCapabilityAvailable(.ocrService))
        XCTAssertFalse(registry.isCapabilityAvailable(.translationService))

        // 禁用 OCR 后：OCR 能力不可用，屏幕录制仅剩「截图」
        registry.disable(OneBoardPluginID.ocr)
        XCTAssertFalse(registry.isCapabilityAvailable(.ocrService))
        XCTAssertEqual(registry.activeSystemPermissions().first?.consumerSummary, "截图")

        // 卸载截图与网关后：所需权限为空，授权页不暴露任何无关权限
        registry.uninstallBuiltin(OneBoardPluginID.screenshot)
        registry.uninstallBuiltin(OneBoardPluginID.gateway)
        XCTAssertTrue(registry.activeSystemPermissions().isEmpty)
        XCTAssertFalse(registry.requiresSystemPermission(.screenRecording))
        XCTAssertFalse(registry.requiresSystemPermission(.gatewayHelper))
    }

    @MainActor
    func testPluginAPIVersionPresetPacksSnapshotAndArchiveLifecycle() async throws {
        // 1. manifest pluginApiVersion 超出宿主支持版本应被拒绝
        let futureAPI = OneBoardPluginManifest(
            id: "com.oneboard.plugin.future-api",
            name: "Future API",
            version: "1.0.0",
            pluginApiVersion: OneBoardPluginAPIVersion + 1,
            entry: "main.js"
        )
        XCTAssertThrowsError(try OneBoardPluginManifestValidator.validate(futureAPI)) { error in
            XCTAssertEqual(
                error as? OneBoardPluginValidationError,
                .unsupportedPluginAPI(required: OneBoardPluginAPIVersion + 1, current: OneBoardPluginAPIVersion)
            )
        }

        // 2. 预设包一键启用 + 状态快照导出/恢复
        let suite = "FeaturePluginV2Tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let registry = FeaturePluginRegistry(
            eventBus: DomainEventBus(),
            userDefaults: defaults,
            storageKey: "disabled",
            uninstalledStorageKey: "uninstalled"
        )
        registry.registerDescriptor(OneBoardPluginDescriptor(id: OneBoardPluginID.aiAccounts, displayName: "AI 供应商", category: .aiHub))
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.aiModels,
                displayName: "Agent 客户端",
                category: .aiHub,
                requiredPluginIDs: [OneBoardPluginID.aiAccounts]
            )
        )
        registry.registerDescriptor(OneBoardPluginDescriptor(id: OneBoardPluginID.localIntelligence, displayName: "本地知识库", category: .aiHub))

        // 先全部卸载，再用「AI 工作台」预设包一键恢复
        registry.uninstallBuiltinWithDependents(OneBoardPluginID.aiAccounts)
        registry.uninstallBuiltin(OneBoardPluginID.localIntelligence)
        XCTAssertFalse(registry.isInstalled(OneBoardPluginID.aiModels))

        let aiPack = try XCTUnwrap(FeaturePluginRegistry.officialPresetPacks.first { $0.id == "pack.ai-workbench" })
        registry.applyPresetPack(aiPack)
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.aiAccounts))
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.aiModels))
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.localIntelligence))

        // 导出快照 → 禁用 localIntelligence → 从快照恢复
        let snapshot = registry.exportStateSnapshot()
        registry.disable(OneBoardPluginID.localIntelligence)
        XCTAssertFalse(registry.isEnabled(OneBoardPluginID.localIntelligence))
        registry.applyStateSnapshot(snapshot)
        XCTAssertTrue(registry.isEnabled(OneBoardPluginID.localIntelligence))

        // 3. .obplugin.zip 归档下载（file://）→ SHA-256 校验 → 解压安装 → 物理删除 + 可选清理本地数据
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("OneBoardArchiveV2-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let appDataRoot = tempRoot.appendingPathComponent("AppData", isDirectory: true)
        let pluginsDir = appDataRoot.appendingPathComponent("Plugins", isDirectory: true)
        let pluginDataDir = appDataRoot.appendingPathComponent("ArchivePluginData", isDirectory: true)
        try fm.createDirectory(at: pluginDataDir, withIntermediateDirectories: true)
        let localCacheFile = pluginDataDir.appendingPathComponent("cache.txt")
        try Data("local-only".utf8).write(to: localCacheFile)

        let srcDir = tempRoot.appendingPathComponent("src/com.oneboard.archive.demo", isDirectory: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let manifest = OneBoardPluginManifest(
            id: "com.oneboard.archive.demo",
            name: "Archive Demo",
            version: "1.0.0",
            pluginApiVersion: OneBoardPluginAPIVersion,
            kind: .js,
            entry: "main.js",
            permissions: [.launcherCommands],
            dataSubdirectories: ["ArchivePluginData"]
        )
        try JSONEncoder().encode(manifest).write(to: srcDir.appendingPathComponent("manifest.json"))
        try Data("oneboard.registerCommand('ping', 'Ping', (s) => 'archive:' + (s || 'ok'));".utf8)
            .write(to: srcDir.appendingPathComponent("main.js"))

        let archiveURL = tempRoot.appendingPathComponent("com.oneboard.archive.demo-1.0.0.obplugin.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", srcDir.path, archiveURL.path]
        try ditto.run()
        ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus, 0)

        let archiveData = try Data(contentsOf: archiveURL)
        let sha = OneBoardPluginSignatureVerifier.sha256Hex(of: archiveData)
        let marketItem = OneBoardMarketplaceItem(
            id: "com.oneboard.archive.demo",
            name: "Archive Demo",
            version: "1.0.0",
            pluginApiVersion: OneBoardPluginAPIVersion,
            author: "OneBoard Official",
            summary: "Archive install test",
            category: .developer,
            kind: .js,
            permissions: [.launcherCommands],
            downloadURL: archiveURL.absoluteString,
            sha256: sha
        )

        let store = InstalledPluginStore(
            pluginsRootURL: pluginsDir,
            registry: registry,
            userDefaults: defaults,
            devLinksStorageKey: "dev_links"
        )
        let mismatch = OneBoardMarketplaceItem(id: "dev.test.wrong", name: "Wrong", version: "1.0.0",
            author: "Test", summary: "", category: .developer, kind: .js, downloadURL: archiveURL.absoluteString, sha256: sha)
        XCTAssertThrowsError(try store.installPluginArchive(data: archiveData, item: mismatch))
        XCTAssertFalse(store.isInstalled(marketItem.id))
        let installed = try await store.installMarketplaceItemAsync(marketItem)
        XCTAssertEqual(installed.id, "com.oneboard.archive.demo")
        XCTAssertTrue(fm.fileExists(atPath: pluginsDir.appendingPathComponent("com.oneboard.archive.demo").path))
        XCTAssertEqual(try store.invokeCommand(pluginID: installed.id, commandID: "ping", input: "v2"), "archive:v2")

        // 彻底卸载并勾选清理本地数据：插件包目录与声明的本地数据目录均物理删除
        try store.uninstallPlugin(id: installed.id, removeLocalData: true)
        XCTAssertFalse(store.isInstalled(installed.id))
        XCTAssertFalse(fm.fileExists(atPath: pluginsDir.appendingPathComponent("com.oneboard.archive.demo").path))
        XCTAssertFalse(fm.fileExists(atPath: pluginDataDir.path))
    }

    @MainActor
    func testOfficialMarketplaceRemoteRefreshAndDefaultURL() async throws {
        let suite = "FeaturePluginOfficialMarket-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("OneBoardOfficialMarket-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        let store = InstalledPluginStore(
            pluginsRootURL: tempRoot.appendingPathComponent("Plugins", isDirectory: true),
            registry: registry,
            userDefaults: defaults,
            devLinksStorageKey: "dev_links"
        )

        // 默认指向 WLJDSG/OneBoard-Plugins 仓库，且不含硬编码示例插件
        XCTAssertEqual(store.marketplaceIndexURLString, InstalledPluginStore.defaultOfficialMarketplaceURLString)
        XCTAssertEqual(store.marketplaceSources.first?.urlString, InstalledPluginStore.defaultOfficialMarketplaceURLString)
        XCTAssertTrue(store.marketplaceCatalog.plugins.isEmpty)

        // 指向本地 file:// 官方索引后，refreshAllMarketplaceSources() 应同步刷新官方源并落盘缓存
        let remoteCatalogURL = tempRoot.appendingPathComponent("catalog.json")
        let remoteCatalog = OneBoardMarketplaceCatalog(
            schemaVersion: 2,
            revoked: [],
            plugins: [
                OneBoardMarketplaceItem(
                    id: "com.oneboard.official.hello",
                    name: "Official Hello",
                    version: "1.0.0",
                    author: "OneBoard Official",
                    summary: "Remote official plugin",
                    category: .developer,
                    kind: .js,
                    permissions: [.launcherCommands],
                    bundledScript: "oneboard.registerCommand('hi', 'Hi', () => 'hello-official');"
                )
            ]
        )
        try JSONEncoder().encode(remoteCatalog).write(to: remoteCatalogURL)
        store.marketplaceIndexURLString = remoteCatalogURL.absoluteString

        await store.refreshAllMarketplaceSources()
        XCTAssertNil(store.lastMarketplaceError)
        XCTAssertEqual(store.marketplaceCatalog.plugins.map(\.id), ["com.oneboard.official.hello"])
        XCTAssertEqual(store.marketplaceSources.first?.pluginCount, 1)
        XCTAssertNotNil(store.marketplaceSources.first?.lastUpdatedAt)
        XCTAssertEqual(store.items(forSourceID: OneBoardMarketplaceSource.officialID).map(\.id), ["com.oneboard.official.hello"])
    }

    func testV2CatalogDecodingWithNativePermissionsCapabilitiesAndLossyFallback() throws {
        let json = """
        {
          "schemaVersion": 2,
          "revoked": [],
          "plugins": [
            {
              "id": "com.oneboard.plugin.screenshot",
              "name": "截图、OCR、翻译与录屏",
              "version": "1.0.0",
              "pluginApiVersion": 2,
              "author": "OneBoard",
              "summary": "Screenshot & OCR",
              "category": "dailyTools",
              "kind": "nativeBundle",
              "icon": "camera.viewfinder",
              "sizeLabel": "1.3 MB",
              "verified": true,
              "permissions": ["screenRecording", "accessibility", "pasteboard", "fullDiskAccess", "automation", "localNetwork", "futureUnknownPerm"],
              "providedCapabilities": [
                "oneboard.capability.screenshot",
                "oneboard.capability.ocr",
                "oneboard.capability.translation",
                "oneboard.capability.screen-recording",
                "oneboard.capability.clipboard-history",
                "oneboard.capability.clipboard-templates",
                "oneboard.capability.file-staging",
                "oneboard.capability.lan-drop",
                "oneboard.capability.launcher",
                "oneboard.capability.command-palette",
                "oneboard.capability.local-intelligence",
                "oneboard.capability.future-unknown"
              ]
            },
            {
              "id": "com.community.plugin.scripts",
              "name": "效率脚本",
              "version": "1.0.0",
              "author": "Community",
              "summary": "Custom category plugin",
              "category": "效率脚本",
              "kind": "js",
              "permissions": ["clipboard.read"]
            },
            {
              "id": "com.legacy.plugin.productivity",
              "name": "旧分类插件",
              "version": "1.0.0",
              "author": "OneBoard",
              "summary": "Legacy productivity category",
              "category": "productivity",
              "kind": "nativeBundle",
              "permissions": []
            }
          ]
        }
        """

        let catalog = try JSONDecoder().decode(OneBoardMarketplaceCatalog.self, from: Data(json.utf8))
        XCTAssertEqual(catalog.plugins.count, 3)

        let official = catalog.plugins[0]
        XCTAssertEqual(official.permissions, [.screenRecording, .accessibility, .pasteboard, .fullDiskAccess, .automation, .localNetwork])
        XCTAssertEqual(official.providedCapabilities?.count, 11)
        XCTAssertNil(official.categoryName)

        let community = catalog.plugins[1]
        XCTAssertEqual(community.category, .developer)
        XCTAssertEqual(community.categoryName, "效率脚本")

        let legacyProductivity = catalog.plugins[2]
        XCTAssertEqual(legacyProductivity.category, .dailyTools)
        XCTAssertNil(legacyProductivity.categoryName)
    }

    @MainActor
    func testObjCDynamicPluginEntryProxyDispatch() {
        final class LegacyBundleEntry: NSObject {
            var activated = false
            var deactivated = false
            @objc func activate() { activated = true }
            @objc func deactivate() { deactivated = true }
            @objc func makeSettingsViewControllerForSlot(_ slot: String) -> NSViewController? {
                slot == "settings.test" ? NSViewController() : nil
            }
            @objc func performAction(_ action: String, payloadJSON: String?) -> String? {
                "\(action):\(payloadJSON ?? "nil")"
            }
        }

        let target = LegacyBundleEntry()
        let proxy = ObjCDynamicPluginEntryProxy(target: target)
        proxy.activate()
        XCTAssertTrue(target.activated)
        XCTAssertNotNil(proxy.makeSettingsViewController(forSlot: "settings.test"))
        XCTAssertNil(proxy.makeSettingsViewController(forSlot: "other"))
        XCTAssertEqual(proxy.performAction("ping", payloadJSON: "{}"), "ping:{}")
        proxy.deactivate()
        XCTAssertTrue(target.deactivated)
    }

    @MainActor
    func testQuickLaunchIsToolEnabledRequiresInstalledPlugin() {
        let registry = FeaturePluginRegistry.shared
        XCTAssertFalse(registry.isInstalled(OneBoardPluginID.clipboard))
        XCTAssertFalse(QuickLaunchBindings.isToolEnabled("clipboard"))
    }

    @MainActor
    func testPluginSlotMeasuresReminderRowsAtCurrentWidth() {
        final class Lists: ObservableObject {
            @Published var count = 0
        }
        struct Groups: View {
            @ObservedObject var lists: Lists
            var body: some View {
                VStack(spacing: 0) {
                    Text("Header").frame(height: 80)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                        ForEach(0..<lists.count, id: \.self) { _ in Color.blue.frame(height: 28) }
                    }
                }
            }
        }

        let lists = Lists()
        var height: CGFloat = 0
        let host = NSHostingView(rootView: ScrollView {
            ReminderSettingsCard { NSHostingController(rootView: Groups(lists: lists)) }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }.scrollIndicators(.hidden).hideAppKitScrollIndicators())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 720, height: 300),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(NSSize(width: 720, height: 300))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        func check(_ expected: CGFloat, line: UInt = #line) {
            let deadline = Date().addingTimeInterval(1)
            while height != expected && Date() < deadline {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            XCTAssertEqual(height, expected, line: line)
        }
        check(80)
        lists.count = 8
        check(144)
        window.setContentSize(NSSize(width: 340, height: 300))
        check(216)
        lists.count = 0
        check(80)
    }

    @MainActor
    func testPluginSlotHostViewInsideScrollViewLayoutDoesNotCrash() {
        final class HeightBox {
            var height: CGFloat?
        }
        struct TestRepresentable: NSViewControllerRepresentable {
            let box: HeightBox
            @Binding var measuredHeight: CGFloat?

            func makeNSViewController(context: Context) -> PluginSlotContainerController {
                PluginSlotContainerController(
                    makeChild: {
                        NSHostingController(
                            rootView: VStack(alignment: .leading, spacing: 8) {
                                ForEach(0..<8, id: \.self) { index in
                                    Text("Plugin Row \(index)")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(16)
                        )
                    },
                    onHeightMeasured: { height in
                        box.height = height
                        if measuredHeight == nil || abs((measuredHeight ?? 0) - height) > 1 {
                            measuredHeight = height
                        }
                    }
                )
            }

            func updateNSViewController(_ nsViewController: PluginSlotContainerController, context: Context) {}

            func sizeThatFits(
                _ proposal: ProposedViewSize,
                nsViewController: PluginSlotContainerController,
                context: Context
            ) -> CGSize? {
                if let h = proposal.height, h.isFinite, h > 0 {
                    nsViewController.setUnconstrainedHeight(false)
                    return CGSize(width: proposal.width ?? 600, height: h)
                }
                nsViewController.setUnconstrainedHeight(true)
                return CGSize(width: proposal.width ?? 600, height: max(44, measuredHeight ?? 240))
            }
        }

        struct ContainerView: View {
            let box: HeightBox
            @State private var measuredHeight: CGFloat?

            var body: some View {
                ScrollView {
                    VStack(spacing: 12) {
                        PluginSlotHostView(pluginID: "com.test.nonexistent", slot: "test")
                        TestRepresentable(box: box, measuredHeight: $measuredHeight)
                    }
                    .padding(20)
                }
            }
        }

        let box = HeightBox()
        let hostingView = NSHostingView(rootView: ContainerView(box: box))
        hostingView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        hostingView.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertGreaterThan(hostingView.frame.width, 0)
        XCTAssertGreaterThan(box.height ?? 0, 100)
    }

    @MainActor
    func testPluginSlotHostViewFallbackLayoutForInactiveNativePlugin() {
        XCTAssertFalse(InstalledPluginStore.shared.hasActiveNativeRuntime("com.test.nonexistent.native"))

        let embedded = NSHostingView(
            rootView: ScrollView {
                PluginSlotHostView(pluginID: "com.test.nonexistent.native", slot: "settings.test", fillsViewport: false)
                    .padding(16)
            }
        )
        embedded.frame = NSRect(x: 0, y: 0, width: 720, height: 480)
        embedded.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(embedded.frame.width, 0)

        let fullViewport = NSHostingView(
            rootView: PluginSlotHostView(pluginID: "com.test.nonexistent.native", slot: "settings.test", fillsViewport: true)
        )
        fullViewport.frame = NSRect(x: 0, y: 0, width: 720, height: 480)
        fullViewport.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(fullViewport.frame.height, 0)
    }

    @MainActor
    func testPluginVersionComparisonAndAvailableUpdates() throws {
        XCTAssertTrue(InstalledPluginStore.isVersion("1.0.1", newerThan: "1.0.0"))
        XCTAssertTrue(InstalledPluginStore.isVersion("1.10.0", newerThan: "1.2.0"))
        XCTAssertTrue(InstalledPluginStore.isVersion("v1.0.2", newerThan: "1.0.1"))
        XCTAssertTrue(InstalledPluginStore.isVersion("2.0", newerThan: "1.9.9"))
        XCTAssertFalse(InstalledPluginStore.isVersion("1.0.0", newerThan: "1.0.0"))
        XCTAssertFalse(InstalledPluginStore.isVersion("1.0.0", newerThan: "1.0.1"))

        let suiteName = "com.oneboard.tests.updates.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        let store = InstalledPluginStore(
            pluginsRootURL: tempRoot,
            registry: registry,
            userDefaults: defaults,
            devLinksStorageKey: "dev",
            officialPublicKeyBase64: nil
        )

        let itemV1 = OneBoardMarketplaceItem(
            id: "com.oneboard.market.updatable",
            name: "Updatable",
            version: "1.0.0",
            author: "Official",
            summary: "Test plugin",
            category: .developer,
            bundledScript: "oneboard.registerCommand('ping', 'Ping', () => 'v1');"
        )
        _ = try store.installMarketplaceItem(itemV1)
        XCTAssertNil(store.availableUpdate(for: "com.oneboard.market.updatable"))

        let catalog = OneBoardMarketplaceCatalog(
            schemaVersion: 2,
            revoked: [],
            plugins: [
                OneBoardMarketplaceItem(
                    id: "com.oneboard.market.updatable",
                    name: "Updatable",
                    version: "1.0.1",
                    author: "Official",
                    summary: "Test plugin",
                    category: .developer,
                    bundledScript: "oneboard.registerCommand('ping', 'Ping', () => 'v2');"
                )
            ]
        )
        store.applyMarketplaceCatalog(catalog, saveCache: false)
        let update = store.availableUpdate(for: "com.oneboard.market.updatable")
        XCTAssertEqual(update?.installedVersion, "1.0.0")
        XCTAssertEqual(update?.item.version, "1.0.1")
        XCTAssertEqual(store.availableUpdates.map(\.id), ["com.oneboard.market.updatable"])
    }
}
