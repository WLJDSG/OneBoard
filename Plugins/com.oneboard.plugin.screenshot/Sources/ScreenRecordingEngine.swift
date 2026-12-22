import AppKit
import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

private final class ScreenRecordingWriterCoordinator: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.oneboard.screenrecording.writer")
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var isStopping = false
    private var isPaused = false
    private var pauseStartedPTS: CMTime?
    private var totalPausedOffset: CMTime = .zero
    private let onError: @Sendable (String) -> Void

    init(
        outputURL: URL,
        pixelWidth: Int,
        pixelHeight: Int,
        hasAudio: Bool,
        hasMic: Bool,
        onError: @escaping @Sendable (String) -> Void
    ) throws {
        self.onError = onError
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: pixelWidth,
            AVVideoHeightKey: pixelHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(4_000_000, pixelWidth * pixelHeight * 4),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(vInput) else { throw AVError(.encoderNotFound) }
        writer.add(vInput)
        self.videoInput = vInput

        if hasAudio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 48000,
                AVEncoderBitRateKey: 192_000
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = true
            if writer.canAdd(aInput) {
                writer.add(aInput)
                self.audioInput = aInput
            }
        }

        if hasMic {
            let micSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 48000,
                AVEncoderBitRateKey: 128_000
            ]
            let mInput = AVAssetWriterInput(mediaType: .audio, outputSettings: micSettings)
            mInput.expectsMediaDataInRealTime = true
            if writer.canAdd(mInput) {
                writer.add(mInput)
                self.micInput = mInput
            }
        }

        self.assetWriter = writer
        super.init()
        guard writer.startWriting() else { throw writer.error ?? AVError(.unknown) }
    }

    var callbackQueue: DispatchQueue { queue }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        queue.async { [weak self] in
            self?.append(sampleBuffer: sampleBuffer, type: type)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError(error.localizedDescription)
    }

    func setPaused(_ paused: Bool) {
        queue.async { [weak self] in
            guard let self, self.isPaused != paused else { return }
            self.isPaused = paused
            if paused { self.pauseStartedPTS = nil }
        }
    }

    private func append(sampleBuffer: CMSampleBuffer, type: SCStreamOutputType) {
        guard !isStopping, let writer = assetWriter, writer.status == .writing else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        if type == .screen {
            if isPaused {
                // The first skipped frame is the start of the gap. Reusing the last
                // written timestamp gives the first resumed frame a duplicate PTS.
                if pauseStartedPTS == nil { pauseStartedPTS = rawPTS }
                return
            }
            if let pauseStart = pauseStartedPTS {
                let delta = CMTimeSubtract(rawPTS, pauseStart)
                if delta.isValid && delta > .zero {
                    totalPausedOffset = CMTimeAdd(totalPausedOffset, delta)
                }
                pauseStartedPTS = nil
            }
        } else if isPaused {
            return
        }

        let adjustedBuffer: CMSampleBuffer
        if totalPausedOffset > .zero {
            adjustedBuffer = Self.offsetTiming(of: sampleBuffer, by: totalPausedOffset) ?? sampleBuffer
        } else {
            adjustedBuffer = sampleBuffer
        }

        if type == .screen {
            guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let attachments = attachmentsArray.first,
                  let statusRaw = attachments[.status] as? Int,
                  let status = SCFrameStatus(rawValue: statusRaw),
                  status == .complete else {
                return
            }
            if !sessionStarted {
                let pts = CMSampleBufferGetPresentationTimeStamp(adjustedBuffer)
                writer.startSession(atSourceTime: pts)
                sessionStarted = true
            }
            if let videoInput, videoInput.isReadyForMoreMediaData {
                videoInput.append(adjustedBuffer)
            }
        } else if type == .audio {
            guard sessionStarted, let audioInput, audioInput.isReadyForMoreMediaData else { return }
            audioInput.append(adjustedBuffer)
        } else if type == .microphone {
            guard sessionStarted, let micInput, micInput.isReadyForMoreMediaData else { return }
            micInput.append(adjustedBuffer)
        }
    }

    private static func offsetTiming(of sampleBuffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr,
              count > 0 else {
            return nil
        }
        var timing = Array(repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count) == noErr else {
            return nil
        }
        for i in 0..<timing.count {
            if timing[i].presentationTimeStamp.isValid {
                timing[i].presentationTimeStamp = CMTimeSubtract(timing[i].presentationTimeStamp, offset)
            }
            if timing[i].decodeTimeStamp.isValid {
                timing[i].decodeTimeStamp = CMTimeSubtract(timing[i].decodeTimeStamp, offset)
            }
        }
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer, sampleTimingEntryCount: count, sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr else {
            return nil
        }
        return copy
    }

    @discardableResult
    func finish() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                self.isStopping = true
                guard let writer = self.assetWriter, writer.status == .writing else {
                    continuation.resume(returning: false)
                    return
                }
                if !self.sessionStarted {
                    writer.cancelWriting()
                    continuation.resume(returning: false)
                    return
                }
                self.videoInput?.markAsFinished()
                self.audioInput?.markAsFinished()
                self.micInput?.markAsFinished()
                writer.finishWriting {
                    continuation.resume(returning: writer.status == .completed)
                }
            }
        }
    }
}

@MainActor
final class ScreenRecordingEngine: ObservableObject {
    static let shared = ScreenRecordingEngine()

    @Published var state: ScreenRecordingState = .idle
    @Published var config = ScreenRecordingConfig()
    @Published var elapsedSeconds: Int = 0
    @Published var isPaused: Bool = false
    @Published var lastError: String?

    private var stream: SCStream?
    private var writer: ScreenRecordingWriterCoordinator?
    private var outputURL: URL?
    private var recordingStartDate: Date?
    private var accumulatedElapsed: TimeInterval = 0
    private var elapsedTimer: Timer?
    private var recordingPixelSize: (width: Int, height: Int) = (1280, 720)

    private init() {}

    var formattedElapsed: String {
        let m = elapsedSeconds / 60
        let s = elapsedSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    private(set) var sessionGeneration = 0
    private var suppressPreview = false

    func deactivate() {
        suppressPreview = true
        switch state {
        case .recording: Task { await stopRecording() }
        case .selecting, .preparing: cancel()
        case .finishing, .idle: break
        }
    }

    func startRecording(excludedWindowNumbers: Set<Int> = []) async {
        guard case .preparing(let region) = state, region.width >= 12, region.height >= 12 else { return }
        let generation = sessionGeneration
        suppressPreview = false
        lastError = nil

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard generation == sessionGeneration else { return }
            let screen = NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == config.screenDisplayID
            }) ?? NSScreen.main ?? NSScreen.screens.first

            guard let screen,
                  let display = content.displays.first(where: { $0.displayID == config.screenDisplayID }) ?? content.displays.first else {
                lastError = L10n.tr("未找到可用的显示器进行录制。")
                state = .idle
                return
            }

            let scale = screen.backingScaleFactor
            let pixelW = max(2, (Int((region.width * scale).rounded()) / 2) * 2)
            let pixelH = max(2, (Int((region.height * scale).rounded()) / 2) * 2)
            recordingPixelSize = (pixelW, pixelH)

            let scRect = CGRect(
                x: max(0, region.minX - screen.frame.minX),
                y: max(0, screen.frame.maxY - region.maxY),
                width: min(region.width, screen.frame.width),
                height: min(region.height, screen.frame.height)
            )

            let excludedWindows = content.windows.filter { excludedWindowNumbers.contains(Int($0.windowID)) }
            let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)

            let scConfig = SCStreamConfiguration()
            scConfig.sourceRect = scRect
            scConfig.width = pixelW
            scConfig.height = pixelH
            scConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(15, config.fps)))
            scConfig.pixelFormat = kCVPixelFormatType_32BGRA
            scConfig.showsCursor = true
            scConfig.capturesAudio = config.captureSystemAudio
            if #available(macOS 15.0, *) {
                scConfig.captureMicrophone = config.captureMicrophone
            }

            let fileURL = makeTempRecordingURL()
            let coordinator = try ScreenRecordingWriterCoordinator(
                outputURL: fileURL,
                pixelWidth: pixelW,
                pixelHeight: pixelH,
                hasAudio: config.captureSystemAudio,
                hasMic: config.captureMicrophone,
                onError: { [weak self] message in
                    Task { @MainActor in
                        self?.lastError = message
                    }
                }
            )

            let stream = SCStream(filter: filter, configuration: scConfig, delegate: coordinator)
            try stream.addStreamOutput(coordinator, type: .screen, sampleHandlerQueue: coordinator.callbackQueue)
            if config.captureSystemAudio {
                try stream.addStreamOutput(coordinator, type: .audio, sampleHandlerQueue: coordinator.callbackQueue)
            }
            if #available(macOS 15.0, *), config.captureMicrophone {
                try stream.addStreamOutput(coordinator, type: .microphone, sampleHandlerQueue: coordinator.callbackQueue)
            }

            try await stream.startCapture()
            guard generation == sessionGeneration else {
                try? await stream.stopCapture()
                await coordinator.finish()
                try? FileManager.default.removeItem(at: fileURL)
                return
            }

            self.stream = stream
            self.writer = coordinator
            self.outputURL = fileURL
            let now = Date()
            self.recordingStartDate = now
            self.accumulatedElapsed = 0
            self.elapsedSeconds = 0
            self.isPaused = false
            self.state = .recording(startedAt: now)

            elapsedTimer?.invalidate()
            elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isPaused, let start = self.recordingStartDate else { return }
                    self.elapsedSeconds = max(0, Int(self.accumulatedElapsed + Date().timeIntervalSince(start)))
                }
            }
            elapsedTimer?.tolerance = 0.05
        } catch {
            guard generation == sessionGeneration else { return }
            lastError = error.localizedDescription
            state = .idle
            presentErrorAlert(error.localizedDescription)
        }
    }

    func togglePause() {
        guard case .recording = state else { return }
        if isPaused {
            recordingStartDate = Date()
            isPaused = false
            writer?.setPaused(false)
        } else {
            if let start = recordingStartDate {
                accumulatedElapsed += Date().timeIntervalSince(start)
            }
            recordingStartDate = nil
            isPaused = true
            writer?.setPaused(true)
        }
    }

    func stopRecording() async {
        guard case .recording = state else { return }
        state = .finishing
        elapsedTimer?.invalidate()
        elapsedTimer = nil

        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil

        let completed = await writer?.finish() == true
        writer = nil

        let tail = (!isPaused ? recordingStartDate.map { Date().timeIntervalSince($0) } : nil) ?? 0
        let duration = max(0.5, accumulatedElapsed + tail)
        recordingStartDate = nil
        accumulatedElapsed = 0
        isPaused = false

        if completed, let fileURL = outputURL {
            let thumb = await generateThumbnail(for: fileURL)
                ?? NSImage(size: NSSize(width: 320, height: 180))
            if let record = await ScreenshotHistoryStore.shared.appendRecording(
                videoURL: fileURL,
                thumbnailImage: thumb,
                durationSeconds: duration,
                pixelWidth: recordingPixelSize.width,
                pixelHeight: recordingPixelSize.height
            ) {
                await Self.removeTemporaryRecording(fileURL)
                if !suppressPreview { RecordingPreviewWindowManager.shared.show(record: record) }
            } else {
                reportSaveFailure(temporaryVideo: fileURL)
            }
        } else {
            reportSaveFailure(temporaryVideo: nil)
        }
        outputURL = nil
        elapsedSeconds = 0
        state = .idle
    }

    private nonisolated static func removeTemporaryRecording(_ url: URL) async {
        try? FileManager.default.removeItem(at: url)
    }

    private func reportSaveFailure(temporaryVideo: URL?) {
        let message = temporaryVideo == nil
            ? L10n.tr("录屏未能完成，请检查磁盘可用空间后重试。")
            : L10n.tr("录屏未能写入历史，请将临时视频另存到其他位置。")
        lastError = message
        guard !suppressPreview else { return }
        let alert = NSAlert()
        alert.messageText = message
        if temporaryVideo != nil { alert.addButton(withTitle: L10n.tr("在访达中显示")) }
        alert.addButton(withTitle: L10n.tr("好"))
        if alert.runModal() == .alertFirstButtonReturn, let temporaryVideo {
            NSWorkspace.shared.activateFileViewerSelecting([temporaryVideo])
        }
    }

    func cancel() {
        sessionGeneration &+= 1
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        state = .idle
    }

    private func makeTempRecordingURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoard-Recording-\(UUID().uuidString).mp4")
    }

    private func generateThumbnail(for url: URL) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 360)
        return await withCheckedContinuation { continuation in
            generator.generateCGImageAsynchronously(for: .zero) { cgImage, _, _ in
                if let cgImage {
                    continuation.resume(returning: NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func presentErrorAlert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L10n.tr("无法开始录屏")
        alert.informativeText = message + "\n" + L10n.tr("请在系统设置 → 隐私与安全性中确认已授予屏幕录制（以及麦克风）权限。")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.tr("好"))
        alert.runModal()
    }
}
