import SwiftUI
import Combine

// MARK: - 事件管理器（负责 monitor / timer 生命周期）

/// 持有 NSEvent monitor 和 Timer，由 ScreenshotCaptureService 负责清理
final class OverlayEventManager {
    var keyMonitor: Any?
    var mouseMonitor: Any?
    var windowQueryTimer: Timer?

    func cleanup() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        if let m = mouseMonitor { NSEvent.removeMonitor(m); mouseMonitor = nil }
        windowQueryTimer?.invalidate()
        windowQueryTimer = nil
    }

    deinit { cleanup() }
}

// MARK: - 裁剪坐标映射

enum ScreenshotCropMapper {
    static func cropRect(forOverlayRect rect: CGRect,
                         screenFrame: CGRect,
                         imagePixelSize: CGSize) -> CGRect {
        guard screenFrame.width > 0, screenFrame.height > 0,
              imagePixelSize.width > 0, imagePixelSize.height > 0 else {
            return .zero
        }

        let sx = imagePixelSize.width / screenFrame.width
        let sy = imagePixelSize.height / screenFrame.height
        let pixelRect = CGRect(
            x: rect.minX * sx,
            y: (screenFrame.height - rect.maxY) * sy,
            width: rect.width * sx,
            height: rect.height * sy
        ).integral

        return pixelRect.intersection(CGRect(origin: .zero, size: imagePixelSize))
    }

    static func screenRect(forOverlayRect rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.minX + rect.minX,
            y: screenFrame.minY + rect.minY,
            width: rect.width,
            height: rect.height
        )
    }
}

// MARK: - 全屏遮罩视图

/// 全屏遮罩 - 使用 AppKit NSView 处理鼠标拖拽，避免 SwiftUI 手势在关窗时重复回调。
struct ScreenshotOverlayView: View {
    let screenshot: NSImage
    let onConfirm: (NSImage, CGRect, ScreenshotSelectionAction) -> Void
    let onCancel: () -> Void
    let eventManager: OverlayEventManager

    var body: some View {
        ScreenshotOverlayNSView(
            screenshot: screenshot,
            onConfirm: onConfirm,
            onCancel: onCancel,
            eventManager: eventManager
        )
        .ignoresSafeArea()
    }
}

// MARK: - AppKit NSView 实现（稳定的全屏鼠标跟踪）

private struct ScreenshotOverlayNSView: NSViewRepresentable {
    let screenshot: NSImage
    let onConfirm: (NSImage, CGRect, ScreenshotSelectionAction) -> Void
    let onCancel: () -> Void
    let eventManager: OverlayEventManager

    func makeNSView(context: Context) -> OverlayView {
        let view = OverlayView(screenshot: screenshot, eventManager: eventManager)
        view.onConfirm = onConfirm
        view.onCancel = onCancel
        return view
    }

    func updateNSView(_ nsView: OverlayView, context: Context) {}
}

private final class ScreenshotToolbarHostingView: NSHostingView<AnnotationToolbarView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ScreenshotOverlayContentView: NSView {
    let screenshot: NSImage
    let eventManager: OverlayEventManager
    var onConfirm: ((NSImage, CGRect, ScreenshotSelectionAction) -> Void)?
    var onConfirmPayload: ((NSImage, CGRect, ScreenshotSelectionAction, NSImage?, [AnnotationLayer]) -> Void)?
    var onCancel: (() -> Void)?
    var onPointerRefresh: (() -> Void)?
    private(set) var isPointerPressed = false
    var suppressesHint = false
    var hasCompletedSelection: Bool { selectionModel.rect != nil && !isPointerPressed && selectionModel.phase != .selecting }
    var hoveredWindowRectForTesting: CGRect? { hoveredWindowRect }

    private let cachedCGImage: CGImage?
    private let imagePixelSize: CGSize
    private var selectionModel = ScreenshotSelectionModel()
    private let windowCandidates: [ScreenshotWindowTarget]
    private let toolbarVisibleFrame: CGRect?
    private var hoveredWindowRect: CGRect?
    var outlineProvider: ((ScreenshotWindowTarget) async -> CGPath?)?
    private var outlineTarget: ScreenshotWindowTarget?
    private var resolvedOutlines: [CGWindowID: CGPath] = [:]
    private var hoverPoint: CGPoint?
    private var snappedPoint: CGPoint?
    private var outlineTask: Task<Void, Never>?
    private var outlineRect: CGRect?
    private var windowOutline: CGPath?
    private var snappedRect: CGRect?
    private var waitingForOutline = false

    private func requestOutline(for target: ScreenshotWindowTarget?) {
        guard target != outlineTarget else { return }
        outlineTarget = target
        let rect = target?.rect
        outlineTask?.cancel()
        outlineTask = nil
        outlineRect = rect; windowOutline = nil
        guard let target, !target.isScreenFallback, !target.blocksOcclusion else { return }
        if let cached = resolvedOutlines[target.windowID] { windowOutline = cached; return }
        guard let outlineProvider else { return }
        outlineTask = Task { [weak self] in
            // A passing hover or the start of a drag should not capture a window.
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard !Task.isCancelled else { return }
            let path = await outlineProvider(target)
            guard !Task.isCancelled, let self, self.outlineTarget == target, !self.hasFinished else { return }
            self.outlineTask = nil
            self.windowOutline = path
            if let path {
                self.resolvedOutlines[target.windowID] = path
                // 外接矩形内的透明区域应继续命中后方窗口，而不是锁住不可见的前景层。
                if !self.isAnnotationLocked,
                   self.selectionRect == nil || self.selectionRect == self.snappedRect,
                   let point = self.windowClickAnchor ?? self.snappedPoint ?? self.hoverPoint,
                   !path.contains(point) {
                    let next = self.windowTarget(at: point)
                    if self.snappedRect != nil {
                        self.snappedRect = next?.rect
                        self.selectionModel = ScreenshotSelectionModel(rect: next?.rect)
                        if next == nil { self.hideSelectionToolbar() }
                    } else {
                        self.hoveredWindowRect = next?.rect
                        if self.windowClickAnchor != nil { self.pendingWindowRect = next?.rect }
                    }
                    self.requestOutline(for: next)
                }
            }
            self.needsDisplay = true
            if self.snappedRect != nil && !self.isAnnotationLocked { self.showSelectionToolbarIfNeeded() }
        }
    }

    /// 快速点击工具栏时也必须等待同一选区的轮廓，取消或改变选区后不执行旧动作。
    private func deferUntilOutlineReady(_ action: @escaping () -> Void) -> Bool {
        guard let rect = snappedRect, rect == selectionRect, let task = outlineTask else { return false }
        if !waitingForOutline {
            waitingForOutline = true
            Task { [weak self] in
                await task.value
                guard let self else { return }
                self.waitingForOutline = false
                guard !self.hasFinished, self.selectionRect == rect, self.snappedRect == rect else { return }
                action()
            }
        }
        return true
    }

    private func outline(for rect: CGRect) -> CGPath? {
        guard rect == outlineRect, (selectionRect == nil || snappedRect == rect) else { return nil }
        return windowOutline
    }

    private var windowClickAnchor: CGPoint?
    private var pendingWindowRect: CGRect?
    private var hoverTrackingArea: NSTrackingArea?
    private var magnifierSurface: ScreenshotColorSurface?
    private var magnifierPoint: CGPoint?
    private var magnifierDismissed = false
    private var magnifierUsesHex = false
    private var shiftWasPressed = false
    var isMagnifierVisible: Bool { !magnifierDismissed && !hasFinished && magnifierPoint.map { ScreenshotWindowCandidate.containsInclusive(bounds, point: $0) } == true }
    var magnifierColorText: String? {
        guard isMagnifierVisible, let point = magnifierPoint, let sample = magnifierSurface?.sample(at: point) else { return nil }
        return magnifierUsesHex ? sample.hexText : sample.text
    }

    private var selectionToolbarView: NSHostingView<AnnotationToolbarView>?
    private var anchoredPrimaryOrigin: CGPoint?
    private var anchoredPrimaryWidth: CGFloat = 0
    private var anchoredPrimaryHeight: CGFloat = 44
    private var toolbarStyleBarAbove = false
    private var isToolbarManuallyPositioned = false
    private var lastToolbarSelectionRect: CGRect?
    private var dragStartPrimaryOrigin: CGPoint?
    private var longCaptureButton: NSButton?
    private var isToolbarMouseInteraction = false
    private var hasFinished = false
    private var isAnnotationLocked = false
    private var annotationService: AnnotationService?
    private var annotationViewModel: AnnotationViewModel?
    private var annotationCanvasView: NSView?
    private var toolbarResizeObserver: AnyCancellable?

    private var selectionRect: NSRect? {
        selectionModel.rect
    }

    var annotationServiceForTesting: AnnotationService? { annotationService }
    var hasAnnotationCanvasForTesting: Bool { annotationCanvasView != nil }
    var canCropSelectionForTesting: Bool {
        selectionRect.flatMap { croppedImage(for: $0) } != nil
    }

    convenience init(screenshot: NSImage, eventManager: OverlayEventManager, windowCandidates: [CGRect] = [], toolbarVisibleFrame: CGRect? = nil) {
        self.init(screenshot: screenshot, eventManager: eventManager,
                  windowTargets: windowCandidates.enumerated().map { ScreenshotWindowTarget(windowID: CGWindowID($0.offset), rect: $0.element) },
                  toolbarVisibleFrame: toolbarVisibleFrame)
    }

    init(screenshot: NSImage, eventManager: OverlayEventManager, windowTargets: [ScreenshotWindowTarget], toolbarVisibleFrame: CGRect? = nil, precomputedOutlines: [CGWindowID: CGPath] = [:]) {
        self.toolbarVisibleFrame = toolbarVisibleFrame
        self.windowCandidates = windowTargets
        self.resolvedOutlines = precomputedOutlines
        self.screenshot = screenshot
        self.eventManager = eventManager
        // 安全获取 CGImage：NSImage.cgImage 在部分显示器配置下可能崩溃
        if let cg = screenshot.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            self.cachedCGImage = cg
            self.imagePixelSize = CGSize(width: CGFloat(cg.width), height: CGFloat(cg.height))
        } else if let tiff = screenshot.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let cg = bitmap.cgImage {
            self.cachedCGImage = cg
            self.imagePixelSize = CGSize(width: CGFloat(cg.width), height: CGFloat(cg.height))
        } else {
            self.cachedCGImage = nil
            self.imagePixelSize = screenshot.size
        }
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        frame = window?.contentView?.bounds ?? frame
        window?.makeFirstResponder(self)
        if window != nil { magnifierSurface = ScreenshotColorSurface(image: screenshot, frame: bounds) }
        if let window { updateWindowHover(at: convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)) }

        eventManager.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            guard !self.isAnnotationLocked else { return event }
            if event.type == .flagsChanged {
                self.flagsChanged(with: event)
                return event
            }
            if self.copyMagnifierColor(with: event) { return nil }
            switch event.keyCode {
            case 53:
                self.finishCancel()
                return nil
            case 36:
                self.finishSelection(.copy)
                return nil
            default:
                return event
            }
        }
    }

    override func removeFromSuperview() {
        outlineTask?.cancel()
        outlineTask = nil
        selectionToolbarView?.removeFromSuperview()
        selectionToolbarView = nil
        longCaptureButton?.removeFromSuperview()
        longCaptureButton = nil
        annotationCanvasView?.removeFromSuperview()
        eventManager.cleanup()
        super.removeFromSuperview()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
        refreshPointerHover()
    }

    override func mouseEntered(with event: NSEvent) {
        if let onPointerRefresh { onPointerRefresh(); return }
        window?.makeKey()
        if !isAnnotationLocked { window?.makeFirstResponder(self) }
        updateWindowHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        if let onPointerRefresh { onPointerRefresh(); return }
        updateWindowHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        // 激活遮罩/重建 tracking area 可能迟到一个退出事件。以当前指针位置为准，
        // 不要求用户先移出再移入窗口才能恢复预选。
        refreshPointerHover()
    }

    private func windowTarget(at point: CGPoint) -> ScreenshotWindowTarget? {
        windowCandidates.first { target in
            guard ScreenshotWindowCandidate.containsInclusive(target.rect, point: point) else { return false }
            if let outline = resolvedOutlines[target.windowID] {
                return outline.contains(point)
            }
            return !target.requiresOutlineForHitTest
        }
    }

    func updatePointer(at point: CGPoint?, allowsHover: Bool = true) {
        guard let point, ScreenshotWindowCandidate.containsInclusive(bounds, point: point) else {
            magnifierPoint = nil
            hoverPoint = nil
            if selectionModel.rect == nil && windowClickAnchor == nil {
                hoveredWindowRect = nil
                requestOutline(for: nil)
            }
            needsDisplay = true
            return
        }
        if !magnifierDismissed { magnifierPoint = point }
        if allowsHover { updateWindowHover(at: point) }
        else if selectionModel.rect == nil && windowClickAnchor == nil {
            hoveredWindowRect = nil
            hoverPoint = nil
            requestOutline(for: nil)
        }
        needsDisplay = true
    }

    private func updateWindowHover(at point: CGPoint) {
        guard ScreenshotWindowCandidate.containsInclusive(bounds, point: point) else { updatePointer(at: nil); return }
        if !magnifierDismissed { magnifierPoint = point; needsDisplay = true }
        guard !hasFinished, !isAnnotationLocked, selectionModel.rect == nil, windowClickAnchor == nil else { return }
        hoverPoint = point
        let target = windowTarget(at: point)
        hoveredWindowRect = target?.rect
        requestOutline(for: target)
        needsDisplay = true
    }

    override func flagsChanged(with event: NSEvent) {
        let pressed = event.modifierFlags.contains(.shift)
        if pressed && !shiftWasPressed && isMagnifierVisible {
            magnifierUsesHex.toggle()
            needsDisplay = true
        }
        shiftWasPressed = pressed
    }

    private func copyMagnifierColor(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c",
              let text = magnifierColorText else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        copyMagnifierColor(with: event) || super.performKeyEquivalent(with: event)
    }

    func refreshPointerHover() {
        if let onPointerRefresh { onPointerRefresh(); return }
        guard let window else { return }
        updateWindowHover(at: convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        guard !hasFinished, !isAnnotationLocked else { return }
        window?.makeKey()
        let rawPoint = convert(event.locationInWindow, from: nil)
        let point = CGPoint(
            x: min(max(rawPoint.x, bounds.minX), bounds.maxX),
            y: min(max(rawPoint.y, bounds.minY), bounds.maxY)
        )
        // SwiftUI 未消费的工具栏事件也不能交给框选状态机。
        isToolbarMouseInteraction = selectionToolbarView.map { !$0.isHidden && $0.frame.contains(point) } ?? false
        guard !isToolbarMouseInteraction else { return }
        dragStartPrimaryOrigin = nil
        if shouldBeginAnnotation(at: point) {
            beginInlineAnnotation(firstEvent: event)
            return
        }
        isToolbarManuallyPositioned = false
        isPointerPressed = true
        if selectionModel.rect == nil, let candidate = windowTarget(at: point) {
            // 按下时仍是窗口预选；超过阈值才从原始按下位置开始自定义框选。
            requestOutline(for: candidate)
            pendingWindowRect = candidate.rect
            windowClickAnchor = point
            hoveredWindowRect = candidate.rect
            needsDisplay = true
            return
        }
        hoveredWindowRect = nil
        hideSelectionToolbar()
        if selectionRect == nil { snappedRect = nil; requestOutline(for: nil) }
        selectionModel.begin(at: point, bounds: bounds)
        needsDisplay = true
        onPointerRefresh?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !hasFinished, !isAnnotationLocked, !isToolbarMouseInteraction else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !magnifierDismissed { magnifierPoint = point; needsDisplay = true }
        if let anchor = windowClickAnchor {
            guard hypot(point.x - anchor.x, point.y - anchor.y) > 4 else { return }
            snappedRect = nil
            snappedPoint = nil
            requestOutline(for: nil)
            pendingWindowRect = nil
            windowClickAnchor = nil
            hoveredWindowRect = nil
            selectionModel.begin(at: anchor, bounds: bounds)
        }
        selectionModel.update(to: point, bounds: bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { isPointerPressed = false; onPointerRefresh?() }
        if isToolbarMouseInteraction {
            isToolbarMouseInteraction = false
            return
        }
        guard !hasFinished, !isAnnotationLocked else { return }
        let point = convert(event.locationInWindow, from: nil)
        magnifierDismissed = true
        if let anchor = windowClickAnchor, let rect = pendingWindowRect {
            if hypot(point.x - anchor.x, point.y - anchor.y) <= 4 {
                selectionModel = ScreenshotSelectionModel(rect: rect)
                snappedRect = rect
                snappedPoint = anchor
            } else {
                snappedRect = nil
                snappedPoint = nil
                requestOutline(for: nil)
                selectionModel.begin(at: anchor, bounds: bounds)
                selectionModel.end(at: point, bounds: bounds)
            }
        } else {
            selectionModel.end(at: point, bounds: bounds)
        }
        windowClickAnchor = nil
        pendingWindowRect = nil
        hoveredWindowRect = nil
        showSelectionToolbarIfNeeded()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 预览与输出使用同一张每屏截图。透明挖洞会让 WindowServer 将鼠标交给底层窗口。
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(bounds)
        if let cachedCGImage {
            ctx.interpolationQuality = .none
            ctx.draw(cachedCGImage, in: bounds)
        }
        let previewRect = selectionRect ?? hoveredWindowRect
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.beginPath()
        ctx.addRect(bounds)
        if let rect = previewRect, rect.width > 1, rect.height > 1 {
            if let path = outline(for: rect) { ctx.addPath(path) } else { ctx.addRect(rect) }
        }
        ctx.drawPath(using: .eoFill)

        if let rect = previewRect, rect.width > 1, rect.height > 1 {

            OneBoardColors.nsAccent.setStroke()
            ctx.setStrokeColor(OneBoardColors.nsAccent.cgColor)
            ctx.setLineWidth(2)
            ctx.addPath(outline(for: rect) ?? CGPath(rect: rect, transform: nil))
            ctx.strokePath()

            if !isAnnotationLocked {
                if selectionRect != nil { drawResizeHandles(for: rect) }
                drawSizeLabel(for: rect)
            }
        } else if !suppressesHint {
            drawHint()
        }
        if isMagnifierVisible, let surface = magnifierSurface, let point = magnifierPoint {
            ScreenshotMagnifier.draw(surface: surface, at: point, in: bounds, hex: magnifierUsesHex)
        }
    }

    private func shouldBeginAnnotation(at point: CGPoint) -> Bool {
        guard let rect = selectionRect,
              rect.contains(point),
              selectionModel.handle(at: point, hitRadius: ScreenshotSelectionModel.handleHitRadius) == nil,
              let tool = annotationService?.selectedTool else {
            return false
        }
        return tool != .cursor
    }

    private func beginInlineAnnotation(firstEvent: NSEvent? = nil) {
        if deferUntilOutlineReady({ [weak self] in self?.beginInlineAnnotation(firstEvent: firstEvent) }) { return }
        guard !hasFinished, !isAnnotationLocked,
              let rect = selectionModel.lock(),
              rect.width > 10,
              rect.height > 10,
              let window,
              let image = croppedImage(for: rect),
              let service = annotationService,
              let viewModel = annotationViewModel else {
            return
        }
        let activeOutline = outline(for: rect)
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: activeOutline)
        isAnnotationLocked = true
        service.setBaseImage(image)

        let canvas = NSHostingView(
            rootView: AnnotationCanvasView(
                baseImage: image,
                displaySize: effectiveRect.size,
                annotationService: service,
                viewModel: viewModel,
                onCopy: { [weak self] image in self?.finishAnnotation(image, action: .copy) },
                onSave: { [weak self] image in self?.finishAnnotation(image, action: .save) },
                onPin: { [weak self] image in self?.finishAnnotation(image, action: .pin) },
                onOCR: { [weak self] image in self?.finishAnnotation(image, action: .ocr) },
                onTranslate: { [weak self] image in self?.finishAnnotation(image, action: .translate) },
                onClose: { [weak self] in self?.finishCancel() }
            )
        )
        canvas.frame = effectiveRect
        addSubview(canvas)

        updateToolbar(service: service, viewModel: viewModel, image: image, selectionRect: effectiveRect)
        if let toolbar = selectionToolbarView {
            addSubview(toolbar, positioned: .above, relativeTo: canvas)
        }
        annotationCanvasView = canvas
        viewModel.setWindow(window, coordinateView: canvas, allowsWindowDragging: false)
        if let firstEvent {
            let localPoint = canvas.convert(firstEvent.locationInWindow, from: nil)
            let imagePoint = AnnotationCoordinateMapper.imagePoint(
                from: localPoint,
                boundsHeight: canvas.bounds.height,
                isFlipped: canvas.isFlipped
            )
            viewModel.beginInteraction(at: imagePoint, event: firstEvent)
        }
        needsDisplay = true
    }

    private func finishAnnotation(_ image: NSImage, action: ScreenshotSelectionAction) {
        guard !hasFinished, let rect = selectionRect else { return }
        let screenFrame = window?.screen?.frame ?? window?.frame ?? CGRect(origin: .zero, size: bounds.size)
        let activeOutline = outline(for: rect)
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: activeOutline)
        let rendered = ScreenshotWindowOutline.mask(image, selection: effectiveRect, outline: activeOutline)
        let baseRaw = croppedImage(for: rect) ?? rendered
        let layers = annotationService?.layers ?? []
        let screenRect = ScreenshotCropMapper.screenRect(forOverlayRect: effectiveRect, screenFrame: screenFrame)
        hasFinished = true
        if let onConfirmPayload {
            onConfirmPayload(rendered, screenRect, action, baseRaw, layers)
        } else {
            onConfirm?(rendered, screenRect, action)
        }
    }

    private func finishSelection(_ action: ScreenshotSelectionAction) {
        if deferUntilOutlineReady({ [weak self] in self?.finishSelection(action) }) { return }
        guard !hasFinished,
              let rect = selectionModel.lock(),
              rect.width > 10,
              rect.height > 10,
              let screen = window?.screen ?? NSScreen.main,
              let cg = cachedCGImage else {
            return
        }

        let activeOutline = outline(for: rect)
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: activeOutline)
        let crop = ScreenshotCropMapper.cropRect(
            forOverlayRect: effectiveRect,
            screenFrame: screen.frame,
            imagePixelSize: imagePixelSize
        )
        guard crop.width > 10,
              crop.height > 10,
              let cropped = cg.cropping(to: crop) else {
            selectionModel.unlockAfterFailedCrop()
            showSelectionToolbarIfNeeded()
            needsDisplay = true
            return
        }

        hasFinished = true
        let image = ScreenshotWindowOutline.mask(NSImage(cgImage: cropped, size: effectiveRect.size), selection: effectiveRect, outline: activeOutline)
        let screenRect = ScreenshotCropMapper.screenRect(forOverlayRect: effectiveRect, screenFrame: screen.frame)
        if let onConfirmPayload {
            onConfirmPayload(image, screenRect, action, image, [])
        } else {
            onConfirm?(image, screenRect, action)
        }
    }

    private func showSelectionToolbarIfNeeded() {
        guard selectionModel.phase == .adjusting, let rect = selectionRect else {
            hideSelectionToolbar()
            return
        }
        guard let image = croppedImage(for: rect) else {
            hideSelectionToolbar()
            return
        }

        let service: AnnotationService
        let viewModel: AnnotationViewModel
        if let existingService = annotationService, let existingViewModel = annotationViewModel {
            service = existingService
            viewModel = existingViewModel
            service.setBaseImage(image)
        } else {
            service = AnnotationService(baseImage: image)
            service.selectedColor = .systemRed
            viewModel = AnnotationViewModel(annotationService: service)
            annotationService = service
            annotationViewModel = viewModel
        }
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: outline(for: rect))
        updateToolbar(service: service, viewModel: viewModel, image: image, selectionRect: effectiveRect)
    }

    private func toolbarVisibleBottom() -> CGFloat {
        let gap: CGFloat = 12
        let screen = window?.screen
        let visible = toolbarVisibleFrame ?? screen.map { $0.visibleFrame.offsetBy(dx: -$0.frame.minX, dy: -$0.frame.minY) } ?? bounds
        return max(bounds.minY, visible.minY) + gap
    }

    private func anchoredToolbarFrame(toolbarSize: CGSize) -> CGRect? {
        guard let primaryOrigin = anchoredPrimaryOrigin else { return nil }
        let width = min(toolbarSize.width, bounds.width - 24)
        let height = toolbarSize.height
        let centerX = anchoredPrimaryWidth > 0 ? (primaryOrigin.x + anchoredPrimaryWidth / 2) : (primaryOrigin.x + width / 2)
        let x = centerX - width / 2
        let y = toolbarStyleBarAbove ? primaryOrigin.y : (primaryOrigin.y + anchoredPrimaryHeight - height)
        return clampedToolbarFrame(origin: CGPoint(x: x, y: y), size: CGSize(width: width, height: height))
    }

    private func updateToolbar(
        service: AnnotationService,
        viewModel: AnnotationViewModel,
        image: NSImage,
        selectionRect: CGRect
    ) {
        let isFreshPlacement = anchoredPrimaryOrigin == nil || (!isToolbarManuallyPositioned && lastToolbarSelectionRect != selectionRect)
        let makeRootView: (Bool) -> AnnotationToolbarView = { styleBarAbove in
            AnnotationToolbarView(
                annotationService: service,
                viewModel: viewModel,
                onToolSelected: { [weak self] tool in
                    self?.handleAnnotationToolSelection(tool)
                },
                onComplete: { [weak self] image in self?.finishToolbarOutput(image, action: .copy) },
                onSave: { [weak self] image in self?.finishToolbarOutput(image, action: .save) },
                onPin: { [weak self] image in self?.finishToolbarOutput(image, action: .pin) },
                onOCR: { [weak self] image in self?.finishToolbarOutput(image, action: .ocr) },
                onTranslate: { [weak self] image in self?.finishToolbarOutput(image, action: .translate) },
                onLongCapture: { [weak self] in self?.finishSelection(.longCapture) },
                onClose: { [weak self] in self?.finishCancel() },
                onDragOffset: { [weak self] translation in
                    self?.moveToolbar(by: translation)
                },
                onDragEnded: { [weak self] in
                    self?.dragStartPrimaryOrigin = nil
                },
                styleBarAbove: styleBarAbove,
                baseImage: image,
                displaySize: selectionRect.size
            )
        }

        let hostingView: NSHostingView<AnnotationToolbarView>
        if let existing = selectionToolbarView {
            existing.rootView = makeRootView(toolbarStyleBarAbove)
            hostingView = existing
        } else {
            hostingView = ScreenshotToolbarHostingView(rootView: makeRootView(toolbarStyleBarAbove))
            hostingView.wantsLayer = true
            addSubview(hostingView)
            selectionToolbarView = hostingView
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        hostingView.layoutSubtreeIfNeeded()
        let fittingSize = hostingView.fittingSize
        if isFreshPlacement {
            let initialFrame = inlineToolbarFrame(selectionRect: selectionRect, toolbarSize: fittingSize)
            let showsStyle = AnnotationToolbarView.showsInlineStyleControls(for: service.selectedTool) || viewModel.selectedLayerID != nil
            if !showsStyle {
                anchoredPrimaryWidth = fittingSize.width
                anchoredPrimaryHeight = fittingSize.height
            } else if anchoredPrimaryWidth <= 0 {
                anchoredPrimaryWidth = fittingSize.width
            }
            let primaryOriginY = showsStyle
                ? (toolbarStyleBarAbove ? initialFrame.minY : initialFrame.maxY - anchoredPrimaryHeight)
                : initialFrame.minY
            let nextStyleBarAbove = (primaryOriginY - 52 < toolbarVisibleBottom())
            anchoredPrimaryOrigin = CGPoint(x: initialFrame.minX, y: primaryOriginY)
            lastToolbarSelectionRect = selectionRect
            if nextStyleBarAbove != toolbarStyleBarAbove {
                toolbarStyleBarAbove = nextStyleBarAbove
                hostingView.rootView = makeRootView(toolbarStyleBarAbove)
                hostingView.layoutSubtreeIfNeeded()
            }
            hostingView.frame = anchoredToolbarFrame(toolbarSize: hostingView.fittingSize) ?? initialFrame
        } else {
            hostingView.frame = anchoredToolbarFrame(toolbarSize: fittingSize) ?? inlineToolbarFrame(selectionRect: selectionRect, toolbarSize: fittingSize)
        }
        hostingView.isHidden = false
        longCaptureButton?.isHidden = true

        toolbarResizeObserver = service.objectWillChange
            .merge(with: viewModel.objectWillChange)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.resizeSelectionToolbarIfNeeded()
                }
            }
    }

    private func resizeSelectionToolbarIfNeeded() {
        guard let hostingView = selectionToolbarView, !hostingView.isHidden, let rect = selectionRect else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        hostingView.layoutSubtreeIfNeeded()
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: outline(for: rect))
        var fittingSize = hostingView.fittingSize
        if let primaryOrigin = anchoredPrimaryOrigin,
           !toolbarStyleBarAbove,
           primaryOrigin.y + anchoredPrimaryHeight - fittingSize.height < toolbarVisibleBottom() {
            toolbarStyleBarAbove = true
            hostingView.rootView = AnnotationToolbarView(
                annotationService: annotationService!,
                viewModel: annotationViewModel!,
                onToolSelected: { [weak self] tool in self?.handleAnnotationToolSelection(tool) },
                onComplete: { [weak self] image in self?.finishToolbarOutput(image, action: .copy) },
                onSave: { [weak self] image in self?.finishToolbarOutput(image, action: .save) },
                onPin: { [weak self] image in self?.finishToolbarOutput(image, action: .pin) },
                onOCR: { [weak self] image in self?.finishToolbarOutput(image, action: .ocr) },
                onTranslate: { [weak self] image in self?.finishToolbarOutput(image, action: .translate) },
                onLongCapture: { [weak self] in self?.finishSelection(.longCapture) },
                onClose: { [weak self] in self?.finishCancel() },
                onDragOffset: { [weak self] translation in self?.moveToolbar(by: translation) },
                onDragEnded: { [weak self] in self?.dragStartPrimaryOrigin = nil },
                styleBarAbove: true,
                baseImage: hostingView.rootView.baseImage,
                displaySize: hostingView.rootView.displaySize
            )
            hostingView.layoutSubtreeIfNeeded()
            fittingSize = hostingView.fittingSize
        }
        let nextFrame = anchoredToolbarFrame(toolbarSize: fittingSize) ?? inlineToolbarFrame(selectionRect: effectiveRect, toolbarSize: fittingSize)
        if abs(hostingView.frame.minX - nextFrame.minX) > 0.5
            || abs(hostingView.frame.width - nextFrame.width) > 0.5
            || abs(hostingView.frame.height - nextFrame.height) > 0.5
            || abs(hostingView.frame.minY - nextFrame.minY) > 0.5 {
            hostingView.frame = nextFrame
        }
    }

    private func installLongCaptureButton(nextTo toolbar: NSView) {
        let button = longCaptureButton ?? NSButton(title: L10n.tr("长截图"), target: self, action: #selector(beginLongCapture))
        button.bezelStyle = .rounded
        button.image = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: L10n.tr("长截图"))
        button.imagePosition = .imageLeading
        button.sizeToFit()
        let width = max(button.frame.width + 12, 82)
        var x = toolbar.frame.maxX + 8
        if x + width > bounds.maxX - 12 { x = toolbar.frame.minX - width - 8 }
        button.frame = CGRect(x: x, y: toolbar.frame.minY + 4, width: width, height: max(28, toolbar.frame.height - 8))
        if button.superview == nil { addSubview(button) }
        button.isHidden = false
        longCaptureButton = button
    }

    @objc private func beginLongCapture() {
        finishSelection(.longCapture)
    }

    func handleAnnotationToolSelection(_ tool: AnnotationTool) {
        annotationService?.selectedTool = tool
        resizeSelectionToolbarIfNeeded()
        guard tool != .cursor, !isAnnotationLocked else { return }
        beginInlineAnnotation()
    }

    private func finishToolbarOutput(_ image: NSImage, action: ScreenshotSelectionAction) {
        if deferUntilOutlineReady({ [weak self] in self?.finishToolbarOutput(image, action: action) }) { return }
        guard !hasFinished else { return }
        if !isAnnotationLocked {
            guard selectionModel.lock() != nil else { return }
        }
        finishAnnotation(image, action: action)
    }

    private func croppedImage(for rect: CGRect) -> NSImage? {
        guard let cg = cachedCGImage else { return nil }
        let activeOutline = outline(for: rect)
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: activeOutline)
        let crop = ScreenshotCropMapper.cropRect(
            forOverlayRect: effectiveRect,
            screenFrame: CGRect(origin: .zero, size: bounds.size),
            imagePixelSize: imagePixelSize
        )
        guard crop.width > 10,
              crop.height > 10,
              let cropped = cg.cropping(to: crop) else { return nil }
        return ScreenshotWindowOutline.mask(NSImage(cgImage: cropped, size: effectiveRect.size), selection: effectiveRect, outline: activeOutline)
    }

    private func hideSelectionToolbar() {
        selectionToolbarView?.isHidden = true
        longCaptureButton?.isHidden = true
        anchoredPrimaryOrigin = nil
        isToolbarManuallyPositioned = false
        lastToolbarSelectionRect = nil
        dragStartPrimaryOrigin = nil
        toolbarStyleBarAbove = false
    }

    func inlineToolbarFrame(selectionRect: CGRect, toolbarSize: CGSize) -> CGRect {
        let horizontalInset: CGFloat = 12
        let gap: CGFloat = 12
        let width = min(toolbarSize.width, bounds.width - horizontalInset * 2)
        let height = toolbarSize.height
        let belowY = selectionRect.minY - gap - height
        // 使用本屏 visibleFrame 避开 Dock；上下均放不下时置于选区底部内侧。
        let screen = window?.screen
        let visible = toolbarVisibleFrame ?? screen.map { $0.visibleFrame.offsetBy(dx: -$0.frame.minX, dy: -$0.frame.minY) } ?? bounds
        let bottom = max(bounds.minY, visible.minY) + gap
        let top = min(bounds.maxY, visible.maxY) - gap
        let aboveY = selectionRect.maxY + gap
        let y: CGFloat
        if belowY >= bottom {
            y = belowY
        } else if aboveY + height <= top {
            y = aboveY
        } else {
            y = min(bottom, bounds.maxY - height - gap)
        }
        let x = min(
            max(selectionRect.midX - width / 2, bounds.minX + horizontalInset),
            bounds.maxX - width - horizontalInset
        )
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func moveToolbar(by translation: CGSize) {
        guard let hostingView = selectionToolbarView else { return }
        if dragStartPrimaryOrigin == nil {
            dragStartPrimaryOrigin = anchoredPrimaryOrigin ?? CGPoint(
                x: hostingView.frame.minX,
                y: toolbarStyleBarAbove ? hostingView.frame.minY : hostingView.frame.maxY - anchoredPrimaryHeight
            )
        }
        guard let start = dragStartPrimaryOrigin else { return }
        let proposedPrimary = CGPoint(x: start.x + translation.width, y: start.y - translation.height)
        let hostingOriginY = toolbarStyleBarAbove
            ? proposedPrimary.y
            : (proposedPrimary.y + anchoredPrimaryHeight - hostingView.frame.height)
        let clamped = clampedToolbarFrame(
            origin: CGPoint(x: proposedPrimary.x, y: hostingOriginY),
            size: hostingView.frame.size
        )
        isToolbarManuallyPositioned = true
        anchoredPrimaryOrigin = CGPoint(
            x: clamped.minX,
            y: toolbarStyleBarAbove ? clamped.minY : clamped.maxY - anchoredPrimaryHeight
        )
        hostingView.frame = clamped
    }

    private func clampedToolbarFrame(origin: CGPoint, size: CGSize) -> CGRect {
        let inset: CGFloat = 8
        let minX = bounds.minX + inset
        let maxX = max(minX, bounds.maxX - size.width - inset)
        let minY = bounds.minY + inset
        let maxY = max(minY, bounds.maxY - size.height - inset)
        let clampedX = min(max(origin.x, minX), maxX)
        let clampedY = min(max(origin.y, minY), maxY)
        return CGRect(origin: CGPoint(x: clampedX, y: clampedY), size: size)
    }

    private func drawResizeHandles(for rect: CGRect) {
        for handle in ScreenshotResizeHandle.allCases {
            let center = handle.center(in: rect)
            let handleRect = CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)
            NSColor.white.setFill()
            OneBoardColors.nsAccent.setStroke()
            let path = NSBezierPath(ovalIn: handleRect)
            path.lineWidth = 1.5
            path.fill()
            path.stroke()
        }
    }

    private func finishCancel() {
        guard !hasFinished else { return }
        hasFinished = true
        outlineTask?.cancel()
        onCancel?()
    }

    private func drawHint() {
        let title = L10n.tr("单击选择窗口，或拖拽自定义截图区域")
        let subtitle = L10n.tr("松开后可移动和缩放  ·  Esc 取消")
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let subtitleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.white.withAlphaComponent(0.7)
        ]

        let titleSize = (title as NSString).size(withAttributes: titleAttributes)
        let subtitleSize = (subtitle as NSString).size(withAttributes: subtitleAttributes)
        let contentWidth = max(titleSize.width, subtitleSize.width)
        let contentHeight = titleSize.height + 8 + subtitleSize.height
        let bgRect = NSRect(
            x: bounds.midX - contentWidth / 2 - 20,
            y: bounds.midY - contentHeight / 2 - 12,
            width: contentWidth + 40,
            height: contentHeight + 24
        )

        NSColor.black.withAlphaComponent(0.5).setFill()
        NSBezierPath(roundedRect: bgRect, xRadius: 8, yRadius: 8).fill()

        (title as NSString).draw(
            at: NSPoint(x: bounds.midX - titleSize.width / 2, y: bgRect.midY + 4),
            withAttributes: titleAttributes
        )
        (subtitle as NSString).draw(
            at: NSPoint(x: bounds.midX - subtitleSize.width / 2, y: bgRect.midY - subtitleSize.height - 4),
            withAttributes: subtitleAttributes
        )
    }

    private func drawSizeLabel(for rect: CGRect) {
        let text = "\(Int(rect.width)) × \(Int(rect.height))"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let labelRect = NSRect(
            x: min(max(rect.maxX - textSize.width - 12, bounds.minX + 4), bounds.maxX - textSize.width - 12),
            y: min(rect.maxY + 8, bounds.maxY - textSize.height - 8),
            width: textSize.width + 12,
            height: textSize.height + 6
        )

        OneBoardColors.nsAccent.setFill()
        NSBezierPath(roundedRect: labelRect, xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(
            at: NSPoint(x: labelRect.minX + 6, y: labelRect.minY + 3),
            withAttributes: attributes
        )
    }
}

private typealias OverlayView = ScreenshotOverlayContentView
