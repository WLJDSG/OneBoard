import AppKit
import AVFoundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum WebPWriter {
    static func write(_ image: CGImage, to url: URL, quality: Double) throws {
        let w = image.width, h = image.height
        let failure = StagedBatchError.imageEncodingFailed(url.lastPathComponent)
        guard w <= 16383, h <= 16383, w*h <= 80_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self) else { throw failure }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for i in stride(from: 0, to: w*h*4, by: 4) {
            let alpha = Int(bytes[i+3])
            if alpha > 0 && alpha < 255 {
                for k in i...i+2 { bytes[k] = UInt8(clamping: Int(bytes[k])*255/alpha) }
            }
        }
        var encoded: UnsafeMutablePointer<UInt8>?
        let n = WebPEncodeRGBA(bytes, Int32(w), Int32(h), Int32(w*4), Float(quality * 100), &encoded)
        guard n > 0, let encoded else { throw failure }
        defer { WebPFree(encoded) }
        try Data(bytesNoCopy: encoded, count: n, deallocator: .none).write(to: url, options: .withoutOverwriting)
    }
}

enum MediaTools {
    enum PDFAction { case split, png, clean }
    static func pdf(_ url: URL, action: PDFAction, in dir: URL) throws -> [URL] {
        let failure = StagedBatchError.pdfProcessingFailed(url.lastPathComponent)
        guard let doc = PDFDocument(url: url), !doc.isLocked, doc.pageCount > 0, doc.pageCount <= 5000 else { throw failure }
        let stem = url.deletingPathExtension().lastPathComponent
        if action == .clean {
            doc.documentAttributes = [:]
            let out = dir.appendingPathComponent(stem + "_clean.pdf")
            guard doc.write(to: out) else { throw failure }
            return [out]
        }
        let folder = dir.appendingPathComponent(stem, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = doc.page(at: i) else { throw failure }
                let file = folder.appendingPathComponent(String(format: "%@-%04d", stem, i+1))
                if action == .split {
                    let part = PDFDocument()
                    guard let copy = page.copy() as? PDFPage else { throw failure }
                    part.insert(copy, at: 0)
                    guard part.write(to: file.appendingPathExtension("pdf")) else { throw failure }
                } else {
                    let box = page.bounds(for: .cropBox)
                    let side = max(box.width, box.height)
                    guard side > 0, side.isFinite else { throw failure }
                    let scale = min(2.0, 4096 / side)
                    let image = page.thumbnail(of: NSSize(width: box.width * scale, height: box.height * scale), for: .cropBox)
                    guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                          let dest = CGImageDestinationCreateWithURL(file.appendingPathExtension("png") as CFURL,
                              UTType.png.identifier as CFString, 1, nil) else { throw failure }
                    CGImageDestinationAddImage(dest, cg, nil)
                    guard CGImageDestinationFinalize(dest) else { throw failure }
                }
            }
        }
        return [folder]
    }

    enum VideoAction { case mp4, gif, trim(RecordingTrimRange), clean }
    static func video(_ url: URL, action: VideoAction, in dir: URL) async throws -> URL {
        let stem = url.deletingPathExtension().lastPathComponent
        switch action {
        case .trim(let range):
            return try await RecordingTrimService.trimVideo(sourceURL: url, range: range,
                outputURL: dir.appendingPathComponent(stem + "_trim.mp4"))
        case .gif:
            let duration = try await AVURLAsset(url: url).load(.duration).seconds
            guard duration.isFinite, duration <= 120 else {
                throw FileToolError(L10n.tr("请先将视频裁剪到两分钟以内再导出 GIF"))
            }
            return try await RecordingGIFExporter.exportGIF(from: url, outputURL: dir.appendingPathComponent(stem + ".gif"))
        case .mp4, .clean:
            let clean: Bool
            if case .clean = action { clean = true } else { clean = false }
            let asset = AVURLAsset(url: url)
            let preset = clean ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality
            let input: AVAsset
            if clean {
                // Exporting an asset with metadata = [] can still copy source tags in passthrough mode.
                let composition = AVMutableComposition()
                let duration = try await asset.load(.duration)
                try await composition.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: asset, at: .zero)
                for track in composition.tracks where track.mediaType == .metadata {
                    composition.removeTrack(track)
                }
                let sourceVideos = try await asset.loadTracks(withMediaType: .video)
                for (src, dst) in zip(sourceVideos, composition.tracks(withMediaType: .video)) {
                    dst.preferredTransform = try await src.load(.preferredTransform)
                }
                input = composition
            } else {
                input = asset
            }
            guard let session = AVAssetExportSession(asset: input, presetName: preset) else {
                throw StagedBatchError.mediaExportFailed(url.lastPathComponent)
            }
            let type: AVFileType = clean && url.pathExtension.lowercased() == "mov" ? .mov : .mp4
            let out = dir.appendingPathComponent(stem + (clean ? "_clean" : "_converted"))
                .appendingPathExtension(type == .mov ? "mov" : "mp4")
            if clean {
                session.metadata = []
                session.metadataItemFilter = .forSharing()
            }
            try await session.export(to: out, as: type)
            return out
        }
    }
}
