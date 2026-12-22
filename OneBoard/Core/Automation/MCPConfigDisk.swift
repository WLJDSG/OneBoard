import Darwin
import Foundation
import OneBoardMCPTransport

/// 在原目录中原子交换文件。交换后复查实际换出的旧文件，发现并发修改就换回。
struct MCPConfigDisk: Sendable {
    struct Image: Equatable, Sendable {
        let data: Data?
        let mode: mode_t
    }

    let home: URL
    let file: URL
    private let redirect: Redirect?

    /// 允许迁移整个客户端目录，但只跟随位于用户主目录下的一个已知入口。
    /// 写操作始终指向核对过的物理目录。文件本身和中间目录不允许再次跳转。
    private struct Redirect: Sendable, Equatable {
        let source, destination: URL
        let device: dev_t
        let inode: ino_t

        init?(_ source: URL, home: URL) {
            var link = stat()
            guard lstat(source.path, &link) == 0, link.st_mode & S_IFMT == S_IFLNK, link.st_uid == geteuid(),
                  let raw = try? FileManager.default.destinationOfSymbolicLink(atPath: source.path),
                  let resolved = realpath(source.path, nil) else { return nil }
            defer { free(resolved) }
            let target = URL(fileURLWithPath: raw, isDirectory: true, relativeTo: home).absoluteURL.standardized
            var info = stat()
            guard target.path == String(cString: resolved), target.path != home.path,
                  target.pathComponents.starts(with: home.pathComponents),
                  lstat(target.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
                  info.st_mode & 0o022 == 0 else { return nil }
            self.source = source
            destination = target
            device = link.st_dev
            inode = link.st_ino
        }
    }

    init(home: URL, file: URL, profile: MCPProfile? = nil) {
        self.home = home
        if let profile {
            let route = MCPClientDiscovery.location(profile)
            let source = home.appendingPathComponent(route.root, isDirectory: true)
            if file.path == source.appendingPathComponent(route.file).path, let mapped = Redirect(source, home: home) {
                redirect = mapped
                self.file = mapped.destination.appendingPathComponent(route.file)
                return
            }
        }
        redirect = nil
        self.file = file
    }

    private func verifyRedirect() throws {
        if let redirect, Redirect(redirect.source, home: home) != redirect { throw ClientConfigError.changed }
    }

    func checkPath(create: Bool) throws {
        try verifyRedirect()
        let directory = file.deletingLastPathComponent()
        // 先做纯路径比较，再逐级 lstat。standardizedFileURL 会把现存的 /private/var 改写为符号链接 /var。
        let root = home.standardized.pathComponents
        let parts = directory.standardized.pathComponents
        guard home.isFileURL, file.isFileURL, home.path == home.standardized.path,
              parts.starts(with: root), directory.path == directory.standardized.path,
              file.path == file.standardized.path, !file.lastPathComponent.isEmpty else {
            throw ClientConfigError.unsafe
        }
        var path = home
        for part in parts.dropFirst(root.count) {
            path.appendPathComponent(part, isDirectory: true)
            var info = stat()
            if lstat(path.path, &info) != 0 {
                guard errno == ENOENT else { throw ClientConfigError.unsafe }
                if !create { return }
                guard mkdir(path.path, 0o700) == 0, lstat(path.path, &info) == 0 else { throw ClientConfigError.unsafe }
            }
            guard info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o022 == 0
            else { throw ClientConfigError.unsafe }
        }
    }

    func read(_ url: URL? = nil) throws -> Image {
        let target = url ?? file
        var info = stat()
        if lstat(target.path, &info) < 0, errno == ENOENT { return Image(data: nil, mode: 0o600) }
        guard info.st_uid == geteuid(), info.st_nlink == 1, info.st_mode & S_IFMT == S_IFREG,
              info.st_mode & 0o7022 == 0 else { throw ClientConfigError.unsafe }
        guard info.st_size <= 220 * 1024 else { throw ClientConfigError.tooLarge }
        guard let data = try MCPPrivateFiles.read(target, limit: 220 * 1024, privateOnly: false) else {
            throw ClientConfigError.changed
        }
        return Image(data: data, mode: info.st_mode & 0o777)
    }

    func temporary(_ id: UUID) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(".oneboard-\(id.uuidString).tmp")
    }

    private func move(_ from: URL, _ to: URL, swap: Bool) throws {
        let flags = UInt32(RENAME_NOFOLLOW_ANY | (swap ? RENAME_SWAP : RENAME_EXCL))
        guard renamex_np(from.path, to.path, flags) == 0 else { throw ClientConfigError.changed }
    }

    func replace(_ before: Image, with after: Image, staging id: UUID, validate: (Image) throws -> Void) throws {
        try checkPath(create: true)
        let tmp = temporary(id)
        guard try read() == before, !FileManager.default.fileExists(atPath: tmp.path) else {
            throw ClientConfigError.changed
        }
        if let payload = after.data {
            _ = try MCPPrivateFiles.stage(payload, in: file.deletingLastPathComponent(), permissions: after.mode, id: id)
        }
        let swap = before.data != nil && after.data != nil
        do {
            try verifyRedirect()
            if after.data == nil { try move(file, tmp, swap: false) }
            else { try move(tmp, file, swap: swap) }
        } catch {
            if after.data != nil, (try? read(tmp)) == after { unlink(tmp.path) }
            throw error
        }
        do {
            try verifyRedirect()
            let result = try read()
            guard result == after, try read(tmp) == before else { throw ClientConfigError.changed }
            try validate(result)
            try verifyRedirect()
        } catch {
            // 目标又被写过时，保留原件与恢复信息；绝不拿旧快照覆盖新内容。
            guard (try? read()) == after else { throw ClientConfigError.interrupted }
            if after.data == nil { try move(tmp, file, swap: false) }
            else {
                try move(file, tmp, swap: swap)
                guard try read(tmp) == after else { throw ClientConfigError.interrupted }
                unlink(tmp.path)
            }
            throw error
        }
        // 有些编辑器会继续写入旧文件描述符。保留并发写入后的原件以便人工核对。
        guard try read() == after else { throw ClientConfigError.interrupted }
        if before.data != nil {
            guard try read(tmp) == before, unlink(tmp.path) == 0 else { throw ClientConfigError.interrupted }
        }
    }
}
