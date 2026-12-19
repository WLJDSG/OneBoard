import AppKit
import AVFoundation
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum StagedImageFormat: String, CaseIterable, Identifiable, Sendable {
    case webp = "WebP"
    case jpeg = "JPEG"
    case png = "PNG"
    case heic = "HEIC"

    var id: String { rawValue }

    var utType: UTType {
        switch self {
        case .webp: return .webP
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        }
    }

    var fileExtension: String {
        switch self {
        case .webp: return "webp"
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        }
    }

    /// ImageIO 在 macOS 上只能解码 WebP、不能写入 WebP，必须按系统实际编码能力选择格式。
    static let encodableTypeIdentifiers: Set<String> = {
        Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
    }()

    var canEncode: Bool {
        self == .webp || Self.encodableTypeIdentifiers.contains(utType.identifier)
    }

    /// 该格式能保留透明通道：JPEG 会把透明区域涂黑，不能用于带 Alpha 的图片。
    var preservesAlpha: Bool {
        switch self {
        case .webp, .png, .heic: return true
        case .jpeg: return false
        }
    }

    /// 快压使用系统原生可编码的透明格式。
    static func preferredAlphaFormat() -> StagedImageFormat {
        [.heic, .png].first(where: \.canEncode) ?? .png
    }

    static func supportedFormats() -> [StagedImageFormat] {
        allCases.filter(\.canEncode)
    }

    /// 按源文件的 UTI 找回对应格式：清元数据时优先原样写回，不改用户看到的扩展名。
    static func from(typeIdentifier: String) -> StagedImageFormat? {
        allCases.first { $0.utType.identifier == typeIdentifier }
    }
}

enum StagedCompressionPreset: String, CaseIterable, Identifiable, Sendable {
    case social = "社交速发（≤25MB）"
    case balanced = "均衡压缩"
    case extreme = "极限瘦身"

    var id: String { rawValue }

    var imageQuality: Double {
        switch self {
        case .social: return 0.72
        case .balanced: return 0.80
        case .extreme: return 0.52
        }
    }

    var imageMaxDimension: Int {
        switch self {
        case .social: return 1920
        case .balanced: return 2560
        case .extreme: return 1440
        }
    }

    var imageTargetBytes: Int64? {
        switch self {
        case .social: return 2 * 1024 * 1024
        case .balanced: return nil
        case .extreme: return 800 * 1024
        }
    }

    var videoExportPreset: String {
        switch self {
        case .social: return AVAssetExportPresetHEVC1920x1080
        case .balanced: return AVAssetExportPresetHEVC1920x1080
        case .extreme: return AVAssetExportPreset1280x720
        }
    }

    var pdfRenderDPI: CGFloat {
        switch self {
        case .social: return 120
        case .balanced: return 150
        case .extreme: return 96
        }
    }

    var gifFrameStride: Int {
        switch self {
        case .social: return 2
        case .balanced: return 1
        case .extreme: return 3
        }
    }

    var gifMaxWidth: Int {
        switch self {
        case .social: return 720
        case .balanced: return 960
        case .extreme: return 540
        }
    }
}

struct StagedBatchResult: Equatable, Sendable {
    let outputURLs: [URL]
    let summaryText: String
    let originalBytes: Int64
    let outputBytes: Int64
}

enum StagedBatchError: LocalizedError {
    case noSupportedFiles
    case zipFailed(String)
    case archiveFailed(String)
    case imageEncodingFailed(String)
    case fileUnreadable(String)
    case imageFormatUnsupported(StagedImageFormat)
    case mediaExportFailed(String)
    case pdfProcessingFailed(String)

    var errorDescription: String? {
        switch self {
        case .noSupportedFiles: return L10n.tr("没有可处理的文件")
        case .zipFailed(let msg): return L10n.format("打包 ZIP 失败：%@", msg)
        case .archiveFailed(let msg): return L10n.format("高压缩归档失败：%@", msg)
        case .imageEncodingFailed(let msg): return L10n.format("图片处理失败：%@", msg)
        case .fileUnreadable(let msg):
            return L10n.format("读不到「%@」：文件可能已被移动，或 OneBoard 没有它所在文件夹的访问权限（系统设置 › 隐私与安全性 › 文件与文件夹）", msg)
        case .imageFormatUnsupported(let format):
            return L10n.format("当前 macOS 不支持导出 %@ 格式，请改用 HEIC 或 PNG", format.rawValue)
        case .mediaExportFailed(let msg): return L10n.format("音视频处理失败：%@", msg)
        case .pdfProcessingFailed(let msg): return L10n.format("PDF 处理失败：%@", msg)
        }
    }
}

/// 图片、PDF 和影音原生处理。归档由独立进程负责。
enum StagedFileBatchProcessor {
    static var outputDirectory: URL { FileEngine.root }

    // MARK: - 0. 智能多格式混合压缩（按文件类型自动分发）

    static func compressMixedFiles(
        from urls: [URL],
        preset: StagedCompressionPreset,
        destinationDir: URL? = nil
    ) async throws -> StagedBatchResult {
        let valid = urls.map(\.standardizedFileURL).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { throw StagedBatchError.noSupportedFiles }

        let targetDir = destinationDir ?? outputDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var outputs: [URL] = []
        var otherFiles: [URL] = []
        let originalSize = totalByteSize(of: valid)

        for url in valid {
            try Task.checkCancellation()
            if isSupportedGIFURL(url) {
                let out = try compressGIF(at: url, preset: preset, targetDir: targetDir)
                outputs.append(out)
            } else if isSupportedImageURL(url) {
                let out = try compressSingleImage(at: url, preset: preset, targetDir: targetDir)
                outputs.append(out)
            } else if isSupportedVideoURL(url) {
                let out = try await compressSingleVideo(at: url, preset: preset, targetDir: targetDir)
                outputs.append(out)
            } else if isSupportedAudioURL(url) {
                let out = try await exportAudioToM4A(at: url, targetDir: targetDir)
                outputs.append(out)
            } else if isSupportedPDFURL(url) {
                let out = try compressSinglePDF(at: url, preset: preset, targetDir: targetDir)
                outputs.append(out)
            } else {
                otherFiles.append(url)
            }
        }

        if !otherFiles.isEmpty {
            outputs += try FileEngine.archive(otherFiles, options: .init(format: "tar.xz"), in: targetDir)
        }

        guard !outputs.isEmpty else { throw StagedBatchError.noSupportedFiles }
        let outputSize = totalByteSize(of: outputs)
        let savedPct = savedPercent(original: originalSize, output: outputSize)
        let summary = L10n.format(
            "已压缩 %@ 项（%@ → %@，省 %@%）",
            String(outputs.count),
            formatBytes(originalSize),
            formatBytes(outputSize),
            String(savedPct)
        )
        return StagedBatchResult(outputURLs: outputs, summaryText: summary, originalBytes: originalSize, outputBytes: outputSize)
    }

    // MARK: - 2. 图片快速压缩 / 格式转换（支持缩放与二分目标体积）

    static func convertImages(
        from urls: [URL],
        format: StagedImageFormat,
        quality: Double = 0.75,
        destinationDir: URL? = nil
    ) throws -> StagedBatchResult {
        let imageURLs = urls.filter { isSupportedImageURL($0) }
        guard !imageURLs.isEmpty else { throw StagedBatchError.noSupportedFiles }

        let targetDir = destinationDir ?? outputDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var outputs: [URL] = []
        let originalSize = totalByteSize(of: imageURLs)
        let clampedQuality = max(0.1, min(1.0, quality))
        var convertedFormat: StagedImageFormat?

        for sourceURL in imageURLs {
            try Task.checkCancellation()
            let source = try makeImageSource(for: sourceURL)
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 16383
            ] as CFDictionary) else {
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }
            let targetFormat = format
            convertedFormat = targetFormat
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_compressed", ext: targetFormat.fileExtension)
            try writeCGImage(cgImage, from: nil, to: destURL, format: targetFormat, quality: clampedQuality)
            outputs.append(destURL)
        }

        let outputSize = totalByteSize(of: outputs)
        let savedPct = savedPercent(original: originalSize, output: outputSize)
        let summary = L10n.format("已转换 %@ 张为 %@（节省 %@%）", String(outputs.count), (convertedFormat ?? format).rawValue, String(savedPct))
        return StagedBatchResult(outputURLs: outputs, summaryText: summary, originalBytes: originalSize, outputBytes: outputSize)
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    /// ImageIO 的 URL 通道在文件位于受保护目录、路径含异常字符或源文件被替换时会静默返回空，
    /// 退回“先读字节再解码”通常仍然可用；两条通道都失败时直接说明读不到文件，
    /// 避免把权限问题报成“图片处理失败：文件名”。
    private static func makeImageSource(for url: URL) throws -> CGImageSource {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) { return source }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url, options: .mappedIfSafe),
           let source = CGImageSourceCreateWithData(data as CFData, nil) {
            AppLogger.files.warning("image decoded from data fallback: \(url.lastPathComponent, privacy: .private)")
            return source
        }
        AppLogger.files.error("image unreadable: \(url.path, privacy: .private)")
        throw StagedBatchError.fileUnreadable(url.lastPathComponent)
    }

    private static func compressSingleImage(
        at sourceURL: URL,
        preset: StagedCompressionPreset,
        targetDir: URL
    ) throws -> URL {
        let source = try makeImageSource(for: sourceURL)
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: preset.imageMaxDimension,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
        }

        let format: StagedImageFormat = hasAlpha(cgImage)
            ? StagedImageFormat.preferredAlphaFormat()
            : (StagedImageFormat.jpeg.canEncode ? .jpeg : .png)
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_compressed", ext: format.fileExtension)

        if let targetBytes = preset.imageTargetBytes {
            // 二分逼近目标体积，最多 5 轮避免过度耗时。
            var low = 0.25
            var high = preset.imageQuality
            var bestData: Data?
            for _ in 0..<5 {
                let mid = (low + high) / 2.0
                if let encoded = encodeCGImageToData(cgImage, format: format, quality: mid) {
                    if Int64(encoded.count) <= targetBytes {
                        bestData = encoded
                        low = mid
                    } else {
                        high = mid
                        if bestData == nil { bestData = encoded }
                    }
                }
            }
            if let data = bestData {
                try data.write(to: destURL, options: .atomic)
                return destURL
            }
        }

        try writeCGImage(cgImage, from: nil, to: destURL, format: format, quality: preset.imageQuality)
        return destURL
    }

    private static func encodeCGImageToData(_ cgImage: CGImage, format: StagedImageFormat, quality: Double) -> Data? {
        guard format.canEncode else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.1, min(1.0, quality))
        ]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func writeCGImage(
        _ cgImage: CGImage,
        from source: CGImageSource?,
        to destURL: URL,
        format: StagedImageFormat,
        quality: Double
    ) throws {
        if format == .webp {
            try WebPWriter.write(cgImage, to: destURL, quality: quality)
            return
        }
        guard format.canEncode else { throw StagedBatchError.imageFormatUnsupported(format) }
        guard let destination = CGImageDestinationCreateWithURL(destURL as CFURL, format.utType.identifier as CFString, 1, nil) else {
            throw StagedBatchError.imageEncodingFailed(destURL.lastPathComponent)
        }
        var options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.1, min(1.0, quality))
        ]
        if let source,
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let orientation = props[kCGImagePropertyOrientation] {
            options[kCGImagePropertyOrientation] = orientation
        }
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw StagedBatchError.imageEncodingFailed(destURL.lastPathComponent)
        }
    }

    // MARK: - 3. 原生 AVFoundation 视频快压 & 抽音频（M4A）

    private static func compressSingleVideo(
        at sourceURL: URL,
        preset: StagedCompressionPreset,
        targetDir: URL
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let compatible = await AVAssetExportSession.compatibility(ofExportPreset: preset.videoExportPreset, with: asset, outputFileType: .mp4)
        let chosenPreset = compatible ? preset.videoExportPreset : AVAssetExportPresetMediumQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: chosenPreset) else {
            throw StagedBatchError.mediaExportFailed(sourceURL.lastPathComponent)
        }
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_compressed", ext: "mp4")
        session.shouldOptimizeForNetworkUse = true
        if preset == .social {
            session.fileLengthLimit = 24 * 1024 * 1024
        }
        do {
            try await session.export(to: destURL, as: .mp4)
        } catch {
            throw StagedBatchError.mediaExportFailed(error.localizedDescription)
        }
        return destURL
    }

    static func extractAudioToM4A(from urls: [URL], destinationDir: URL? = nil) async throws -> StagedBatchResult {
        let mediaURLs = urls.filter { isSupportedVideoURL($0) || isSupportedAudioURL($0) }
        guard !mediaURLs.isEmpty else { throw StagedBatchError.noSupportedFiles }

        let targetDir = destinationDir ?? outputDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let originalSize = totalByteSize(of: mediaURLs)
        var outputs: [URL] = []
        for url in mediaURLs {
            let out = try await exportAudioToM4A(at: url, targetDir: targetDir)
            outputs.append(out)
        }

        let outputSize = totalByteSize(of: outputs)
        let summary = L10n.format("已抽取 %@ 个 M4A 音频（%@）", String(outputs.count), formatBytes(outputSize))
        return StagedBatchResult(outputURLs: outputs, summaryText: summary, originalBytes: originalSize, outputBytes: outputSize)
    }

    private static func exportAudioToM4A(at sourceURL: URL, targetDir: URL) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw StagedBatchError.mediaExportFailed(sourceURL.lastPathComponent)
        }
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_audio", ext: "m4a")
        do {
            try await session.export(to: destURL, as: .m4a)
        } catch {
            throw StagedBatchError.mediaExportFailed(error.localizedDescription)
        }
        return destURL
    }

    // MARK: - 4. PDF DPI 重采样瘦身 & 多文件合并 PDF

    private static func compressSinglePDF(
        at sourceURL: URL,
        preset: StagedCompressionPreset,
        targetDir: URL
    ) throws -> URL {
        guard let sourceDoc = PDFDocument(url: sourceURL), sourceDoc.pageCount > 0 else {
            throw StagedBatchError.pdfProcessingFailed(sourceURL.lastPathComponent)
        }
        let outputDoc = PDFDocument()
        let scale = preset.pdfRenderDPI / 72.0

        for index in 0..<sourceDoc.pageCount {
            try Task.checkCancellation()
            guard let page = sourceDoc.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
                  max(bounds.width, bounds.height) * scale <= 20000,
                  bounds.width * bounds.height * scale * scale <= 64_000_000 else {
                throw StagedBatchError.pdfProcessingFailed(sourceURL.lastPathComponent)
            }
            let pixelWidth = max(1, Int((bounds.width * scale).rounded()))
            let pixelHeight = max(1, Int((bounds.height * scale).rounded()))

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else {
                continue
            }
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            ctx.scaleBy(x: scale, y: scale)
            page.draw(with: .mediaBox, to: ctx)

            if let cgImage = ctx.makeImage(),
               let jpegData = encodeCGImageToData(cgImage, format: .jpeg, quality: preset.imageQuality),
               let nsImage = NSImage(data: jpegData),
               let compressedPage = PDFPage(image: nsImage) {
                outputDoc.insert(compressedPage, at: outputDoc.pageCount)
            } else {
                outputDoc.insert(page, at: outputDoc.pageCount)
            }
        }

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_compressed", ext: "pdf")
        guard outputDoc.write(to: destURL) else {
            throw StagedBatchError.pdfProcessingFailed(sourceURL.lastPathComponent)
        }
        return destURL
    }

    static func mergeToPDF(from urls: [URL], destinationDir: URL? = nil) throws -> StagedBatchResult {
        let eligible = urls.filter { isSupportedPDFURL($0) || isSupportedImageURL($0) }
        guard !eligible.isEmpty else { throw StagedBatchError.noSupportedFiles }

        let targetDir = destinationDir ?? outputDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let merged = PDFDocument()
        for url in eligible {
            try Task.checkCancellation()
            if isSupportedPDFURL(url) {
                guard let doc = PDFDocument(url: url), !doc.isLocked, doc.pageCount > 0 else { throw StagedBatchError.pdfProcessingFailed(url.lastPathComponent) }
                for index in 0..<doc.pageCount {
                    if let page = doc.page(at: index) {
                        merged.insert(page, at: merged.pageCount)
                    }
                }
            } else if isSupportedImageURL(url), let image = NSImage(contentsOf: url), let page = PDFPage(image: image) {
                merged.insert(page, at: merged.pageCount)
            }
        }

        guard merged.pageCount > 0 else {
            throw StagedBatchError.pdfProcessingFailed("empty")
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let destURL = uniqueFileURL(in: targetDir, baseName: "OneBoard_合并_\(formatter.string(from: Date()))", ext: "pdf")
        guard merged.write(to: destURL) else {
            throw StagedBatchError.pdfProcessingFailed(destURL.lastPathComponent)
        }

        let originalSize = totalByteSize(of: eligible)
        let outputSize = totalByteSize(of: [destURL])
        return StagedBatchResult(
            outputURLs: [destURL],
            summaryText: L10n.format("已合并 %@ 页为 PDF", String(merged.pageCount)),
            originalBytes: originalSize,
            outputBytes: outputSize
        )
    }

    // MARK: - 5. GIF 抽帧与缩放压缩

    private static func compressGIF(
        at sourceURL: URL,
        preset: StagedCompressionPreset,
        targetDir: URL
    ) throws -> URL {
        let source = try makeImageSource(for: sourceURL)
        let totalFrames = CGImageSourceGetCount(source)
        guard totalFrames > 0 else {
            throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
        }

        let strideStep = max(1, preset.gifFrameStride)
        let keptIndices = Array(stride(from: 0, to: totalFrames, by: strideStep))
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_compressed", ext: "gif")
        guard let destination = CGImageDestinationCreateWithURL(destURL as CFURL, UTType.gif.identifier as CFString, keptIndices.count, nil) else {
            throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: preset.gifMaxWidth,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]

        for idx in keptIndices {
            guard let frameImage = CGImageSourceCreateThumbnailAtIndex(source, idx, thumbOptions as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, idx, nil) else {
                continue
            }
            var delay = 0.08
            if let props = CGImageSourceCopyPropertiesAtIndex(source, idx, nil) as? [CFString: Any],
               let gifDict = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                delay = (gifDict[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                    ?? (gifDict[kCGImagePropertyGIFDelayTime] as? Double)
                    ?? 0.08
            }
            let adjustedDelay = max(0.03, delay * Double(strideStep))
            let frameProps: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: adjustedDelay,
                    kCGImagePropertyGIFUnclampedDelayTime: adjustedDelay,
                ]
            ]
            CGImageDestinationAddImage(destination, frameImage, frameProps as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
        }
        return destURL
    }

    // MARK: - 6. 批量清除图片 EXIF / GPS 隐私元数据

    static func stripImageMetadata(from urls: [URL], destinationDir: URL? = nil) throws -> StagedBatchResult {
        let imageURLs = urls.filter { isSupportedImageURL($0) }
        guard !imageURLs.isEmpty else { throw StagedBatchError.noSupportedFiles }

        let targetDir = destinationDir ?? outputDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var outputs: [URL] = []
        let originalSize = totalByteSize(of: imageURLs)

        for sourceURL in imageURLs {
            try Task.checkCancellation()
            let source = try makeImageSource(for: sourceURL)
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }
            let typeID = CGImageSourceGetType(source) ?? (UTType.png.identifier as CFString)
            // 清元数据优先原样写回（PNG 仍出 PNG），只有源格式不可写（如 WebP）才按系统能力换格式。
            let sourceFormat = StagedImageFormat.from(typeIdentifier: typeID as String)
            let outputFormat: StagedImageFormat = {
                if let sourceFormat, sourceFormat != .webp, sourceFormat.canEncode { return sourceFormat }
                return hasAlpha(cgImage) ? StagedImageFormat.preferredAlphaFormat() : .jpeg
            }()
            let ext = outputFormat.fileExtension
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_clean", ext: ext)

            guard let destination = CGImageDestinationCreateWithURL(destURL as CFURL, outputFormat.utType.identifier as CFString, 1, nil) else {
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }

            // 只写方向，其余字典一律不传：ImageIO 不会从 CGImage 复制源元数据，
            // 而把 EXIF/GPS 设成 kCFNull 会让 PNG / HEIC 的 finalize 直接失败。
            var cleanProps: [CFString: Any] = [:]
            if let srcProps = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let orientation = srcProps[kCGImagePropertyOrientation] {
                cleanProps[kCGImagePropertyOrientation] = orientation
            }

            CGImageDestinationAddImage(destination, cgImage, cleanProps as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                try? FileManager.default.removeItem(at: destURL)
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }
            // Finalize 偶尔“成功”但只写出几十字节的空壳（JPEG 尤其），这里兜一层。
            let writtenBytes = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
            guard writtenBytes > 0 else {
                try? FileManager.default.removeItem(at: destURL)
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }
            outputs.append(destURL)
        }

        let outputSize = totalByteSize(of: outputs)
        return StagedBatchResult(
            outputURLs: outputs,
            summaryText: L10n.format("已清除 %@ 张图片 EXIF 隐私信息", String(outputs.count)),
            originalBytes: originalSize,
            outputBytes: outputSize
        )
    }

    // MARK: - 类型识别与工具函数

    static func isSupportedImageURL(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "bmp"].contains(ext)
    }

    static func isSupportedVideoURL(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "qt"].contains(ext)
    }

    static func isSupportedAudioURL(_ url: URL) -> Bool {
        guard !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        return ["wav", "aiff", "aif", "flac", "mp3", "caf", "m4a"].contains(ext)
    }

    static func isSupportedPDFURL(_ url: URL) -> Bool {
        !url.hasDirectoryPath && url.pathExtension.lowercased() == "pdf"
    }

    static func isSupportedGIFURL(_ url: URL) -> Bool {
        !url.hasDirectoryPath && url.pathExtension.lowercased() == "gif"
    }

    private static func savedPercent(original: Int64, output: Int64) -> Int {
        guard original > 0 else { return 0 }
        return max(0, Int(((Double(original - output) / Double(original)) * 100.0).rounded()))
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func uniqueFileURL(in dir: URL, baseName: String, ext: String) -> URL {
        let stamp = Int(Date().timeIntervalSince1970 * 1000) % 100_000
        var candidate = dir.appendingPathComponent("\(baseName)_\(stamp).\(ext)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(baseName)_\(stamp)_\(counter).\(ext)")
            counter += 1
        }
        return candidate
    }

    private static func totalByteSize(of urls: [URL]) -> Int64 {
        urls.reduce(0) { sum, url in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
    }
}
