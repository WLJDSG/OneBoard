import Darwin
import Foundation
import OneBoardMCPTransport

/// 在主界面、IPC 队列和数据库提交边界之间传递断开状态。输出积压最多两个帧。
final class MCPChannel: @unchecked Sendable {
    let id: UUID
    let greeting: BridgeGreeting
    let client: PeerIdentity?
    let subject: UUID
    private let lock = NSLock()
    private var valid = true
    private var pending = 0
    private weak var listener: MCPListener?

    fileprivate init(id: UUID, greeting: BridgeGreeting, client: PeerIdentity?, subject: UUID, listener: MCPListener) {
        self.id = id
        self.greeting = greeting
        self.client = client
        self.subject = subject
        self.listener = listener
    }

    var connected: Bool { lock.withLock { valid } }

    func close() {
        let wasOpen = lock.withLock { let old = valid; valid = false; return old }
        if wasOpen { listener?.close(id) }
    }

    func send(_ object: AutomationContract.Object) {
        guard let data = Self.frame(object) else { close(); return }
        sendFrame(data)
    }

    static func frame(_ object: AutomationContract.Object) -> Data? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes),
              data.count <= 262_144 else { return nil }
        return data
    }

    func sendFrame(_ frame: Data) {
        var data = frame
        data.append(10)
        let accepted = lock.withLock {
            guard valid, pending + data.count <= 524_290 else { return false }
            pending += data.count
            return true
        }
        if accepted { listener?.write(id, data) } else { close() }
    }

    fileprivate func sent(_ count: Int) { lock.withLock { pending -= count } }
}

/// 在串行读队列按流限制解析速率，覆盖尚未初始化的请求和无响应通知。
struct MCPFrameBudget {
    private var remaining = 32
    private var start: TimeInterval = 0

    mutating func accept(at uptime: TimeInterval) -> Bool {
        if uptime - start >= 1 {
            remaining = 32
            start = uptime
        }
        guard remaining > 0 else { return false }
        remaining -= 1
        return true
    }
}

/// 所有描述符与输入缓冲区只在 io 队列访问。每条流等待主线程接收当前帧后才解码下一帧。
final class MCPListener: @unchecked Sendable {
    typealias Receive = @MainActor @Sendable (MCPChannel, MCPPacket?) -> Void
    private static let io = DispatchQueue(label: "com.oneboard.automation.transport", qos: .userInitiated)

    private final class Stream: @unchecked Sendable {
        let id = UUID()
        let fd: Int32
        let reader: DispatchSourceRead
        let writer: DispatchIO
        var watchers: [DispatchSourceProcess] = []
        var channel: MCPChannel?
        var buffer = Data()
        var suspended = false
        var received = false
        var budget = MCPFrameBudget()
        var handshake: DispatchWorkItem?

        init(_ fd: Int32, output: Int32) {
            self.fd = fd
            reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: io)
            reader.setCancelHandler { Darwin.close(fd) }
            writer = DispatchIO(type: .stream, fileDescriptor: output, queue: io) { _ in Darwin.close(output) }
        }

        func watch(_ pid: pid_t, end: @escaping @Sendable () -> Void) {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: [.exit, .exec], queue: io)
            source.setEventHandler(handler: end)
            source.activate()
            watchers.append(source)
        }

        func cancel() {
            channel?.close()
            handshake?.cancel()
            watchers.forEach { $0.cancel() }
            if suspended { reader.resume() }
            reader.cancel()
            shutdown(fd, SHUT_RDWR)
            writer.close(flags: .stop)
        }
    }

    private let contract: AutomationContract
    private let receive: Receive
    private let domain: UUID
    private var server: DispatchSourceRead?
    private var streams: [UUID: Stream] = [:]
    private var stopped = false

    init(contract: AutomationContract, domain: UUID, receive: @escaping Receive) {
        self.contract = contract
        self.domain = domain
        self.receive = receive
    }

    func start(completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        Self.io.async { [self] in
            do {
                guard !stopped else { return }
                let endpoint = try LocalEndpoint(bundle: Bundle.main.bundleURL)
                let listener = try endpoint.listen()
                let source = DispatchSource.makeReadSource(fileDescriptor: listener.fd, queue: Self.io)
                source.setEventHandler { [weak self] in self?.acceptOne(listener.fd, endpoint) }
                source.setCancelHandler { withExtendedLifetime(listener) {} }
                server = source
                source.activate()
                DispatchQueue.main.async { completion(true) }
            } catch {
                DispatchQueue.main.async { completion(false) }
            }
        }
    }

    func stop() {
        Self.io.async { [self] in
            stopped = true
            server?.cancel()
            server = nil
            for id in Array(streams.keys) { end(id) }
        }
    }

    private func acceptOne(_ socket: Int32, _ endpoint: LocalEndpoint) {
        guard !stopped else { return }
        let fd = Darwin.accept(socket, nil, nil)
        guard fd >= 0 else { return }
        var yes: Int32 = 1
        guard streams.count < 4, ResourceManager.shared.memory.pressureLevel != .critical,
              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4) == 0,
              let helper = try? PeerIdentity.verify(fd, endpoint: endpoint, peerIsHost: false) else {
            Darwin.close(fd)
            return
        }
        let output = fcntl(fd, F_DUPFD_CLOEXEC, 0)
        guard output >= 0 else { Darwin.close(fd); return }
        let stream = Stream(fd, output: output)
        let id = stream.id
        streams[id] = stream
        stream.watch(helper.pid) { [weak self] in self?.end(id) }
        let deadline = DispatchWorkItem { [weak self, weak stream] in
            if stream?.received == false { self?.end(id) }
        }
        stream.handshake = deadline
        Self.io.asyncAfter(deadline: .now() + 10, execute: deadline)
        stream.reader.setEventHandler { [weak self] in self?.read(id) }
        stream.reader.activate()
    }

    private func read(_ id: UUID) {
        guard let stream = streams[id], !stream.suspended else { return }
        var bytes = [UInt8](repeating: 0, count: 16_384)
        let n = Darwin.read(stream.fd, &bytes, bytes.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard n > 0 else { end(id); return }
        stream.buffer.append(contentsOf: bytes.prefix(n))
        decode(stream)
    }

    private func decode(_ stream: Stream) {
        let id = stream.id
        if stream.channel == nil {
            guard stream.buffer.count >= BridgeGreeting.size else { return }
            guard let greeting = BridgeGreeting(bytes: stream.buffer.prefix(BridgeGreeting.size)) else { end(id); return }
            stream.buffer.removeFirst(BridgeGreeting.size)
            let peer = PeerIdentity.verifiedClient(greeting.token)
            if let peer {
                stream.watch(peer.pid) { [weak self] in self?.end(id) }
                guard PeerIdentity.verifiedClient(greeting.token) != nil else { end(id); return }
            }
            guard let subject = try? contract.subject(peer, domain: domain) else { end(id); return }
            stream.channel = MCPChannel(id: id, greeting: greeting, client: peer, subject: subject, listener: self)
        }
        guard let newline = stream.buffer.firstIndex(of: 10) else {
            if stream.buffer.count > contract.frameLimit { end(id) }
            return
        }
        let line = stream.buffer.prefix(upTo: newline)
        guard let channel = stream.channel, channel.connected, line.count <= contract.frameLimit,
              stream.budget.accept(at: ProcessInfo.processInfo.systemUptime),
              let packet = try? MCPPacket(line: line, contract: contract) else { end(id); return }
        stream.buffer.removeSubrange(...newline)
        if packet.kind == .initialize { stream.received = true; stream.handshake?.cancel() }
        stream.suspended = true
        stream.reader.suspend()
        DispatchQueue.main.async { [weak self, receive] in
            if channel.connected { receive(channel, packet) }
            self?.resume(id)
        }
    }

    private func resume(_ id: UUID) {
        Self.io.async { [weak self] in
            guard let self, let stream = self.streams[id] else { return }
            stream.suspended = false
            stream.reader.resume()
            self.decode(stream)
        }
    }

    fileprivate func write(_ id: UUID, _ data: Data) {
        Self.io.async { [weak self] in
            guard let self, let stream = self.streams[id], let channel = stream.channel, channel.connected else { return }
            let bytes = data.withUnsafeBytes { DispatchData(bytes: $0) }
            let count = data.count
            stream.writer.write(offset: 0, data: bytes, queue: Self.io) { [weak self] done, _, error in
                if error != 0 { self?.end(id) }
                if done { channel.sent(count) }
            }
        }
    }

    fileprivate func close(_ id: UUID) {
        Self.io.async { [weak self] in self?.end(id) }
    }

    private func end(_ id: UUID) {
        guard let stream = streams.removeValue(forKey: id) else { return }
        stream.cancel()
        if let channel = stream.channel {
            DispatchQueue.main.async { [receive] in receive(channel, nil) }
        }
    }
}
