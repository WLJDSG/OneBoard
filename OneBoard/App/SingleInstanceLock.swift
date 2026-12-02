import Darwin
import Foundation

@_silgen_name("flock")
private func sysFlock(_ fd: Int32, _ operation: Int32) -> Int32

/// 主进程独占文件锁，防止自更新或重复启动时出现多个 OneBoard 主实例。
public final class SingleInstanceLock {
    private var fileDescriptor: Int32

    private init(fileDescriptor: Int32) {
        self.fileDescriptor = fileDescriptor
    }

    deinit {
        release()
    }

    public static func defaultLockURL() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.oneboard.mac"
        return base.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("oneboard.instance.lock")
    }

    public static func acquire(lockURL: URL? = nil) -> SingleInstanceLock? {
        let url = lockURL ?? defaultLockURL()
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fd = Darwin.open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return nil }

        if sysFlock(fd, LOCK_EX | LOCK_NB) != 0 {
            Darwin.close(fd)
            return nil
        }

        return SingleInstanceLock(fileDescriptor: fd)
    }

    public func release() {
        guard fileDescriptor >= 0 else { return }
        _ = sysFlock(fileDescriptor, LOCK_UN)
        Darwin.close(fileDescriptor)
        fileDescriptor = -1
    }
}
