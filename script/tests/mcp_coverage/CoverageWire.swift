// This entry point is only linked by test_mcp_coverage.py, never by SwiftPM or a release plugin.
import AppKit
import Darwin
import Foundation

typealias Scenario = @MainActor (Checks) async throws -> Void

@MainActor
final class Checks {
    let home: URL
    private(set) var results = [String: Int]()
    init(_ home: URL) { self.home = home }

    func require(_ success: @autoclosure () throws -> Bool, _ key: String,
                 line: Int = #line) throws {
        guard try success() else { throw Failure("CHECK_FAILED", ["step": key, "line": line]) }
        results[key, default: 0] += 1
    }
}

@main
private enum CoverageMain {
    @concurrent static func readFrame() async -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: 8192)
        let n = Darwin.read(STDIN_FILENO, &buffer, buffer.count)
        return Array(buffer.prefix(max(0, n)))
    }

    // A private inherited pipe selects exactly one fixture. No RPC can grant, reset or switch cases.
    @MainActor static func main() async {
        signal(SIGPIPE, SIG_IGN)
        let out = dup(STDOUT_FILENO)
        guard out > 2, dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else { exit(8) }
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath()
        let fm = FileManager.default
        var info = stat()
        guard CommandLine.arguments.count == 2, let fd = Int32(CommandLine.arguments.last!), fd > 2,
              fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFIFO else { exit(9) }
        guard home.lastPathComponent.hasPrefix("ob-case-") else { exit(21) }
        guard fm.currentDirectoryPath == home.path else { exit(22) }
        guard home.path == Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath().path else { exit(23) }
        guard fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path.hasPrefix(home.path + "/") == true else { exit(24) }
        guard ProcessInfo.processInfo.environment["TMPDIR"] == home.path + "/tmp/",
              home.appendingPathComponent("tmp").resolvingSymlinksInPath().path == home.path + "/tmp" else { exit(25) }
        var grant = [UInt8](repeating: 0, count: 160)
        let length = Darwin.read(fd, &grant, grant.count)
        close(fd)
        guard length > 0, length < grant.count else { exit(10) }
        let parts = String(decoding: grant.prefix(length), as: UTF8.self).components(separatedBy: "\n")
        guard parts.count == 2, parts[0] == home.lastPathComponent, let run = Scenarios.handlers[parts[1]] else { exit(11) }

        // Both probes point at a disposable sibling. A missing deny rule must fail before loading any plugin.
        for path in ["../outside", "external"] {
            for flags in [O_RDONLY, O_WRONLY] {
                guard Darwin.open(path, flags) == -1, errno == EPERM || errno == EACCES else { exit(13) }
            }
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = UInt16(9).bigEndian
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        if socket >= 0 {
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard result == -1, errno == EPERM || errno == EACCES else { exit(14) }
            Darwin.close(socket)
        } else if errno != EPERM && errno != EACCES { exit(14) }
        let name = "fixture_" + parts[1]
        let wire = MCPTestWire(limit: 256 * 1024, output: FileHandle(fileDescriptor: out, closeOnDealloc: true))
        NSApplication.shared.setActivationPolicy(.prohibited)
        UserDefaults.standard.register(defaults: [
            "oneboard.plugins.default_starter_seeded_v1": true,
            "todo_sync_with_apple_reminders": false, "todo_show_notifications": false,
            "calendar_sync_with_apple_calendar": false, "lanDrop.enabled": false,
            "screenMemory.enabled": false, "screenMemoryClipboardMemoryEnabled": false,
            "screenMemoryFileIndexEnabled": false, "idleIntelligence.enabled": false,
            "gateway.enabled": false, "finder_custom_menu_enabled": false,
        ])
        var consumed = false
        do {
            while true {
                let bytes = await readFrame()
                if bytes.isEmpty { return }
                var pending: Any?
                try wire.consume(bytes) { line in
                    try wire.handle(line, occupied: { _ in false }, cancel: { _ in }, list: { cursor in
                        guard cursor == nil else { throw Failure("INVALID_INPUT") }
                        let tool: Object = [
                            "name": name, "description": "Run one local fixture",
                            "inputSchema": ["type": "object", "properties": Object(),
                                            "additionalProperties": false] as Object,
                        ]
                        return ["tools": consumed ? [] : [tool]]
                    }, call: { id, _, tool, arguments in
                        guard tool == name else { return try wire.rpcError(id, -32602, "Unknown tool") }
                        guard arguments.isEmpty else { return try wire.finish(id, Failure("INVALID_INPUT")) }
                        guard !consumed else { return try wire.finish(id, Failure("DENIED")) }
                        consumed = true
                        pending = id
                    })
                }
                if let id = pending {
                    let c = Checks(home)
                    do {
                        try await run(c)
                        guard !c.results.isEmpty else { throw Failure("EMPTY_SCENARIO") }
                        try wire.succeed(id, ["contract": 1, "checks": c.results])
                    } catch let failure as Failure {
                        try wire.finish(id, failure)
                    } catch {
                        try wire.finish(id, Failure("SCENARIO_FAILED", ["completedChecks": c.results.count]))
                    }
                }
            }
        } catch { exit(12) }
    }
}
