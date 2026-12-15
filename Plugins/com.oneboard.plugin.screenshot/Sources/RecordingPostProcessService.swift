import AppKit
import AVFoundation
import Carbon.HIToolbox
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

// MARK: - 3. 录屏按键回显监视器（零 Input Monitoring，仅在录制期按需挂载 + 自动隐私屏蔽）

struct KeystrokeBadge: Equatable, Identifiable, Sendable {
    let id: UUID
    let label: String
    var repeatCount: Int
    var updatedAt: Date

    var displayText: String {
        repeatCount > 1 ? "\(label) ×\(repeatCount)" : label
    }
}

/// 纯函数按键格式化与连续重复折叠器，便于单元测试与安全输入屏蔽逻辑验证。
enum KeystrokeDisplayFormatter {
    static func format(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) -> String? {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.option) { parts.append("⌥") }
        if modifiers.contains(.shift) { parts.append("⇧") }
        if modifiers.contains(.command) { parts.append("⌘") }

        let keyName = specialKeySymbol(for: keyCode)
            ?? characters?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let keyName, !keyName.isEmpty else { return nil }
        parts.append(keyName)
        return parts.joined()
    }

    static func appendBadge(
        label: String,
        to existing: [KeystrokeBadge],
        now: Date = Date(),
        collapseWindow: TimeInterval = 0.9,
        maxVisible: Int = 4
    ) -> [KeystrokeBadge] {
        var list = existing
        if var last = list.last,
           last.label == label,
           now.timeIntervalSince(last.updatedAt) <= collapseWindow {
            last.repeatCount += 1
            last.updatedAt = now
            list[list.count - 1] = last
            return list
        }
        list.append(KeystrokeBadge(id: UUID(), label: label, repeatCount: 1, updatedAt: now))
        if list.count > maxVisible {
            list.removeFirst(list.count - maxVisible)
        }
        return list
    }

    private static func specialKeySymbol(for keyCode: UInt16) -> String? {
        switch Int(keyCode) {
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Space: return "␣"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default: return nil
        }
    }
}

/// 仅在录屏进行中且用户已授辅助功能权限时按需开启；当检测到 Secure Event Input 锁定时自动暂停采集并清空浮层。
@MainActor
final class KeystrokeOverlayMonitor: ObservableObject {
    static let shared = KeystrokeOverlayMonitor()

    @Published private(set) var badges: [KeystrokeBadge] = []
    @Published private(set) var isPausedForSecureInput = false
    @Published private(set) var isRunning = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var cleanupTimer: Timer?

    private init() {}

    /// 开始录屏期按键回显；若无辅助功能权限则静默降级不弹系统 Input Monitoring 权限框。
    func startIfAuthorized() {
        guard !isRunning else { return }
        guard AXIsProcessTrusted() else {
            AppLogger.shared.info("[KeystrokeOverlay] 未授予辅助功能权限，跳过按键回显挂载")
            return
        }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let monitor = Unmanaged<KeystrokeOverlayMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    let trusted = AXIsProcessTrusted()
                    if type == .tapDisabledByUserInput || !trusted {
                        if let tap = monitor.eventTap {
                            CGEvent.tapEnable(tap: tap, enable: false)
                        }
                        Task { @MainActor in
                            monitor.stop()
                        }
                    } else {
                        Task { @MainActor in
                            monitor.reEnableTapIfNeeded()
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown else {
                    return Unmanaged.passUnretained(event)
                }
                let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                let nsFlags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
                let chars = NSEvent(cgEvent: event)?.charactersIgnoringModifiers
                Task { @MainActor in
                    monitor.handleKeyDown(keyCode: keyCode, modifiers: nsFlags, characters: chars)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            AppLogger.shared.warning("[KeystrokeOverlay] CGEventTap 创建失败，已自动降级")
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        isRunning = true

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pruneExpiredBadges() }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        cleanupTimer = timer
    }

    func stop() {
        cleanupTimer?.invalidate()
        cleanupTimer = nil
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
        isPausedForSecureInput = false
        badges.removeAll()
    }

    private func reEnableTapIfNeeded() {
        guard isRunning, AXIsProcessTrusted(), let tap = eventTap else {
            stop()
            return
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handleKeyDown(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) {
        // 隐私硬约束：检测到安全输入（密码框）立即暂停回显并清空已有按键，避免泄露任何击键。
        if SecureInputMonitor.inspectSystemState().isLocked {
            isPausedForSecureInput = true
            badges.removeAll()
            return
        }
        isPausedForSecureInput = false

        guard let label = KeystrokeDisplayFormatter.format(keyCode: keyCode, modifiers: modifiers, characters: characters) else {
            return
        }
        badges = KeystrokeDisplayFormatter.appendBadge(label: label, to: badges)
    }

    private func pruneExpiredBadges() {
        let now = Date()
        badges.removeAll { now.timeIntervalSince($0.updatedAt) > 1.8 }
    }
}
