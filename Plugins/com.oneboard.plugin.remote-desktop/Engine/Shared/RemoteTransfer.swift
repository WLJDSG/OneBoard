import CryptoKit
import Darwin
import Foundation
#if os(macOS)
import AppKit
#endif

/// One reliable, ordered WebRTC file channel. Approval is local and independent
/// from the viewing and input leases. Do not deliver data from other channels.
@MainActor
final class RemoteTransfer {
    var send: (Data) -> Bool = { _ in false }
    var buffered: () -> UInt64 = { 0 }
    var report: (String) -> Void = { _ in }
    var canReceive: () -> Bool = { false }
    var unattendedInbox: () -> Bool = { false }
    // The host revokes control and releases all keys before showing the panel.
    var prepareToReceive: () -> Void = {}
    var finishedReceiving: () -> Void = {}

    private static weak var owner: RemoteTransfer?
    private var active: Batch?
    private var task: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    #if os(macOS)
    private var panel: NSSavePanel?
    private var earliestOffer = ContinuousClock.now
    #endif

    private final class Batch {
        let id: Data
        let receiving: Bool
        let automatic: Bool
        let queue = AsyncStream<FilePacket>.makeStream(bufferingPolicy: .bufferingOldest(10))
        var deadline = ContinuousClock.now + .seconds(120)
        var acceptingData = false

        init(id: Data, receiving: Bool, automatic: Bool = false) {
            self.id = id
            self.receiving = receiving
            self.automatic = automatic
        }
    }

    func sendFile(_ url: URL) {
        guard Self.owner == nil else { return report("已有文件正在传输") }
        report("")
        let id = withUnsafeBytes(of: UUID().uuid) { Data($0) }
        let batch = Batch(id: id, receiving: false)
        run(batch) { try await self.upload(url, batch) }
    }

    func receive(_ data: Data) {
        guard let packet = FilePacket(data) else {
            if let batch = active { finish(batch, message: "文件消息格式错误", abort: true) }
            return
        }
        if let batch = active {
            guard batch.id == packet.id else { return }
            if packet.kind == .cancel {
                finish(batch, message: "对方已取消传输", abort: false)
                return
            }
            guard batch.acceptingData else {
                finish(batch, message: "未确认接收文件", abort: true)
                return
            }
            guard case .enqueued = batch.queue.continuation.yield(packet) else {
                finish(batch, message: "接收缓冲区已满，传输已取消", abort: true)
                return
            }
            return
        }
        #if os(macOS)
        guard packet.kind == .offer else { return }
        guard Self.owner == nil, canReceive(), ContinuousClock.now >= earliestOffer,
              FilePacket.allowedSize(packet.offset),
              let name = String(data: packet.body, encoding: .utf8), FilePacket.allowedName(name) else {
            _ = send(FilePacket.encode(.cancel, packet.id))
            return
        }
        earliestOffer = .now + .seconds(5)
        let automatic = unattendedInbox()
        guard !automatic || InboxPolicy.allowedName(name) else {
            _ = send(FilePacket.encode(.cancel, packet.id))
            report(FileFailure.unsupported.rawValue)
            return
        }
        let batch = Batch(id: packet.id, receiving: true, automatic: automatic)
        run(batch) { try await self.download(name, packet.offset, batch) }
        #endif
    }

    func cancel() {
        if let batch = active { finish(batch, message: "传输已取消", abort: true) }
    }

    private func run(_ batch: Batch, operation: @escaping @MainActor () async throws -> String) {
        Self.owner = self
        active = batch
        watchdog = Task { [weak self] in
            let hardLimit = ContinuousClock.now + .seconds(3_600)
            while !Task.isCancelled, self?.active === batch {
                if ContinuousClock.now >= min(hardLimit, batch.deadline) {
                    self?.finish(batch, message: "文件传输超时", abort: true)
                    return
                }
                if self?.permitted(batch) != true {
                    self?.finish(batch, message: "接收授权已结束", abort: true)
                    return
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        task = Task {
            guard active === batch else { return }
            do {
                let result = try await operation()
                finish(batch, message: result, abort: false)
            } catch {
                let message = (error as? FileFailure)?.rawValue ?? "文件读写失败，请检查权限和剩余空间"
                finish(batch, message: message, abort: true)
            }
        }
        if batch.receiving { prepareToReceive() }
    }

    private func finish(_ batch: Batch, message: String, abort: Bool) {
        guard active === batch else { return }
        active = nil
        batch.queue.continuation.finish()
        watchdog?.cancel()
        watchdog = nil
        task?.cancel()
        task = nil
        #if os(macOS)
        panel?.cancel(nil)
        panel = nil
        #endif
        if abort { _ = send(FilePacket.encode(.cancel, batch.id)) }
        if batch.receiving { finishedReceiving() }
        Self.owner = nil
        report(message)
    }

    private func check(_ batch: Batch) throws {
        try Task.checkCancellation()
        guard active === batch, permitted(batch) else { throw FileFailure.cancelled }
    }

    private func permitted(_ batch: Batch) -> Bool {
        !batch.receiving || (canReceive() && (!batch.automatic || unattendedInbox()))
    }

    private func emit(_ kind: FilePacket.Kind, _ batch: Batch, _ offset: UInt64 = 0, _ body: Data = Data()) throws {
        try check(batch)
        guard send(FilePacket.encode(kind, batch.id, offset, body)) else { throw FileFailure.disconnected }
    }

    private func upload(_ url: URL, _ batch: Batch) async throws -> String {
        let disk = TransferDisk()
        let total = try await disk.openSource(url)
        batch.acceptingData = true
        try emit(.offer, batch, total, Data(url.lastPathComponent.utf8))
        report("等待对方确认接收")
        var accepted = false
        var sentDigest = false
        var offset: UInt64 = 0
        var pending: [UInt64] = []
        for await packet in batch.queue.stream {
            try check(batch)
            guard packet.body.isEmpty else { throw FileFailure.invalid }
            switch packet.kind {
            case .accept where !accepted && packet.offset == 0:
                accepted = true
                report("正在发送文件")
            case .ack where accepted && pending.first == packet.offset:
                pending.removeFirst()
            case .complete where sentDigest && packet.offset == total:
                return "对方已保存文件"
            default:
                throw FileFailure.invalid
            }
            batch.deadline = .now + .seconds(30)
            // Eight outstanding pieces fit below 128 KiB. Never queue more reads
            // while waiting for the receiver's writes or the channel to drain.
            while offset < total && pending.count < 8 {
                if ob_remote_file_writable_v1(buffered(), 0) == 0 {
                    while ob_remote_file_writable_v1(buffered(), 1) == 0 {
                        try check(batch)
                        try await Task.sleep(for: .milliseconds(40))
                    }
                }
                let length = FilePacket.partSize(total, offset)
                let payload = try await disk.read(length)
                try emit(.part, batch, offset, payload)
                offset += UInt64(length)
                pending.append(offset)
            }
            if offset == total && pending.isEmpty && !sentDigest {
                let digest = try await disk.digest()
                try emit(.digest, batch, total, digest)
                sentDigest = true
                batch.deadline = .now + .seconds(120)
            }
        }
        throw FileFailure.cancelled
    }

    #if os(macOS)
    private func confirm(_ name: String, _ total: UInt64, _ batch: Batch) async throws -> URL {
        let prompt = NSSavePanel()
        prompt.title = "接收远程文件"
        prompt.nameFieldStringValue = name
        prompt.isExtensionHidden = false
        prompt.canSelectHiddenExtension = false
        prompt.message = "大小 \(ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file))，请选择新的文件名和保存位置。"
        panel = prompt
        let response = await withCheckedContinuation { continuation in
            prompt.begin { continuation.resume(returning: $0) }
        }
        try check(batch)
        panel = nil
        guard response == .OK, let url = prompt.url else { throw FileFailure.cancelled }
        return url
    }

    private func download(_ name: String, _ total: UInt64, _ batch: Batch) async throws -> String {
        try check(batch)
        let disk = TransferDisk()
        if batch.automatic {
            try await disk.openInbox(name, total: total)
        } else {
            let url = try await confirm(name, total, batch)
            try await disk.openDestination(url, total: total)
        }
        batch.acceptingData = true
        try emit(.accept, batch)
        report("正在接收文件")
        var offset: UInt64 = 0
        batch.deadline = .now + .seconds(30)
        for await packet in batch.queue.stream {
            try check(batch)
            switch packet.kind {
            case .part:
                guard packet.body.count == FilePacket.partSize(total, offset),
                      ob_remote_file_region_v1(total, offset, packet.offset, UInt32(packet.body.count),
                                               UInt32(FilePacket.header)) == 1 else { throw FileFailure.invalid }
                try await disk.write(packet.body)
                offset += UInt64(packet.body.count)
                try emit(.ack, batch, offset)
                batch.deadline = .now + .seconds(30)
            case .digest where packet.offset == total && offset == total && packet.body.count == 32:
                batch.deadline = .now + .seconds(120)
                try await disk.verify(total, packet.body)
                try check(batch)
                try await disk.publish()
                guard active === batch, send(FilePacket.encode(.complete, batch.id, total)) else {
                    return "文件已保存，回执未送达"
                }
                return batch.automatic ? "文件已保存到“下载”中的 OneBoard Remote" : "文件已保存"
            default:
                throw FileFailure.invalid
            }
        }
        throw FileFailure.cancelled
    }
    #endif
}

private enum FileFailure: String, Error {
    case invalid = "文件传输数据无效"
    case cancelled = "传输已取消"
    case disconnected = "文件通道不可用"
    case file = "请选择不超过 200 MiB 的普通文件"
    case noSpace = "可用空间不足或无法确认剩余空间"
    case exists = "已存在同名文件，请选择其他名称"
    case verification = "文件校验失败，已取消保存"
    case quarantine = "无法设置文件隔离标记，已取消保存"
    case unsupported = "不支持自动接收此文件类型"
    case unsafeFolder = "无法安全打开“下载”中的 OneBoard Remote 文件夹"
    case write = "无法保存文件，请检查目录权限"
}

/// All integers are big endian. The offer carries an untrusted display name,
/// never a relative path. Offsets are absolute and an ACK covers a single part.
struct FilePacket: Sendable {
    enum Kind: UInt8, Sendable { case offer = 1, accept, part, ack, digest, complete, cancel }
    static let header = 26
    static let maxPayload = 16_384 - header
    let kind: Kind
    let id: Data
    let offset: UInt64
    let body: Data

    static func allowedSize(_ total: UInt64) -> Bool {
        total == 0 || ob_remote_file_region_v1(total, 0, 0, 1, UInt32(header)) == 1
    }

    static func partSize(_ total: UInt64, _ offset: UInt64) -> Int {
        guard offset < total else { return 0 }
        let logical = 256 * 1024 - Int(offset % (256 * 1024))
        return Int(min(total - offset, UInt64(maxPayload), UInt64(logical)))
    }

    static func allowedName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 255 && name.first != "." &&
        name.trimmingCharacters(in: .whitespacesAndNewlines) == name &&
        !name.contains("/") && !name.contains("\\") && !name.contains(":") &&
        name.unicodeScalars.allSatisfy {
            $0.properties.generalCategory != .control && $0.properties.generalCategory != .format &&
            $0.properties.generalCategory != .lineSeparator && $0.properties.generalCategory != .paragraphSeparator
        }
    }

    init?(_ data: Data) {
        guard (Self.header...16_384).contains(data.count), data.first == 1,
              let kind = Kind(rawValue: data[data.startIndex + 1]) else { return nil }
        let id = Data(data.dropFirst(2).prefix(16))
        guard id.contains(where: { $0 != 0 }) else { return nil }
        self.kind = kind
        self.id = id
        self.offset = data.withUnsafeBytes { UInt64(bigEndian: $0.loadUnaligned(fromByteOffset: 18, as: UInt64.self)) }
        self.body = data.dropFirst(Self.header)
    }

    static func encode(_ kind: Kind, _ id: Data, _ offset: UInt64 = 0, _ body: Data = Data()) -> Data {
        var result = Data(capacity: header + body.count)
        result.append(1)
        result.append(kind.rawValue)
        result.append(id)
        withUnsafeBytes(of: offset.bigEndian) { result.append(contentsOf: $0) }
        result.append(body)
        return result
    }
}

/// File descriptors and hashing stay on the disk actor. Only a picker URL may
/// start a security scope. Never resolve or open a peer-supplied path.
private actor TransferDisk {
    private var scope: URL?
    private var handle: FileHandle?
    private var hash = SHA256()
    #if os(macOS)
    private var destination: URL?
    private var scratch: URL?
    private var scratchDirectory: URL?
    private var inbox: InboxDestination?
    #endif

    private func access(_ url: URL) throws {
        try Task.checkCancellation()
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              FilePacket.allowedName(url.lastPathComponent) else { throw FileFailure.file }
        if url.startAccessingSecurityScopedResource() { scope = url }
    }

    func openSource(_ url: URL) throws -> UInt64 {
        try access(url)
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw FileFailure.file }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 0, FilePacket.allowedSize(UInt64(info.st_size)) else { throw FileFailure.file }
        return UInt64(info.st_size)
    }

    func read(_ length: Int) throws -> Data {
        try Task.checkCancellation()
        guard let chunk = try handle?.read(upToCount: length), chunk.count == length else {
            throw FileFailure.verification
        }
        hash.update(data: chunk)
        return chunk
    }

    func digest() throws -> Data {
        try Task.checkCancellation()
        guard let handle, try handle.read(upToCount: 1)?.isEmpty != false else { throw FileFailure.verification }
        return Data(hash.finalize())
    }

    #if os(macOS)
    func openInbox(_ name: String, total: UInt64) throws {
        try Task.checkCancellation()
        let target = try InboxDestination(name: name)
        inbox = target
        let fd = try target.create(total: total)
        try prepare(fd)
    }

    func openDestination(_ url: URL, total: UInt64) throws {
        try access(url)
        var existing = stat()
        guard lstat(url.path, &existing) != 0, errno == ENOENT else { throw FileFailure.exists }
        let folder = url.deletingLastPathComponent()
        let volume = try folder.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        guard let free = volume.volumeAvailableCapacity, free >= Int(total) + 1_048_576 else {
            throw FileFailure.noSpace
        }
        // The OS selects a private temporary directory on the same volume so
        // the final no-replace rename is atomic, including on external storage.
        let directory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                    appropriateFor: url, create: true)
        scratchDirectory = directory
        let file = directory.appendingPathComponent(UUID().uuidString + ".partial")
        let fd = Darwin.open(file.path, O_RDWR | O_CLOEXEC | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw FileFailure.write }
        scratch = file
        destination = url
        try prepare(fd)
    }

    private func prepare(_ fd: Int32) throws {
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let timestamp = String(Int(Date().timeIntervalSince1970), radix: 16)
        let flag = Data("0081;\(timestamp);OneBoard;\(UUID().uuidString)".utf8)
        let status = flag.withUnsafeBytes {
            fsetxattr(fd, "com.apple.quarantine", $0.baseAddress, $0.count, 0, XATTR_CREATE)
        }
        guard status == 0 else { throw FileFailure.quarantine }
    }

    func write(_ data: Data) throws {
        try Task.checkCancellation()
        guard let handle else { throw FileFailure.write }
        try handle.write(contentsOf: data)
    }

    func verify(_ total: UInt64, _ digest: Data) throws {
        guard let handle else { throw FileFailure.write }
        try Task.checkCancellation()
        try handle.synchronize()
        try handle.seek(toOffset: 0)
        var left = Int(total)
        var prefix = Data()
        while left > 0 {
            let chunk = try read(min(left, 256 * 1024))
            if inbox != nil && prefix.isEmpty { prefix = chunk.prefix(4_096) }
            left -= chunk.count
        }
        guard try self.digest() == digest else { throw FileFailure.verification }
        if let inbox, !InboxPolicy.matches(inbox.name, prefix) { throw FileFailure.unsupported }
    }

    func publish() throws {
        if let inbox, let handle {
            try inbox.publish(handle.fileDescriptor)
            try? handle.close()
            self.handle = nil
            return
        }
        guard let scratch, let destination, let handle else { throw FileFailure.write }
        try handle.close()
        self.handle = nil
        try Task.checkCancellation()
        guard renamex_np(scratch.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? FileFailure.exists : FileFailure.write
        }
        self.scratch = nil
        RemoteHostBridge.stageFile(at: destination)
    }
    #endif

    deinit {
        try? handle?.close()
        #if os(macOS)
        if let scratch { unlink(scratch.path) }
        if let scratchDirectory { rmdir(scratchDirectory.path) }
        #endif
        scope?.stopAccessingSecurityScopedResource()
    }
}

#if os(macOS)
/// Automatic receipt is narrower than a file the user explicitly names in
/// NSSavePanel. Unknown types, script suffixes and mismatched signatures fail.
enum InboxPolicy {
    private static let extensions: Set<String> = [
        "txt", "pdf", "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "mp4", "mov", "m4v"
    ]

    static func allowedName(_ name: String) -> Bool {
        guard FilePacket.allowedName(name), let dot = name.lastIndex(of: "."), dot != name.startIndex else {
            return false
        }
        let stem = name[..<dot]
        guard !stem.hasSuffix("."), !stem.hasSuffix(" ") else { return false }
        return extensions.contains(name[name.index(after: dot)...].lowercased())
    }

    static func matches(_ name: String, _ prefix: Data) -> Bool {
        guard allowedName(name) else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        let header = Array(prefix.prefix(12))
        func at(_ offset: Int, _ value: String) -> Bool { header.dropFirst(offset).starts(with: value.utf8) }
        switch ext {
        case "txt":
            // Reject script interpreters, executable headers and binary data.
            let text = prefix.starts(with: [0xef, 0xbb, 0xbf]) ? prefix.dropFirst(3) : prefix
            guard !text.starts(with: "#!".utf8), !text.starts(with: "MZ".utf8),
                  !text.contains(where: { ($0 < 32 && $0 != 9 && $0 != 10 && $0 != 13) || $0 == 127 })
            else { return false }
            // The bounded prefix can end within a multibyte scalar.
            if String(data: text, encoding: .utf8) != nil { return true }
            guard prefix.count == 4_096 else { return false }
            return (1...3).contains { String(data: text.dropLast($0), encoding: .utf8) != nil }
        case "pdf": return at(0, "%PDF-")
        case "png": return header.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
        case "jpg", "jpeg": return header.starts(with: [255, 216, 255])
        case "gif": return at(0, "GIF87a") || at(0, "GIF89a")
        case "webp": return at(0, "RIFF") && at(8, "WEBP")
        default:
            guard header.count == 12, header[0] == 0, header[1] == 0, at(4, "ftyp") else { return false }
            let brand = String(decoding: header[8...11], as: UTF8.self)
            switch ext {
            case "heic", "heif": return ["mif1", "msf1", "heic", "heix", "hevc", "hevx"].contains(brand)
            case "avif": return ["avif", "avis"].contains(brand)
            case "mp4", "mov", "m4v": return ["isom", "iso2", "mp41", "mp42", "avc1", "qt  ", "M4V "].contains(brand)
            default: return false
            }
        }
    }
}

/// Use the local account's fixed Downloads directory. Each path element is
/// opened separately, without following links. A directory swap or a name
/// collision before publication must never redirect the final file.
private final class InboxDestination {
    let name: String
    private let directory: Int32
    private var partial: String?

    init(name: String) throws {
        guard InboxPolicy.allowedName(name) else { throw FileFailure.unsupported }
        self.name = name
        directory = try Self.openDirectory(create: true)
    }

    private static func openDirectory(create: Bool) throws -> Int32 {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let home = Darwin.open(FileManager.default.homeDirectoryForCurrentUser.path, flags)
        guard home >= 0 else { throw FileFailure.unsafeFolder }
        defer { Darwin.close(home) }
        let downloads = openat(home, "Downloads", flags)
        guard downloads >= 0 else { throw FileFailure.unsafeFolder }
        defer { Darwin.close(downloads) }
        var folder = stat()
        guard fstat(downloads, &folder) == 0, folder.st_uid == geteuid(),
              folder.st_mode & 0o022 == 0 else { throw FileFailure.unsafeFolder }
        let leaf = "OneBoard Remote"
        if create && mkdirat(downloads, leaf, mode_t(0o700)) != 0 && errno != EEXIST {
            throw FileFailure.unsafeFolder
        }
        let result = openat(downloads, leaf, flags)
        guard result >= 0 else { throw FileFailure.unsafeFolder }
        guard fstat(result, &folder) == 0, folder.st_uid == geteuid(), folder.st_mode & 0o077 == 0 else {
            Darwin.close(result)
            throw FileFailure.unsafeFolder
        }
        return result
    }

    func create(total: UInt64) throws -> Int32 {
        guard FilePacket.allowedSize(total) else { throw FileFailure.file }
        var existing = stat()
        guard fstatat(directory, name, &existing, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else {
            throw FileFailure.exists
        }
        var volume = statfs()
        guard fstatfs(directory, &volume) == 0, volume.f_bsize > 0,
              volume.f_bavail > (total + 1_048_576) / UInt64(volume.f_bsize) else {
            throw FileFailure.noSpace
        }
        try Task.checkCancellation()
        let temporary = "." + UUID().uuidString + ".partial"
        let fd = openat(directory, temporary, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { throw FileFailure.write }
        partial = temporary
        return fd
    }

    func publish(_ fd: Int32) throws {
        guard let partial else { throw FileFailure.write }
        let current = try Self.openDirectory(create: false)
        defer { Darwin.close(current) }
        var pinned = stat()
        var actual = stat()
        guard fstat(directory, &pinned) == 0, fstat(current, &actual) == 0,
              pinned.st_dev == actual.st_dev, pinned.st_ino == actual.st_ino,
              fstat(fd, &pinned) == 0, fstatat(current, partial, &actual, AT_SYMLINK_NOFOLLOW) == 0,
              pinned.st_dev == actual.st_dev, pinned.st_ino == actual.st_ino,
              actual.st_mode & S_IFMT == S_IFREG, actual.st_nlink == 1, actual.st_mode & 0o177 == 0,
              fgetxattr(fd, "com.apple.quarantine", nil, 0, 0, 0) > 0 else { throw FileFailure.unsafeFolder }
        try Task.checkCancellation()
        guard renameatx_np(directory, partial, current, name, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? FileFailure.exists : FileFailure.write
        }
        self.partial = nil
    }

    deinit {
        if let partial { unlinkat(directory, partial, 0) }
        Darwin.close(directory)
    }
}
#endif
