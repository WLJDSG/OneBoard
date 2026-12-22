import AppKit
import AVFoundation
import Foundation
import PDFKit

private final class CaptureHost: FixtureHost {
    private(set) var requests = 0
    override func openScreenRecordingSettings() { requests += 1 }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = [
        "screenshot": exercise,
        "recording": { try await record($0, full: false) },
        "recording_full": { try await record($0, full: true) },
        "recording_meta": { try await record($0, full: true) },
    ]

    private static func record(_ c: Checks, full: Bool) async throws {
        let engine = ScreenRecordingEngine.shared
        let fm = FileManager.default
        let file = c.home.appendingPathComponent("synthetic.mp4")
        try c.require(AppStoragePaths.screenshotHistoryDir.resolvingSymlinksInPath().path.hasPrefix(c.home.path + "/"),
                      "recording_root")
        let history = ScreenshotHistoryStore.shared
        try c.require(history.records.isEmpty && engine.state == .idle, "recording_initial")
        let session = engine.sessionGeneration
        engine.state = .selecting
        engine.deactivate()
        engine.state = .preparing(.zero)
        await engine.startRecording()
        engine.deactivate()
        try c.require(engine.state == .idle && engine.sessionGeneration == session + 2, "recorder_cancel")
        let drawing = RecordingAnnotationStore.shared
        drawing.reset()
        drawing.pendingTextPoint = CGPoint(x: 10, y: 10)
        drawing.pendingTextDraft = "  sample  "
        drawing.commitPendingText()
        try c.require(drawing.items.count == 1 && drawing.items[0].text == "sample", "record_drawing")
        drawing.toggleVisibility()
        try c.require(!drawing.annotationsVisible, "drawing_hide")
        drawing.undo()
        drawing.reset()
        try c.require(drawing.items.isEmpty && drawing.annotationsVisible, "drawing_reset")
        try engine.fixtureStart(file: file)
        for index: Int64 in 0..<20 {
            if index == 5 { engine.togglePause(); try c.require(engine.isPaused, "recorder_pause") }
            if index == 10 { engine.togglePause(); try c.require(!engine.isPaused, "resume") }
            try await engine.fixtureFrame(index)
            try await Task.sleep(nanoseconds: 12_000_000)
        }
        engine.deactivate()
        for _ in 0..<500 where engine.state != .idle { try await Task.sleep(nanoseconds: 20_000_000) }
        try c.require(engine.state == .idle && !engine.isPaused && engine.elapsedSeconds == 0, "recording_stopped")
        try c.require(FixtureCapture.previewCount == 0, "no_preview")
        if full {
            try c.require(fm.fileExists(atPath: file.path), "temporary_kept")
            try c.require(history.records.isEmpty && engine.lastError != nil, "save_failed")
            let asset = AVURLAsset(url: file)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            try c.require(tracks.count == 1, "temporary_usable")
            let leftovers = try fm.contentsOfDirectory(atPath: AppStoragePaths.screenshotHistoryDir.path)
            try c.require(leftovers.isEmpty, "no_partial_video")
        } else {
            guard let item = history.records.first, let url = history.videoURL(for: item) else {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
                throw Failure("NO_VIDEO", ["step": history.records.count, "line": size])
            }
            try c.require(item.isRecording && item.pixelWidth == 320 && item.pixelHeight == 240 &&
                          !fm.fileExists(atPath: file.path) && url.path.hasPrefix(c.home.path + "/"), "recording_saved")
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let duration = try await asset.load(.duration).seconds
            try c.require(tracks.count == 1 && duration > 0 && duration < 0.8, "video_reopens")
            let reader = try AVAssetReader(asset: asset)
            let video = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(video)
            try c.require(reader.startReading(), "video_decode")
            var times = [Double]()
            while let frame = video.copyNextSampleBuffer() {
                guard frame.imageBuffer != nil else { throw Failure("FRAME") }
                times.append(frame.presentationTimeStamp.seconds)
            }
            try c.require(reader.status == .completed && times.count >= 10 && times.count <= 15 &&
                zip(times, times.dropFirst()).allSatisfy { $0 < $1 } && (times.last ?? 0) > 0.5,
                "frames_in_order")
            history.delete(id: item.id)
            try c.require(!fm.fileExists(atPath: url.path), "video_cleanup")
            let second = c.home.appendingPathComponent("no-frames.mp4")
            try engine.fixtureStart(file: second)
            engine.deactivate()
            for _ in 0..<100 where engine.state != .idle { try await Task.sleep(nanoseconds: 10_000_000) }
            try c.require(engine.state == .idle && engine.lastError != nil && history.records.isEmpty &&
                          FixtureCapture.previewCount == 0, "no_frames")
        }
    }

    private static func picture(_ color: NSColor) -> NSImage {
        let size = NSSize(width: 320, height: 180)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 180,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(origin: .zero, size: size).fill()
        NSGraphicsContext.restoreGraphicsState()
        return NSImage(cgImage: rep.cgImage!, size: size)
    }

    private static func exercise(_ c: Checks) async throws {
        let host = CaptureHost()
        PluginHostBridge.context = host
        defer { PluginHostBridge.context = nil }
        let model = ScreenshotViewModel.shared
        await model.startCapture()
        let recorder = StepGuideRecorder.shared
        recorder.startRecording()
        try c.require(host.requests == 2 && model.capturedImage == nil && !recorder.isRecording, "capture_denied")
        try c.require(recorder.fixtureClick() == 0 && recorder.steps.isEmpty &&
                      recorder.skippedSecureInputCount == 1, "protected_click")
        let keys = KeystrokeOverlayMonitor.shared
        FixtureCapture.secure = false
        keys.fixtureKey()
        keys.fixtureKey()
        try c.require(keys.badges.count == 1 && keys.badges.first?.repeatCount == 2, "key_repeat")
        FixtureCapture.secure = true
        keys.fixtureKey()
        try c.require(keys.badges.isEmpty && keys.isPausedForSecureInput, "protected_key")
        keys.stop()
        var prompts = 0, reads = 0, translations = [String]()
        for granted in [false, true, true] {
            await SelectedTextTranslation.run(hasPermission: granted, requestPermission: { prompts += 1 },
                readText: { reads += 1; return reads == 1 ? "   " : "  fixture " }, translate: { translations.append($0) })
        }
        try c.require(prompts == 1 && reads == 2 && translations == ["fixture"], "selection_permission")
        let image = picture(.red)
        let plans = ScreenshotDisplayCapturePlan.make(screenFrames: [.zero, CGRect(x: 2, y: 3, width: 100, height: 90)])
        let bitmaps = await ScreenshotCaptureService.captureDisplays(plans: plans) { plan in
            if plan.displayNumber == 1 { await Task.yield(); return nil }
            return image
        }
        try c.require(bitmaps.count == 2 && bitmaps[0] == nil && bitmaps[1] === image, "protected_surface")
        typealias Flow = ScreenshotSelectionStateMachine
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        let rect = CGRect(x: 10, y: 10, width: 200, height: 120)
        let start = Flow.reduce(.idle, event: .beginDrag(at: CGPoint(x: rect.maxX, y: rect.maxY)))
        let drag = Flow.reduce(start, event: .updateDrag(to: rect.origin))
        let end = Flow.reduce(drag, event: .endDrag(minSide: 8))
        try c.require(end == .selected(rect: rect) && Flow.reduce(end, event: .enterAnnotation) == .annotating(rect: rect), "selection")
        let cancelled = Flow.reduce(drag, event: .cancel)
        try c.require(Flow.reduce(cancelled, event: .complete(action: .copy)) == .cancelled, "selection_cancel")
        let moved = ScreenshotSelectionGeometry.moved(rect, by: CGSize(width: 2000, height: 2300), inside: bounds)
        try c.require(moved.maxX == bounds.maxX && moved.maxY == bounds.maxY && moved.size == rect.size, "selection_limit")
        for action: ScreenshotSelectionAction in [.annotate(.rectangle), .copy, .save, .pin, .ocr, .translate, .longCapture] {
            let finished = Flow.reduce(.annotating(rect: rect), event: .complete(action: action))
            try c.require(finished == .finished(rect: rect, action: action) &&
                          Flow.reduce(finished, event: .cancel) == finished, "selection_done")
        }
        try checkAdjustableAnnotations()
        try checkDrawingTools()
        let source = picture(.white)
        let black = picture(.black)
        let service = AnnotationService(baseImage: source)
        service.addRectangle(rect)
        service.addArrow(from: rect.origin, to: CGPoint(x: 110, y: 110))
        service.addNumber(at: CGPoint(x: 280, y: 80))
        try c.require(service.layers.count == 3, "annotation")
        service.undo()
        try c.require(service.layers.count == 2, "undo")
        service.redo()
        let rendered = service.renderToImage(baseImage: source)
        try c.require(service.layers.count == 3 && rendered.pngData != nil && rendered.pngData != source.pngData &&
                      AnnotationService.pixelSize(for: rendered) == AnnotationService.pixelSize(for: source), "render_pixels")
        guard let surface = ScreenshotColorSurface(image: black, frame: bounds) else { throw Failure("NO_SURFACE") }
        try c.require(surface.sample(at: rect.origin)?.hexText == "#000000" &&
                      surface.sample(at: CGPoint(x: -1, y: -1)) == nil, "color_pick")
        try c.require(LongScreenshotStitcher.looksUnchanged(black, black) &&
                      !LongScreenshotStitcher.looksUnchanged(source, black), "unchanged")
        let stitched = LongScreenshotStitcher.stitch([source, black, source], overlapRatio: 0.25)
        try c.require(stitched?.size == CGSize(width: 320, height: 450) && LongScreenshotStitcher.stitch([]) == nil, "long_height")
        let folder = c.home.appendingPathComponent("History")
        let prefs = UserDefaults(suiteName: UUID().uuidString)!
        let history = ScreenshotHistoryStore(rootDirectory: folder, maxCount: 2, userDefaults: prefs, observeDistributedChanges: false)
        let now = Date()
        for offset in [0, 1, 2] {
            guard let record = history.save(baseImage: source, renderedImage: rendered, displaySize: source.size,
                layers: service.layers, isLongScreenshot: false, sourceAction: "sample", now: now.addingTimeInterval(Double(offset))) else {
                throw Failure("HISTORY_SAVE")
            }
            try c.require(record.layers.count == 3 && record.pixelWidth == 320 && record.pixelHeight == 180, "history_metadata")
        }
        for _ in 0..<100 where history.records.count != 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        try c.require(history.records.count == 2, "history_trim")
        let again = ScreenshotHistoryStore(rootDirectory: folder, maxCount: 2, userDefaults: prefs, observeDistributedChanges: false)
        for _ in 0..<100 where again.initialLoadPending { try await Task.sleep(nanoseconds: 10_000_000) }
        guard let first = again.records.first else { throw Failure("HISTORY_EMPTY") }
        let thumb = await again.thumbnailImage(for: first)
        try c.require(again.records.count == 2 && first.layers.count == 3 && again.renderedPNGData(for: first) != nil &&
                      thumb != nil && again.cachedThumbnail(for: first) != nil, "history_reload")
        again.clearThumbnailCache()
        try c.require(again.cachedThumbnail(for: first) == nil, "thumb_evict")
        again.clearAll()
        for _ in 0..<100 where !again.records.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        try c.require(again.records.isEmpty && history.baseImage(for: first) == nil, "history_clear")
        let step = CapturedGuideStep(id: UUID(), index: 20, title: "Step", detail: "Fixture", appName: "App", controlHint: "Button",
            capturedAt: now, normalizedPoint: CGPoint(x: 0.4, y: 0.6), originalPNGData: source.pngData!)
        let output = c.home.appendingPathComponent("guide")
        let guide = try StepGuideExporter.exportMarkdownBundle(title: "Test", steps: [step], destinationDirectory: output)
        let contents = try String(contentsOf: guide, encoding: .utf8)
        try c.require(contents.contains("assets/step_01.png") &&
                      NSImage(contentsOf: output.appendingPathComponent("assets/step_01.png")) != nil, "guide_markdown")
        let pdf = try StepGuideExporter.exportPDF(title: "Test", steps: [step, step], outputURL: output.appendingPathComponent("summary.pdf"))
        try c.require(PDFDocument(url: pdf)?.pageCount == 2, "guide_pdf")
        let missing = await again.appendRecording(videoURL: c.home.appendingPathComponent("absent.mp4"),
            thumbnailImage: black, durationSeconds: 1, pixelWidth: 320, pixelHeight: 180)
        try c.require(missing == nil && again.records.isEmpty, "missing_video")
        let empty = c.home.appendingPathComponent("empty.mp4")
        try Data().write(to: empty)
        let invalid = await again.appendRecording(videoURL: empty,
            thumbnailImage: black, durationSeconds: 1, pixelWidth: 320, pixelHeight: 180)
        try c.require(invalid == nil && again.records.isEmpty, "empty_video")
    }
}

