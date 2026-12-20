import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 文件图片和已采集帧共用一条串行通道。跨进程只传当前图片的二进制和识别文本，不传路径或整批数据。
final class FileImageWorkerClient: @unchecked Sendable {
    private let lock = NSLock()
    private let executable: URL?
    private let timeout: TimeInterval
    private var worker: Process?
    private var socket: FileHandle?

    init(executable: URL?, timeout: TimeInterval = 30) {
        self.executable = executable
        self.timeout = timeout
    }

    var runningPID: Int32? {
        guard let worker, worker.isRunning else { return nil }
        return worker.processIdentifier
    }

    deinit { disconnect() }

    private func disconnect() {
        try? socket?.close()
        socket = nil
        if let worker, worker.isRunning { worker.terminate() }
        worker = nil
    }

    private func connect(_ executable: URL) throws -> FileImageChannel {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        if let socket, runningPID != nil { return try FileImageChannel(socket.fileDescriptor) }
        disconnect()
        var fds: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw FileImageChannel.Failure.system(errno) }
        let parent = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true)
        let child = FileHandle(fileDescriptor: fds[1], closeOnDealloc: true)
        defer { try? child.close() }
        for fd in fds {
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw FileImageChannel.Failure.system(errno) }
        }
        let channel = try FileImageChannel(parent.fileDescriptor)
        let process = Process()
        process.executableURL = executable
        process.qualityOfService = .utility
        process.standardInput = child
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        worker = process
        socket = parent
        return channel
        #endif
    }

    func analyze(_ data: Data) throws -> String? {
        guard !data.isEmpty, data.count <= ScreenMemoryImageIndex.byteLimit else { return nil }
        try Task.checkCancellation()
        // 兼容未包含助手的开发构建。已启动的识别失败时保留原索引，由下一次增量扫描重试。
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else {
            return try ScreenMemoryImageIndex.analyze(data)
        }
        return try lock.withLock { try request(data, frame: false, executable: executable) }
    }

    /// 只在轮到当前帧时生成无损的内存 TIFF，直接借用编码缓冲区，不落盘、不二次有损压缩。
    func recognizeFrame(_ image: CGImage) throws -> String {
        try Task.checkCancellation()
        return try lock.withLock {
            try autoreleasepool {
                guard let executable, FileManager.default.isExecutableFile(atPath: executable.path),
                      image.width <= 4096, image.height <= 4096,
                      image.bytesPerRow <= ScreenMemoryImageIndex.byteLimit / max(1, image.height),
                      let bytes = CFDataCreateMutable(nil, 0),
                      let destination = CGImageDestinationCreateWithData(bytes, UTType.tiff.identifier as CFString, 1, nil)
                else { return try ScreenMemoryImageIndex.recognizeFrame(image) }
                let options = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 1]]
                CGImageDestinationAddImage(destination, image, options as CFDictionary)
                guard CGImageDestinationFinalize(destination), CFDataGetLength(bytes) <= ScreenMemoryImageIndex.byteLimit
                else { return try ScreenMemoryImageIndex.recognizeFrame(image) }
                let payload = Data(referencing: bytes as NSData)
                return try request(payload, frame: true, executable: executable) ?? ""
            }
        }
    }

    private func request(_ data: Data, frame: Bool, executable: URL) throws -> String? {
        try Task.checkCancellation()
        let deadline = FileImageChannel.deadline(after: timeout)
        let reused = runningPID != nil
        for attempt in 0...1 {
            do {
                let channel = try connect(executable)
                // 空首包表示下一包是屏幕帧，普通文件图片不允许空数据。
                if frame { try channel.write(Data(), until: deadline) }
                try channel.write(data, until: deadline)
                let text = try channel.read(limit: FileImageChannel.textLimit, until: deadline)
                return text.isEmpty ? nil : String(data: text, encoding: .utf8)
            } catch FileImageChannel.Failure.closed where reused && attempt == 0 {
                // 空闲超时恰好与下一张图片重合时重新连接一次，共用原截止时间。
                disconnect()
            } catch {
                disconnect()
                throw error
            }
        }
        return nil
    }
}
