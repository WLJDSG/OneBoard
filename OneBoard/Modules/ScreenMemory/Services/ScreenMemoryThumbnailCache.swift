import AppKit
import ImageIO

/// 屏幕时光机卡片缩略图缓存。
///
/// 采集帧是全尺寸 HEIC（单张数 MB），在 SwiftUI `body` 里用 `NSImage(contentsOf:)`
/// 同步解码会让时间轴滚动时反复走磁盘 IO + 主线程解码，是滚动掉帧的主因。
/// 这里用 ImageIO 的 `CreateThumbnailAtIndex` 直接出小图（不解码原始像素），
/// 解码与 IO 放到后台线程，结果按文件路径缓存。
@MainActor
final class ScreenMemoryThumbnailCache {
    static let shared = ScreenMemoryThumbnailCache()

    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 160
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    /// 取缩略图；未命中时在后台生成并缓存。调用方可在视图 `.task` 里 await。
    /// 帧文件默认经 AES-GCM 加密落盘（isEncrypted=1），读取时先解密再解码。
    func image(for url: URL, isEncrypted: Bool = false) async -> NSImage? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            Self.makeThumbnail(at: url, encrypted: isEncrypted)
        }.value
        if let image {
            cache.setObject(image, forKey: key, cost: image.cost)
        }
        return image
    }

    /// 原图只在用户点开预览时加载一次，避免列表阶段占用内存。
    func fullImage(for url: URL, isEncrypted: Bool = false) async -> NSImage? {
        await Task.detached(priority: .userInitiated) {
            guard let data = Self.frameData(at: url, encrypted: isEncrypted) else { return nil }
            return NSImage(data: data)
        }.value
    }

    func clear() {
        cache.removeAllObjects()
    }

    /// 读文件并在需要时解密。历史明文帧 isEncrypted=0 直接读原始字节。
    nonisolated private static func frameData(at url: URL, encrypted: Bool) -> Data? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        if encrypted {
            return try? ScreenMemoryFileVault.decrypt(raw)
        }
        return raw
    }

    nonisolated private static func makeThumbnail(at url: URL, encrypted: Bool) -> NSImage? {
        guard let data = frameData(at: url, encrypted: encrypted),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 560,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

private extension NSImage {
    /// NSCache 的 cost 用估算字节数，控制内存上限。
    var cost: Int { Int(size.width * size.height * 4) }
}
