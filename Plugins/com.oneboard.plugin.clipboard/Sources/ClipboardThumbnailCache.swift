import AppKit
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers
import AVFoundation

/// 只在后台解码列表所需的小图，滚动/悬停不再反复解码原始截图。
@MainActor
enum ClipboardThumbnailCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    static func clear() {
        cache.removeAllObjects()
    }

    // 让系统生成当前可见卡片所需的缩略图。文件本身始终按引用粘贴。
    static func fileThumbnail(for entry: ClipboardEntry, size: CGSize) async -> NSImage? {
        guard let url = entry.copiedFileURL, url.isFileURL, (url.host ?? "").isEmpty,
              !url.path.hasPrefix("/Volumes/"), !url.path.hasPrefix("/Network/"),
              let type = entry.fileType, !type.conforms(to: .archive),
              !Task.isCancelled else { return nil }
        if type.conforms(to: .image),
           UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.images) as? Bool == false { return nil }
        let generator = QLThumbnailGenerator.shared
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 2, representationTypes: [.thumbnail, .lowQualityThumbnail])
        let result = await withTaskCancellationHandler {
            try? await generator.generateBestRepresentation(for: request)
        } onCancel: {
            generator.cancel(request)
        }
        guard !Task.isCancelled else { return nil }
        if let result { return result.nsImage }
        guard type.conforms(to: .movie), !PermissionManager.isOtherAppDataURL(url) else { return nil }
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        frames.maximumSize = CGSize(width: size.width * 2, height: size.height * 2)
        frames.appliesPreferredTrackTransform = true
        let frame = await withTaskCancellationHandler {
            try? await frames.image(at: .zero)
        } onCancel: {
            frames.cancelAllCGImageGeneration()
        }
        guard !Task.isCancelled, let frame else { return nil }
        return NSImage(cgImage: frame.image, size: .zero)
    }

    static func image(for entry: ClipboardEntry) async -> NSImage? {
        if entry.contentTypeEnum == .fileURL {
            return await fileThumbnail(for: entry, size: CGSize(width: 28, height: 28))
        }
        guard entry.isImage else { return nil }
        let key = entry.id.map { "\($0):\(entry.createdAt.timeIntervalSince1970)" as NSString }
        if let key, let image = cache.object(forKey: key) { return image }
        let data = await ClipboardRepository().resolveData(for: entry)
        guard !data.isEmpty else { return nil }
        let cgImage = await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithData(data as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil as CGImage? }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 56,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }.value
        guard !Task.isCancelled, let cgImage else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        if let key { cache.setObject(image, forKey: key, cost: cgImage.bytesPerRow * cgImage.height) }
        return image
    }
}
