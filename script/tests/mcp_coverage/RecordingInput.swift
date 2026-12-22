// Appended to the engine's temporary compilation unit for private writer access.
@MainActor enum FixtureCapture {
    static var previewCount = 0
    static var secure = true
}

extension ScreenRecordingEngine {
    func fixtureStart(file: URL) throws {
        guard state == .idle else { throw Failure("NOT_IDLE") }
        let newWriter = try ScreenRecordingWriterCoordinator(outputURL: file, pixelWidth: 320, pixelHeight: 240,
            hasAudio: false, hasMic: false, onError: { _ in fatalError("WRITE_FAILED") })
        writer = newWriter
        outputURL = file
        recordingPixelSize = (320, 240)
        recordingStartDate = Date()
        suppressPreview = false
        state = .recording(startedAt: Date())
    }

    func fixtureFrame(_ index: Int64) async throws {
        guard let writer else { throw Failure("NO_WRITER") }
        try await writer.fixtureFrame(index)
    }
}

extension ScreenRecordingWriterCoordinator {
    fileprivate func fixtureFrame(_ index: Int64) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let frame = try Self.sample(index)
                    self.append(sampleBuffer: frame, type: .screen)
                    guard self.assetWriter?.status == .writing else {
                        let error = self.assetWriter?.error as NSError?
                        let inner = error?.userInfo[NSUnderlyingErrorKey] as? NSError
                        throw Failure("WRITER", ["step": inner?.code ?? error?.code ?? 0, "line": index])
                    }
                    guard self.sessionStarted else { throw Failure("NO_SAMPLE") }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    private static func sample(_ index: Int64) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &pixels) == kCVReturnSuccess,
              let pixels else { throw Failure("BUFFER") }
        CVPixelBufferLockBaseAddress(pixels, [])
        let base = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt32.self)
        for y in 0..<240 {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(pixels) / 4)
            for x in 0..<320 { row[x] = x / 20 == Int(index % 16) ? 0xff2277bb : 0xffddeeff }
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        var description: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels,
                 formatDescriptionOut: &description) == noErr, let description else { throw Failure("FORMAT") }
        var time = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 24),
            presentationTimeStamp: CMTime(value: index, timescale: 24), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels,
            formatDescription: description, sampleTiming: &time, sampleBufferOut: &sample) == noErr,
            let sample, let entries = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
            let fields = CFArrayGetValueAtIndex(entries, 0) else { throw Failure("SAMPLE") }
        let attachment = unsafeBitCast(fields, to: NSMutableDictionary.self)
        attachment[SCStreamFrameInfo.status.rawValue] = SCFrameStatus.complete.rawValue
        let values = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        guard values?.first?[.status] as? Int == SCFrameStatus.complete.rawValue else { throw Failure("BAD_ATTACHMENT") }
        return sample
    }
}

