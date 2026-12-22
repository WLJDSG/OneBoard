import AppKit
import Foundation

enum FixtureTrash {
    static let offline = true
    static let authorized = false
    static func move(_ file: URL) throws {
        let user = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("FixtureUser")
        guard file.resolvingSymlinksInPath().path.hasPrefix(user.path + "/Library/") else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.moveItem(at: file, to: user.appendingPathComponent("Bin").appendingPathComponent(file.lastPathComponent))
    }
}

private final class NetworkScript: GatewayCommandRunning {
    var changes = [[String]]()
    var helperError: String?
    func run(_ path: String, arguments: [String]) throws -> GatewayCommandResult {
        var output = ""
        if path == "/sbin/route" {
            output = "gateway: 192.0.2.1\ninterface: sample0"
        } else if path == "/usr/sbin/networksetup" {
            switch arguments.first {
            case "-listallhardwareports": output = "Hardware Port: Fixture LAN\nDevice: sample0"
            case "-getinfo": output = "IP address: 192.0.2.4\nSubnet mask: 255.255.255.0\nRouter: 192.0.2.1"
            case "-getdnsservers": output = "192.0.2.2\n192.0.2.3"
            default: throw Failure("UNKNOWN_QUERY")
            }
        } else if path == "/usr/bin/sudo", arguments.starts(with: ["-n", OneBoardGatewayHelper.helperPath]) {
            changes.append(arguments)
            if let e = helperError { return .init(standardOutput: "", standardError: e, terminationStatus: 1) }
        } else { throw Failure("UNEXPECTED_RUNNER") }
        return .init(standardOutput: output, standardError: "", terminationStatus: 0)
    }
}

// A local device substitute implements only externally observable effects. The switch state machine is real.
private final class FakeRoute: GatewayServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var current: NetworkSnapshot
    private var installed = true
    private var switchCount = 0
    private var conflict = false
    init(_ value: NetworkSnapshot) { current = value }
    var calls: Int { lock.withLock { switchCount } }
    func reject(_ value: Bool) { lock.withLock { conflict = value } }
    func remove() { lock.withLock { installed = false } }
    func currentSnapshot() -> NetworkSnapshot { lock.withLock { current } }
    func switchGateway(to profile: GatewayProfile, snapshot: NetworkSnapshot) throws {
        try profile.validate()
        try lock.withLock {
            switchCount += 1
            guard installed else { throw GatewayError.helperRequired }
            guard snapshot == current && !conflict else { throw GatewayError.commandFailed("Conflict") }
            if profile.mode == .gatewayAndDNS { current.gateway = profile.gateway }
            current.dnsServers = profile.dnsServers
        }
    }
    func isHelperInstalled() -> Bool { lock.withLock { installed } }
    func syncWhitelist(ips: [String]) throws {}
    func installHelper(allowedIPs: [String]) throws { throw GatewayError.commandFailed("Helper upgrade failed") }
    func uninstallHelper() throws { throw Failure("UNEXPECTED_HELPER") }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["uninstaller": uninstaller, "gateway": gateway]

    static func uninstaller(_ c: Checks) async throws {
        let fm = FileManager.default
        let user = c.home.appendingPathComponent("FixtureUser")
        let apps = user.appendingPathComponent("Applications")
        let lib = user.appendingPathComponent("Library")
        let bin = user.appendingPathComponent("Bin")
        let id = "dev.fixture.sampleapp"
        func bundle(_ name: String, _ id: String) throws -> URL {
            let url = apps.appendingPathComponent(name + ".app", isDirectory: true)
            let contents = url.appendingPathComponent("Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id,
                "CFBundleName": name, "CFBundleShortVersionString": "3.2"], format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            return url
        }
        let sample = try bundle("Alpha", id)
        let system = try bundle("System", "com.apple.Fixture")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: apps.appendingPathComponent("ZDuplicate.app"), withDestinationURL: sample)
        let catalog = ApplicationCatalog(home: user, isRegistered: { _ in false })
        let rows = await catalog.applications()
        try c.require(rows.map(\.bundleID).sorted() == ["com.apple.Fixture", id] &&
                      rows.first { $0.bundleID == id }?.version == "3.2", "app_dedupe")
        try c.require(ApplicationCatalog.app(at: system)?.removable == false && !PluginApplicationPolicy.canTrash(system, id: "com.oneboard.mac"),
                      "protected_app")
        guard let app = AppLeftoverScanner.inspectAppBundle(at: sample) else { throw Failure("INVALID_BUNDLE") }
        let residue = lib.appendingPathComponent("Caches/" + id)
        let pref = lib.appendingPathComponent("Preferences/" + id + ".plist")
        let shared = lib.appendingPathComponent("Group Containers/group." + id)
        let userFile = lib.appendingPathComponent("Caches/Other")
        for target in [residue, pref, shared, userFile] {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: 1024).write(to: target)
        }
        var result = AppLeftoverScanner.scan(app: app, homeDirectory: user, darwinCacheDir: nil, darwinTempDir: nil,
                                             isRegistered: { _ in false })
        try c.require(Set(result.leftovers.map(\.url)) == Set([residue, pref]) &&
                      result.leftovers.count == 2 && result.totalBytes > 0 && result.permissions.isEmpty, "preview")
        try c.require(!AppLeftoverScanner.SharedContainers(library: lib).permits(shared, app: app), "shared_protected")
        var selection = result
        for i in selection.leftovers.indices { selection.leftovers[i].isSelected = selection.leftovers[i].url == residue }
        result.restoreSelections(from: selection)
        try c.require(result.leftovers.filter(\.isSelected).map(\.url) == [residue], "preview_selection")
        var requests = 0
        let blocked: Void? = try? ApplicationCatalog.resetBeforeUninstall(confirmed: result, review: {
            .init(items: [], unreadable: [lib.appendingPathComponent("permission-fixture")])
        }, reset: { _ in
            requests += 1
            return .init(trashedCount: 0, freedBytes: 0, resetPermissionsCount: 0, failedPaths: [])
        })
        try c.require(blocked == nil && requests == 0, "permission_change")
        func clean(_ input: AppUninstallScanResult) -> AppCleanupReport {
            AppLeftoverCleaner.clean(result: input, removedHome: user, isRegistered: { _ in false },
                reset: { _, _ in false }, resetAdmin: { _, _ in [] }, remainingGrants: { _ in [] })
        }
        let protected = clean(result)
        try c.require(protected.trashedCount == 0 && fm.fileExists(atPath: residue.path), "installed_protected")
        try fm.moveItem(at: sample, to: bin.appendingPathComponent("Alpha.app"))
        let admin = AppLeftoverItem(id: "system", url: userFile, title: "System", displayPath: "system",
                                    category: .appData, sizeBytes: 1024, isSystemLevel: true, isSelected: true)
        let denied = clean(.init(app: app, leftovers: [admin], permissions: []))
        try c.require(denied.trashedCount == 0 && denied.failedPaths == ["system"] &&
                      fm.fileExists(atPath: userFile.path), "no_admin")
        let report = clean(result)
        try c.require(report.trashedCount == 1 && report.freedBytes > 0 && report.failedPaths.isEmpty &&
                      !fm.fileExists(atPath: residue.path) && [pref, shared, userFile].allSatisfy { fm.fileExists(atPath: $0.path) },
                      "selected_only")
        try fm.moveItem(at: bin.appendingPathComponent(id), to: residue)
        try fm.moveItem(at: bin.appendingPathComponent("Alpha.app"), to: sample)
        try c.require(try Data(contentsOf: residue) == Data(repeating: 7, count: 1024) &&
                      ApplicationCatalog.app(at: sample)?.bundleID == id, "undo_trash")
        try c.require(!OneBoardUninstallerHelper.isCurrentHelperScript("old") &&
                      OneBoardUninstallerHelper.isCurrentHelperScript(OneBoardUninstallerHelper.versionMarker), "uninstall_helper")
    }

    static func gateway(_ c: Checks) async throws {
        let prefs = UserDefaults(suiteName: UUID().uuidString)!
        let store = GatewayProfileStore(defaults: prefs)
        let a = GatewayProfile(title: "A", gateway: "192.0.2.1", dnsServers: ["192.0.2.2", "192.0.2.3"], description: "")
        var b = GatewayProfile(title: "B", gateway: "192.0.2.9", description: "")
        let dns = GatewayProfile(title: "D", mode: .dnsOnly, gateway: "", dnsServers: ["192.0.2.33"], description: "")
        try c.require(store.initializeDefaultsIfNeeded().isEmpty && store.initializeDefaultsIfNeeded().isEmpty, "profile_first")
        store.add(a)
        store.add(b)
        b.title = "Updated"
        store.update(b)
        store.add(dns)
        store.delete(id: dns.id)
        try c.require(GatewayProfileStore(defaults: prefs).profiles == [a, b], "profile_revision")
        let script = NetworkScript()
        let read = NetworkInspector(runner: script).snapshot()
        try c.require(read.activeProfile(from: [b, a]) == a && read.serviceName == "Fixture LAN" &&
                      read.localIPv4 == "192.0.2.4" && read.dnsServers == a.dnsServers, "route_parsed")
        let switching = GatewaySwitcher(runner: script)
        try switching.switchDefaultGateway(to: b, snapshot: read)
        try c.require(script.changes.count == 1 && script.changes[0].suffix(2) == ["--router", b.gateway], "route_switch")
        try switching.switchDefaultGateway(to: dns, snapshot: read)
        try c.require(!script.changes[1].contains("--router") && script.changes[1].last == "192.0.2.33", "dns_only")
        var absent = read
        absent.serviceName = nil
        var invalid = a
        invalid.dnsServers = ["192.0.2.999"]
        try c.require((try? switching.switchDefaultGateway(to: b, snapshot: absent)) == nil &&
                      (try? switching.switchDefaultGateway(to: invalid, snapshot: read)) == nil && script.changes.count == 2, "route_invalid")
        script.helperError = "a password is required"
        do { try switching.switchDefaultGateway(to: a, snapshot: read); throw Failure("HELPER_MISSING") }
        catch GatewayError.helperRequired { try c.require(script.changes.count == 3, "missing_helper") }
        try c.require(!OneBoardGatewayHelper.isCurrentHelperScript("old") &&
                      OneBoardGatewayHelper.isCurrentHelperScript(OneBoardGatewayHelper.versionMarker), "gateway_version")
        let service = FakeRoute(read)
        let model = GatewayViewModel(service: service, profileStore: store)
        func ready() async throws {
            for _ in 0..<300 {
                if !model.isRefreshing && !model.isSwitching { return }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            throw Failure("SWITCH_TIMEOUT")
        }
        try await ready()
        try c.require(model.activeProfile == a, "active_profile")
        model.switchGateway(to: b)
        model.switchGateway(to: a)
        try await ready()
        try c.require(service.calls == 1 && model.activeProfile == b && model.statusKind == .success, "route_conflict")
        service.reject(true)
        model.switchGateway(to: a)
        try await ready()
        try c.require(service.calls == 2 && model.activeProfile == b && model.statusKind == .error, "switch_denied")
        service.reject(false)
        model.switchGateway(to: a)
        try await ready()
        try c.require(service.currentSnapshot() == read && model.snapshot == read, "route_restore")
        service.remove()
        model.switchGateway(to: b)
        try await ready()
        try c.require(model.snapshot == read && service.currentSnapshot() == read && service.calls == 3 &&
                      model.statusKind == .error && model.switchingProfileID == nil, "helper_upgrade")
        model.clearStatus()
        try c.require(model.statusMessage == nil && !model.isSwitching, "gateway_release")
        for ip in [".192.0.2.1", "192..0.2.1", "192.0.2.1.", "192.0.2.-1"] {
            try c.require(!GatewayProfile.isValidIPv4(ip), "ipv4_invalid")
        }
    }
}

