#if ONEBOARD_SDK_TESTING
import Foundation

/// 只随独立开发测试目标编译。依赖由宿主注入，适配器不能从用户 MCP 反序列化。
@MainActor public protocol OneBoardPluginTestAdapter {
    associatedtype Action
    associatedtype Result
    associatedtype State: Equatable
    func perform(_ action: Action) async throws -> Result
    func snapshot() throws -> State
    func stop()
}

/// 只接受测试进程私有的空目录。宿主另需使用操作系统沙箱隔离文件、同步和网络。
public struct OneBoardPluginTestFiles: Sendable {
    public let root: URL
    public var database: URL { root.appendingPathComponent("fixture.sqlite") }
    public var preferences: URL { root.appendingPathComponent("fixture.json") }
    public var files: URL { root.appendingPathComponent("files", isDirectory: true) }

    public init(emptyDirectory: URL, runID: UUID) throws {
        let env = ProcessInfo.processInfo.environment
        let fm = FileManager.default
        guard emptyDirectory.isFileURL, emptyDirectory.lastPathComponent == runID.uuidString,
              emptyDirectory.standardized.path == emptyDirectory.resolvingSymlinksInPath().path,
              env["HOME"] == emptyDirectory.path, env["CFFIXED_USER_HOME"] == emptyDirectory.path,
              try fm.contentsOfDirectory(atPath: emptyDirectory.path).isEmpty else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let attributes = try fm.attributesOfItem(atPath: emptyDirectory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.posixPermissions] as? Int == 0o700,
              attributes[.ownerAccountID] as? Int == Int(geteuid()) else { throw CocoaError(.fileWriteNoPermission) }
        root = emptyDirectory
        try fm.createDirectory(at: files, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
}

/// 每条开发测试连接独立持有。句柄只映射进程内对象，测试插件不能传路径、授权或清理参数。
@MainActor public final class OneBoardPluginTestHandles<Value> {
    public enum AccessError: Error { case denied, busy }
    private struct Entry {
        let value: Value
        var touched: TimeInterval
        var inUse = false
    }
    private let subject: UUID
    private let connection: UUID
    private let now: () -> TimeInterval
    private var entries = [UUID: Entry]()
    private var stopped = false

    public init(subject: UUID, connection: UUID,
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.subject = subject
        self.connection = connection
        now = clock
    }

    private func expire(at time: TimeInterval) {
        entries = entries.filter { $0.value.inUse || (0..<300).contains(time - $0.value.touched) }
    }

    public func insert(_ value: Value) throws -> UUID {
        guard !stopped else { throw AccessError.denied }
        let time = now()
        expire(at: time)
        if entries.count >= 16 {
            guard let oldest = entries.filter({ !$0.value.inUse }).min(by: { $0.value.touched < $1.value.touched }) else {
                throw AccessError.busy
            }
            entries[oldest.key] = nil
        }
        let id = UUID()
        entries[id] = Entry(value: value, touched: time)
        return id
    }

    public func withValue<T>(_ id: UUID, subject: UUID, connection: UUID,
                             _ use: @MainActor (Value) async throws -> T) async throws -> T {
        guard !stopped, subject == self.subject, connection == self.connection else { throw AccessError.denied }
        expire(at: now())
        guard let entry = entries[id] else { throw AccessError.denied }
        guard !entry.inUse else { throw AccessError.busy }
        entries[id]?.inUse = true
        defer {
            entries[id]?.touched = now()
            entries[id]?.inUse = false
        }
        try Task.checkCancellation()
        let result = try await use(entry.value)
        try Task.checkCancellation()
        guard !stopped else { throw AccessError.denied }
        return result
    }

    public func stop() {
        stopped = true
        entries.removeAll()
    }
}
#endif
