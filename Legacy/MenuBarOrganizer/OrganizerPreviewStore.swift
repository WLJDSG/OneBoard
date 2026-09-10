import AppKit

/// 预览的身份与尺寸属于同一份缓存记录，避免窗口 ID 复用或宽度变化后拉伸旧图。
/// 交互开始即撤销发布资格；后台捕获即使晚返回，也不能覆盖当前会话。
@MainActor
final class OrganizerPreviewStore {
    struct Key: Equatable {
        let owner: pid_t
        let source: pid_t?
        let identity: String?
        let size: CGSize
        init(_ item: OrganizedMenuItem) {
            owner = item.pid
            source = item.applicationPID
            identity = item.stableKey
            size = item.frame.size
        }
    }
    private struct Entry {
        let key: Key
        let image: NSImage
    }
    private var entries: [CGWindowID: Entry] = [:]
    private var generation: UInt64 = 0

    func cancelPublication() { generation &+= 1 }

    func image(for item: OrganizedMenuItem) -> NSImage? {
        guard let entry = entries[item.id], entry.key == Key(item) else { return nil }
        return entry.image
    }

    func reconcile(_ items: [OrganizedMenuItem]) {
        let keys = Dictionary(items.map { ($0.id, Key($0)) }, uniquingKeysWith: { _, last in last })
        entries = entries.filter { keys[$0.key] == $0.value.key }
        for item in items where item.image != nil && entries[item.id] == nil {
            entries[item.id] = Entry(key: Key(item), image: item.image!)
        }
    }

    func refresh(_ items: [OrganizedMenuItem],
                 capture: ([OrganizedMenuItem]) async throws -> [CGWindowID: NSImage]) async throws -> [CGWindowID: NSImage] {
        generation &+= 1
        let ticket = generation
        guard !items.isEmpty else { return [:] }
        let images = try await capture(items)
        try Task.checkCancellation()
        guard ticket == generation else { return [:] }
        for item in items {
            if let image = images[item.id] { entries[item.id] = Entry(key: Key(item), image: image) }
        }
        return images
    }
}
