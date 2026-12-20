import Foundation
import OneBoardCore
import Testing
@testable import OneBoardKit

@Suite("双渠道隔离")
struct ChannelPolicyTests {
    @Test func processPolicy() {
        let result = ProcessRunner.run(executablePath: "/usr/bin/true")
        #if ONEBOARD_MAC_APP_STORE
        #expect(result.exitCode == 126)
        #else
        #expect(result.exitCode == 0)
        #endif
    }

    @Test @MainActor func pluginBoundary() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let external = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = FeaturePluginRegistry(userDefaults: defaults)
        let store = InstalledPluginStore(pluginsRootURL: external, registry: registry, userDefaults: defaults)
        #if ONEBOARD_MAC_APP_STORE
        #expect(store.pluginsRootURL.path.hasSuffix("/Contents/PlugIns"))
        #expect(store.marketplaceSources.isEmpty)
        #expect(!registry.isEnabled(OneBoardPluginID.clipboard))
        #expect(!registry.isEnabled(OneBoardPluginID.todo))
        #expect(!registry.isEnabled(OneBoardPluginID.localIntelligence))
        #expect(registry.enable(OneBoardPluginID.todo))
        let restored = FeaturePluginRegistry(userDefaults: defaults)
        #expect(restored.isEnabled(OneBoardPluginID.todo))
        #expect(!restored.isEnabled(OneBoardPluginID.clipboard))
        #expect(!restored.isEnabled(OneBoardPluginID.localIntelligence))
        #expect(throws: CocoaError(.featureUnsupported)) { try store.linkDeveloperPlugin(at: external) }
        #expect(throws: CocoaError(.featureUnsupported)) { try store.installLocalPlugin(from: external) }
        #else
        #expect(store.pluginsRootURL == external)
        #expect(!store.marketplaceSources.isEmpty)
        #endif
    }

    #if ONEBOARD_MAC_APP_STORE
    @Test @MainActor func restrictedOperations() throws {
        let manifest = OneBoardPluginManifest(id: "test.helper", name: "Fixture", version: "1.0.0",
                                              kind: .helper, entry: "fixture")
        let helper = HostManagedHelperRuntime(manifest: manifest, executableURL: URL(fileURLWithPath: "/usr/bin/true"))
        #expect(throws: CocoaError(.featureUnsupported)) { try helper.start() }
        #expect(!helper.isRunning)
        let js = JSPluginRuntime(manifest: manifest)
        #expect(throws: CocoaError(.featureUnsupported)) { try js.loadScript("1 + 1") }
        let native = OneBoardPluginManifest(id: "test.external", name: "Fixture", version: "1.0.0",
                                            kind: .nativeBundle, entry: "External.bundle")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("External.bundle")
        let runtime = NativeBundlePluginRuntime(manifest: native, bundleURL: url)
        #expect(throws: CocoaError(.fileReadNoPermission)) { try runtime.activate() }
        #expect(throws: CocoaError(.fileReadNoPermission)) { try runtime.activate(verifySignature: false) }
        let gateway = PluginGatewayHelperStatusProvider()
        #expect(!gateway.isHelperInstalled())
        #expect(throws: CocoaError(.featureUnsupported)) { try gateway.installHelper() }
        #expect(throws: CocoaError(.featureUnsupported)) { try gateway.uninstallHelper() }
        #expect(!PermissionManager.shared.hasAccessibilityPermission)
        #expect(!FinderMenuController.showsHidden)
        #expect(SelectedTextReader.accessibilitySelection(pid: -1) == nil)
        #expect(PermissionManager.shared.checkScreenRecordingFromTCCIfReadable() == nil)
        #expect(PermissionManager.shared.checkAppManagementPermission() == nil)
    }
    #endif

    @Test @MainActor func screenshotHotKeys() {
        #expect(QuickLaunchBindings.validScreenshotKeys(["Space", "L", "Space", "invalid"]) == ["Space", "L"])
        #expect(QuickLaunchBindings.validScreenshotKeys([]).isEmpty)
    }

    @Test @MainActor func shortcutOwnership() {
        let capture = QuickLaunchBinding(kind: "tool", target: "screenshot")
        let launcher = QuickLaunchBinding(kind: "tool", target: "commandPalette")
        let keys = QuickLaunchBindings.assign(capture, to: "C", in: ["A": capture, "Space": launcher])
        #expect(keys["A"] == nil)
        #expect(keys["Space"]?.target == "commandPalette")
        func registers(_ key: String, enabled: Bool = true, spotlight: Bool = false) -> Bool {
            QuickLaunchBindings.shouldRegister(key, binding: keys[key], replaceSpotlight: spotlight) { _ in enabled }
        }
        #expect(registers("C"))
        #expect(!registers("A"))
        #expect(!registers("C", enabled: false))
        #expect(registers("Space"))
        #expect(!registers("Space", spotlight: true))
        #if ONEBOARD_MAC_APP_STORE
        #expect(BasicInteractionRuntime.role == nil)
        #endif
    }

    @Test func officialManifestCompatibility() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let info = try Data(contentsOf: root.appendingPathComponent("OneBoard/Resources/Info.plist"))
        let values = try #require(PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any])
        let version = try #require(values["CFBundleShortVersionString"] as? String)
        let modules = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Plugins"),
            includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("com.oneboard.plugin.") }
        #expect(!modules.isEmpty)
        for directory in modules {
            let data = try Data(contentsOf: directory.appendingPathComponent("manifest.json"))
            let manifest = try JSONDecoder().decode(OneBoardPluginManifest.self, from: data)
            try OneBoardPluginManifestValidator.validate(manifest, currentHostVersion: version)
            #expect(manifest.id == directory.lastPathComponent)
        }
    }

    @Test func storageRoots() {
        #if ONEBOARD_MAC_APP_STORE
        #expect(AppStoragePaths.applicationSupportRoot.lastPathComponent == "OneBoardStore")
        #expect(Constants.appGroupIdentifier != "group.com.oneboard.mac")
        #expect(!AppStoragePaths.widgetsGroupID.contains("com.oneboard.mac"))
        #else
        #expect(AppStoragePaths.applicationSupportRoot.lastPathComponent == "OneBoard")
        #expect(Constants.appGroupIdentifier == "group.com.oneboard.mac")
        #expect(AppStoragePaths.widgetsGroupID == "2P7R7KYFWG.com.oneboard.mac.widgets")
        #endif
    }
}
