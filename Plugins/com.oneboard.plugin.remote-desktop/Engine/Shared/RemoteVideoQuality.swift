import Foundation
import CoreMedia
import CoreVideo
import VideoToolbox
@preconcurrency import WebRTC

/// The bundled WebRTC uses level 3.1 on Mac and 4.1 on some phones.
/// Preserve the profile and any stronger native offer. Probe before upgrading.
enum RemoteH264 {
    static let high = supports(kVTProfileLevel_H264_High_4_0)
    static let baseline = supports(kVTProfileLevel_H264_Baseline_4_0)

    static let detailHigh = supports(kVTProfileLevel_H264_High_5_1, width: 3072, height: 1920)
    static let detailBaseline = supports(kVTProfileLevel_H264_Baseline_5_1, width: 3072, height: 1920)
    static let ultraHigh = supports(kVTProfileLevel_H264_High_5_2, width: 3840, height: 2160, fps: 60)
    static let ultraBaseline = supports(kVTProfileLevel_H264_Baseline_5_2, width: 3840, height: 2160, fps: 60)
    private static func supports(_ profile: CFString, width: Int32 = 1920, height: Int32 = 1080, fps: Int = 30) -> Bool {
        guard VTIsHardwareDecodeSupported(kCMVideoCodecType_H264) else { return false }
        var session: VTCompressionSession?
        guard VTCompressionSessionCreate(allocator: nil, width: width, height: height,
                codecType: kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: nil,
                compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session) == noErr,
              let session else { return false }
        defer { VTCompressionSessionInvalidate(session) }
        return VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: profile) == noErr &&
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: fps as NSNumber) == noErr &&
            VTCompressionSessionPrepareToEncodeFrames(session) == noErr
    }

    static func formats(_ originals: [RTCVideoCodecInfo]) -> [RTCVideoCodecInfo] {
        originals.map { codec in
            var fields = codec.parameters
            guard let id = fields["profile-level-id"]?.lowercased(),
                  id.count == 6, let current = UInt8(id.suffix(2), radix: 16),
                  current == 31 || current == 40 || current == 41 || current == 51 else { return codec }
            let level: UInt8
            switch id.prefix(4) {
            case "640c" where high: level = ultraHigh ? 52 : (detailHigh ? 51 : 40)
            case "42e0" where baseline: level = ultraBaseline ? 52 : (detailBaseline ? 51 : 40)
            default: return codec
            }
            guard level > current else { return codec }
            fields["profile-level-id"] = String(id.prefix(4)) + String(level, radix: 16)
            fields["level-asymmetry-allowed"] = "0"
            return RTCVideoCodecInfo(name: codec.name, parameters: fields, scalabilityModes: codec.scalabilityModes)
        }
    }
}

final class RemoteH264EncoderFactory: NSObject, RTCVideoEncoderFactory {
    func supportedCodecs() -> [RTCVideoCodecInfo] { RemoteH264.formats(RTCVideoEncoderH264.supportedCodecs()) }
    func createEncoder(_ info: RTCVideoCodecInfo) -> RTCVideoEncoder? {
        guard info.name == kRTCVideoCodecH264Name else { return nil }
        return RTCVideoEncoderH264(codecInfo: info)
    }
}

final class RemoteH264DecoderFactory: NSObject, RTCVideoDecoderFactory {
    func supportedCodecs() -> [RTCVideoCodecInfo] { RemoteH264.formats(RTCVideoDecoderH264.supportedCodecs()) }
    func createDecoder(_ info: RTCVideoCodecInfo) -> RTCVideoDecoder? {
        guard info.name == kRTCVideoCodecH264Name else { return nil }
        return RTCVideoDecoderH264()
    }
}

enum RemoteVideoTransport: Sendable {
    case lan
    case wanDirect
    case selfHostedRelay
    case managedRelay
}

enum RemoteVideoFrameRate: Int, CaseIterable, Sendable {
    case fps30 = 30
    case fps60 = 60
    case fps120 = 120

    var label: String { "\(rawValue) fps" }
    static let preferenceKey = "remote.videoFrameRate.v1"
}

enum RemoteVideoQuality: Int, CaseIterable, Sendable {
    case p720 = 720
    case p1080 = 1080
    case p1440 = 1440
    case detail = 1920
    case p2160 = 2160

    static let selectableCases: [RemoteVideoQuality] = [.p720, .p1080, .p1440, .p2160]

    var rank: Int {
        switch self {
        case .p720: 0
        case .p1080: 1
        case .p1440: 2
        case .detail: 3
        case .p2160: 4
        }
    }

    var label: String {
        switch self {
        case .p720: "720p"
        case .p1080: "1080p"
        case .p1440: "2K"
        case .detail: "3K"
        case .p2160: "4K"
        }
    }

    var menuTitle: String {
        switch self {
        case .p720: "720p · 最高 1280 × 720"
        case .p1080: "1080p · 最高 1920 × 1080"
        case .p1440: "2K · 最高 2560 × 1600"
        case .detail: "3K · 最高 3072 × 1920"
        case .p2160: "4K · 最高 3840 × 2160"
        }
    }

    var referenceSize: (width: Int, height: Int) {
        switch self {
        case .p720: (1280, 720)
        case .p1080: (1920, 1080)
        case .p1440: (2560, 1600)
        case .detail: (3072, 1920)
        case .p2160: (3840, 2160)
        }
    }

    static let preferenceKey = "remote.videoQuality.v1"
    static var preferences: UserDefaults? {
        #if ONEBOARD_REMOTE_UI_TESTS
        return nil
        #else
        return Bundle.main.bundleIdentifier == nil ? nil : .standard
        #endif
    }

    // Fit the full display, including portrait or ultrawide screens, into an
    // orientation-aware box. NV12 and H.264 need even pixel dimensions.
    func size(width: Int, height: Int) -> (width: Int, height: Int)? {
        guard width >= 2, height >= 2, width <= Int(Int32.max), height <= Int(Int32.max) else { return nil }
        let ref = referenceSize
        let maxWidth = width >= height ? ref.width : ref.height
        let maxHeight = width >= height ? ref.height : ref.width
        let w = min(width, maxWidth, width * maxHeight / height)
        let h = min(height, maxHeight, height * maxWidth / width)
        guard w >= 2, h >= 2 else { return nil }
        return (w / 2 * 2, h / 2 * 2)
    }

    // H.264 level 5.1 permits 983040 16x16 macroblocks per second.
    static func rate(width: Int, height: Int) -> Int32 {
        rate(width: width, height: height, level: 51, maxFPS: 60)
    }

    static func rate(width: Int, height: Int, level: UInt8, maxFPS: Int32) -> Int32 {
        let blocks = ((width + 15) / 16) * ((height + 15) / 16)
        let budget: Int
        if level >= 52 {
            budget = 2_073_600
        } else if level >= 51 {
            budget = 983_040
        } else {
            budget = 245_760
        }
        let cap = max(Int32(15), min(Int32(120), maxFPS))
        return max(Int32(15), min(cap, Int32(budget / max(1, blocks))))
    }

    // Reserve feedback and data-channel headroom below the relay's 4 Mbps cap.
    func bitrate(relay: Bool, smooth: Bool = true) -> Int {
        bitrate(transport: relay ? .managedRelay : .lan, fps: smooth ? 60 : 30)
    }

    func bitrate(transport: RemoteVideoTransport, fps: Int32) -> Int {
        let highFPS = fps >= 90
        let smooth = fps >= 60
        switch transport {
        case .managedRelay:
            return self == .p720 ? 2_500_000 : 3_500_000
        case .selfHostedRelay:
            switch self {
            case .p720: return smooth ? 4_000_000 : 2_800_000
            case .p1080: return highFPS ? 8_000_000 : (smooth ? 6_500_000 : 4_000_000)
            case .p1440, .detail, .p2160: return smooth ? 8_000_000 : 5_500_000
            }
        case .wanDirect:
            switch self {
            case .p720: return highFPS ? 5_000_000 : (smooth ? 3_500_000 : 2_000_000)
            case .p1080: return highFPS ? 10_000_000 : (smooth ? 6_500_000 : 4_000_000)
            case .p1440: return smooth ? 10_000_000 : 6_500_000
            case .detail: return smooth ? 10_000_000 : 6_500_000
            case .p2160: return 12_000_000
            }
        case .lan:
            switch self {
            case .p720: return highFPS ? 8_000_000 : (smooth ? 5_000_000 : 3_000_000)
            case .p1080: return highFPS ? 20_000_000 : (smooth ? 12_000_000 : 6_000_000)
            case .p1440: return highFPS ? 32_000_000 : (smooth ? 22_000_000 : 12_000_000)
            case .detail: return smooth ? 24_000_000 : 14_000_000
            case .p2160: return smooth ? 40_000_000 : 22_000_000
            }
        }
    }
}

/// One ScreenCaptureKit stream. Each peer has its own WebRTC source so that
/// encoder feedback from one transport cannot change another viewer's format.
final class RemoteFrames: @unchecked Sendable {
    final class Output: @unchecked Sendable {
        let source: RTCVideoSource
        private let capturer: RTCVideoCapturer
        private let resize: @MainActor (Output) -> Void
        private let onFirstEncoded: (@Sendable () -> Void)?
        private let lock = NSLock()
        private var size: (Int32, Int32)?
        private var maxFPS: Int32 = 60
        private var pending = false
        private var reportedFirstEncoded = false

        @MainActor fileprivate init(resize: @escaping @MainActor (Output) -> Void,
                                     onFirstEncoded: (@Sendable () -> Void)? = nil) {
            self.resize = resize
            self.onFirstEncoded = onFirstEncoded
            source = RemotePeer.factory.videoSource()
            capturer = RTCVideoCapturer(delegate: source)
        }

        fileprivate func setMaxFPS(_ fps: Int32) {
            let clamped = max(Int32(15), min(Int32(120), fps))
            let adaptSize: (Int32, Int32)? = lock.withLock {
                guard maxFPS != clamped else { return nil }
                maxFPS = clamped
                return size
            }
            if let adaptSize {
                source.adaptOutputFormat(toWidth: adaptSize.0, height: adaptSize.1, fps: clamped)
            }
        }

        fileprivate func push(_ frame: RTCVideoFrame) {
            let dimensions = (frame.width, frame.height)
            let (send, notifyFirst, adaptFPS) = lock.withLock { () -> (Bool, Bool, Int32?) in
                guard !pending else { return (false, false, nil) }
                if let size {
                    guard dimensions != size else {
                        let first = !reportedFirstEncoded
                        if first { reportedFirstEncoded = true }
                        return (true, first, nil)
                    }
                    pending = true
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.resize(self)
                    }
                    return (false, false, nil)
                }
                size = dimensions
                let first = !reportedFirstEncoded
                if first { reportedFirstEncoded = true }
                return (true, first, maxFPS)
            }
            if let adaptFPS {
                source.adaptOutputFormat(toWidth: frame.width, height: frame.height, fps: adaptFPS)
            }
            if send {
                source.capturer(capturer, didCapture: frame)
                if notifyFirst { onFirstEncoded?() }
            }
        }
    }
    private let lock = NSLock()
    private var outputs: [(output: Output, quality: RemoteVideoQuality)] = []
    private let scalers = RemoteVideoQuality.allCases.map { _ in RemoteVideoScaler() }
    private var capturedCallback: (@Sendable () -> Void)?
    private var encodedCallback: (@Sendable () -> Void)?
    private var reportedFirstCaptured = false

    func setFirstFrameCallbacks(onCaptured: (@Sendable () -> Void)?, onEncoded: (@Sendable () -> Void)?) {
        lock.withLock {
            capturedCallback = onCaptured
            encodedCallback = onEncoded
        }
    }

    @MainActor func attach(quality: RemoteVideoQuality, resize: @escaping @MainActor (Output) -> Void) -> Output? {
        let onEncoded = lock.withLock { encodedCallback }
        let output = Output(resize: resize, onFirstEncoded: onEncoded)
        return lock.withLock {
            guard outputs.count < 3 else { return nil }
            outputs.append((output, quality))
            return output
        }
    }

    @MainActor func select(_ quality: RemoteVideoQuality, maxFPS: Int32 = 60, for output: Output) {
        lock.withLock {
            guard let index = outputs.firstIndex(where: { $0.output === output }) else { return }
            outputs[index].quality = quality
        }
        output.setMaxFPS(maxFPS)
    }

    @MainActor func detach(_ output: Output) {
        lock.withLock { outputs.removeAll { $0.output === output } }
    }

    func push(_ pixel: CVPixelBuffer, time: CMTime) {
        guard time.isNumeric else { return }
        let (current, firstCaptured) = lock.withLock { () -> ([(output: Output, quality: RemoteVideoQuality)], (@Sendable () -> Void)?) in
            let fire: (@Sendable () -> Void)?
            if !reportedFirstCaptured {
                reportedFirstCaptured = true
                fire = capturedCallback
            } else {
                fire = nil
            }
            return (outputs, fire)
        }
        if let firstCaptured { firstCaptured() }
        let ns = CMTimeConvertScale(time, timescale: 1_000_000_000, method: .default).value
        let width = CVPixelBufferGetWidth(pixel), height = CVPixelBufferGetHeight(pixel)
        for (index, quality) in RemoteVideoQuality.allCases.enumerated() {
            guard current.contains(where: { $0.quality == quality }),
                  let size = quality.size(width: width, height: height) else { continue }
            let buffer: CVPixelBuffer
            if size.width == width && size.height == height {
                buffer = pixel
            } else {
                // A busy pool drops a frame instead of sending the original above the selected limit.
                guard let scaled = scalers[index].scale(pixel, width: size.width, height: size.height) else { continue }
                buffer = scaled
            }
            let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: buffer), rotation: ._0, timeStampNs: ns)
            for item in current where item.quality == quality {
                item.output.push(frame)
            }
        }
    }
}

/// One bounded pool per quality, shared across viewers. Pixel buffers
/// are shared by all senders at that quality, never queued or retained as history.
private final class RemoteVideoScaler {
    private let lock = NSLock()
    private var transfer: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var dimensions = (0, 0)
    private let limit = [kCVPixelBufferPoolAllocationThresholdKey as String: 3] as CFDictionary

    func scale(_ pixel: CVPixelBuffer, width: Int, height: Int) -> CVPixelBuffer? {
        lock.withLock {
            if transfer == nil {
                guard VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer) == noErr
                else { return nil }
            }
            if dimensions != (width, height) {
                let options: [String: Any] = [
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height,
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                ]
                var next: CVPixelBufferPool?
                guard CVPixelBufferPoolCreate(nil, nil, options as CFDictionary, &next) == kCVReturnSuccess,
                      let next else { return nil }
                pool = next
                dimensions = (width, height)
            }
            var output: CVPixelBuffer?
            guard let transfer, let pool,
                  CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &output) == kCVReturnSuccess,
                  let output, VTPixelTransferSessionTransferImage(transfer, from: pixel, to: output) == noErr
            else { return nil }
            return output
        }
    }

    deinit {
        if let transfer { VTPixelTransferSessionInvalidate(transfer) }
    }
}
