import Darwin
import Foundation

package enum LocalTransportFailure: Error { case unavailable, unauthorized, busy }

/// 同一登录用户下按应用目录隔离，同一个包内的宿主与桥接程序共用该地址。
package struct LocalEndpoint: Sendable {
    package let bundle: URL
    package let path: String
    private let directory: String

    package init(bundle: URL) throws {
        let root = bundle.resolvingSymlinksInPath().standardizedFileURL
        var info = stat()
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        guard n > 1, n <= buffer.count, stat(root.path, &info) == 0, root.pathExtension == "app" else {
            throw LocalTransportFailure.unavailable
        }
        self.bundle = root
        let parent = URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
        directory = parent.appendingPathComponent("ob-mcp-\(info.st_dev)-\(info.st_ino)").path
        path = directory + "/stdio"
        guard path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
            throw LocalTransportFailure.unavailable
        }
    }

    private func verifyDirectory() throws {
        var st = stat()
        guard lstat(directory, &st) == 0, st.st_uid == geteuid(),
              st.st_mode & S_IFMT == S_IFDIR, st.st_mode & 0o077 == 0 else {
            throw LocalTransportFailure.unauthorized
        }
    }

    private func makeStream(connecting: Bool) throws -> Int32 {
        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path.utf8CString.map { UInt8(bitPattern: $0) }) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LocalTransportFailure.unavailable }
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                connecting ? Darwin.connect(fd, address, socklen_t(MemoryLayout<sockaddr_un>.size))
                           : Darwin.bind(fd, address, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else {
            close(fd)
            throw LocalTransportFailure.unavailable
        }
        return fd
    }

    package func dial() throws -> Int32 {
        try verifyDirectory()
        try verifySocket()
        return try makeStream(connecting: true)
    }

    private func verifySocket() throws {
        var st = stat()
        guard lstat(path, &st) == 0, st.st_uid == geteuid(), st.st_mode & S_IFMT == S_IFSOCK,
              st.st_mode & 0o077 == 0 else { throw LocalTransportFailure.unavailable }
    }

    package final class Listener: @unchecked Sendable {
        package let fd: Int32
        private let lockFD: Int32
        private let endpoint: LocalEndpoint

        fileprivate init(_ endpoint: LocalEndpoint, _ fd: Int32, _ lockFD: Int32) {
            self.fd = fd
            self.lockFD = lockFD
            self.endpoint = endpoint
        }

        deinit {
            close(fd)
            if (try? endpoint.verifySocket()) != nil { unlink(endpoint.path) }
            close(lockFD)
        }
    }

    package func listen() throws -> Listener {
        guard mkdir(directory, 0o700) == 0 || errno == EEXIST else { throw LocalTransportFailure.unavailable }
        try verifyDirectory()
        let lockFD = open(directory, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard lockFD >= 0 else { throw LocalTransportFailure.unavailable }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else { close(lockFD); throw LocalTransportFailure.busy }
        do {
            if access(path, F_OK) == 0 {
                try verifySocket()
                guard unlink(path) == 0 else { throw LocalTransportFailure.unavailable }
            }
            let fd = try makeStream(connecting: false)
            guard chmod(path, 0o600) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0, Darwin.listen(fd, 4) == 0 else {
                close(fd)
                unlink(path)
                throw LocalTransportFailure.unavailable
            }
            return Listener(self, fd, lockFD)
        } catch {
            close(lockFD)
            throw error
        }
    }
}
