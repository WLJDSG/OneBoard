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

struct ScreenshotOverlayNSView: NSViewRepresentable {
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

final class ScreenshotToolbarHostingView: NSHostingView<AnnotationToolbarView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ScreenshotOverlayContentView: NSView {
    let screenshot: NSImage
    let eventManager: OverlayEventManager
    var onConfirm: ((NSImage, CGRect, ScreenshotSelectionAction) -> Void)?
    var onConfirmPayload: ((NSImage, CGRect, ScreenshotSelectionAction, NSImage?, [AnnotationLayer]) -> Void)?
    var onCancel: (() -> Void)?
    var onPointerRefresh: (() -> Void)?
    var isPointerPressed = false
    var suppressesHint = false
    var hasCompletedSelection: Bool { selectionModel.rect != nil && !isPointerPressed && selectionModel.phase != .selecting }
    var hoveredWindowRectForTesting: CGRect? { hoveredWindowRect }

    let cachedCGImage: CGImage?
    let imagePixelSize: CGSize
    var selectionModel = ScreenshotSelectionModel()
    let windowCandidates: [ScreenshotWindowTarget]
    let toolbarVisibleFrame: CGRect?
    var hoveredWindowRect: CGRect?
    var outlineProvider: ((ScreenshotWindowTarget) async -> CGPath?)?
    var outlineTarget: ScreenshotWindowTarget?
    var resolvedOutlines: [CGWindowID: CGPath] = [:]
    var hoverPoint: CGPoint?
    var snappedPoint: CGPoint?
    var outlineTask: Task<Void, Never>?
    var outlineRect: CGRect?
    var windowOutline: CGPath?
    var snappedRect: CGRect?
    var waitingForOutline = false

    func requestOutline(for target: ScreenshotWindowTarget?) {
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
    func deferUntilOutlineReady(_ action: @escaping () -> Void) -> Bool {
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

    func outline(for rect: CGRect) -> CGPath? {
        guard rect == outlineRect, (selectionRect == nil || snappedRect == rect) else { return nil }
        return windowOutline
    }

    var windowClickAnchor: CGPoint?
    var pendingWindowRect: CGRect?
    var hoverTrackingArea: NSTrackingArea?
    var magnifierSurface: ScreenshotColorSurface?
    var magnifierPoint: CGPoint?
    var magnifierDismissed = false
    var magnifierUsesHex = false
    var shiftWasPressed = false
    var isMagnifierVisible: Bool { !magnifierDismissed && !hasFinished && magnifierPoint.map { ScreenshotWindowCandidate.containsInclusive(bounds, point: $0) } == true }
    var magnifierColorText: String? {
        guard isMagnifierVisible, let point = magnifierPoint, let sample = magnifierSurface?.sample(at: point) else { return nil }
        return magnifierUsesHex ? sample.hexText : sample.text
    }

    var selectionToolbarView: NSHostingView<AnnotationToolbarView>?
    var anchoredPrimaryOrigin: CGPoint?
    var anchoredPrimaryWidth: CGFloat = 0
    var anchoredPrimaryHeight: CGFloat = 44
    var toolbarStyleBarAbove = false
    var isToolbarManuallyPositioned = false
    var lastToolbarSelectionRect: CGRect?
    var dragStartPrimaryOrigin: CGPoint?
    var longCaptureButton: NSButton?
    var isToolbarMouseInteraction = false
    var hasFinished = false
    var isAnnotationLocked = false
    var annotationService: AnnotationService?
    var annotationViewModel: AnnotationViewModel?
    var annotationCanvasView: NSView?
    var toolbarResizeObserver: AnyCancellable?

    var selectionRect: NSRect? {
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
        eventManager.cleanup()
        guard let window else { return }
        frame = window.contentView?.bounds ?? frame
        window.makeFirstResponder(self)
        magnifierSurface = ScreenshotColorSurface(image: screenshot, frame: bounds)
        updateWindowHover(at: convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil))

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

        eventManager.mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            guard !self.hasFinished, !self.shouldIgnoreRightClickCancel(for: event) else { return event }
            self.finishCancel()
            return nil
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
        NSCursor.arrow.set()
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

    func windowTarget(at point: CGPoint) -> ScreenshotWindowTarget? {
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
            updateSelectionCursor(at: nil)
            needsDisplay = true
            return
        }
        if !magnifierDismissed { magnifierPoint = point }
        if allowsHover { updateWindowHover(at: point) }
        else {
            if selectionModel.rect == nil && windowClickAnchor == nil {
                hoveredWindowRect = nil
                hoverPoint = nil
                requestOutline(for: nil)
            }
            updateSelectionCursor(at: point)
        }
        needsDisplay = true
    }

    func updateWindowHover(at point: CGPoint) {
        guard ScreenshotWindowCandidate.containsInclusive(bounds, point: point) else { updatePointer(at: nil); return }
        if !magnifierDismissed { magnifierPoint = point; needsDisplay = true }
        updateSelectionCursor(at: point)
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

}
