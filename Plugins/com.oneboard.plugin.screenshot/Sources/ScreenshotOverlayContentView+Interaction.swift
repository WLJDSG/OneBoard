import AppKit
import SwiftUI
import Combine

private extension ScreenshotResizeHandle {
    var cursor: NSCursor {
        switch self {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .bottomRight:
            return .frameResize(position: .topLeft, directions: .all)
        case .topRight, .bottomLeft:
            return .frameResize(position: .topRight, directions: .all)
        }
    }
}


extension ScreenshotOverlayContentView {
    func copyMagnifierColor(with event: NSEvent) -> Bool {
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

    func updateSelectionCursor(at point: CGPoint?) {
        guard !hasFinished, !isAnnotationLocked else {
            NSCursor.arrow.set()
            return
        }
        guard let point else {
            NSCursor.arrow.set()
            return
        }
        if let toolbar = selectionToolbarView, !toolbar.isHidden, toolbar.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }
        if let rect = selectionRect {
            if let handle = selectionModel.handle(at: point, in: rect, hitRadius: ScreenshotSelectionModel.handleHitRadius) {
                handle.cursor.set()
            } else if rect.contains(point) {
                if shouldBeginAnnotation(at: point) {
                    NSCursor.crosshair.set()
                } else {
                    (isPointerPressed ? NSCursor.closedHand : NSCursor.openHand).set()
                }
            } else {
                NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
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
        updateSelectionCursor(at: point)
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
        updateSelectionCursor(at: point)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { isPointerPressed = false; updateSelectionCursor(at: convert(event.locationInWindow, from: nil)); onPointerRefresh?() }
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

    func shouldIgnoreRightClickCancel(for event: NSEvent) -> Bool {
        guard isAnnotationLocked, let viewModel = annotationViewModel else { return false }
        return viewModel.isTextInput || viewModel.editingTextLayerID != nil || viewModel.editingNumberLayerID != nil
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !hasFinished, !shouldIgnoreRightClickCancel(for: event) else {
            super.rightMouseDown(with: event)
            return
        }
        finishCancel()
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

    func shouldBeginAnnotation(at point: CGPoint) -> Bool {
        guard let rect = selectionRect,
              rect.contains(point),
              selectionModel.handle(at: point, hitRadius: ScreenshotSelectionModel.handleHitRadius) == nil,
              let tool = annotationService?.selectedTool else {
            return false
        }
        return tool != .cursor
    }

    func beginInlineAnnotation(firstEvent: NSEvent? = nil) {
        NSCursor.arrow.set()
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

    func finishAnnotation(_ image: NSImage, action: ScreenshotSelectionAction) {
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

    func finishSelection(_ action: ScreenshotSelectionAction) {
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

}
