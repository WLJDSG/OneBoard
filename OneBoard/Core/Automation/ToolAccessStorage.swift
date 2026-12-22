import Darwin
import Foundation

/// 独立的本机目录不进入业务数据库、偏好导出或云同步。所有磁盘操作在后台执行。
enum MCPPrivateFiles {
    static var home: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.oneboard.mac.ToolAccess", isDirectory: true)
    }

    static func prepare(_ root: URL) throws {
        var root = root
        guard mkdir(root.path, 0o700) == 0 || errno == EEXIST else { throw AutomationFailure(.denied) }
        try validate(root)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
    }

    static func validate(_ root: URL) throws {
        var st = stat()
        guard lstat(root.path, &st) == 0, st.st_uid == geteuid(), st.st_mode & S_IFMT == S_IFDIR,
              st.st_mode & 0o077 == 0 else { throw AutomationFailure(.denied) }
    }

    static func read(_ file: URL, limit: Int = 512 * 1024, privateOnly: Bool = true) throws -> Data? {
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        if fd == -1 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw AutomationFailure(.denied) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_nlink == 1, info.st_size >= 0, info.st_size <= limit,
              info.st_mode & (privateOnly ? 0o7077 : 0o7022) == 0
        else { throw AutomationFailure(.denied) }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count == info.st_size else { throw AutomationFailure(.conflict) }
        return data
    }

    static func stage(_ data: Data, in directory: URL, permissions: mode_t = 0o600, id: UUID = UUID()) throws -> URL {
        let path = directory.appendingPathComponent(".oneboard-\(id.uuidString).tmp")
        let fd = open(path.path, O_WRONLY | O_CREAT | O_CLOEXEC | O_EXCL | O_NOFOLLOW_ANY, 0o600)
        guard fd >= 0 else { throw AutomationFailure(.denied) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try file.write(contentsOf: data)
            guard fchmod(fd, permissions) == 0 else { throw AutomationFailure(.denied) }
            try file.synchronize()
            try file.close()
            return path
        } catch {
            try? file.close()
            unlink(path.path)
            throw error
        }
    }

    static func save(_ data: Data, at file: URL) throws {
        let directory = file.deletingLastPathComponent()
        try prepare(directory)
        let staged = try stage(data, in: directory)
        guard renamex_np(staged.path, file.path, UInt32(RENAME_NOFOLLOW_ANY)) == 0 else {
            unlink(staged.path)
            throw AutomationFailure(.denied)
        }
    }
}

final class ToolAccessStorage: @unchecked Sendable {
    private let directory: URL
    private var file: URL { directory.appendingPathComponent("access-v1.json") }
    private let queue = DispatchQueue(label: "com.oneboard.automation.audit", qos: .utility)
    private let lock = NSLock()
    private var pending: ToolAccessState?
    private var writing = false

    init(directory: URL = MCPPrivateFiles.home) { self.directory = directory }

    @concurrent
    func load() async throws -> ToolAccessState {
        var info = stat()
        if lstat(directory.path, &info) != 0 && errno == ENOENT { return ToolAccessState() }
        try MCPPrivateFiles.validate(directory)
        guard let data = try MCPPrivateFiles.read(file) else { return ToolAccessState() }
        var state = try JSONDecoder().decode(ToolAccessState.self, from: data)
        let count = state.activity.count
        state.prune(now: .now)
        if state.activity.count != count { try write(state) }
        return state
    }

    private func write(_ state: ToolAccessState) throws {
        try MCPPrivateFiles.save(JSONEncoder().encode(state), at: file)
    }

    /// 并发请求共用一份待写快照，磁盘变慢时不堆积任务。
    func save(_ state: ToolAccessState, failed: @escaping @MainActor @Sendable () -> Void) {
        let submit = lock.withLock {
            pending = state
            guard !writing else { return false }
            writing = true
            return true
        }
        guard submit else { return }
        queue.async { [self] in
            while let state = lock.withLock({ () -> ToolAccessState? in
                guard let next = pending else { writing = false; return nil }
                pending = nil
                return next
            }) {
                do { try write(state) } catch {
                    lock.withLock { pending = nil; writing = false }
                    DispatchQueue.main.async { failed() }
                    return
                }
            }
        }
    }

    var isWriting: Bool { lock.withLock { writing } }
    func flush() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }
}
