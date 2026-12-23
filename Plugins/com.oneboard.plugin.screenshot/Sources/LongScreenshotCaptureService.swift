import AppKit
import CoreGraphics
import CoreVideo
import QuartzCore
import ScreenCaptureKit
import SwiftUI

// MARK: - Localization Helper

private enum LongCaptureStrings {
    private static let englishFallback: [String: String] = [
        "长截图": "Scrolling Screenshot",
        "已暂停": "Paused",
        "已达上限": "Limit Reached",
        "继续向下滚动": "Continue scrolling down",
        "已保留内容，向下滚动超过上次位置后继续": "Content kept. Scroll past the previous edge to continue.",
        "请向上滚动，找到重叠内容后将自动继续": "Scroll up to overlap previous content to resume automatically",
        "已达到长度上限，请点击完成": "Maximum length reached. Click Done.",
        "已撤销上一段，可继续向下滚动": "Last section undone. Continue scrolling down.",
        "请选择相同大小的窗口区域继续滚动": "Keep the same window size to continue scrolling",
        "撤销上一段": "Undo last section",
        "实时预览": "Live Preview",
        "上次确认位置": "Last confirmed",
        "检查接缝": "Inspect seam",
        "隐藏接缝": "Hide seam",
        "取消": "Cancel",
        "完成": "Done",
    ]

    static func tr(_ key: String) -> String {
        let localized = PluginHostBridge.localize(key)
        if localized != key { return localized }
        if PluginHostBridge.localize("完成") == "Done", let fallback = englishFallback[key] {
            return fallback
        }
        return key
    }
}

// MARK: - Compatibility Stitcher API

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
        guard let left = lhs.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let right = rhs.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let lBuf = LongScreenshotPixelBuffer(cgImage: left),
              let rBuf = LongScreenshotPixelBuffer(cgImage: right) else { return false }
        guard let match = LongScreenshotAlignmentMatcher.match(
            previous: lBuf,
            next: rBuf,
            stickyTop: 0,
            stickyBottom: 0,
            allowUpward: false
        ) else { return false }
        return match.shiftPixels == 0
    }

    static func verticalShiftCG(_ previous: CGImage, _ next: CGImage, logicalHeight: CGFloat) -> CGFloat? {
        guard previous.width == next.width, previous.height == next.height else { return nil }
        let scale = logicalHeight > 0 ? CGFloat(previous.height) / logicalHeight : 1
        guard let prevBuf = LongScreenshotPixelBuffer(cgImage: previous, scale: scale),
              let nextBuf = LongScreenshotPixelBuffer(cgImage: next, scale: scale) else { return nil }
        guard let match = LongScreenshotAlignmentMatcher.match(
            previous: prevBuf,
            next: nextBuf,
            stickyTop: 0,
            stickyBottom: 0,
            allowUpward: false
        ) else { return nil }
        return CGFloat(match.shiftPixels) * logicalHeight / CGFloat(previous.height)
    }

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
        let overlap = next.height - added
        let seam = overlap / 2
        let retainedHeight = prior.height - next.height + added + seam
        let tailHeight = next.height - seam
        guard retainedHeight > 0,
              let head = prior.cropping(to: CGRect(x: 0, y: 0, width: prior.width, height: retainedHeight)),
              let tail = next.cropping(to: CGRect(x: 0, y: seam, width: next.width, height: tailHeight)),
              let context = CGContext(
                  data: nil,
                  width: prior.width,
                  height: prior.height + added,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return output }
        context.interpolationQuality = .none
        context.draw(head, in: CGRect(x: 0, y: tailHeight, width: prior.width, height: retainedHeight))
        context.draw(tail, in: CGRect(x: 0, y: 0, width: prior.width, height: tailHeight))
        guard let result = context.makeImage() else { return output }
        return NSImage(cgImage: result, size: CGSize(width: output.size.width, height: output.size.height + CGFloat(added) / scale))
    }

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
}

struct LongCaptureSegment: @unchecked Sendable {
    let image: CGImage
    let addedPixels: Int
}

// MARK: - Overlay Geometry & Non-Overlapping Panel Layout

enum LongCaptureOverlayLayout {
    struct Segment {
        let start: CGPoint
        let end: CGPoint
    }

    static let borderOutset: CGFloat = 6
    static let cornerLineWidth: CGFloat = 3
    static let cornerStrokeInset: CGFloat = 2.5

    static func borderPanelFrame(for selectionRect: CGRect) -> CGRect {
        selectionRect.insetBy(dx: -borderOutset, dy: -borderOutset)
    }

    /// 四角蓝线内缘距选区边界的最小留白（> 0 表示完全位于选区外部）。
    static var cornerInteriorClearance: CGFloat {
        borderOutset - cornerStrokeInset - cornerLineWidth / 2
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

enum LongCapturePanelLayout {
    static func placePanels(
        selectionRect: CGRect,
        visibleFrame: CGRect,
        controlsSize: CGSize = CGSize(width: 452, height: 74),
        previewSize: CGSize = CGSize(width: 192, height: 320),
        gap: CGFloat = 12
    ) -> (controlsFrame: CGRect, previewFrame: CGRect) {
        let controlsX = clamp(
            selectionRect.midX - controlsSize.width / 2,
            min: visibleFrame.minX + 8,
            max: max(visibleFrame.minX + 8, visibleFrame.maxX - controlsSize.width - 8)
        )
        let controlsY: CGFloat
        if selectionRect.minY - controlsSize.height - gap >= visibleFrame.minY + 4 {
            controlsY = selectionRect.minY - controlsSize.height - gap
        } else if selectionRect.maxY + gap + controlsSize.height <= visibleFrame.maxY - 4 {
            controlsY = selectionRect.maxY + gap
        } else {
            controlsY = visibleFrame.minY + 12
        }
        let controlsFrame = CGRect(origin: CGPoint(x: controlsX, y: controlsY), size: controlsSize)

        let preferredPreviewY = clamp(
            selectionRect.maxY - previewSize.height,
            min: visibleFrame.minY + 8,
            max: max(visibleFrame.minY + 8, visibleFrame.maxY - previewSize.height - 8)
        )

        func candidateYAvoidingControls(x: CGFloat) -> CGFloat {
            let base = CGRect(x: x, y: preferredPreviewY, width: previewSize.width, height: previewSize.height)
            guard base.intersects(controlsFrame.insetBy(dx: -gap / 2, dy: -gap / 2)) else {
                return preferredPreviewY
            }
            let aboveY = controlsFrame.maxY + gap
            if aboveY + previewSize.height <= visibleFrame.maxY - 4 {
                return aboveY
            }
            let belowY = controlsFrame.minY - gap - previewSize.height
            if belowY >= visibleFrame.minY + 4 {
                return belowY
            }
            return preferredPreviewY
        }

        let rightSpace = visibleFrame.maxX - selectionRect.maxX - gap - 4
        let leftSpace = selectionRect.minX - visibleFrame.minX - gap - 4

        let previewFrame: CGRect
        if rightSpace >= previewSize.width {
            let x = selectionRect.maxX + gap
            let y = candidateYAvoidingControls(x: x)
            previewFrame = CGRect(x: x, y: y, width: previewSize.width, height: previewSize.height)
        } else if leftSpace >= previewSize.width {
            let x = selectionRect.minX - gap - previewSize.width
            let y = candidateYAvoidingControls(x: x)
            previewFrame = CGRect(x: x, y: y, width: previewSize.width, height: previewSize.height)
        } else {
            // 两侧都放不下时，选择重叠面积最小的可见边缘位置并避开控制条。
            let rightEdgeX = max(visibleFrame.minX + 8, visibleFrame.maxX - previewSize.width - 8)
            let leftEdgeX = visibleFrame.minX + 8
            let rightRect = CGRect(x: rightEdgeX, y: candidateYAvoidingControls(x: rightEdgeX), width: previewSize.width, height: previewSize.height)
            let leftRect = CGRect(x: leftEdgeX, y: candidateYAvoidingControls(x: leftEdgeX), width: previewSize.width, height: previewSize.height)
            let rightOverlap = area(rightRect.intersection(selectionRect))
            let leftOverlap = area(leftRect.intersection(selectionRect))
            previewFrame = rightOverlap <= leftOverlap ? rightRect : leftRect
        }

        return (controlsFrame, previewFrame)
    }

    private static func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        Swift.min(Swift.max(value, lower), upper)
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : max(0, rect.width) * max(0, rect.height)
    }
}

private struct LongCaptureCornerGuide: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for segment in LongCaptureOverlayLayout.cornerSegments(in: rect.insetBy(dx: LongCaptureOverlayLayout.cornerStrokeInset, dy: LongCaptureOverlayLayout.cornerStrokeInset)) {
            path.move(to: segment.start)
            path.addLine(to: segment.end)
        }
        return path
    }
}

// MARK: - Capture Service

/// 用户手动滚动；使用 SCStream 高帧率采集 + 固定区域识别 + 条带化存储 + 增量预览。
@MainActor
final class LongScreenshotCaptureService: ObservableObject {
    @Published var status: LongCaptureStatus = .capturing
    @Published var message = LongCaptureStrings.tr("继续向下滚动")
    @Published var preview: NSImage?
    @Published private(set) var totalPixelSize: CGSize = .zero
    @Published private(set) var canUndoLastBatch = false
    @Published private(set) var appendSequence = 0
    @Published private(set) var lastAddedRangeNormalized: ClosedRange<CGFloat>?
    @Published private(set) var latestSeamPreview: NSImage?
    @Published var isInspectingSeam = false

    private var finished = false
    private var cancelled = false
    private var coordinator: LongCaptureStreamCoordinator?
    private weak var previewPanelRef: NSPanel?
    private var previewBaseFrame: CGRect = .zero
    private var activeVisibleFrame: CGRect = .zero

    var titleText: String {
        switch status {
        case .capturing, .reviewingBack:
            return LongCaptureStrings.tr("长截图")
        case .pausedLostOverlap:
            return LongCaptureStrings.tr("已暂停")
        case .reachedLimit:
            return LongCaptureStrings.tr("已达上限")
        }
    }

    var isWarningStatus: Bool {
        status == .pausedLostOverlap || status == .reachedLimit
    }

    func capture(initial: NSImage, selectionRect: CGRect) async -> NSImage? {
        finished = false
        cancelled = false
        status = .capturing
        message = LongCaptureStrings.tr("继续向下滚动")
        canUndoLastBatch = false
        appendSequence = 0
        lastAddedRangeNormalized = nil
        latestSeamPreview = nil
        isInspectingSeam = false
        totalPixelSize = AnnotationService.pixelSize(for: initial)

        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(selectionRect) }) else {
            return initial
        }
        activeVisibleFrame = screen.visibleFrame

        let layout = LongCapturePanelLayout.placePanels(
            selectionRect: selectionRect,
            visibleFrame: screen.visibleFrame
        )

        let border = NSPanel(
            contentRect: LongCaptureOverlayLayout.borderPanelFrame(for: selectionRect),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        border.isOpaque = false
        border.hidesOnDeactivate = false
        border.hasShadow = false
        border.backgroundColor = .clear
        border.ignoresMouseEvents = true
        border.level = .floating
        border.animationBehavior = .none
        border.contentView = NSHostingView(
            rootView: LongCaptureCornerGuide()
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: LongCaptureOverlayLayout.cornerLineWidth, lineCap: .round))
        )

        let controls = NSPanel(
            contentRect: layout.controlsFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        controls.isFloatingPanel = true
        controls.hidesOnDeactivate = false
        controls.level = .floating
        controls.isOpaque = false
        controls.hasShadow = false
        controls.backgroundColor = .clear
        controls.animationBehavior = .none
        controls.contentView = NSHostingView(rootView: LongCaptureControls(model: self))

        let previewPanel = NSPanel(
            contentRect: layout.previewFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        previewPanel.level = .floating
        previewPanel.isOpaque = false
        previewPanel.hasShadow = false
        previewPanel.backgroundColor = .clear
        previewPanel.hidesOnDeactivate = false
        previewPanel.animationBehavior = .none
        previewPanel.contentView = NSHostingView(rootView: LongCapturePreview(model: self))
        previewPanelRef = previewPanel
        previewBaseFrame = layout.previewFrame

        let masks = NSScreen.screens.map { display -> NSPanel in
            let mask = NSPanel(
                contentRect: display.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            mask.isOpaque = false
            mask.backgroundColor = .clear
            mask.hasShadow = false
            mask.hidesOnDeactivate = false
            mask.ignoresMouseEvents = true
            mask.level = .floating
            mask.animationBehavior = .none
            mask.contentView = LongCaptureDimView(
                frame: CGRect(origin: .zero, size: display.frame.size),
                selection: selectionRect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            )
            mask.orderFrontRegardless()
            mask.displayIfNeeded()
            return mask
        }
        border.orderFrontRegardless()
        border.displayIfNeeded()
        controls.orderFrontRegardless()
        controls.displayIfNeeded()
        previewPanel.orderFrontRegardless()
        previewPanel.displayIfNeeded()
        CATransaction.flush()

        defer {
            masks.forEach { $0.close() }
            border.close()
            controls.close()
            previewPanel.close()
            previewPanelRef = nil
        }

        guard let screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            return nil
        }

        // 等待自身辅助窗口在 WindowServer 中注册完成后，精确排除自身窗口 ID，
        // 避免蓝色边角、暗罩、预览进入成图，同时不误排除宿主业务窗口（如 AI 中心）。
        let ownWindowNumbers = Set(
            ([border, controls, previewPanel] + masks)
                .map(\.windowNumber)
                .filter { $0 > 0 }
                .map { CGWindowID($0) }
        )
        var shareableContent: SCShareableContent?
        for attempt in 0..<6 {
            if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
                shareableContent = content
                let presentIDs = Set(content.windows.map(\.windowID))
                if ownWindowNumbers.isSubset(of: presentIDs) {
                    break
                }
            }
            if attempt < 5 {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        // 给刚关闭的框选遮罩留出短暂合成退出窗口，避免首帧残影。
        try? await Task.sleep(nanoseconds: 35_000_000)

        guard let content = shareableContent,
              let display = content.displays.first(where: { $0.displayID == screenID }) else {
            return nil
        }
        let excludedWindows = content.windows.filter { ownWindowNumbers.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)

        let scale = max(1, screen.backingScaleFactor)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(
            x: selectionRect.minX - screen.frame.minX,
            y: screen.frame.maxY - selectionRect.maxY,
            width: selectionRect.width,
            height: selectionRect.height
        )
        configuration.width = max(16, Int((selectionRect.width * scale).rounded()))
        configuration.height = max(32, Int((selectionRect.height * scale).rounded()))
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.queueDepth = 4
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        if #available(macOS 15.0, *) {
            configuration.captureResolution = .best
        }

        // 先展示初始预览图，并直接从 SCStream 启动采样：
        // 用首个完整 SCStream 帧初始化拼接引擎，确保首帧与后续帧在色彩空间、stride 与奇偶尺寸取整上完全一致。
        self.preview = initial

        let coordinator = LongCaptureStreamCoordinator(
            logicalSize: selectionRect.size,
            scale: scale,
            onStateUpdate: { [weak self] update in
                Task { @MainActor [weak self] in
                    guard let self, !self.finished else { return }
                    self.status = update.status
                    self.totalPixelSize = update.totalPixelSize
                    self.canUndoLastBatch = update.canUndo
                    self.message = LongCaptureStrings.tr(update.messageKey)
                    self.appendSequence = update.appendSequence
                    self.lastAddedRangeNormalized = update.lastAddedRangeNormalized
                    if update.latestSeamPreview != nil || update.didUndo {
                        self.latestSeamPreview = update.latestSeamPreview
                        if update.latestSeamPreview == nil {
                            self.setInspectingSeam(false)
                        }
                    }
                    if let preview = update.preview {
                        self.preview = preview
                    }
                }
            }
        )
        self.coordinator = coordinator

        let stream = SCStream(filter: filter, configuration: configuration, delegate: coordinator)
        var streamStarted = false
        do {
            try stream.addStreamOutput(coordinator, type: .screen, sampleHandlerQueue: coordinator.processingQueue)
            try await stream.startCapture()
            streamStarted = true
        } catch {
            AppLogger.screenshot.warning("[LongCapture] SCStream start failed, falling back to SCScreenshotManager: \(error.localizedDescription)")
            streamStarted = false
        }

        if streamStarted {
            for _ in 0..<15 {
                if coordinator.hasInitialFrame || finished || Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        if !coordinator.hasInitialFrame && !finished && !Task.isCancelled {
            if let first = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) {
                coordinator.processCapturedCGImage(first)
                for _ in 0..<10 {
                    if coordinator.hasInitialFrame || finished || Task.isCancelled { break }
                    try? await Task.sleep(nanoseconds: 15_000_000)
                }
            }
        }

        guard !cancelled && !Task.isCancelled else {
            if streamStarted { try? await stream.stopCapture() }
            self.coordinator = nil
            return nil
        }
        if !coordinator.hasInitialFrame {
            if streamStarted { try? await stream.stopCapture() }
            self.coordinator = nil
            return nil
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
        return await Task.detached(priority: .userInitiated) {
            coordinator.composeFinalImage(logicalWidth: selectionRect.width)
        }.value
    }

    func setInspectingSeam(_ inspecting: Bool) {
        let next = inspecting && latestSeamPreview != nil
        guard isInspectingSeam != next else { return }
        isInspectingSeam = next
        guard let panel = previewPanelRef else { return }
        let targetHeight: CGFloat = next ? 464 : previewBaseFrame.height
        let clampedY = max(activeVisibleFrame.minY + 8, min(previewBaseFrame.maxY - targetHeight, activeVisibleFrame.maxY - targetHeight - 8))
        panel.setFrame(CGRect(x: previewBaseFrame.minX, y: clampedY, width: previewBaseFrame.width, height: targetHeight), display: true)
    }

    func undoLastBatch() {
        guard canUndoLastBatch else { return }
        coordinator?.undoLastBatch()
    }

    func finish() { finished = true }
    func cancel() { cancelled = true; finished = true }
}

// MARK: - Stream Coordinator

private struct LongCaptureUIUpdate: @unchecked Sendable {
    let status: LongCaptureStatus
    let totalPixelSize: CGSize
    let canUndo: Bool
    let messageKey: String
    let appendSequence: Int
    let lastAddedRangeNormalized: ClosedRange<CGFloat>?
    let latestSeamPreview: NSImage?
    let preview: NSImage?
    let didUndo: Bool
}

private final class LongCaptureStreamCoordinator: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let processingQueue = DispatchQueue(label: "com.oneboard.longcapture.stitcher", qos: .userInitiated)
    private let lock = NSLock()
    private var engine: LongScreenshotSessionEngine?
    private let scale: CGFloat
    private var isProcessingFrame = false
    private var previewDirty = false
    private var lastPreviewBuildTime: TimeInterval = 0
    private var lastUIUpdateTime: TimeInterval = 0
    private var lastPublishedStatus: LongCaptureStatus = .capturing
    private var lastLoggedSticky: (top: Int, bottom: Int, left: Int, right: Int) = (0, 0, 0, 0)
    private let onStateUpdate: @Sendable (LongCaptureUIUpdate) -> Void

    var hasInitialFrame: Bool {
        lock.lock()
        defer { lock.unlock() }
        return engine != nil
    }

    init(
        logicalSize: CGSize,
        scale: CGFloat,
        onStateUpdate: @escaping @Sendable (LongCaptureUIUpdate) -> Void
    ) {
        self.scale = scale
        self.onStateUpdate = onStateUpdate
        super.init()
        _ = logicalSize
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }
        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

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

        if let pixelBuffer = LongScreenshotPixelBuffer(cvPixelBuffer: imageBuffer, scale: scale) {
            processBufferOnQueue(pixelBuffer)
            return
        }

        let ciImage = CIImage(cvPixelBuffer: imageBuffer)
        guard let cgImage = Self.sharedCIContext.createCGImage(
            ciImage,
            from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer))
        ),
        let pixelBuffer = LongScreenshotPixelBuffer(cgImage: cgImage, scale: scale) else {
            return
        }
        processBufferOnQueue(pixelBuffer)
    }

    func processCapturedCGImage(_ cgImage: CGImage) {
        processingQueue.async { [weak self] in
            guard let self, let buffer = LongScreenshotPixelBuffer(cgImage: cgImage, scale: self.scale) else { return }
            self.processBufferOnQueue(buffer)
        }
    }

    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    private func processBufferOnQueue(_ buffer: LongScreenshotPixelBuffer) {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        guard let engine else {
            let newEngine = LongScreenshotSessionEngine(initialFrame: buffer, scale: scale)
            self.engine = newEngine
            lastPublishedStatus = .capturing
            lastUIUpdateTime = now
            lastPreviewBuildTime = now
            let preview = newEngine.buildIncrementalPreview()
            let size = CGSize(width: CGFloat(buffer.width), height: CGFloat(buffer.height))
            lock.unlock()
            AppLogger.screenshot.info("[LongCapture] Initial frame \(buffer.width)x\(buffer.height) scale=\(Double(self.scale), privacy: .public)")
            onStateUpdate(LongCaptureUIUpdate(
                status: .capturing,
                totalPixelSize: size,
                canUndo: false,
                messageKey: "继续向下滚动",
                appendSequence: 0,
                lastAddedRangeNormalized: nil,
                latestSeamPreview: nil,
                preview: preview,
                didUndo: false
            ))
            return
        }

        let prevStatus = lastPublishedStatus
        let result = engine.process(frame: buffer, timestamp: now)
        let stickyNow = (engine.stickyTop, engine.stickyBottom, engine.stickyLeft, engine.stickyRight)
        let stickyChanged = stickyNow != lastLoggedSticky
        if stickyChanged { lastLoggedSticky = stickyNow }
        let diag = engine.lastDiagnostics
        let statusChanged = result.status != prevStatus
        if result.didAppend { previewDirty = true }
        let shouldRebuildPreview = previewDirty && (now - lastPreviewBuildTime) > 0.10
        if shouldRebuildPreview {
            previewDirty = false
            lastPreviewBuildTime = now
        }
        let shouldPublish = result.didAppend || shouldRebuildPreview || statusChanged || (now - lastUIUpdateTime) > 0.25
        if shouldPublish {
            lastUIUpdateTime = now
            lastPublishedStatus = result.status
        }
        let preview = shouldRebuildPreview ? engine.buildIncrementalPreview() : nil
        lock.unlock()

        if stickyChanged {
            AppLogger.screenshot.info("[LongCapture] Sticky locked top=\(stickyNow.0) bottom=\(stickyNow.1) left=\(stickyNow.2) right=\(stickyNow.3)")
        }
        if statusChanged {
            if result.status == .pausedLostOverlap, let d = diag {
                AppLogger.screenshot.warning("[LongCapture] Paused reason=\(d.rejectionReason ?? "nil", privacy: .public) shift=\(d.bestShift ?? -9999) fgMAE=\(d.bestForegroundMAE, privacy: .public) agreed=\(d.agreedBlocks)/\(d.informativeBlocks) stickyTop=\(stickyNow.0)")
            } else if prevStatus == .pausedLostOverlap && result.status == .capturing {
                AppLogger.screenshot.info("[LongCapture] Auto-recovered to capturing stickyTop=\(stickyNow.0)")
            }
        }

        guard shouldPublish else { return }
        onStateUpdate(LongCaptureUIUpdate(
            status: result.status,
            totalPixelSize: result.totalPixelSize,
            canUndo: result.canUndoBatch,
            messageKey: result.statusMessageKey,
            appendSequence: result.appendSequence,
            lastAddedRangeNormalized: result.lastAddedRangeNormalized,
            latestSeamPreview: result.didAppend ? result.latestSeamPreview : nil,
            preview: preview,
            didUndo: false
        ))
    }

    func undoLastBatch() {
        processingQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard let engine = self.engine else { self.lock.unlock(); return }
            let result = engine.undoLastBatch()
            self.lastPublishedStatus = result.status
            self.lastUIUpdateTime = CFAbsoluteTimeGetCurrent()
            let preview = engine.buildIncrementalPreview()
            self.lock.unlock()

            self.onStateUpdate(LongCaptureUIUpdate(
                status: result.status,
                totalPixelSize: result.totalPixelSize,
                canUndo: result.canUndoBatch,
                messageKey: result.statusMessageKey,
                appendSequence: result.appendSequence,
                lastAddedRangeNormalized: result.lastAddedRangeNormalized,
                latestSeamPreview: result.latestSeamPreview,
                preview: preview,
                didUndo: true
            ))
        }
    }

    func buildPreviewImage() -> NSImage? {
        lock.lock()
        defer { lock.unlock() }
        return engine?.buildIncrementalPreview()
    }

    func composeFinalImage(logicalWidth: CGFloat) -> NSImage? {
        lock.lock()
        defer { lock.unlock() }
        return engine?.composeFinalImage(logicalWidth: logicalWidth)
    }
}

// MARK: - Controls & Live Preview UI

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
                HStack(spacing: 7) {
                    Text(model.titleText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(model.isWarningStatus ? Color.orange : .primary)
                        .lineLimit(1)
                    if model.totalPixelSize.width > 0 {
                        Text(String(format: "%d × %d px", Int(model.totalPixelSize.width), Int(model.totalPixelSize.height)))
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                Text(model.message)
                    .font(.system(size: 11))
                    .foregroundStyle(model.isWarningStatus ? Color.orange : .secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                model.undoLastBatch()
            } label: {
                AnnotationVectorIcon(kind: .undo, size: 14)
                    .frame(width: 28, height: 28)
                    .contentShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .disabled(!model.canUndoLastBatch)
            .opacity(model.canUndoLastBatch ? 1 : 0.35)
            .help(LongCaptureStrings.tr("撤销上一段"))
            .accessibilityLabel(LongCaptureStrings.tr("撤销上一段"))

            FeaturePanelIconButton(icon: "xmark", title: LongCaptureStrings.tr("取消")) {
                model.cancel()
            }

            Button {
                model.finish()
            } label: {
                Label(LongCaptureStrings.tr("完成"), systemImage: "checkmark")
            }
            .buttonStyle(SettingsActionStyle(prominent: true))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 452, height: 74)
        .featurePanelStyle()
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}

private struct LongCapturePreview: View {
    @ObservedObject var model: LongScreenshotCaptureService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var highlightOpacity: Double = 0
    @State private var highlightTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        if let image = model.preview {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity)
                                .overlay(alignment: .top) {
                                    if let range = model.lastAddedRangeNormalized, highlightOpacity > 0.01 {
                                        GeometryReader { geo in
                                            let y = geo.size.height * range.lowerBound
                                            let h = max(2, geo.size.height * (range.upperBound - range.lowerBound))
                                            Rectangle()
                                                .fill(Color.accentColor.opacity(0.24 * highlightOpacity))
                                                .overlay(
                                                    Rectangle()
                                                        .strokeBorder(Color.accentColor.opacity(0.65 * highlightOpacity), lineWidth: 1)
                                                )
                                                .frame(width: geo.size.width, height: h)
                                                .offset(y: y)
                                        }
                                        .allowsHitTesting(false)
                                    }
                                }
                        }

                        if model.status == .pausedLostOverlap {
                            HStack(spacing: 4) {
                                Rectangle()
                                    .fill(Color.orange)
                                    .frame(height: 1.5)
                                Text(LongCaptureStrings.tr("上次确认位置"))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange, in: Capsule())
                                Rectangle()
                                    .fill(Color.orange)
                                    .frame(height: 1.5)
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 4)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("longCaptureBottom")
                    }
                }
                .hideAppKitScrollIndicators()
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                .onChange(of: model.appendSequence) { _, _ in
                    triggerNewRegionHighlight()
                    if reduceMotion {
                        proxy.scrollTo("longCaptureBottom", anchor: .bottom)
                    } else {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo("longCaptureBottom", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: model.status) { _, newStatus in
                    if newStatus == .pausedLostOverlap {
                        proxy.scrollTo("longCaptureBottom", anchor: .bottom)
                    }
                }
            }

            if model.isInspectingSeam, let seamImage = model.latestSeamPreview {
                VStack(alignment: .leading, spacing: 4) {
                    Text(LongCaptureStrings.tr("检查接缝"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ScrollView([.horizontal, .vertical], showsIndicators: false) {
                        Image(nsImage: seamImage)
                            .resizable()
                            .interpolation(.none)
                            .frame(
                                width: max(176, min(520, seamImage.size.width * 1.5)),
                                height: max(96, min(140, seamImage.size.height * 1.5))
                            )
                            .overlay {
                                HStack {
                                    Rectangle().fill(Color.accentColor).frame(width: 6, height: 1.5)
                                    Spacer()
                                    Rectangle().fill(Color.accentColor).frame(width: 6, height: 1.5)
                                }
                            }
                    }
                    .hideAppKitScrollIndicators()
                    .frame(height: 112)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(PluginPalette.border, lineWidth: 1)
                    )
                }
            }

            HStack(spacing: 6) {
                Text(LongCaptureStrings.tr("实时预览"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    model.setInspectingSeam(!model.isInspectingSeam)
                } label: {
                    Image(systemName: model.isInspectingSeam ? "magnifyingglass.circle.fill" : "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(model.isInspectingSeam ? Color.accentColor : .secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .disabled(model.latestSeamPreview == nil)
                .opacity(model.latestSeamPreview == nil ? 0.35 : 1)
                .help(LongCaptureStrings.tr(model.isInspectingSeam ? "隐藏接缝" : "检查接缝"))
                .accessibilityLabel(LongCaptureStrings.tr(model.isInspectingSeam ? "隐藏接缝" : "检查接缝"))
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .frame(width: 192, height: model.isInspectingSeam && model.latestSeamPreview != nil ? 464 : 320)
        .featurePanelStyle()
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
        .onDisappear { highlightTask?.cancel() }
    }

    private func triggerNewRegionHighlight() {
        highlightTask?.cancel()
        highlightOpacity = 1.0
        if reduceMotion {
            highlightTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                highlightOpacity = 0
            }
            return
        }
        highlightTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.72)) {
                highlightOpacity = 0
            }
        }
    }
}

private final class LongCaptureDimView: NSView {
    let selection: CGRect
    init(frame: CGRect, selection: CGRect) {
        self.selection = selection
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let path = LongCaptureOverlayLayout.dimPath(in: bounds, selection: selection)
        NSColor.black.withAlphaComponent(0.42).setFill()
        path.fill()
    }
}
