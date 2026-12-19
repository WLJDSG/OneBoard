import AppKit
import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - 1. 录屏无损首尾裁剪（AVFoundation Passthrough）

enum RecordingTrimError: LocalizedError, Equatable {
    case invalidRange
    case exportSessionUnavailable
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidRange:
            return L10n.tr("裁剪区间无效，请确保结束时间晚于开始时间")
        case .exportSessionUnavailable:
            return L10n.tr("无法初始化无损裁剪导出会话")
        case .exportFailed(let reason):
            return L10n.format("视频裁剪失败：%@", reason)
        }
    }
}

struct RecordingTrimRange: Equatable, Sendable {
    let startSeconds: Double
    let endSeconds: Double

    var duration: Double { endSeconds - startSeconds }

    func isValid(forTotalDuration total: Double) -> Bool {
        guard total > 0 else { return false }
        return startSeconds >= 0 && endSeconds <= total + 0.05 && duration >= 0.2
    }
}

enum RecordingTrimService {
    /// 非破坏性无损裁剪 MP4：保留原始音视频编码与原文件，生成新的裁剪副本。
    static func trimVideo(
        sourceURL: URL,
        range: RecordingTrimRange,
        outputURL: URL? = nil
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let totalDuration = try await asset.load(.duration).seconds
        guard range.isValid(forTotalDuration: totalDuration) else {
            throw RecordingTrimError.invalidRange
        }

        let targetURL = outputURL ?? defaultTrimOutputURL(for: sourceURL)
        try? FileManager.default.removeItem(at: targetURL)

        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw RecordingTrimError.exportSessionUnavailable
        }
        session.outputURL = targetURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        let start = CMTime(seconds: range.startSeconds, preferredTimescale: 600)
        let dur = CMTime(seconds: range.duration, preferredTimescale: 600)
        session.timeRange = CMTimeRange(start: start, duration: dur)

        if #available(macOS 15.0, *) {
            do {
                try await session.export(to: targetURL, as: .mp4)
                return targetURL
            } catch {
                throw RecordingTrimError.exportFailed(error.localizedDescription)
            }
        } else {
            await session.export()
            if session.status == .completed {
                return targetURL
            }
            let reason = session.error?.localizedDescription ?? "status=\(session.status.rawValue)"
            throw RecordingTrimError.exportFailed(reason)
        }
    }

    static func defaultTrimOutputURL(for sourceURL: URL) -> URL {
        let dir = sourceURL.deletingLastPathComponent()
        let base = sourceURL.deletingPathExtension().lastPathComponent
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        return dir.appendingPathComponent("\(base)_trimmed_\(stamp).mp4")
    }
}

// MARK: - 2. 录屏原生 GIF 导出（零 ffmpeg，基于 AVAssetImageGenerator + ImageIO）

struct RecordingGIFExportOptions: Equatable, Sendable {
    var fps: Int = 15
    var maxWidth: Int = 960
    var loopCount: Int = 0
    var trimRange: RecordingTrimRange? = nil

    var clampedFPS: Int {
        switch fps {
        case ..<12: return 10
        case 12..<20: return 15
        default: return 24
        }
    }

    var clampedMaxWidth: Int {
        max(320, min(1920, maxWidth))
    }

    var frameDelay: Double {
        1.0 / Double(clampedFPS)
    }
}

enum RecordingGIFExportError: LocalizedError, Equatable {
    case invalidDuration
    case destinationCreationFailed
    case cancelled
    case finalizeFailed

    var errorDescription: String? {
        switch self {
        case .invalidDuration:
            return L10n.tr("视频时长无效，无法导出 GIF")
        case .destinationCreationFailed:
            return L10n.tr("无法创建 GIF 输出文件")
        case .cancelled:
            return L10n.tr("已取消 GIF 导出")
        case .finalizeFailed:
            return L10n.tr("GIF 编码写入失败")
        }
    }
}

enum RecordingGIFExporter {
    /// 纯原生 ImageIO 抽帧导出 GIF，支持可配置的帧率（10/15/24）、最大宽度、进度回调与任务取消。
    static func exportGIF(
        from sourceURL: URL,
        options: RecordingGIFExportOptions = RecordingGIFExportOptions(),
        outputURL: URL? = nil,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let totalDuration = try await asset.load(.duration).seconds
        guard totalDuration > 0.1 else { throw RecordingGIFExportError.invalidDuration }

        let startSec = max(0, options.trimRange?.startSeconds ?? 0)
        let endSec = min(totalDuration, options.trimRange?.endSeconds ?? totalDuration)
        let span = endSec - startSec
        guard span >= 0.1 else { throw RecordingGIFExportError.invalidDuration }

        let fps = options.clampedFPS
        let frameCount = max(1, Int((span * Double(fps)).rounded(.down)))
        let delay = options.frameDelay

        let targetURL = outputURL ?? defaultGIFOutputURL(for: sourceURL)
        try? FileManager.default.removeItem(at: targetURL)

        guard let destination = CGImageDestinationCreateWithURL(
            targetURL as CFURL,
            UTType.gif.identifier as CFString,
            frameCount,
            nil
        ) else {
            throw RecordingGIFExportError.destinationCreationFailed
        }

        let gifFileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: options.loopCount
            ]
        ]
        CGImageDestinationSetProperties(destination, gifFileProps as CFDictionary)

        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFUnclampedDelayTime: delay,
                kCGImagePropertyGIFDelayTime: delay
            ]
        ]

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: options.clampedMaxWidth, height: options.clampedMaxWidth)
        generator.requestedTimeToleranceBefore = CMTime(seconds: delay * 0.4, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: delay * 0.4, preferredTimescale: 600)

        var addedFrames = 0
        for idx in 0..<frameCount {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: targetURL)
                throw RecordingGIFExportError.cancelled
            }
            let t = CMTime(seconds: startSec + Double(idx) * delay, preferredTimescale: 600)
            if let (cgImage, _) = try? await generator.image(at: t) {
                CGImageDestinationAddImage(destination, cgImage, frameProps as CFDictionary)
                addedFrames += 1
            }
            onProgress?(Double(idx + 1) / Double(frameCount))
        }

        guard addedFrames > 0, CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: targetURL)
            throw RecordingGIFExportError.finalizeFailed
        }
        return targetURL
    }

    static func defaultGIFOutputURL(for sourceURL: URL) -> URL {
        let dir = sourceURL.deletingLastPathComponent()
        let base = sourceURL.deletingPathExtension().lastPathComponent
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        return dir.appendingPathComponent("\(base)_\(stamp).gif")
    }
}
