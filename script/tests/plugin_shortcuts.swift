import AppKit
import OneBoardCore
@testable import OneBoardKit

@main struct ShortcutFixture {
    struct Failure: Error { let message: String }

    @MainActor static func main() async {
        do {
            _ = NSApplication.shared
            try await check()
        } catch {
            print("FAIL", error)
            exit(1)
        }
    }

    @MainActor static func check() async throws {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        precondition(home.lastPathComponent.hasPrefix("shortcut-fixture-"))
        let defaults = UserDefaults(suiteName: "dev.fixture." + home.lastPathComponent)!
        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
        let store = InstalledPluginStore(pluginsRootURL: home.appendingPathComponent("runtime"),
                                         registry: registry, userDefaults: defaults)
        let id = "dev.fixture.native"
        let key = "oneboard.feature:" + id + ":current"
        let binding = QuickLaunchBinding(kind: "tool", target: key, title: "Current")
        defaults.set(try JSONEncoder().encode(["K": binding]), forKey: QuickLaunchBindings.storageKey)
        func catalog() -> QuickLaunchBindings.Catalog {
            QuickLaunchBindings.Catalog(QuickLaunchBindings.resolveFeatures(store.activeFeatureManifests()))
        }
        func install(_ version: String) async throws {
            let archive = home.appendingPathComponent(version + ".zip")
            let bytes = try await Task.detached { try Data(contentsOf: archive) }.value
            let item = OneBoardMarketplaceItem(id: id, name: id, version: version, pluginApiVersion: 2,
                author: "Fixture", summary: "", category: .dailyTools, kind: .nativeBundle,
                sha256: OneBoardPluginSignatureVerifier.sha256Hex(of: bytes))
            _ = try store.installPluginArchive(data: bytes, item: item)
        }
        if CommandLine.arguments.last == "replace" {
            try await install("1.0.0")
            guard let old = catalog().byID[key], old.destination == .action("read"), old.available(in: store)
            else { throw Failure(message: "Missing initial native action") }
            try await install("2.0.0")
            guard store.pendingRestartPluginIDs.contains(id),
                  store.performAction(forPluginID: id, action: "read") == "[]"
            else { throw Failure(message: "Expected the first native image to remain active") }
            guard catalog().byID[key] == nil, catalog().panels[key] == nil, !old.available(in: store),
                  store.featureRuntimeID(id) == nil
            else { throw Failure(message: "Pending upgrade exposed a shortcut to the previous runtime") }
            print("PASS pending restart blocks both versions of the shortcut, preserving native UI")
        } else {
            store.bootstrapOnly(pluginIDs: [id])
            guard let current = catalog().byID[key], current.destination == .action("readV2"),
                  current.available(in: store), catalog().panels[key]?.destination == current.destination
            else { throw Failure(message: "Missing upgraded action on cold start") }
            print("PASS restart resolves the same binding to version 2")
        }
        guard QuickLaunchBindings.load(defaults: defaults)["K"]?.target == key
        else { throw Failure(message: "Binding was removed") }
    }
}
