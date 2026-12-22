import AppKit
import CryptoKit
import Foundation
@testable import OneBoardCore
@testable import OneBoardKit

private final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var values = [String: [String]]()
    private var commits = 0
    var readOnly: Bool { lock.withLock { commits == 0 } }
    func rejectWrite() -> Bool { lock.withLock { commits += 1 }; return false }
    func append(_ key: String, _ value: String) {
        lock.withLock {
            precondition(values.count < 20 && (values[key]?.count ?? 0) < 2)
            values[key, default: []].append(value)
        }
    }
    subscript(_ key: String) -> [String] { lock.withLock { values[key] ?? [] } }
    func wait(_ key: String) async throws {
        for _ in 0..<200 {
            if !self[key].isEmpty { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw Failure("NO_REPLY")
    }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["sdk_native": native, "sdk_trust": trust, "lifecycle": lifecycle,
                                                "sdk_package": package, "sdk_rollback": rollback]
    private static let sample = "dev.example.text-size"
    private nonisolated static let payload = #"{"text":"灯💡"}"#
    private static let expected = #"{"characters":2,"utf8Bytes":7}"#

    private static func checkHost(_ c: Checks) throws {
        try c.require(OneBoardNativeCodeSignatureVerifier.currentHostTeamID()?.isEmpty == false, "signed_host")
    }

    private static func plugin(_ c: Checks, _ name: String, changes: [String: Any] = [:]) throws -> NativeBundlePluginRuntime {
        let root = c.home.appendingPathComponent(name)
        let path = root.appendingPathComponent("manifest.json")
        let original = try Data(contentsOf: path)
        defer { if !changes.isEmpty { try? original.write(to: path, options: .atomic) } }
        if !changes.isEmpty {
            var object = try JSONSerialization.jsonObject(with: original) as! [String: Any]
            object.merge(changes) { _, value in value }
            try JSONSerialization.data(withJSONObject: object).write(to: path, options: .atomic)
        }
        let manifest = try OneBoardPluginManifestValidator.loadAndValidate(from: root)
        let runtime = NativeBundlePluginRuntime(manifest: manifest,
            bundleURL: root.appendingPathComponent(manifest.entry), stagingDirectory: c.home)
        try runtime.activate()
        return runtime
    }

    private static func request(action: String = "example.text_size", version: Int = 1,
                                arguments: String = payload) -> String {
        let id = UUID().uuidString
        let digest = String(repeating: "0", count: 64)
        return #"{"actionID":"\#(action)","arguments":\#(arguments),"contractVersion":\#(version),"subject":"\#(id)","domain":"\#(id)","digest":"\#(digest)"}"#
    }

    private static func native(_ c: Checks) async throws {
        try checkHost(c)
        let runtime = try plugin(c, "example")
        defer { runtime.unload() }
        try c.require(runtime.isActive && runtime.hasSignedAutomationEntry, "signed_entry")
        try c.require(runtime.performAction("measure", payloadJSON: payload) == expected &&
                      runtime.performAction("measure", payloadJSON: nil) == nil, "native_legacy")
        let replies = Answers()
        func call(_ id: String, _ data: String, name: String? = nil) -> Bool {
            runtime.performAutomation(id, requestJSON: data, beginCommit: { replies.rejectWrite() },
                                      completion: { replies.append(name ?? id, $0) })
        }
        for (index, data) in [request(action: "todo.create"), request(version: 2), request(arguments: "{}"),
                              request(arguments: #"{"text":"a","fault":true}"#),
                              request(arguments: #"{"text":"\#(String(repeating: "a", count: 4097))"}"#)].enumerated() {
            let name = "bad\(index)"
            try c.require(call(name, data), "native_reached")
            try await replies.wait(name)
            try c.require(replies[name] == [#"{"error":"INVALID_INPUT"}"#], "native_invalid")
        }
        // All four submissions occur in the same main actor turn, before any worker can run.
        try c.require(call("first", request()) && call("second", request()) &&
                      call("first", request(), name: "duplicate") && call("third", request()), "native_submit")
        runtime.cancelAutomation("second")
        try await replies.wait("first")
        try await replies.wait("second")
        let busy = [#"{"error":"BUSY"}"#]
        let cancelled = [#"{"error":"CANCELLED"}"#]
        let success = [#"{"result":\#(expected)}"#]
        try c.require(replies["first"] == success && replies.readOnly, "native_optional")
        try c.require(replies["second"] == cancelled, "native_cancel")
        try c.require(replies["duplicate"] == busy && replies["third"] == busy, "native_queue")
        try c.require(call("stop", request()), "native_slot_released")
        runtime.deactivate()
        try await replies.wait("stop")
        try c.require(replies["stop"] == cancelled && !call("late", request()) &&
                      runtime.performAction("measure", payloadJSON: payload) == nil && replies["late"].isEmpty, "native_stop")
        try runtime.activate()
        try c.require(call("again", request()), "native_restart")
        try await replies.wait("again")
        try c.require(replies["again"] == success && replies.readOnly && replies["first"] == success, "native_once")
    }

    private static func trust(_ c: Checks) async throws {
        try checkHost(c)
        for (name, label) in [("damaged", "bad_signature"), ("unsigned", "adhoc_rejected"), ("example", "team_mismatch")] {
            var rejected = false
            let changes = name == "example" ? ["expectedTeamID": "INVALID"] : [:]
            do { _ = try plugin(c, name, changes: changes) }
            catch OneBoardPluginValidationError.codeSignatureInvalid { rejected = true }
            try c.require(rejected && NSClassFromString("ExampleTextSizeEntry") == nil, label)
        }
        let old = try plugin(c, "legacy")
        defer { old.unload() }
        try c.require(old.isActive && old.performAction("probe", payloadJSON: nil) != nil, "legacy_compatible")
        try c.require(!old.hasSignedAutomationEntry &&
                      !old.performAutomation("no", requestJSON: request(), beginCommit: { false },
                                             completion: { _ in fatalError("LEGACY_CALL") }), "legacy_no_opt_in")
        var keepAlive = [NativeBundlePluginRuntime]()
        for change: [String: Any] in [
            ["automation": NSNull()], ["automation": ["actions": "bad"]],
            ["automation": ["contractVersion": 7, "actions": ["example.text_size"]]],
            ["automation": ["contractVersion": 1, "actions": ["todo.create"]]],
            ["automation": ["contractVersion": 1, "actions": ["example.text_size", "example.text_size"]]],
            ["version": "1.0.1"]
        ] {
            let other = try plugin(c, "example", changes: change)
            keepAlive.append(other)
            try c.require(!other.hasSignedAutomationEntry &&
                          other.performAction("measure", payloadJSON: payload) == expected, "declaration_mismatch")
        }
        for other in keepAlive { other.deactivate() }
    }

    private static func lifecycle(_ c: Checks) async throws {
        try checkHost(c)
        let contract = try await AutomationContract.load()
        try c.require(contract.tools.count == 44 && !contract.tools.contains { $0.descriptor.providerId == sample },
                      "real_catalog")
        let prefs = UserDefaults(suiteName: "dev.fixture." + UUID().uuidString)!
        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: prefs, storageKey: "disabled")
        let store = InstalledPluginStore(pluginsRootURL: c.home.appendingPathComponent("plugins"),
                                         registry: registry, userDefaults: prefs)
        store.stagingDirectory = c.home.appendingPathComponent("tmp")
        defer { store.shutdownAllHelpers() }
        let link = try store.linkDeveloperPlugin(at: c.home.appendingPathComponent("example"))
        try c.require(link.isDeveloperLink && link.lastError == nil &&
                      store.performAction(forPluginID: sample, action: "measure", payloadJSON: payload) == expected &&
                      store.automationProvider(sample) == nil, "unapproved_hidden")
        let id = "dev.example.fixture", other = "dev.example.fixture.plus"
        let source = c.home.appendingPathComponent("src")
        let local = try store.createSampleDeveloperPlugin(in: source, pluginID: id)
        let adjacent = try store.createSampleDeveloperPlugin(in: source, pluginID: other)
        let extra = """

        oneboard.registerCommand("permission", "Check", function() {
            try { oneboard.clipboard.read(); } catch(error) { return error.message; }
            return "unexpected";
        });
        oneboard.registerCommand("scope", "Scope", function() {
            if (oneboard.kv.get("plus.runs")) return "collision";
            oneboard.kv.set("plus.runs", "local");
            return oneboard.kv.get("plus.runs") + ":" + oneboard.config.get("view.size");
        });
        """
        let script = local.appendingPathComponent("main.js")
        let body = try String(contentsOf: script, encoding: .utf8)
        try (body + extra).write(to: script, atomically: true, encoding: .utf8)
        let first = try await store.installLocalPluginAsync(from: local)
        let second = try await store.installLocalPluginAsync(from: adjacent)
        let epoch = store.featureRuntimeID(id)
        let interrupted = Task { @MainActor in
            try await store.installLocalPluginAsync(from: local)
        }
        interrupted.cancel()
        var stoppedEarly = false
        do { _ = try await interrupted.value }
        catch is CancellationError { stoppedEarly = true }
        let files = try FileManager.default.contentsOfDirectory(atPath: first.directoryURL.deletingLastPathComponent().path)
        try c.require(stoppedEarly && store.featureRuntimeID(id) == epoch &&
                      !files.contains(where: { $0.hasPrefix(".install-") }), "local_cancel")
        try c.require(first.id == id && second.id == other && first.lastError == nil && second.lastError == nil &&
                      epoch != nil && store.canRunFeature(id, command: "greet") &&
                      !store.canRunFeature(id, command: "unknown") && store.automationProvider(id) == nil, "js_installed")
        func greet(_ scriptID: String) async throws -> String {
            try await store.invokeCommandAsync(pluginID: scriptID, commandID: "greet", input: "Test")
        }
        let greeting = try await greet(id)
        let neighbour = try await greet(other)
        try c.require(greeting == "Hello, Test (#1)" && neighbour == greeting, "js_runtime")
        let refusal = try await store.invokeCommandAsync(pluginID: id, commandID: "permission")
        try c.require(refusal == "Permission denied: clipboard.read", "js_permission")
        store.writeJSPluginConfig(pluginID: id, key: "view.size", value: "small")
        store.writeJSPluginConfig(pluginID: other, key: "view.size", value: "large")
        let scoped = try await store.invokeCommandAsync(pluginID: id, commandID: "scope")
        try c.require(scoped == "local:small" && store.readJSPluginConfig(pluginID: other, key: "view.size") == "large",
                      "js_config")
        var conflict = false
        do { _ = try store.linkDeveloperPlugin(at: local) }
        catch OneBoardPluginValidationError.sourceConflict { conflict = true }
        try c.require(conflict && store.featureRuntimeID(id) == epoch, "source_conflict")
        let installedManifest = first.directoryURL.appendingPathComponent("manifest.json")
        let original = try Data(contentsOf: installedManifest)
        for (field, value) in [("id", other), ("minHostVersion", "999.0.0")] {
            var invalid = try JSONSerialization.jsonObject(with: original) as! [String: Any]
            invalid[field] = value
            try JSONSerialization.data(withJSONObject: invalid).write(to: installedManifest, options: .atomic)
            var rejected = false
            do { _ = try store.reloadPlugin(id: id) }
            catch OneBoardPluginValidationError.sourceConflict where field == "id" { rejected = true }
            catch OneBoardPluginValidationError.unsupportedHostVersion where field == "minHostVersion" { rejected = true }
            try original.write(to: installedManifest, options: .atomic)
            try c.require(rejected && store.featureRuntimeID(id) == epoch, "reload_preserved")
        }
        let broker = try AutomationBroker(store: store, contract: contract, resources: ResourceManager())
        let grant = AutomationGrant(subject: UUID(), domain: UUID(), providers: [sample, id, other],
                                    scopes: Set(contract.tools.map(\.descriptor.scope)).union(["example.text_size"]),
                                    expiresAt: ProcessInfo.processInfo.systemUptime + 120)
        let connection = try broker.connect(grant: grant)
        let list = try JSONSerialization.jsonObject(with: broker.list(connection)) as? [String: Any]
        let names = (list?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        try c.require(names.contains("oneboard_plugin_list") &&
                      !names.contains { $0.contains("example") || $0.contains("text_size") },
                      "catalog_restricted")
        for name in ["example.text_size", "oneboard_example_text_size", "fixture_sdk_native",
                     "oneboard_json_format", "greet"] {
            var denied = false
            do { try broker.submit(connection, name: name, arguments: Data("{}".utf8)) { _ in fatalError("UNEXPECTED_CALL") } }
            catch let failure as AutomationFailure where failure.code == .denied { denied = true }
            try c.require(denied, "unknown_rejected")
        }
        func page(_ cursor: String? = nil) async throws -> ([[String: Any]], String?) {
            var args: [String: Any] = ["limit": 1]
            if let cursor { args["cursor"] = cursor }
            let input = try JSONSerialization.data(withJSONObject: args)
            let data: Data = try await withCheckedThrowingContinuation { callback in
                do {
                    try broker.submit(connection, name: "oneboard_plugin_list", arguments: input) {
                        callback.resume(with: $0.mapError { $0 as Error })
                    }
                } catch { callback.resume(throwing: error) }
            }
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let rows = object?["plugins"] as? [[String: Any]], rows.count <= 1,
                  rows.allSatisfy({ Set($0.keys) == ["id", "version", "enabled"] }) else { throw Failure("BAD_LIST") }
            return (rows, object?["nextCursor"] as? String)
        }
        let (firstPage, cursor) = try await page()
        let (secondPage, last) = try await page(cursor)
        try c.require(cursor != nil && last == nil && firstPage.first?["id"] as? String == id &&
                      secondPage.first?["id"] as? String == other && firstPage.first?["version"] as? String == "0.1.0" &&
                      firstPage.first?["enabled"] as? Bool == true, "authorized_list")
        registry.disable(id)
        var stale = false, stopped = false
        do { _ = try await page(cursor) } catch let failure as AutomationFailure where failure.code == .invalidInput { stale = true }
        do { _ = try await greet(id) } catch OneBoardPluginValidationError.commandNotFound { stopped = true }
        let disabled = try await page().0.first
        try c.require(stale && stopped && store.featureRuntimeID(id) == nil &&
                      disabled?["enabled"] as? Bool == false && store.canRunFeature(other), "disabled")
        registry.enable(id)
        let current = store.featureRuntimeID(id)
        let again = try await greet(id)
        try c.require(current != nil && current != epoch && again == "Hello, Test (#2)", "resumed")
        let replacement = try store.reloadPlugin(id: id)
        let afterReload = try await greet(id)
        try c.require(replacement.lastError == nil && current != store.featureRuntimeID(id) &&
                      afterReload == "Hello, Test (#3)", "reloaded")
        try store.uninstallPlugin(id: sample)
        try c.require(!store.isInstalled(sample) && FileManager.default.fileExists(atPath: link.directoryURL.path)
                      && store.performAction(forPluginID: sample, action: "measure", payloadJSON: payload) == nil,
                      "unlinked")
        try store.uninstallPlugin(id: id)
        let remaining = try await page()
        try c.require(!store.isInstalled(id) && !FileManager.default.fileExists(atPath: first.directoryURL.path) &&
                      !registry.registeredPluginIDs.contains(id) && remaining.0.first?["id"] as? String == other &&
                      remaining.1 == nil, "uninstalled")
        let continued = try await greet(other)
        try c.require(continued == "Hello, Test (#2)" &&
                      store.readJSPluginConfig(pluginID: other, key: "view.size") == "large" &&
                      store.readJSPluginConfig(pluginID: id, key: "view.size") == nil, "neighbour_untouched")
        try store.installLocalPlugin(from: local)
        let fresh = try await greet(id)
        try c.require(fresh == greeting && store.canRunFeature(other), "fresh_install")
        store.bootstrap(safeMode: true)
        var locked = false
        do { _ = try broker.connect(grant: grant) } catch let failure as AutomationFailure where failure.code == .denied { locked = true }
        try c.require(locked && !store.canRunFeature(other) && broker.connectionCount == 0 &&
                      broker.activeCount == 0 && broker.pendingCount == 0 && (try? broker.list(connection)) == nil,
                      "safe_mode")
    }
    @MainActor private final class Packages {
        let key = Curve25519.Signing.PrivateKey()
        let prefs = UserDefaults(suiteName: "dev.fixture." + UUID().uuidString)!
        let folder: URL
        let registry: FeaturePluginRegistry
        let store: InstalledPluginStore
        let original, upgrade: Data

        init(_ c: Checks, disabled: Bool = false) throws {
            folder = c.home.appendingPathComponent("plugins")
            if disabled { prefs.set([sample], forKey: "disabled") }
            registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: prefs, storageKey: "disabled")
            store = InstalledPluginStore(pluginsRootURL: folder, registry: registry, userDefaults: prefs,
                                         officialPublicKeyBase64: key.publicKey.rawRepresentation.base64EncodedString())
            store.stagingDirectory = c.home.appendingPathComponent("tmp")
            let url = Bundle.main.resourceURL!
            original = try Data(contentsOf: url.appendingPathComponent("example.zip"))
            upgrade = try Data(contentsOf: url.appendingPathComponent("upgrade.zip"))
        }

        @discardableResult
        func install(_ data: Data, version: String, id: String = "dev.example.text-size",
                     kind: OneBoardPluginKind = .nativeBundle, badHash: Bool = false,
                     badSignature: Bool = false, expectedTeam: String? = nil) throws -> InstalledPluginRecord {
            let hash = OneBoardPluginSignatureVerifier.sha256Hex(of: badHash ? Data() : data)
            let signature = try key.signature(for: badSignature ? Data() : data).base64EncodedString()
            let item = OneBoardMarketplaceItem(id: id, name: "Text Size", version: version,
                                               pluginApiVersion: 2, author: "Example", summary: "",
                                               category: .developer, kind: kind, sha256: hash,
                                               signature: signature, expectedTeamID: expectedTeam)
            return try store.installPluginArchive(data: data, item: item)
        }

        func installedVersion() throws -> String {
            try OneBoardPluginManifestValidator.loadAndValidate(from: folder.appendingPathComponent(sample)).version
        }

        var responds: Bool {
            store.performAction(forPluginID: sample, action: "measure", payloadJSON: payload) == expected
        }
    }

    private static func package(_ c: Checks) async throws {
        try checkHost(c)
        let packages = try Packages(c)
        let store = packages.store
        defer { store.shutdownAllHelpers() }
        let v1 = try packages.install(packages.original, version: "1.0.0")
        let initial = store.featureRuntimeID(sample)
        try c.require(v1.lastError == nil && v1.manifest.version == "1.0.0" && initial != nil &&
                      packages.responds, "archive_install")
        let upgrade = packages.upgrade
        for field in ["hash", "signature", "id", "kind", "team", "version"] {
            var refused = false
            do {
                try packages.install(upgrade, version: field == "version" ? "8.0.0" : "1.1.0",
                                     id: field == "id" ? "dev.fixture.other" : sample,
                                     kind: field == "kind" ? .js : .nativeBundle, badHash: field == "hash",
                                     badSignature: field == "signature", expectedTeam: field == "team" ? "OTHER" : nil)
            }
            catch OneBoardPluginValidationError.checksumMismatch where field == "hash" { refused = true }
            catch OneBoardPluginValidationError.invalidSignature where field == "signature" { refused = true }
            catch OneBoardPluginValidationError.codeSignatureInvalid where field == "team" { refused = true }
            catch OneBoardPluginValidationError.sourceConflict where ["id", "kind", "version"].contains(field) {
                refused = true
            }
            let disk = try packages.installedVersion()
            try c.require(refused && disk == "1.0.0" && store.featureRuntimeID(sample) == initial &&
                          store.installedPlugins.count == 1 && packages.responds &&
                          store.pendingRestartPluginIDs.isEmpty, "preserve_" + field)
        }
        try c.require(store.automationProvider(sample) == nil, "no_automatic_grant")
        let v2 = try packages.install(upgrade, version: "1.1.0")
        let disk = try packages.installedVersion()
        try c.require(v2.manifest.version == "1.1.0" && disk == "1.1.0" &&
                      store.pendingRestartPluginIDs.contains(sample) && store.featureRuntimeID(sample) == nil &&
                      store.automationProvider(sample) == nil && packages.responds, "pending_restart")
        store.applyMarketplaceCatalog(.init(schemaVersion: 2, revoked: [sample], plugins: []), saveCache: false)
        var revoked = false
        do { try packages.install(upgrade, version: "1.1.0") }
        catch OneBoardPluginValidationError.revokedPlugin { revoked = true }
        try c.require(revoked && !packages.responds && !packages.registry.isActive(sample), "archive_revoked")
        try store.uninstallPlugin(id: sample)
        try c.require(!store.isInstalled(sample) && !store.pendingRestartPluginIDs.contains(sample) &&
                      !FileManager.default.fileExists(atPath: v2.directoryURL.path), "remove_pending")
    }

    private static func rollback(_ c: Checks) async throws {
        try checkHost(c)
        let packages = try Packages(c, disabled: true)
        let store = packages.store
        defer { store.shutdownAllHelpers() }
        let v2 = try packages.install(packages.upgrade, version: "1.1.0")
        try c.require(v2.manifest.version == "1.1.0" && !store.canRunFeature(sample) &&
                      !packages.responds && NSClassFromString("ExampleTextSizeEntry") == nil, "disabled_install")
        let v1 = try packages.install(packages.original, version: "1.0.0")
        let disk = try packages.installedVersion()
        try c.require(disk == "1.0.0" && v1.manifest.version == disk && !store.canRunFeature(sample) &&
                      !packages.responds && store.pendingRestartPluginIDs.isEmpty, "rollback_version")
        let registry = FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: packages.prefs, storageKey: "disabled")
        let restarted = InstalledPluginStore(pluginsRootURL: packages.folder, registry: registry, userDefaults: packages.prefs)
        restarted.stagingDirectory = store.stagingDirectory
        restarted.bootstrap()
        defer { restarted.shutdownAllHelpers() }
        try c.require(restarted.isInstalled(sample) && !restarted.canRunFeature(sample), "rollback_disabled")
        registry.enable(sample)
        try c.require(restarted.canRunFeature(sample) &&
                      restarted.performAction(forPluginID: sample, action: "measure", payloadJSON: payload) == expected &&
                      restarted.automationProvider(sample) == nil, "rollback_ui")
        let source = c.home.appendingPathComponent("example")
        let developer = InstalledPluginStore(pluginsRootURL: c.home.appendingPathComponent("local"),
            registry: FeaturePluginRegistry(eventBus: DomainEventBus(), userDefaults: packages.prefs, storageKey: "stopped"),
            userDefaults: packages.prefs)
        developer.stagingDirectory = store.stagingDirectory
        defer { developer.shutdownAllHelpers() }
        var declined = false
        do { try await developer.installLocalPluginAsync(from: c.home.appendingPathComponent("damaged")) }
        catch OneBoardPluginValidationError.codeSignatureInvalid { declined = true }
        try c.require(declined && !developer.isInstalled(sample) &&
                      FileManager.default.fileExists(atPath: source.path), "local_signature")
    }
}
