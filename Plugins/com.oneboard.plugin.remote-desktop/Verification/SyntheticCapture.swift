import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

/// StandbyChecks replaces Engine/Mac/RemoteMacCapture.swift with this file.
/// The sole frame source is an in-memory, solid-color NV12 buffer.
@MainActor
final class RemoteMacCapture {
    func clearPanel() {}
    func refreshHostVisibility() {}
    func setCaptureProfile(quality: RemoteVideoQuality, maxFPS: Int32) {}
    var canFollowSpace: (() -> Bool)?
    var onExclusionUpdated: (() -> Void)?
    var excludesEngineWindows: Bool { running }
    func ensureEngineExclusionIfNeeded() {}
    typealias Frame = @Sendable (CVPixelBuffer, CMTime) -> Void
    let canResume = true
    var acceptsPicker = false
    private(set) var manualRequests = 0
    private(set) var resumes = 0
    private(set) var running = false
    private var paused = false
    private var output: Frame?
    private var sample: CVPixelBuffer?

    func present(onFrame: @escaping Frame, onReady: @escaping (CGDirectDisplayID) -> Void,
                 onStop: @escaping (Error?) -> Void) {
        manualRequests += 1
        if acceptsPicker {
            resume(displayID: CGMainDisplayID(), onFrame: onFrame, onReady: onReady, onStop: onStop)
            return
        }
        onStop(SyntheticFailure.unexpectedPicker)
    }

    func resume(displayID: CGDirectDisplayID, onFrame: @escaping Frame,
                onReady: @escaping (CGDirectDisplayID) -> Void, onStop: @escaping (Error?) -> Void) {
        resumes += 1
        guard !running, let pixel = makeSample() else {
            onStop(SyntheticFailure.invalidBuffer)
            return
        }
        sample = pixel
        output = onFrame
        running = true
        paused = false
        onReady(displayID)
    }

    func setLocallyPaused(_ paused: Bool) { self.paused = paused }

    func stop() {
        output = nil
        sample = nil
        running = false
        paused = false
    }

    @discardableResult
    func emit() -> Bool {
        guard running, !paused, let sample, let output else { return false }
        output(sample, CMClockGetTime(CMClockGetHostTimeClock()))
        return true
    }

    private enum SyntheticFailure: Error { case unexpectedPicker, invalidBuffer }

    private func makeSample() -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                  options, &buffer) == kCVReturnSuccess, let buffer,
              CVPixelBufferGetPlaneCount(buffer) == 2,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for plane in 0..<2 {
            guard let start = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { return nil }
            let length = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane)
            memset(start, plane == 0 ? 80 : 128, length)
        }
        return buffer
    }
}
