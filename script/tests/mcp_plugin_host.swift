// Test-only stdio adapter. The control pipe is inherited from the parent, never from an MCP argument.
import AppKit
import CryptoKit
import Darwin
import Foundation
@testable import OneBoardCore

@MainActor
private final class SignedProviders {
    let wire: MCPTestWire
    let control: Int32
    let store: InstalledPluginStore
    let registry: FeaturePluginRegistry
    let resources = ResourceManager()
    let broker: AutomationBroker
    let subject: UUID
    let domain: UUID
    let providers = Set([OneBoardPluginID.todo, "com.oneboard.plugin.text-tools"])
    let home: URL
    var connection: UUID?
    var requests = [String: UUID]()
    var approvals = 0
    var closing = false

    init(control: Int32, identity: UInt8, contract: AutomationContract, home: URL, output: FileHandle) throws {
        self.home = home
        self.control = control
        subject = UUID(uuidString: identity == 66 ? "00000000-0000-4000-8000-000000000002" :
                           "00000000-0000-4000-8000-000000000001")!
        domain = UUID(uuidString: identity == 67 ? "00000000-0000-4000-9000-000000000002" :
                          "00000000-0000-4000-9000-000000000001")!
        wire = MCPTestWire(limit: contract.frameLimit, output: output)
        registry = FeaturePluginRegistry()
        store = InstalledPluginStore(pluginsRootURL: home.appendingPathComponent("plugins", isDirectory: true),
                                    registry: registry)
        store.bootstrapOnly(pluginIDs: providers)
        // Keep both pre-automation call paths live across SDK changes without opening windows.
        guard store.performAction(forPluginID: OneBoardPluginID.todo, action: "summary")?.contains("activeCount") == true,
              let tools = store.performAction(forPluginID: "com.oneboard.plugin.text-tools", action: "allTools"),
              !tools.isEmpty, tools != "[]" else { throw Failure("PLUGIN_DISABLED") }
        broker = try AutomationBroker(store: store, contract: contract, resources: resources)
        try connect(readOnly: identity == 68, allowWrites: identity != 69)
    }

    func connect(readOnly: Bool = false, allowWrites: Bool = true) throws {
        if let connection { broker.disconnect(connection) }
        var scopes = Set(["plugins.read", "text.format", "todo.read"])
        if !readOnly { scopes.insert("todo.write") }
        let grant = AutomationGrant(subject: subject, domain: domain, providers: providers, scopes: scopes,
                                    expiresAt: ProcessInfo.processInfo.systemUptime + 120)
        connection = try broker.connect(grant: grant, approve: { [weak self] approval in
            guard let self, approval.subject == self.subject, approval.domain == self.domain,
                  approval.connection == self.connection, approval.digest.utf8.count == 64 else { return false }
            self.approvals += 1
            return allowWrites
        }, changed: { [weak self] in self?.changed() })
    }

    func changed() {
        if wire.ready { try? wire.emit(["method": "notifications/tools/list_changed"]) }
    }

    @concurrent private static func upgrade(_ home: URL) async throws -> (Data, OneBoardMarketplaceItem, String) {
        let data = try Data(contentsOf: home.appendingPathComponent("upgrade.zip"))
        let version = try String(contentsOf: home.appendingPathComponent("upgrade-version"), encoding: .utf8)
        let key = Curve25519.Signing.PrivateKey()
        let item = OneBoardMarketplaceItem(id: OneBoardPluginID.todo, name: "Todo", version: version,
            pluginApiVersion: 2, author: "OneBoard", summary: "", category: .dailyTools, kind: .nativeBundle,
            sha256: OneBoardPluginSignatureVerifier.sha256Hex(of: data),
            signature: try key.signature(for: data).base64EncodedString())
        return (data, item, key.publicKey.rawRepresentation.base64EncodedString())
    }

    private func connectionLimits() throws {
        let grant = AutomationGrant(subject: subject, domain: domain, providers: providers, scopes: ["text.format"],
                                    expiresAt: ProcessInfo.processInfo.systemUptime + 30)
        for _ in 0..<32 {
            let ids = try (0..<3).map { _ in try broker.connect(grant: grant) }
            guard broker.connectionCount == 4 else { throw Failure("DENIED") }
            do {
                _ = try broker.connect(grant: grant)
                throw Failure("DENIED")
            } catch let error as AutomationFailure where error.code == .busy {}
            for id in ids { broker.disconnect(id) }
            guard broker.connectionCount == 1 else { throw Failure("DENIED") }
        }
    }

    func command(_ byte: UInt8) async throws {
        switch byte {
        case 68: registry.disable(OneBoardPluginID.todo)
        case 69: registry.enable(OneBoardPluginID.todo)
        case 82:
            if let old = connection { connection = nil; broker.disconnect(old) }
            changed()
        case 65:
            if let old = connection { connection = nil; broker.disconnect(old) }
            registry.enable(OneBoardPluginID.todo)
            try connect()
            changed()
        case 85:
            _ = try store.reloadPlugin(id: OneBoardPluginID.todo)
        case 86:
            let (bytes, item, key) = try await Self.upgrade(home)
            store.officialPublicKeyBase64 = key
            store.applyMarketplaceCatalog(.init(plugins: [item]), saveCache: false)
            let record = try store.installPluginArchive(data: bytes, item: item)
            guard store.pendingRestartPluginIDs.contains(item.id), record.manifest.version == item.version,
                  store.performAction(forPluginID: item.id, action: "summary")?.contains("activeCount") == true,
                  store.automationProvider(item.id) == nil else { throw Failure("DENIED") }
        case 88:
            try store.uninstallPlugin(id: OneBoardPluginID.todo, removeLocalData: false)
        case 76: try connectionLimits()
        case 67:
            guard let value = store.performAction(forPluginID: OneBoardPluginID.todo, action: "summary") else {
                throw Failure("DENIED")
            }
            try Data(value.utf8).write(to: home.appendingPathComponent("summary-\(getpid())"), options: .atomic)
        case 77: resources.memory.reportPressure(.critical)
        case 78: resources.memory.reportPressure(.normal)
        case 83:
            // Private synchronization for deterministic interleavings, never written to stdout.
            let stats = [broker.connectionCount, broker.activeCount, broker.pendingCount, approvals, requests.count]
            try JSONEncoder().encode(stats).write(to: home.appendingPathComponent("stats-\(getpid())"), options: .atomic)
        default: throw Failure("DENIED")
        }
    }

    private func page(_ cursor: String?) throws -> Object {
        guard let connection else {
            guard cursor == nil else { throw Failure("DENIED") }
            return ["tools": []]
        }
        return try JSONSerialization.jsonObject(with: broker.list(connection, cursor: cursor, limit: 2)) as! Object
    }

    private func submit(_ id: Any, key: String, name: String, arguments: Object) throws {
        guard let connection else { return try wire.rpcError(id, -32602, "Invalid params") }
        do {
            let bytes = try JSONSerialization.data(withJSONObject: arguments, options: .withoutEscapingSlashes)
            requests[key] = try broker.submit(connection, name: name, arguments: bytes) { [weak self] result in
                guard let self, self.requests.removeValue(forKey: key) != nil, !self.closing else { return }
                do {
                    switch result {
                    case .success(let data):
                        try self.wire.succeed(id, JSONSerialization.jsonObject(with: data) as! Object)
                    case .failure(let failure):
                        var detail = Object()
                        if let n = failure.line { detail["line"] = n }
                        if let n = failure.column { detail["column"] = n }
                        try self.wire.finish(id, Failure(failure.code.rawValue, detail))
                    }
                } catch { exit(9) }
            }
        } catch let error as AutomationFailure {
            if error.code == .denied { try wire.rpcError(id, -32602, "Invalid params") }
            else { try wire.finish(id, Failure(error.code.rawValue)) }
        }
    }

    func handle(_ data: Data) throws {
        try wire.handle(data, occupied: { requests[$0] != nil }, cancel: { key in
            if let connection, let id = requests.removeValue(forKey: key) {
                broker.cancel(id, connection: connection)
            }
        }, list: page, call: submit)
    }

    enum Event: Sendable { case command(UInt8), bytes([UInt8]), closed }

    @concurrent
    static func next(_ control: Int32) async throws -> Event {
        var sources = [pollfd(fd: control, events: Int16(POLLIN), revents: 0),
                       pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)]
        while poll(&sources, 2, -1) < 0 {
            if errno != EINTR { throw Failure("DENIED") }
        }
        if sources[0].revents != 0 {
            var byte: UInt8 = 0
            return Darwin.read(control, &byte, 1) == 1 ? .command(byte) : .closed
        }
        var bytes = [UInt8](repeating: 0, count: 8192)
        let count = Darwin.read(STDIN_FILENO, &bytes, bytes.count)
        return count > 0 ? .bytes(Array(bytes.prefix(count))) : .closed
    }

    func run() async throws {
        defer {
            closing = true
            broker.disconnectAll()
            precondition(broker.activeCount == 0 && broker.pendingCount == 0 && requests.isEmpty)
            store.shutdownAllHelpers()
        }
        while true {
            switch try await Self.next(control) {
            case .closed: return
            case .command(let byte): try await command(byte)
            case .bytes(let bytes): try wire.consume(bytes, handle: handle)
            }
        }
    }
}

@main private enum PluginHostMain {
    @MainActor static func main() async {
        signal(SIGPIPE, SIG_IGN)
        // 系统框架可能直接向 stdout 输出 XPC 诊断，协议独占原始描述符。
        let stream = dup(STDOUT_FILENO)
        guard stream > 2, dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else { exit(1) }
        let output = FileHandle(fileDescriptor: stream, closeOnDealloc: true)
        var info = stat(), identity: UInt8 = 0
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath()
        guard home.lastPathComponent.hasPrefix("mcp-signed-"),
              home == Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath(),
              FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path.hasPrefix(home.path + "/") == true,
              CommandLine.arguments.count == 2, let control = Int32(CommandLine.arguments[1]), control > 2,
              fstat(control, &info) == 0, info.st_mode & S_IFMT == S_IFIFO,
              Darwin.read(control, &identity, 1) == 1, (65...69).contains(identity) else { exit(2) }
        NSApplication.shared.setActivationPolicy(.prohibited)
        UserDefaults.standard.register(defaults: ["todo_sync_with_apple_reminders": false,
                                                  "todo_show_notifications": false, "todo_retention_days": -1])
        do {
            let contract = try await AutomationContract.load()
            let host = try SignedProviders(control: control, identity: identity, contract: contract, home: home, output: output)
            try await host.run()
        } catch { exit(3) }
    }
}
