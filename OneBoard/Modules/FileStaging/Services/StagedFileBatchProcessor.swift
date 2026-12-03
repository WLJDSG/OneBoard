import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum StagedImageFormat: String, CaseIterable, Identifiable, Sendable {
    case webp = "WebP"
    case jpeg = "JPEG"
    case png = "PNG"

    var id: String { rawValue }

    var utType: UTType {
        switch self {
        case .webp: return .webP
        case .jpeg: return .jpeg
        case .png: return .png
        }
    }

    var fileExtension: String {
        switch self {
        case .webp: return "webp"
        case .jpeg: return "jpg"
        case .png: return "png"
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
    case imageEncodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .noSupportedFiles: return L10n.tr("没有可处理的文件")
        case .zipFailed(let msg): return L10n.format("打包 ZIP 失败：%@", msg)
        case .imageEncodingFailed(let msg): return L10n.format("图片处理失败：%@", msg)
        }
    }
}

/// 刘海文件暂存区轻量批处理引擎：一键打包 ZIP、图片压缩转格式（WebP/JPEG/PNG）、批量清除 EXIF 隐私元数据。
/// 所有操作全后台执行、不修改用户原文件，产物统一落盘在 Caches/OneBoard/StagedOutputs。
enum StagedFileBatchProcessor {
    static var outputDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent("OneBoard/StagedOutputs", isDirectory: true)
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

    // MARK: - 1. 一键打包 ZIP

    static func createZipArchive(from urls: [URL], destinationDir: URL? = nil) async throws -> StagedBatchResult {
        let valid = urls.map(\.standardizedFileURL).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { throw StagedBatchError.noSupportedFiles }

        let targetDir = destinationDir ?? outputDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let zipURL = uniqueFileURL(in: targetDir, baseName: "OneBoard_打包_\(formatter.string(from: Date()))", ext: "zip")
        try? FileManager.default.removeItem(at: zipURL)

        let originalSize = totalByteSize(of: valid)

        // 使用临时符号链接目录保持顶层扁平且保留子目录结构，避免 -j 遇到文件夹或同名文件时冲突失败。
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardZipStage_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        var usedNames = Set<String>()
        for url in valid {
            let linkName = deduplicatedName(for: url.lastPathComponent, used: &usedNames)
            let linkURL = stagingDir.appendingPathComponent(linkName)
            try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: url)
        }

        let runResult = ProcessRunner.run(
            executablePath: "/usr/bin/zip",
            arguments: ["-r", "-q", zipURL.path, ".", "-x", "*.DS_Store"],
            currentDirectoryURL: stagingDir,
            timeout: 30
        )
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

    // MARK: - 2. 图片快速压缩 / 格式转换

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

        for sourceURL in imageURLs {
            guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_compressed", ext: format.fileExtension)
            guard let destination = CGImageDestinationCreateWithURL(destURL as CFURL, format.utType.identifier as CFString, 1, nil) else {
                throw StagedBatchError.imageEncodingFailed(format.rawValue)
            }
            var options: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: clampedQuality
            ]
            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let orientation = props[kCGImagePropertyOrientation] {
                options[kCGImagePropertyOrientation] = orientation
            }
            CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }
            outputs.append(destURL)
        }

        let outputSize = totalByteSize(of: outputs)
        let savedPct = originalSize > 0 ? max(0, Int(((Double(originalSize - outputSize) / Double(originalSize)) * 100.0).rounded())) : 0
        let summary = L10n.format("已转换 %@ 张为 %@（节省 %@%）", String(outputs.count), format.rawValue, String(savedPct))
        return StagedBatchResult(outputURLs: outputs, summaryText: summary, originalBytes: originalSize, outputBytes: outputSize)
    }

    // MARK: - 3. 批量清除图片 EXIF / GPS 隐私元数据

    static func stripImageMetadata(from urls: [URL], destinationDir: URL? = nil) throws -> StagedBatchResult {
        let imageURLs = urls.filter { isSupportedImageURL($0) }
        guard !imageURLs.isEmpty else { throw StagedBatchError.noSupportedFiles }

        let targetDir = destinationDir ?? outputDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var outputs: [URL] = []
        let originalSize = totalByteSize(of: imageURLs)

        for sourceURL in imageURLs {
            guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }
            let typeID = CGImageSourceGetType(source) ?? (UTType.png.identifier as CFString)
            let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            let destURL = uniqueFileURL(in: targetDir, baseName: "\(baseName)_clean", ext: ext)

            guard let destination = CGImageDestinationCreateWithURL(destURL as CFURL, typeID, 1, nil) else {
                throw StagedBatchError.imageEncodingFailed(sourceURL.lastPathComponent)
            }

            // 仅保留方向，显式移除 EXIF / GPS / TIFF / IPTC 字典。
            var cleanProps: [CFString: Any] = [
                kCGImagePropertyExifDictionary: kCFNull as Any,
                kCGImagePropertyGPSDictionary: kCFNull as Any,
                kCGImagePropertyTIFFDictionary: kCFNull as Any,
                kCGImagePropertyIPTCDictionary: kCFNull as Any,
            ]
            if let srcProps = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let orientation = srcProps[kCGImagePropertyOrientation] {
                cleanProps[kCGImagePropertyOrientation] = orientation
            }

            CGImageDestinationAddImage(destination, cgImage, cleanProps as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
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

    static func isSupportedImageURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "heic", "tiff", "bmp"].contains(ext)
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
