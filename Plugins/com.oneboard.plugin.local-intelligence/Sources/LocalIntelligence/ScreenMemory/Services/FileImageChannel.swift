import Darwin
import Foundation

/// 仅进程对之间可用的双向通道。长度前缀和数据都在同一条流中，直接读进最终缓冲区。
struct FileImageChannel {
    enum Failure: Error { case closed, timeout, invalidLength, system(Int32) }
    static let textLimit = 256 * 1024
    private let fd: Int32

    init(_ fd: Int32) throws {
        self.fd = fd
        // Darwin 的本地流式套接字在对端不读时可能阻塞整次发送，必须将描述符本身设为非阻塞。
        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { throw Failure.system(errno) }
        var flag: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &flag, socklen_t(MemoryLayout.size(ofValue: flag))) == 0 else {
            throw Failure.system(errno)
        }
    }

    static func deadline(after seconds: TimeInterval) -> TimeInterval {
        ProcessInfo.processInfo.systemUptime + seconds
    }

    func waitForInput(until deadline: TimeInterval) throws {
        try wait(for: Int16(POLLIN), until: deadline)
    }

    private func wait(for event: Int16, until deadline: TimeInterval) throws {
        var descriptor = pollfd(fd: fd, events: event, revents: 0)
        while true {
            try Task.checkCancellation()
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw Failure.timeout }
            let status = poll(&descriptor, 1, Int32(min(250, ceil(remaining * 1000))))
            if status > 0 {
                guard descriptor.revents & event != 0 else { throw Failure.closed }
                return
            }
            if status < 0 && errno != EINTR { throw Failure.system(errno) }
        }
    }

    func write(_ data: Data, until deadline: TimeInterval) throws {
        guard let length = UInt32(exactly: data.count) else { throw Failure.invalidLength }
        try withUnsafeBytes(of: length.bigEndian) { try sendAll($0, until: deadline) }
        try data.withUnsafeBytes { try sendAll($0, until: deadline) }
    }

    private func sendAll(_ bytes: UnsafeRawBufferPointer, until deadline: TimeInterval) throws {
        guard let base = bytes.baseAddress else { return }
        var offset = 0
        while offset < bytes.count {
            try wait(for: Int16(POLLOUT), until: deadline)
            let sent = Darwin.send(fd, base.advanced(by: offset), bytes.count - offset, MSG_DONTWAIT)
            if sent > 0 { offset += sent }
            else if sent == 0 || errno == EPIPE || errno == ECONNRESET { throw Failure.closed }
            else if errno != EAGAIN && errno != EINTR { throw Failure.system(errno) }
        }
    }

    func read(limit: Int, until deadline: TimeInterval) throws -> Data {
        var length: UInt32 = 0
        try withUnsafeMutableBytes(of: &length) { try receiveAll($0, until: deadline) }
        let count = Int(UInt32(bigEndian: length))
        guard count <= limit else { throw Failure.invalidLength }
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { try receiveAll($0, until: deadline) }
        return data
    }

    private func receiveAll(_ bytes: UnsafeMutableRawBufferPointer, until deadline: TimeInterval) throws {
        guard let base = bytes.baseAddress else { return }
        var offset = 0
        while offset < bytes.count {
            try waitForInput(until: deadline)
            let received = Darwin.recv(fd, base.advanced(by: offset), bytes.count - offset, MSG_DONTWAIT)
            if received > 0 { offset += received }
            else if received == 0 || errno == ECONNRESET { throw Failure.closed }
            else if errno != EAGAIN && errno != EINTR { throw Failure.system(errno) }
        }
    }
}
