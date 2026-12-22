import XCTest
@testable import OneBoardCore

@MainActor
final class PluginAliasTests: XCTestCase {
    private typealias ID = OneBoardPluginID
    private let aliases = [
        ID.ocr: ID.screenshot, ID.translation: ID.screenshot, ID.screenRecording: ID.screenshot,
        ID.aiAccounts: ID.aiHub, ID.aiModels: ID.aiHub, ID.screenMemoryClipboard: ID.screenMemory,
    ]

    private func isolated(_ body: (UserDefaults, FeaturePluginRegistry) -> Void) {
        let suite = "dev.fixture.alias." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "off")
        body(defaults, registry)
    }

    func testAliasLifecycleAndRestart() async {
        for (old, current) in aliases {
            isolated { defaults, registry in
                var stopped = 0
                var started = 0
                let provider = OneBoardPluginDescriptor(id: current, displayName: "Provider")
                registry.registerDescriptor(provider, onEnable: { started += 1 }, onDisable: { stopped += 1 })
                registry.startEnabledPlugins()
                XCTAssertTrue(registry.isActive(old))
                XCTAssertTrue(registry.disable(old))
                XCTAssertTrue(registry.disable(old))
                XCTAssertFalse(registry.isActive(current), old)
                XCTAssertFalse(registry.isActive(old))
                XCTAssertEqual(stopped, 1)
                XCTAssertEqual(defaults.stringArray(forKey: "off"), [current])
                let next = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "off")
                next.registerDescriptor(provider)
                XCTAssertFalse(next.isEnabled(old))
                XCTAssertTrue(registry.enable(old))
                XCTAssertTrue(registry.isActive(current))
                XCTAssertEqual(started, 2)
                XCTAssertEqual(defaults.stringArray(forKey: "off"), [])
            }
        }
    }

    func testDependencyUsesRegisteredOwnerAndKeepsSeparateLegacyBundle() async {
        for (old, current) in aliases {
            isolated { _, registry in
                let client = "dev.fixture.legacy"
                registry.registerDescriptor(.init(id: current, displayName: "Provider"))
                registry.registerDescriptor(.init(id: client, displayName: "Client", requiredPluginIDs: [old, current]))
                XCTAssertEqual(registry.disableWithDependents(old), [client, current])
                XCTAssertEqual(registry.missingOrDisabledDependencies(for: client).map(\.id), [current])
                XCTAssertEqual(registry.enableWithDependencies(client), [current, client])
                XCTAssertTrue(registry.isActive(old))
                // 记忆剪贴板是存储键别名，旧合体包由本地知识库的录屏权限判定。
                guard old != ID.screenMemoryClipboard else { return }
                registry.registerDescriptor(.init(id: old, displayName: "Separate legacy plugin"))
                XCTAssertEqual(registry.descriptor(for: old)?.id, old)
                XCTAssertTrue(registry.disable(old))
                XCTAssertTrue(registry.isActive(current))
                XCTAssertFalse(registry.isActive(old))
                XCTAssertEqual(registry.missingOrDisabledDependencies(for: client).map(\.id), [old])
            }
        }
    }

    func testSnapshotPresetAndRawInstallIdentity() async {
        for (old, current) in aliases {
            isolated { _, registry in
                registry.registerDescriptor(.init(id: current, displayName: "Provider"))
                registry.applyStateSnapshot(.init(installedPluginIDs: [old], disabledPluginIDs: [old]))
                XCTAssertTrue(registry.isInstalled(current))
                XCTAssertFalse(registry.isActive(current))
                XCTAssertTrue(registry.isPackageEnabled(old))
                XCTAssertEqual(registry.applyPresetPack(.init(id: "fixture", title: "", summary: "",
                    systemImage: "", pluginIDs: [old, old])), [current])
                XCTAssertTrue(registry.isActive(current))
                registry.applyStateSnapshot(.init(installedPluginIDs: [current, old], disabledPluginIDs: [old]))
                XCTAssertTrue(registry.isActive(current))
                XCTAssertEqual(registry.uninstallBuiltinWithDependents(old), [])
                XCTAssertTrue(registry.isActive(current))
            }
        }
    }

    func testCombinedMemoryFallbackEndsAtSplit() async {
        isolated { _, registry in
            let combined = OneBoardPluginDescriptor(id: ID.localIntelligence, displayName: "Combined",
                systemPermissions: [.init(kind: .screenRecording, isRequired: true)])
            registry.registerDescriptor(combined)
            XCTAssertEqual(registry.descriptor(for: ID.screenMemoryClipboard)?.id, ID.localIntelligence)
            registry.registerDescriptor(.init(id: ID.localIntelligence, displayName: "Knowledge"), replacingExternal: true)
            XCTAssertFalse(registry.isActive(ID.screenMemoryClipboard))
            XCTAssertFalse(registry.isInstalled(ID.screenMemory))
            registry.registerDescriptor(.init(id: ID.screenMemory, displayName: "Memory"))
            registry.disable(ID.screenMemoryClipboard)
            XCTAssertTrue(registry.isActive(ID.localIntelligence))
            XCTAssertFalse(registry.isActive(ID.screenMemory))
        }
    }
}
