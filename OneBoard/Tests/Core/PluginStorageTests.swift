import XCTest
@testable import OneBoardCore

@MainActor
final class PluginStorageTests: XCTestCase {
    func testLegacyKeysAreAttributedBeforeRunningScripts() async throws {
        let suite = "dev.fixture.storage." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: prefs, storageKey: "off")
        let store = InstalledPluginStore(pluginsRootURL: root, registry: registry, userDefaults: prefs)
        let parent = "dev.fixture.demo", child = parent + ".plus"
        for id in [parent, child] {
            try store.createSampleDeveloperPlugin(in: root, pluginID: id)
            prefs.set("4", forKey: "oneboard.plugin.kv.\(id).runs")
            prefs.set(id, forKey: "oneboard.plugin.\(id).config.view.style")
        }
        let dotted = "oneboard.plugin.kv.\(parent).document.page"
        prefs.set("9", forKey: dotted)
        prefs.set("keep", forKey: "oneboard.plugin.kv.dev.other.fixture.document.page")
        prefs.set([child], forKey: "off")
        let afterRestart = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: prefs, storageKey: "off")
        let restored = InstalledPluginStore(pluginsRootURL: root, registry: afterRestart, userDefaults: prefs)
        restored.bootstrap()
        XCTAssertFalse(restored.canRunFeature(child))
        XCTAssertEqual(restored.readJSPluginConfig(pluginID: parent, key: "view.style"), parent)
        XCTAssertEqual(restored.readJSPluginConfig(pluginID: child, key: "view.style"), child)
        let storage = JSPluginRuntime.Storage(parent, configuration: false)
        XCTAssertFalse(storage.owns("oneboard.plugin.kv.\(child).runs"))
        XCTAssertNil(prefs.string(forKey: storage.key("plus.runs")))
        XCTAssertEqual(prefs.string(forKey: storage.key("document.page")), "9")
        XCTAssertNil(prefs.string(forKey: dotted))
        try restored.uninstallPlugin(id: parent)
        XCTAssertNil(prefs.string(forKey: storage.key("document.page")))
        XCTAssertNil(restored.readJSPluginConfig(pluginID: parent, key: "view.style"))
        XCTAssertEqual(restored.readJSPluginConfig(pluginID: child, key: "view.style"), child)
        XCTAssertEqual(prefs.string(forKey: "oneboard.plugin.kv.dev.other.fixture.document.page"), "keep")
        afterRestart.enable(child)
        let value = try await restored.invokeCommandAsync(pluginID: child, commandID: "greet")
        XCTAssertEqual(value, "Hello, OneBoard (#5)")
    }

    func testAmbiguousOldNamesNeverOverwriteNewValues() {
        let suite = "dev.fixture.storage." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        let a = "dev.fixture.demo.config", b = "kv.dev.fixture.demo"
        let kv = JSPluginRuntime.Storage(a, configuration: false)
        let config = JSPluginRuntime.Storage(b, configuration: true)
        let old = kv.legacy + "file"
        XCTAssertEqual(kv.legacy, config.legacy)
        prefs.set("legacy", forKey: old)
        prefs.set("first", forKey: kv.key("file"))
        prefs.set("second", forKey: config.key("file"))
        JSPluginRuntime.migrateLegacyStorage(for: [a, b], userDefaults: prefs)
        JSPluginRuntime.migrateLegacyStorage(for: [a], userDefaults: prefs)
        XCTAssertEqual(prefs.string(forKey: old), "legacy")
        XCTAssertEqual(prefs.string(forKey: config.key("file")), "second")
        XCTAssertEqual(prefs.string(forKey: kv.key("file")), "first")
        JSPluginRuntime.clearKVStorage(for: b, userDefaults: prefs)
        XCTAssertNil(prefs.string(forKey: config.key("file")))
        XCTAssertEqual(prefs.string(forKey: kv.key("file")), "first")
        XCTAssertEqual(prefs.string(forKey: old), "legacy")
    }
}
