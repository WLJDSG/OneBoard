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
        Self.encodableTypeIdentifiers.contains(utType.identifier)
    }

    /// 该格式能保留透明通道：JPEG 会把透明区域涂黑，不能用于带 Alpha 的图片。
    var preservesAlpha: Bool {
        switch self {
        case .webp, .png, .heic: return true
        case .jpeg: return false
        }
    }

    /// 带 Alpha 时优先 WebP（体积最小），系统不支持则退回 HEIC，最后才用 PNG。
    static func preferredAlphaFormat() -> StagedImageFormat {
        [.webp, .heic, .png].first(where: \.canEncode) ?? .png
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

/// 刘海文件暂存区多格式快压与提取引擎（零外部 CLI 依赖）：
/// 支持图片（WebP/JPEG/PNG/HEIC + 缩放 + 二分目标体积）、视频（原生 AVFoundation HEVC 快压 + 抽 M4A）、
/// 音频（WAV/AIFF/FLAC/MP3/CAF 转 M4A）、PDF（DPI 重采样瘦身 + 多文件合并）、GIF（抽帧缩放）、
/// 通用高压缩归档（.tar.xz / ZIP）以及清除图片 EXIF 隐私元数据。
/// 所有操作全后台执行、不修改用户原文件，产物统一落盘在 Caches/OneBoard/StagedOutputs。
enum StagedFileBatchProcessor {
    static var outputDirectory: URL {
        let dir = AppStoragePaths.stagedOutputsDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func isOutputManagedURL(_ url: URL) -> Bool {
        let target = url.standardizedFileURL.path
        let root = outputDirectory.standardizedFileURL.path
        return target.hasPrefix(root + "/")
    }

    static func cleanupManagedOutputIfNeeded(for url: URL) {
        guard isOutputManagedURL(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }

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
            if isSupportedGIFURL(url) {
                let out = try await Task.detached(priority: .userInitiated) {
                    try compressGIF(at: url, preset: preset, targetDir: targetDir)
                }.value
                outputs.append(out)
            } else if isSupportedImageURL(url) {
                let out = try await Task.detached(priority: .userInitiated) {
                    try compressSingleImage(at: url, preset: preset, targetDir: targetDir)
                }.value
                outputs.append(out)
            } else if isSupportedVideoURL(url) {
                let out = try await compressSingleVideo(at: url, preset: preset, targetDir: targetDir)
                outputs.append(out)
            } else if isSupportedAudioURL(url) {
                let out = try await exportAudioToM4A(at: url, targetDir: targetDir)
                outputs.append(out)
            } else if isSupportedPDFURL(url) {
                let out = try await Task.detached(priority: .userInitiated) {
                    try compressSinglePDF(at: url, preset: preset, targetDir: targetDir)
                }.value
                outputs.append(out)
            } else {
                otherFiles.append(url)
            }
        }

        if !otherFiles.isEmpty {
            let archiveResult = try await createTarXzArchive(from: otherFiles, destinationDir: targetDir)
            outputs.append(contentsOf: archiveResult.outputURLs)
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

    // MARK: - 1. 一键打包 ZIP / 高压缩 .tar.xz

    static func createZipArchive(from urls: [URL], destinationDir: URL? = nil) async throws -> StagedBatchResult {
        let valid = urls.map(\.standardizedFileURL).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { throw StagedBatchError.noSupportedFiles }

        let targetDir = destinationDir ?? outputDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folderName = "OneBoard 归档 \(formatter.string(from: Date()))"
        let zipURL = uniqueArchiveURL(in: targetDir, baseName: folderName, ext: "zip")
        try? FileManager.default.removeItem(at: zipURL)

        let originalSize = totalByteSize(of: valid)

        // 使用临时符号链接目录保持顶层扁平且保留子目录结构，避免 -j 遇到文件夹或同名文件时冲突失败。
        // 归档内统一套一层同名文件夹：解压后不会与桌面上的原始文件同名覆盖，
        // 系统「归档实用工具」也不会因为目标已存在而停在原地。
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardZipStage_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        let contentDir = stagingDir.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: contentDir, withIntermediateDirectories: true)

        var usedNames = Set<String>()
        for url in valid {
            let linkName = deduplicatedName(for: url.lastPathComponent, used: &usedNames)
            try materialize(url, at: contentDir.appendingPathComponent(linkName))
        }

        // 用 ditto 而不是 Info-ZIP：系统自带的 zip 3.0 没有编译 UNICODE_SUPPORT，
        // 中文文件名会被写成 `?`（解压出来是乱码或直接失败）。ditto 与「归档实用工具」
        // 同源，UTF-8 文件名和扩展属性都能正确往返。
        let runResult = await Task.detached(priority: .userInitiated) {
            ProcessRunner.run(
                executablePath: "/usr/bin/ditto",
                arguments: ["-c", "-k", "--keepParent", "--sequesterRsrc", contentDir.path, zipURL.path],
                environment: utf8Environment(),
                timeout: 120
            )
        }.value
        guard runResult.exitCode == 0, FileManager.default.fileExists(atPath: zipURL.path) else {
            let reason = runResult.stderrString.isEmpty ? "exit \(runResult.exitCode)" : runResult.stderrString
            throw StagedBatchError.zipFailed(reason)
        }

        let outputSize = totalByteSize(of: [zipURL])
        return StagedBatchResult(
            outputURLs: [zipURL],
            summaryText: L10n.format("已打包 %@ 个文件为 ZIP", String(valid.count)),
            originalBytes: originalSize,
            outputBytes: outputSize
        )
    }

    static func createTarXzArchive(from urls: [URL], destinationDir: URL? = nil) async throws -> StagedBatchResult {
        let valid = urls.map(\.standardizedFileURL).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { throw StagedBatchError.noSupportedFiles }

        let targetDir = destinationDir ?? outputDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folderName = "OneBoard 归档 \(formatter.string(from: Date()))"
        let archiveURL = uniqueArchiveURL(in: targetDir, baseName: folderName, ext: "tar.xz")
        try? FileManager.default.removeItem(at: archiveURL)

        let originalSize = totalByteSize(of: valid)
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardTarStage_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        // 同样套一层文件夹，解压后得到独立目录而不是散落在当前文件夹里。
        let contentDir = stagingDir.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: contentDir, withIntermediateDirectories: true)

        var usedNames = Set<String>()
        for url in valid {
            let linkName = deduplicatedName(for: url.lastPathComponent, used: &usedNames)
            try materialize(url, at: contentDir.appendingPathComponent(linkName))
        }

        let runResult = await Task.detached(priority: .userInitiated) {
            ProcessRunner.run(
                executablePath: "/usr/bin/tar",
                arguments: ["-cJf", archiveURL.path, "-h", folderName],
                environment: utf8Environment(),
                currentDirectoryURL: stagingDir,
                timeout: 60
            )
        }.value
        guard runResult.exitCode == 0, FileManager.default.fileExists(atPath: archiveURL.path) else {
            let reason = runResult.stderrString.isEmpty ? "exit \(runResult.exitCode)" : runResult.stderrString
            throw StagedBatchError.archiveFailed(reason)
        }

        let outputSize = totalByteSize(of: [archiveURL])
        return StagedBatchResult(
            outputURLs: [archiveURL],
            summaryText: L10n.format("已归档 %@ 项为 .tar.xz", String(valid.count)),
            originalBytes: originalSize,
            outputBytes: outputSize
        )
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
            let source = try makeImageSource(for: sourceURL)
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }
            let targetFormat = resolvedFormat(format, for: cgImage)
            convertedFormat = targetFormat
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_compressed", ext: targetFormat.fileExtension)
            try writeCGImage(cgImage, from: source, to: destURL, format: targetFormat, quality: clampedQuality)
            outputs.append(destURL)
        }

        let outputSize = totalByteSize(of: outputs)
        let savedPct = savedPercent(original: originalSize, output: outputSize)
        let summary = L10n.format("已转换 %@ 张为 %@（节省 %@%）", String(outputs.count), (convertedFormat ?? format).rawValue, String(savedPct))
        return StagedBatchResult(outputURLs: outputs, summaryText: summary, originalBytes: originalSize, outputBytes: outputSize)
    }

    /// 用户指定格式在系统中不可编码（例如 WebP）或会丢失透明通道时，退回可用格式而不是直接失败。
    private static func resolvedFormat(_ requested: StagedImageFormat, for image: CGImage) -> StagedImageFormat {
        if requested.canEncode, !(hasAlpha(image) && !requested.preservesAlpha) {
            return requested
        }
        if hasAlpha(image) {
            return StagedImageFormat.preferredAlphaFormat()
        }
        return StagedImageFormat.jpeg.canEncode ? .jpeg : .png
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
            AppLogger.fileStaging.warning("image decoded from data fallback: \(url.lastPathComponent, privacy: .public)")
            return source
        }
        AppLogger.fileStaging.error("image unreadable: \(url.path, privacy: .public)")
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
            guard let page = sourceDoc.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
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
            if isSupportedPDFURL(url), let doc = PDFDocument(url: url) {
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
            let source = try makeImageSource(for: sourceURL)
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }
            let typeID = CGImageSourceGetType(source) ?? (UTType.png.identifier as CFString)
            // 清元数据优先原样写回（PNG 仍出 PNG），只有源格式不可写（如 WebP）才按系统能力换格式。
            let sourceFormat = StagedImageFormat.from(typeIdentifier: typeID as String)
            let outputFormat: StagedImageFormat = {
                if let sourceFormat, sourceFormat.canEncode { return sourceFormat }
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
            guard writtenBytes > 256 else {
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
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "heic", "tiff", "bmp"].contains(ext)
    }

    static func isSupportedVideoURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "qt"].contains(ext)
    }

    static func isSupportedAudioURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["wav", "aiff", "aif", "flac", "mp3", "caf", "m4a"].contains(ext)
    }

    static func isSupportedPDFURL(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf"
    }

    static func isSupportedGIFURL(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "gif"
    }

    private static func savedPercent(original: Int64, output: Int64) -> Int {
        guard original > 0 else { return 0 }
        return max(0, Int(((Double(original - output) / Double(original)) * 100.0).rounded()))
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// 子进程默认继承 POSIX locale，zip 会把中文文件名按 8-bit 写入且不置 UTF-8 标志，
    /// 解压端只能看到乱码。显式给 UTF-8 locale，让文件名按 UTF-8 存储并打上兼容标志。
    private static func utf8Environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "en_US.UTF-8"
        environment["LANG"] = "en_US.UTF-8"
        return environment
    }

    /// 归档暂存目录里必须是真实条目：`/usr/bin/zip` 会跳过符号链接，
    /// 之前用 symlink 摆文件的做法会打出只有空目录的压缩包（解压后什么都没有）。
    /// APFS 上用 clonefile 做零拷贝克隆，跨卷或非 APFS 时退回复制。
    private static func materialize(_ source: URL, at destination: URL) throws {
        if clonefile(source.path, destination.path, 0) == 0 { return }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    /// 归档产物用可读名称（不再拼毫秒戳）：`OneBoard 归档 2026-12-04 04.57.05.zip`，
    /// 只有重名时才追加序号，避免用户在解压时看到一串无意义数字。
    private static func uniqueArchiveURL(in dir: URL, baseName: String, ext: String) -> URL {
        var candidate = dir.appendingPathComponent("\(baseName).\(ext)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(baseName) \(counter).\(ext)")
            counter += 1
        }
        return candidate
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

    private static func deduplicatedName(for originalName: String, used: inout Set<String>) -> String {
        if !used.contains(originalName) {
            used.insert(originalName)
            return originalName
        }
        let nsName = originalName as NSString
        let ext = nsName.pathExtension
        let stem = nsName.deletingPathExtension
        var index = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            if !used.contains(candidate) {
                used.insert(candidate)
                return candidate
            }
            index += 1
        }
    }

    private static func totalByteSize(of urls: [URL]) -> Int64 {
        urls.reduce(0) { sum, url in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
    }
}
