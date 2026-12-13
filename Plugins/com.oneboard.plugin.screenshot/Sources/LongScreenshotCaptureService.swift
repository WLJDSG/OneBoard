import AppKit
import CoreGraphics
import SwiftUI
import ScreenCaptureKit

enum LongScreenshotStitcher {
    static func stitch(_ frames: [NSImage], overlapRatio: CGFloat = 0.20) -> NSImage? {
        guard let first = frames.first, first.size.width > 0, first.size.height > 0 else { return nil }
        let usable = frames.filter { abs($0.size.width - first.size.width) < 1 && abs($0.size.height - first.size.height) < 1 }
        guard !usable.isEmpty else { return nil }
        let overlap = min(max(first.size.height * overlapRatio, 0), first.size.height - 1)
        let appendedHeight = first.size.height - overlap
        let outputSize = CGSize(width: first.size.width, height: first.size.height + CGFloat(usable.count - 1) * appendedHeight)
        let output = NSImage(size: outputSize)
        output.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: outputSize).fill()
        for (index, frame) in usable.enumerated() {
            let destinationY = outputSize.height - first.size.height - CGFloat(index) * appendedHeight
            let sourceRect = index == 0
                ? NSRect(origin: .zero, size: first.size)
                : NSRect(x: 0, y: 0, width: first.size.width, height: appendedHeight)
            let destination = NSRect(x: 0, y: destinationY, width: first.size.width, height: sourceRect.height)
            frame.draw(in: destination, from: sourceRect, operation: .copy, fraction: 1)
        }
        output.unlockFocus()
        return output
    }

    static func looksUnchanged(_ lhs: NSImage, _ rhs: NSImage) -> Bool {
        guard let left = bitmap(lhs), let right = bitmap(rhs), left.pixelsWide == right.pixelsWide, left.pixelsHigh == right.pixelsHigh else { return false }
        var difference = 0.0
        var samples = 0
        let xStep = max(1, left.pixelsWide / 12)
        let yStep = max(1, left.pixelsHigh / 12)
        for y in stride(from: 0, to: left.pixelsHigh, by: yStep) {
            for x in stride(from: 0, to: left.pixelsWide, by: xStep) {
                guard let a = left.colorAt(x: x, y: y), let b = right.colorAt(x: x, y: y) else { continue }
                difference += abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
                samples += 1
            }
        }
        return samples > 0 && difference / Double(samples) < 0.025
    }

    private static func bitmap(_ image: NSImage) -> NSBitmapImageRep? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg)
    }
}

enum LongCaptureOverlayLayout {
    struct Segment {
        let start: CGPoint
        let end: CGPoint
    }

    static func dimPath(in bounds: CGRect, selection: CGRect) -> NSBezierPath {
        let path = NSBezierPath(rect: bounds)
        let hole = selection.intersection(bounds)
        if !hole.isNull { path.appendRect(hole) }
        path.windingRule = .evenOdd
        return path
    }

    static func cornerSegments(in rect: CGRect, length: CGFloat = 22) -> [Segment] {
        let length = min(length, rect.width / 2, rect.height / 2)
        return [
            Segment(start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.minX + length, y: rect.minY)),
            Segment(start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.minX, y: rect.minY + length)),
            Segment(start: CGPoint(x: rect.maxX, y: rect.minY), end: CGPoint(x: rect.maxX - length, y: rect.minY)),
            Segment(start: CGPoint(x: rect.maxX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.minY + length)),
            Segment(start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.minX + length, y: rect.maxY)),
            Segment(start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.minX, y: rect.maxY - length)),
            Segment(start: CGPoint(x: rect.maxX, y: rect.maxY), end: CGPoint(x: rect.maxX - length, y: rect.maxY)),
            Segment(start: CGPoint(x: rect.maxX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.maxY - length)),
        ]
    }
}

private struct LongCaptureCornerGuide: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for segment in LongCaptureOverlayLayout.cornerSegments(in: rect.insetBy(dx: 2, dy: 2)) {
            path.move(to: segment.start)
            path.addLine(to: segment.end)
        }
        return path
    }
}

/// 用户手动滚动；使用 SCStream 高帧率采集 + 轻量条带队列，避免每帧全量拷贝导致卡顿。
@MainActor
final class LongScreenshotCaptureService: ObservableObject {
    @Published var message = "在框内向下缓慢滚动，完成后点击完成"
    @Published var count = 1
    @Published var preview: NSImage?
    @Published private(set) var totalPixelSize: CGSize = .zero
    @Published private(set) var canUndoLastFrame = false
    @Published private(set) var isWarningStatus = false

    private var finished = false
    private var cancelled = false
    private var coordinator: LongCaptureStreamCoordinator?

    func capture(initial: NSImage, selectionRect: CGRect) async -> NSImage? {
        finished = false; cancelled = false; count = 1
        canUndoLastFrame = false; isWarningStatus = false
        totalPixelSize = AnnotationService.pixelSize(for: initial)
        guard let screenIndex = NSScreen.screens.firstIndex(where: { $0.frame.intersects(selectionRect) }) else { return initial }
        let screen = NSScreen.screens[screenIndex]
        let border = NSPanel(contentRect: selectionRect.insetBy(dx: -3, dy: -3), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        border.isOpaque = false
        border.hidesOnDeactivate = false
        border.hasShadow = false
        border.backgroundColor = .clear
        border.ignoresMouseEvents = true
        border.level = .floating
        border.contentView = NSHostingView(rootView: LongCaptureCornerGuide().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round)))
        let controls = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 446, height: 76), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        controls.isFloatingPanel = true
        controls.hidesOnDeactivate = false
        controls.level = .floating
        controls.isOpaque = false
        controls.backgroundColor = .clear
        controls.contentView = NSHostingView(rootView: LongCaptureControls(model: self))
        let x = min(max(screen.visibleFrame.minX, selectionRect.midX - 223), screen.visibleFrame.maxX - 446)
        let y = selectionRect.minY - 86 >= screen.visibleFrame.minY ? selectionRect.minY - 86 : min(screen.visibleFrame.maxY - 76, selectionRect.maxY + 10)
        controls.setFrameOrigin(CGPoint(x: x, y: y))
        border.orderFrontRegardless()
        controls.orderFrontRegardless()
        let previewPanel = NSPanel(contentRect: CGRect(x: min(selectionRect.maxX + 12, screen.visibleFrame.maxX - 182), y: selectionRect.maxY - 280, width: 172, height: 280), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        previewPanel.level = .floating; previewPanel.isOpaque = false; previewPanel.backgroundColor = .clear
        previewPanel.hidesOnDeactivate = false
        previewPanel.contentView = NSHostingView(rootView: LongCapturePreview(model: self))
        previewPanel.orderFrontRegardless()
        let masks = NSScreen.screens.map { display -> NSPanel in
            let mask = NSPanel(contentRect: display.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            mask.isOpaque = false; mask.backgroundColor = .clear; mask.hasShadow = false
            mask.hidesOnDeactivate = false
            mask.ignoresMouseEvents = true; mask.level = .floating
            mask.contentView = LongCaptureDimView(frame: CGRect(origin: .zero, size: display.frame.size),
                selection: selectionRect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY))
            mask.orderFrontRegardless()
            return mask
        }
        border.orderFrontRegardless(); controls.orderFrontRegardless(); previewPanel.orderFrontRegardless()
        defer { masks.forEach { $0.close() }; border.close(); controls.close(); previewPanel.close() }

        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let display = content.displays.first(where: { $0.displayID == screenID }) else { return nil }
        let excluded = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(x: selectionRect.minX - screen.frame.minX, y: screen.frame.maxY - selectionRect.maxY, width: selectionRect.width, height: selectionRect.height)
        configuration.width = Int(selectionRect.width * screen.backingScaleFactor)
        configuration.height = Int(selectionRect.height * screen.backingScaleFactor)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 24)
        configuration.queueDepth = 3
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        if #available(macOS 15.0, *) {
            configuration.captureResolution = .best
        }

        guard let first = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else { return nil }
        let coordinator = LongCaptureStreamCoordinator(
            initialFrame: first,
            logicalSize: selectionRect.size,
            onStateUpdate: { [weak self] update in
                Task { @MainActor [weak self] in
                    guard let self, !self.finished else { return }
                    self.count = update.count
                    self.totalPixelSize = update.totalPixelSize
                    self.canUndoLastFrame = update.canUndo
                    self.isWarningStatus = update.isWarning
                    self.message = update.message
                    if let preview = update.preview {
                        self.preview = preview
                    }
                }
            }
        )
        self.coordinator = coordinator

        if let previewImg = await Task.detached(priority: .userInitiated, operation: {
            coordinator.buildPreviewImage()
        }).value {
            self.preview = previewImg
        }

        let stream = SCStream(filter: filter, configuration: configuration, delegate: coordinator)
        var streamStarted = false
        do {
            try stream.addStreamOutput(coordinator, type: .screen, sampleHandlerQueue: coordinator.processingQueue)
            try await stream.startCapture()
            streamStarted = true
        } catch {
            streamStarted = false
        }

        while !finished && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 35_000_000)
            if !streamStarted && !finished && !Task.isCancelled {
                if let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) {
                    coordinator.processCapturedCGImage(cg)
                }
            }
        }

        if streamStarted {
            try? await stream.stopCapture()
        }
        self.coordinator = nil

        guard !cancelled && !Task.isCancelled else { return nil }
        let segments = coordinator.snapshotSegments()
        return await Task.detached(priority: .userInitiated) {
            LongScreenshotStitcher.compose(segments: segments, logicalWidth: selectionRect.width)
        }.value
    }

    func undoLastFrame() {
        guard canUndoLastFrame else { return }
        coordinator?.undoLastSegment()
    }

    func finish() { finished = true }
    func cancel() { cancelled = true; finished = true }
}

private struct LongCaptureUIUpdate: @unchecked Sendable {
    let count: Int
    let totalPixelSize: CGSize
    let canUndo: Bool
    let isWarning: Bool
    let message: String
    let preview: NSImage?
}

struct LongCaptureSegment: @unchecked Sendable {
    let image: CGImage
    let addedPixels: Int
}

private final class LongCaptureStreamCoordinator: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let processingQueue = DispatchQueue(label: "com.oneboard.longcapture.stitcher", qos: .userInitiated)
    private let lock = NSLock()
    private var segments: [LongCaptureSegment]
    private let logicalSize: CGSize
    private var totalPixelHeight: Int
    private var isProcessingFrame = false
    private var lastPreviewBuildTime: TimeInterval = 0
    private let onStateUpdate: @Sendable (LongCaptureUIUpdate) -> Void

    init(initialFrame: CGImage, logicalSize: CGSize, onStateUpdate: @escaping @Sendable (LongCaptureUIUpdate) -> Void) {
        self.segments = [LongCaptureSegment(image: initialFrame, addedPixels: initialFrame.height)]
        self.logicalSize = logicalSize
        self.totalPixelHeight = initialFrame.height
        self.onStateUpdate = onStateUpdate
        super.init()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        if isProcessingFrame {
            lock.unlock()
            return
        }
        isProcessingFrame = true
        lock.unlock()

        defer {
            lock.lock()
            isProcessingFrame = false
            lock.unlock()
        }

        let ciImage = CIImage(cvPixelBuffer: imageBuffer)
        let context = Self.sharedCIContext
        guard let cgImage = context.createCGImage(ciImage, from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer))) else {
            return
        }
        processFrameOnQueue(cgImage)
    }

    func processCapturedCGImage(_ cgImage: CGImage) {
        processingQueue.async { [weak self] in
            self?.processFrameOnQueue(cgImage)
        }
    }

    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    private func processFrameOnQueue(_ frame: CGImage) {
        lock.lock()
        guard let previous = segments.last?.image else { lock.unlock(); return }
        let currentHeight = totalPixelHeight
        let currentCount = segments.count
        lock.unlock()

        let scale = logicalSize.height > 0 ? CGFloat(frame.height) / logicalSize.height : 1
        guard let shiftLogical = LongScreenshotStitcher.verticalShiftCG(previous, frame, logicalHeight: logicalSize.height) else {
            onStateUpdate(LongCaptureUIUpdate(
                count: currentCount,
                totalPixelSize: CGSize(width: CGFloat(frame.width), height: CGFloat(currentHeight)),
                canUndo: currentCount > 1,
                isWarning: true,
                message: "未找到重叠，请向上回滚一些，再继续滚动",
                preview: nil
            ))
            return
        }

        guard shiftLogical > 0 else {
            onStateUpdate(LongCaptureUIUpdate(
                count: currentCount,
                totalPixelSize: CGSize(width: CGFloat(frame.width), height: CGFloat(currentHeight)),
                canUndo: currentCount > 1,
                isWarning: false,
                message: currentCount == 1 ? "在框内向下缓慢滚动，完成后点击完成" : "已拼接 \(currentCount) 帧 · 继续向下滚动或完成",
                preview: nil
            ))
            return
        }

        let addedPixels = min(frame.height, max(0, Int((shiftLogical * scale).rounded())))
        guard addedPixels > 0 else { return }

        guard CGFloat(currentHeight + addedPixels) / max(1, scale) < 24000 else {
            onStateUpdate(LongCaptureUIUpdate(
                count: currentCount,
                totalPixelSize: CGSize(width: CGFloat(frame.width), height: CGFloat(currentHeight)),
                canUndo: currentCount > 1,
                isWarning: true,
                message: "已达到长度上限，请点击完成",
                preview: nil
            ))
            return
        }

        lock.lock()
        segments.append(LongCaptureSegment(image: frame, addedPixels: addedPixels))
        totalPixelHeight += addedPixels
        let nextCount = segments.count
        let nextHeight = totalPixelHeight
        let now = CFAbsoluteTimeGetCurrent()
        let shouldRebuildPreview = (now - lastPreviewBuildTime) > 0.14
        if shouldRebuildPreview { lastPreviewBuildTime = now }
        lock.unlock()

        let preview = shouldRebuildPreview ? buildPreviewImage() : nil
        onStateUpdate(LongCaptureUIUpdate(
            count: nextCount,
            totalPixelSize: CGSize(width: CGFloat(frame.width), height: CGFloat(nextHeight)),
            canUndo: nextCount > 1,
            isWarning: false,
            message: "已拼接 \(nextCount) 帧 · 继续向下滚动或完成",
            preview: preview
        ))
    }

    func undoLastSegment() {
        processingQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.segments.count > 1 else { self.lock.unlock(); return }
            let removed = self.segments.removeLast()
            self.totalPixelHeight = max(self.segments[0].image.height, self.totalPixelHeight - removed.addedPixels)
            let nextCount = self.segments.count
            let nextHeight = self.totalPixelHeight
            let width = self.segments[0].image.width
            self.lock.unlock()

            let preview = self.buildPreviewImage()
            self.onStateUpdate(LongCaptureUIUpdate(
                count: nextCount,
                totalPixelSize: CGSize(width: CGFloat(width), height: CGFloat(nextHeight)),
                canUndo: nextCount > 1,
                isWarning: false,
                message: "已撤销上一帧 · 继续滚动或完成",
                preview: preview
            ))
        }
    }

    func snapshotSegments() -> [LongCaptureSegment] {
        lock.lock()
        defer { lock.unlock() }
        return segments
    }

    func buildPreviewImage() -> NSImage? {
        let snap = snapshotSegments()
        guard let first = snap.first?.image, first.width > 0 else { return nil }
        let thumbWidth = min(320, first.width)
        let scale = CGFloat(thumbWidth) / CGFloat(first.width)
        return LongScreenshotStitcher.compose(segments: snap, logicalWidth: CGFloat(thumbWidth), outputScale: scale)
    }
}

private struct LongCaptureControls: View {
    @ObservedObject var model: LongScreenshotCaptureService
    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.isWarningStatus ? Color.orange : Color.green)
                .frame(width: 9, height: 9)
                .overlay(
                    Circle()
                        .stroke((model.isWarningStatus ? Color.orange : Color.green).opacity(0.28), lineWidth: 5)
                )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("长截图 · \(model.count) 帧")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                    if model.totalPixelSize.width > 0 {
                        Text("\(Int(model.totalPixelSize.width)) × \(Int(model.totalPixelSize.height)) px")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                Text(model.message)
                    .font(.system(size: 11))
                    .foregroundStyle(model.isWarningStatus ? Color.orange : .secondary)
                    .lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading)

            Button {
                model.undoLastFrame()
            } label: {
                AnnotationVectorIcon(kind: .undo, size: 14)
                    .frame(width: 28, height: 28)
                    .contentShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .disabled(!model.canUndoLastFrame)
            .opacity(model.canUndoLastFrame ? 1 : 0.35)
            .help("撤销上一帧")

            FeaturePanelIconButton(icon: "xmark", title: "取消") { model.cancel() }
            Button { model.finish() } label: { Label("完成", systemImage: "checkmark") }
                .buttonStyle(SettingsActionStyle(prominent: true))
        }.padding(12).frame(width: 446, height: 76)
            .featurePanelStyle()
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}

private struct LongCapturePreview: View {
    @ObservedObject var model: LongScreenshotCaptureService
    var body: some View {
        VStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 0) {
                        if let image = model.preview {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity)
                        }
                        Color.clear
                            .frame(height: 1)
                            .id("longCaptureBottom")
                    }
                }
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                .onChange(of: model.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("longCaptureBottom", anchor: .bottom)
                    }
                }
            }

            HStack {
                Text("实时预览")
                Spacer()
                Text("\(model.count) 帧")
                    .monospacedDigit()
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 2)
        }.padding(8).frame(width: 172, height: 280)
            .featurePanelStyle()
            .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
    }
}

extension LongScreenshotStitcher {
    static func compose(segments: [LongCaptureSegment], logicalWidth: CGFloat, outputScale: CGFloat = 1) -> NSImage? {
        guard let first = segments.first?.image, first.width > 0, first.height > 0 else { return nil }
        let pixelTotalHeight = first.height + segments.dropFirst().reduce(0) { $0 + $1.addedPixels }
        let outW = max(1, Int((CGFloat(first.width) * outputScale).rounded()))
        let outH = max(1, Int((CGFloat(pixelTotalHeight) * outputScale).rounded()))
        guard let context = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = outputScale < 1 ? .medium : .none

        var cursorY = outH
        for idx in segments.indices {
            let seg = segments[idx]
            let img = seg.image
            let topTrim = idx == 0 ? 0 : (img.height - seg.addedPixels) / 2
            let bottomTrim: Int
            if idx + 1 < segments.count {
                let next = segments[idx + 1]
                let nextOverlap = next.image.height - next.addedPixels
                bottomTrim = nextOverlap - nextOverlap / 2
            } else {
                bottomTrim = 0
            }
            let cropHeight = img.height - topTrim - bottomTrim
            guard cropHeight > 0,
                  let cropped = img.cropping(to: CGRect(x: 0, y: topTrim, width: img.width, height: cropHeight)) else { continue }
            let drawH = max(1, Int((CGFloat(cropHeight) * outputScale).rounded()))
            cursorY -= drawH
            context.draw(cropped, in: CGRect(x: 0, y: max(0, cursorY), width: outW, height: drawH))
        }
        guard let result = context.makeImage() else { return nil }
        let logicalHeight = logicalWidth * CGFloat(pixelTotalHeight) / CGFloat(first.width)
        return NSImage(cgImage: result, size: CGSize(width: logicalWidth, height: logicalHeight))
    }

    static func verticalShiftCG(_ previous: CGImage, _ next: CGImage, logicalHeight: CGFloat) -> CGFloat? {
        guard previous.width == next.width, previous.height == next.height else { return nil }
        let origH = previous.height, origW = previous.width
        guard origH > 32, origW > 16 else { return nil }

        // 降采样到 480×720 以内做极速无模糊采样，兼顾 Retina 细字清晰度与高速滚动对齐。
        let h = min(origH, 720)
        let w = min(origW, 480)
        let n = min(28, max(12, w / 8))
        let columns = Array(stride(from: w / 8, to: w * 7 / 8, by: max(1, (w * 3 / 4) / n)))
        let colCount = columns.count

        func samples(_ cg: CGImage) -> [Double] {
            var result = [Double](repeating: 0, count: h * colCount)
            var gray = [UInt8](repeating: 0, count: w * h)
            gray.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                context.interpolationQuality = .none
                context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                for y in 0..<h {
                    for (i, x) in columns.enumerated() {
                        result[y * colCount + i] = Double(bytes[y * w + x]) / 255
                    }
                }
            }
            return result
        }

        let left = samples(previous), right = samples(next)
        let maxShift = min(h - 20, Int(Double(h) * 0.88))
        guard maxShift >= 0 else { return nil }

        var rowHasDetail = [Bool](repeating: false, count: h)
        var prevRowMean = 0.0
        for y in 0..<h {
            var sum = 0.0
            var sq = 0.0
            for i in 0..<colCount {
                let v = left[y * colCount + i]
                sum += v
                sq += v * v
            }
            let rowMean = sum / Double(colCount)
            let rowVar = sq / Double(colCount) - pow(rowMean, 2)
            let verticalEdge = y > 0 && abs(rowMean - prevRowMean) > 0.05
            rowHasDetail[y] = rowVar > 0.0005 || verticalEdge
            prevRowMean = rowMean
        }

        func evaluate(shift: Int) -> Double? {
            let margin = min(h / 8, max(4, (h - shift) / 6))
            let startY = margin
            let endY = h - shift - margin
            guard endY > startY else { return nil }
            let yStep = max(1, (endY - startY) / 160)
            var detailErrors: [Double] = []
            var allErrors: [Double] = []
            var contrast = 0.0
            var total = 0.0
            var count = 0
            for y in stride(from: startY, to: endY, by: yStep) {
                var rowErr = 0.0
                for i in 0..<colCount {
                    let l = left[(y + shift) * colCount + i]
                    let r = right[y * colCount + i]
                    rowErr += abs(l - r)
                    contrast += l * l
                    total += l
                    count += 1
                }
                let meanErr = rowErr / Double(colCount)
                allErrors.append(meanErr)
                if rowHasDetail[y + shift] {
                    detailErrors.append(meanErr)
                }
            }
            guard count > 30, !allErrors.isEmpty else { return nil }
            let variance = contrast / Double(count) - pow(total / Double(count), 2)
            guard variance > 0.0008 else { return nil }
            let hasEnoughGlobalDetail = rowHasDetail.filter { $0 }.count >= 6
            if hasEnoughGlobalDetail && detailErrors.count < 4 {
                return nil
            }
            var target = detailErrors.count >= 4 ? detailErrors : allErrors
            target.sort()
            let keepCount = target.count >= 20 ? max(1, Int(Double(target.count) * 0.92)) : target.count
            let trimmedSum = target.prefix(keepCount).reduce(0, +)
            return trimmedSum / Double(keepCount)
        }

        var best = Double.infinity
        var bestShift = 0
        var scores: [(Int, Double)] = []
        let coarseStep = max(1, h / 240)
        for shift in stride(from: 0, through: maxShift, by: coarseStep) {
            if let score = evaluate(shift: shift) {
                scores.append((shift, score))
                if score < best { best = score; bestShift = shift }
            }
        }
        if coarseStep > 1 {
            let low = max(0, bestShift - coarseStep - 1)
            let high = min(maxShift, bestShift + coarseStep + 1)
            for shift in low...high {
                if let score = evaluate(shift: shift) {
                    if !scores.contains(where: { $0.0 == shift }) { scores.append((shift, score)) }
                    if score < best { best = score; bestShift = shift }
                }
            }
        }

        guard best < 0.036 else { return nil }
        if bestShift == 0 { return 0 }
        let tolerance = max(12, Int(Double(h) * 0.025))
        if let runner = scores.filter({ abs($0.0 - bestShift) > tolerance }).map(\.1).min(), runner < best + 0.004 { return nil }
        if let stationary = scores.first(where: { $0.0 == 0 })?.1, best > stationary * 0.82 { return nil }
        return CGFloat(bestShift) * logicalHeight / CGFloat(h)
    }

    /// 对齐相邻帧的内容；使用 2 段粗精搜索与 Trimmed MAE 抗噪匹配，支持大位移快速滚动并拒绝无重叠画面。
    static func verticalShift(_ previous: NSImage, _ next: NSImage) -> CGFloat? {
        guard let a = previous.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let b = next.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return verticalShiftCG(a, b, logicalHeight: previous.size.height)
    }

    static func append(_ output: NSImage, frame: NSImage, height: CGFloat) -> NSImage {
        guard let prior = output.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let next = frame.cgImage(forProposedRect: nil, context: nil, hints: nil),
              prior.width == next.width, frame.size.height > 0 else { return output }
        let scale = CGFloat(next.height) / frame.size.height
        let added = min(next.height, max(0, Int((height * scale).rounded())))
        guard added > 0 else { return output }
        // 在可靠重叠的中部接缝，替换旧帧的尾部，而非永久保留底部浮钮、
        // 渐隐遮挡和边线。使用整数像素裁剪，不缩放、不混合文字像素。
        let overlap = next.height - added
        let seam = overlap / 2
        let retainedHeight = prior.height - next.height + added + seam
        let tailHeight = next.height - seam
        guard retainedHeight > 0,
              let head = prior.cropping(to: CGRect(x: 0, y: 0, width: prior.width, height: retainedHeight)),
              let tail = next.cropping(to: CGRect(x: 0, y: seam, width: next.width, height: tailHeight)),
              let context = CGContext(data: nil, width: prior.width, height: prior.height + added, bitsPerComponent: 8,
                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return output }
        context.interpolationQuality = .none
        context.draw(head, in: CGRect(x: 0, y: tailHeight, width: prior.width, height: retainedHeight))
        context.draw(tail, in: CGRect(x: 0, y: 0, width: prior.width, height: tailHeight))
        guard let result = context.makeImage() else { return output }
        return NSImage(cgImage: result, size: CGSize(width: output.size.width, height: output.size.height + CGFloat(added) / scale))
    }
}

private final class LongCaptureDimView: NSView {
    let selection: CGRect
    init(frame: CGRect, selection: CGRect) { self.selection = selection; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let path = LongCaptureOverlayLayout.dimPath(in: bounds, selection: selection)
        NSColor.black.withAlphaComponent(0.42).setFill()
        path.fill()
    }
}
