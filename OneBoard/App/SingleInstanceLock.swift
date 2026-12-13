import Darwin
import Foundation

@_silgen_name("flock")
private func sysFlock(_ fd: Int32, _ operation: Int32) -> Int32

/// 主进程独占文件锁，防止自更新或重复启动时出现多个 OneBoard 主实例。
public final class SingleInstanceLock {
    private var fileDescriptor: Int32
    private static var activeProcessLock: SingleInstanceLock?

    private init(fileDescriptor: Int32) {
        self.fileDescriptor = fileDescriptor
    }

    deinit {
        release()
    }

    public static func defaultLockURL() -> URL {
        AppStoragePaths.singleInstanceLockFile
    }

    public static func registerProcessLock(_ lock: SingleInstanceLock) {
        activeProcessLock = lock
    }

    public static func releaseProcessLock() {
        activeProcessLock?.release()
        activeProcessLock = nil
    }

    public static func acquire(lockURL: URL? = nil, retryTimeout: TimeInterval = 0) -> SingleInstanceLock? {
        let url = lockURL ?? defaultLockURL()
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let deadline = retryTimeout > 0 ? Date().addingTimeInterval(retryTimeout) : Date.distantPast
        while true {
            let fd = Darwin.open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
            guard fd >= 0 else { return nil }

            if sysFlock(fd, LOCK_EX | LOCK_NB) == 0 {
                return SingleInstanceLock(fileDescriptor: fd)
            }
            Darwin.close(fd)
            guard retryTimeout > 0, Date() < deadline else {
                return nil
            }
            usleep(50_000)
        }
    }

    public func release() {
        guard fileDescriptor >= 0 else { return }
        _ = sysFlock(fileDescriptor, LOCK_UN)
        Darwin.close(fileDescriptor)
        fileDescriptor = -1
    }
}
