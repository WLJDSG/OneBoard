import SwiftUI
import UniformTypeIdentifiers
import ImageIO

/// 绘制阶段只使用已准备的图像；旧版持久化预览也在后台限尺寸解码。
struct FileStagingImage: View {
    let file: StagedFile
    var usesThumbnail = true
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
            else { Image(systemName: "doc").resizable().aspectRatio(contentMode: .fit) }
        }
        .task(id: FileStagingImageCache.key(for: file, usesThumbnail: usesThumbnail)) {
            let prepared = await FileStagingImageCache.image(for: file, usesThumbnail: usesThumbnail)
            guard !Task.isCancelled else { return }
            image = prepared
        }
    }
}

@MainActor
enum FileStagingImageCache {
    private static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    static func key(for file: StagedFile, usesThumbnail: Bool) -> String {
        if usesThumbnail, let data = file.thumbnailData {
            return "preview:\(file.id ?? 0):\(file.fileURL):\(data.hashValue)"
        }
        return "icon:\(URL(fileURLWithPath: file.fileURL).pathExtension.lowercased())"
    }

    static func image(for file: StagedFile, usesThumbnail: Bool = true) async -> NSImage {
        let key = key(for: file, usesThumbnail: usesThumbnail) as NSString
        if let cached = images.object(forKey: key) { return cached }
        var image: NSImage?
        if usesThumbnail, let data = file.thumbnailData {
            let decoded = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 192,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true
                ] as CFDictionary)
            }.value
            image = decoded.map { NSImage(cgImage: $0, size: .zero) }
        }
        let prepared = image ?? fallbackIcon(for: file)
        let cost = prepared.representations.reduce(0) { $0 + max(1, $1.pixelsWide) * max(1, $1.pixelsHigh) * 4 }
        images.setObject(prepared, forKey: key, cost: max(192 * 192 * 4, cost))
        return prepared
    }

    private static func fallbackIcon(for file: StagedFile) -> NSImage {
        let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension:
            URL(fileURLWithPath: file.fileURL).pathExtension) ?? .data)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 192, pixelsHigh: 192,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return icon }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: 192, height: 192))
        icon.draw(in: NSRect(x: 0, y: 0, width: 192, height: 192))
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: NSSize(width: 96, height: 96))
        result.addRepresentation(bitmap)
        return result
    }
}
