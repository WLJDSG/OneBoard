import AppKit
import QuickLookThumbnailing

/// 文件图标/缩略图提供器
public enum FileIconProvider {

    /// 异步生成可持久化的缩略图；失败时由文件视图继续显示系统图标。
    @MainActor
    public static func thumbnailData(for url: URL, size: NSSize = NSSize(width: 96, height: 96),
                              scale: CGFloat = 2) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: scale,
                                                    representationTypes: .all)
        let operation = ThumbnailOperation(request: request)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { operation.start($0) }
        } onCancel: {
            Task { @MainActor in operation.cancel() }
        }
    }

    /// 所有完成与取消在主 actor 汇合，保证 continuation 只恢复一次。
    @MainActor
    private final class ThumbnailOperation {
        let request: QLThumbnailGenerator.Request
        var continuation: CheckedContinuation<Data?, Never>?
        var cancelled = false

        init(request: QLThumbnailGenerator.Request) { self.request = request }

        func start(_ continuation: CheckedContinuation<Data?, Never>) {
            guard !cancelled else { continuation.resume(returning: nil); return }
            self.continuation = continuation
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, _ in
                let image = thumbnail?.cgImage
                Task.detached(priority: .utility) {
                    let data = image.flatMap {
                        NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
                    }
                    await self.finish(data)
                }
            }
        }

        func finish(_ data: Data?) {
            let pending = continuation
            continuation = nil
            pending?.resume(returning: cancelled ? nil : data)
        }

        func cancel() {
            cancelled = true
            QLThumbnailGenerator.shared.cancel(request)
            finish(nil)
        }
    }

    /// 获取文件的 Finder 图标（降级方案）
    public static func workspaceIcon(for url: URL) -> NSImage {
        NSWorkspace.shared.icon(forFile: url.path)
    }

    /// 格式化文件大小
    public static func formatFileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

/// 每个暂存模型共享两个预览槽位；删除文件会移除排队项并取消已开始的请求。
@MainActor
public final class FileThumbnailQueue {
    public typealias Producer = @MainActor (URL, CGFloat) async -> Data?
    private struct Job {
        let id: Int64
        let url: URL
        let scale: CGFloat
        let completion: @MainActor (Data) async -> Void
    }
    private let producer: Producer
    private var pending: [Job] = []
    private var active: [Int64: (UUID, Task<Void, Never>)] = [:]
    public var isIdle: Bool { pending.isEmpty && active.isEmpty }

    public init(producer: @escaping Producer = { await FileIconProvider.thumbnailData(for: $0, scale: $1) }) {
        self.producer = producer
    }

    public func enqueue(id: Int64, url: URL, scale: CGFloat, completion: @escaping @MainActor (Data) async -> Void) {
        guard active[id] == nil, !pending.contains(where: { $0.id == id }) else { return }
        pending.append(Job(id: id, url: url, scale: scale, completion: completion))
        startNext()
    }

    public func cancel(id: Int64) {
        pending.removeAll { $0.id == id }
        // 请求实际返回前仍占用槽位，避免系统取消延迟时超过并发上限。
        active[id]?.1.cancel()
    }

    public func cancelAll() {
        pending.removeAll()
        active.values.forEach { $0.1.cancel() }
    }

    private func startNext() {
        while active.count < 2, !pending.isEmpty {
            let job = pending.removeFirst()
            let token = UUID()
            let task = Task { [weak self, producer] in
                let data: Data?
                if Task.isCancelled { data = nil }
                else { data = await producer(job.url, job.scale) }
                guard let self, self.active[job.id]?.0 == token else { return }
                if !Task.isCancelled, let data { await job.completion(data) }
                if self.active[job.id]?.0 == token { self.active.removeValue(forKey: job.id) }
                self.startNext()
            }
            active[job.id] = (token, task)
        }
    }
}
