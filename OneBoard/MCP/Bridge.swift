import Darwin
import Foundation
import OneBoardMCPTransport

/// 客户端按需启动。只转接经双向校验的本地字节流，不设置权限、不读取应用数据。
/// 对已配置客户端（`--client <profile>`）在宿主重启/更新后自动重连并重放 MCP 握手，保持永久在线。
@main enum Bridge {
    private enum RelayExit { case clientClosed, hostClosed }

    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        guard let executable = Bundle.main.executableURL else {
            unavailable()
            return
        }
        let root = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let args = CommandLine.arguments
        let profile = args.count >= 3 && args[1] == "--client" ? MCPProfile(rawValue: args[2]) : nil
        let entry = args.count == 5 && args[3] == "--entry" ? UUID(uuidString: args[4]) : nil
        let autoReconnect = (profile != nil)

        guard autoReconnect else {
            do {
                let fd = try connect(root: root, profile: profile, entry: entry)
                defer { close(fd) }
                guard isatty(STDIN_FILENO) == 0, isatty(STDOUT_FILENO) == 0 else { return }
                setNonBlocking(STDIN_FILENO)
                setNonBlocking(STDOUT_FILENO)
                setNonBlocking(fd)
                var savedInit: Data?
                var savedInitialized: Data?
                var sniffBuffer = Data()
                _ = relay(fd, savedInit: &savedInit, savedInitialized: &savedInitialized,
                          sniffBuffer: &sniffBuffer, initialOutgoing: Data())
            } catch {
                unavailable()
            }
            return
        }

        guard isatty(STDIN_FILENO) == 0, isatty(STDOUT_FILENO) == 0 else { return }
        setNonBlocking(STDIN_FILENO)
        setNonBlocking(STDOUT_FILENO)

        var savedInit: Data?
        var savedInitialized: Data?
        var sniffBuffer = Data()
        var pendingFromClient = Data()
        var fd: Int32? = try? connect(root: root, profile: profile, entry: entry)
        var needReplay = false

        while true {
            if let hostFD = fd {
                setNonBlocking(hostFD)
                if needReplay, savedInit != nil {
                    guard replayHandshake(hostFD: hostFD, initLine: savedInit!, initializedLine: savedInitialized) else {
                        close(hostFD)
                        fd = nil
                        continue
                    }
                    needReplay = false
                }
                let initial = pendingFromClient
                pendingFromClient.removeAll(keepingCapacity: true)
                let outcome = relay(hostFD, savedInit: &savedInit, savedInitialized: &savedInitialized,
                                    sniffBuffer: &sniffBuffer, initialOutgoing: initial)
                close(hostFD)
                fd = nil
                if outcome == .clientClosed { return }
                needReplay = (savedInit != nil)
                continue
            }

            // 宿主暂不可用：保持 stdio 打开，每 1 秒尝试重连一次；若客户端先关闭则立即退出。
            var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let ready = poll(&input, 1, 1000)
            if ready < 0 && errno == EINTR { continue }
            if ready > 0 {
                if input.revents & Int16(POLLNVAL | POLLERR) != 0 { return }
                if input.revents & Int16(POLLIN) != 0 {
                    var bytes = [UInt8](repeating: 0, count: 4096)
                    let n = read(STDIN_FILENO, &bytes, bytes.count)
                    if n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR) { return }
                    if n > 0 {
                        let chunk = Data(bytes.prefix(n))
                        sniffBuffer.append(chunk)
                        var lines = drainCompleteLines(from: &sniffBuffer)
                        for line in lines {
                            let method = recordHandshake(line, savedInit: &savedInit, savedInitialized: &savedInitialized)
                            if let reconnected = try? connect(root: root, profile: profile, entry: entry) {
                                fd = reconnected
                                needReplay = (method != "initialize" && savedInit != nil)
                                pendingFromClient.append(line)
                                lines.removeAll()
                                break
                            }
                            if let id = jsonRPCID(in: line) {
                                sendUnavailableResponse(id: id)
                            }
                        }
                        for remaining in lines {
                            pendingFromClient.append(remaining)
                        }
                        if fd != nil { continue }
                    }
                } else if input.revents & Int16(POLLHUP) != 0 {
                    return
                }
            }
            if let reconnected = try? connect(root: root, profile: profile, entry: entry) {
                fd = reconnected
                needReplay = (savedInit != nil)
            }
        }
    }

    private static func connect(root: URL, profile: MCPProfile?, entry: UUID?) throws -> Int32 {
        // 每次重连重新 stat 应用目录，以支持覆盖安装导致的 inode 变化。
        let endpoint = try LocalEndpoint(bundle: root)
        let fd = try endpoint.dial()
        do {
            _ = try PeerIdentity.verify(fd, endpoint: endpoint, peerIsHost: true)
            let greeting = BridgeGreeting(profile: profile, entry: entry)
            let proof = greeting.bytes
            let written = proof.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard written == proof.count else { throw LocalTransportFailure.unavailable }
            return fd
        } catch {
            close(fd)
            throw error
        }
    }

    @discardableResult
    private static func setNonBlocking(_ fd: Int32) -> Bool {
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0 else { return false }
        return fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0
    }

    private static func writeAll(_ fd: Int32, _ data: Data, timeoutSeconds: TimeInterval = 5) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + timeoutSeconds
        var offset = 0
        while offset < data.count {
            let remaining = max(1, Int((deadline - ProcessInfo.processInfo.systemUptime) * 1000))
            if ProcessInfo.processInfo.systemUptime >= deadline { return false }
            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let r = poll(&p, 1, Int32(min(remaining, 1000)))
            if r < 0 && errno == EINTR { continue }
            guard r > 0 else { continue }
            if p.revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 { return false }
            let n = data.withUnsafeBytes { buf -> Int in
                guard let base = buf.baseAddress else { return -1 }
                return write(fd, base.advanced(by: offset), data.count - offset)
            }
            if n > 0 { offset += n }
            else if n == 0 || (errno != EAGAIN && errno != EINTR) { return false }
        }
        return true
    }

    private static func replayHandshake(hostFD: Int32, initLine: Data, initializedLine: Data?) -> Bool {
        guard writeAll(hostFD, initLine) else { return false }
        // 等待并丢弃新宿主返回的 initialize 响应行，避免客户端收到重复响应。
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        var buf = [UInt8](repeating: 0, count: 4096)
        var acc = Data()
        while acc.count <= 262_144 && ProcessInfo.processInfo.systemUptime < deadline {
            var p = pollfd(fd: hostFD, events: Int16(POLLIN), revents: 0)
            let r = poll(&p, 1, 500)
            if r < 0 && errno == EINTR { continue }
            guard r > 0 else { continue }
            if p.revents & Int16(POLLIN) != 0 {
                let n = read(hostFD, &buf, buf.count)
                if n > 0 {
                    acc.append(contentsOf: buf.prefix(n))
                    if acc.contains(10) { break }
                } else if n == 0 || (errno != EAGAIN && errno != EINTR) {
                    return false
                }
            } else if p.revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 {
                return false
            }
        }
        guard acc.contains(10) else { return false }
        if let initializedLine {
            return writeAll(hostFD, initializedLine)
        }
        return true
    }

    private static func drainCompleteLines(from buffer: inout Data) -> [Data] {
        var lines: [Data] = []
        while let lf = buffer.firstIndex(of: 10) {
            let line = Data(buffer.prefix(through: lf))
            buffer.removeSubrange(buffer.startIndex...lf)
            if line.count <= 262_144 {
                lines.append(line)
            }
        }
        if buffer.count > 262_144 { buffer.removeAll(keepingCapacity: false) }
        return lines
    }

    @discardableResult
    private static func recordHandshake(_ line: Data, savedInit: inout Data?, savedInitialized: inout Data?) -> String? {
        let trimmed = line.last == 10 ? line.dropLast() : line[...]
        guard let obj = try? JSONSerialization.jsonObject(with: Data(trimmed)) as? [String: Any],
              let method = obj["method"] as? String else { return nil }
        if method == "initialize" {
            savedInit = line
            savedInitialized = nil
        } else if method == "notifications/initialized" {
            savedInitialized = line
        }
        return method
    }

    private static func jsonRPCID(in line: Data) -> Any? {
        let trimmed = line.last == 10 ? line.dropLast() : line[...]
        guard let obj = try? JSONSerialization.jsonObject(with: Data(trimmed)) as? [String: Any],
              let id = obj["id"], id is String || id is Int else { return nil }
        return id
    }

    private static func sendUnavailableResponse(id: Any) {
        let response: [String: Any] = ["jsonrpc": "2.0", "id": id,
            "error": ["code": -32001, "message": "OneBoard is not running. Start OneBoard and retry."]]
        if let data = try? JSONSerialization.data(withJSONObject: response) {
            _ = writeAll(STDOUT_FILENO, data + Data([10]), timeoutSeconds: 2)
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
                "error": ["code": -32001, "message": "Make sure OneBoard is running and retry. Check the signed app installation."]]
            if let data = try? JSONSerialization.data(withJSONObject: response) {
                try? FileHandle.standardOutput.write(contentsOf: data + Data([10]))
            }
            return
        }
    }

    private static func relay(_ fd: Int32, savedInit: inout Data?, savedInitialized: inout Data?,
                              sniffBuffer: inout Data, initialOutgoing: Data) -> RelayExit {
        var readers = [pollfd(fd: STDIN_FILENO, events: 0, revents: 0),
                       pollfd(fd: fd, events: 0, revents: 0),
                       pollfd(fd: STDOUT_FILENO, events: 0, revents: 0)]
        var incoming = initialOutgoing, outgoing = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        func pump(_ index: Int, _ pending: inout Data, sniff: Bool) -> RelayExit? {
            let source = readers[index], destination = readers[index + 1]
            if source.revents & Int16(POLLIN) != 0 {
                let n = read(source.fd, &buffer, buffer.count)
                if n > 0 {
                    let chunk = Data(buffer.prefix(n))
                    pending.append(chunk)
                    if sniff {
                        sniffBuffer.append(chunk)
                        for line in drainCompleteLines(from: &sniffBuffer) {
                            recordHandshake(line, savedInit: &savedInit, savedInitialized: &savedInitialized)
                        }
                    }
                } else if n == 0 || (errno != EAGAIN && errno != EINTR) {
                    return index == 0 ? .clientClosed : .hostClosed
                }
            }
            if destination.revents & Int16(POLLOUT) != 0, !pending.isEmpty {
                let n = pending.withUnsafeBytes { write(destination.fd, $0.baseAddress, $0.count) }
                if n > 0 { pending.removeFirst(n) }
                else if n == 0 || (errno != EAGAIN && errno != EINTR) {
                    return index == 0 ? .hostClosed : .clientClosed
                }
            }
            return nil
        }
        while true {
            readers[0].events = incoming.isEmpty ? Int16(POLLIN) : 0
            readers[1].events = (outgoing.isEmpty ? Int16(POLLIN) : 0) | (incoming.isEmpty ? 0 : Int16(POLLOUT))
            readers[2].events = outgoing.isEmpty ? 0 : Int16(POLLOUT)
            let ready = poll(&readers, 3, incoming.isEmpty && outgoing.isEmpty ? -1 : 10_000)
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { return .hostClosed }
            if let exit = pump(0, &incoming, sniff: true) { return exit }
            if let exit = pump(1, &outgoing, sniff: false) { return exit }
            if readers[0].revents & Int16(POLLNVAL | POLLERR | POLLHUP) != 0 { return .clientClosed }
            if readers[2].revents & Int16(POLLNVAL | POLLERR | POLLHUP) != 0 { return .clientClosed }
            if readers[1].revents & Int16(POLLNVAL | POLLERR) != 0 { return .hostClosed }
            if readers[1].revents & Int16(POLLHUP) != 0 && outgoing.isEmpty && readers[1].revents & Int16(POLLIN) == 0 {
                return .hostClosed
            }
        }
    }
}
