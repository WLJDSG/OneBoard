import Darwin
import Foundation
import OneBoardMCPTransport

/// 客户端按需启动。只转接经双向校验的本地字节流，不设置权限、不读取应用数据。
@main enum Bridge {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        do {
            guard let executable = Bundle.main.executableURL else { throw LocalTransportFailure.unavailable }
            let root = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let endpoint = try LocalEndpoint(bundle: root)
            let fd = try endpoint.dial()
            defer { close(fd) }
            _ = try PeerIdentity.verify(fd, endpoint: endpoint, peerIsHost: true)
            let args = CommandLine.arguments
            let profile = args.count >= 3 && args[1] == "--client" ? MCPProfile(rawValue: args[2]) : nil
            let entry = args.count == 5 && args[3] == "--entry" ? UUID(uuidString: args[4]) : nil
            let greeting = BridgeGreeting(profile: profile, entry: entry)
            let proof = greeting.bytes
            guard proof.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == proof.count else { return }
            relay(fd)
        } catch {
            unavailable()
        }
    }

    // 不启动宿主。只对客户端的首个请求返回不含系统路径的可恢复错误。
    private static func unavailable() {
        var line = Data()
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        let end = ProcessInfo.processInfo.systemUptime + 5
        while line.count <= 262_144 && ProcessInfo.processInfo.systemUptime < end {
            guard poll(&input, 1, 5000) > 0 else { return }
            var bytes = [UInt8](repeating: 0, count: 4096)
            let n = read(STDIN_FILENO, &bytes, bytes.count)
            guard n > 0 else { return }
            line.append(contentsOf: bytes.prefix(n))
            guard let lf = line.firstIndex(of: 10) else { continue }
            guard lf <= 262_144, let request = try? JSONSerialization.jsonObject(with: line.prefix(lf)) as? [String: Any],
                  let id = request["id"], id is String || id is Int else { return }
            let response: [String: Any] = ["jsonrpc": "2.0", "id": id,
                "error": ["code": -32001, "message": "Open OneBoard and enable AI tool access in Authorization. Check the signed app installation."]]
            if let data = try? JSONSerialization.data(withJSONObject: response) {
                try? FileHandle.standardOutput.write(contentsOf: data + Data([10]))
            }
            return
        }
    }

    private static func relay(_ fd: Int32) {
        guard isatty(STDIN_FILENO) == 0, isatty(STDOUT_FILENO) == 0 else { return }
        for s in [STDIN_FILENO, STDOUT_FILENO, fd] {
            guard fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK) == 0 else { return }
        }
        var readers = [pollfd(fd: STDIN_FILENO, events: 0, revents: 0),
                       pollfd(fd: fd, events: 0, revents: 0),
                       pollfd(fd: STDOUT_FILENO, events: 0, revents: 0)]
        var incoming = Data(), outgoing = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        func pump(_ index: Int, _ pending: inout Data) -> Bool {
            let source = readers[index], destination = readers[index + 1]
            if source.revents & Int16(POLLIN) != 0 {
                let n = read(source.fd, &buffer, buffer.count)
                if n > 0 {
                    pending.append(contentsOf: buffer.prefix(n))
                }
                else if n == 0 || (errno != EAGAIN && errno != EINTR) { return false }
            }
            if destination.revents & Int16(POLLOUT) != 0, !pending.isEmpty {
                let n = pending.withUnsafeBytes { write(destination.fd, $0.baseAddress, $0.count) }
                if n > 0 { pending.removeFirst(n) }
                else if n == 0 || (errno != EAGAIN && errno != EINTR) { return false }
            }
            return true
        }
        while true {
            readers[0].events = incoming.isEmpty ? Int16(POLLIN) : 0
            readers[1].events = (outgoing.isEmpty ? Int16(POLLIN) : 0) | (incoming.isEmpty ? 0 : Int16(POLLOUT))
            readers[2].events = outgoing.isEmpty ? 0 : Int16(POLLOUT)
            let ready = poll(&readers, 3, incoming.isEmpty && outgoing.isEmpty ? -1 : 10_000)
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0, pump(0, &incoming), pump(1, &outgoing) else { return }
            if readers.contains(where: { $0.revents & Int16(POLLNVAL | POLLERR) != 0 }) { return }
            if readers[0].revents & Int16(POLLHUP) != 0 || readers[2].revents & Int16(POLLHUP) != 0 { return }
            if readers[1].revents & Int16(POLLHUP) != 0 && outgoing.isEmpty && readers[1].revents & Int16(POLLIN) == 0 { return }
        }
    }
}
