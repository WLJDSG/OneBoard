import AppKit

enum AnnotationCoordinateMapper {
    static func imagePoint(
        from localPoint: CGPoint,
        boundsHeight: CGFloat,
        isFlipped: Bool
    ) -> CGPoint {
        CGPoint(
            x: localPoint.x,
            y: isFlipped ? localPoint.y : boundsHeight - localPoint.y
        )
    }
}

/// 标注 ViewModel - 使用 NSEvent 监听实现流畅的拖拽和绘制
@MainActor
final class AnnotationViewModel: ObservableObject {
    @Published var annotationService: AnnotationService
    @Published var inlineOCR: InlineScreenshotOCR? {
        didSet {
            if inlineOCR != nil, editingNumberLayerID != nil { editingNumberLayerID = nil }
        }
    }
    @Published var isDrawing: Bool = false
    @Published var currentPoint: CGPoint = .zero
    @Published var isTextInput: Bool = false
    @Published var textInputPoint: CGPoint = .zero
    @Published var textInputRect: CGRect = .zero

    /// 当前选中的文字标注 id（用于移动/编辑/删除）
    @Published var selectedTextLayerID: UUID?
    /// 当前选中的任意标注图层 id（通用选中，支持一键改样式与移动/删除）
    @Published var selectedLayerID: UUID?
    /// 正在编辑的文字标注 id
    @Published var editingTextLayerID: UUID?
    @Published var editingNumberLayerID: UUID?

    private weak var window: NSWindow?
    private weak var coordinateView: NSView?
    private var allowsWindowDragging = true
    private var localMouseMonitor: Any?
    private var resizeCursor: NSCursor?
    private var pendingCalloutRect: CGRect?
    private enum ResizeHandle: Equatable {
        case box(TextResizeHandle)
        case start, end

        @MainActor var cursor: NSCursor {
            switch self {
            case .box(let handle): return handle.cursor
            case .start, .end: return .crosshair
            }
        }
    }

    private struct LayerDrag {
        let original: AnnotationLayer
        let anchor: CGPoint
        let handle: ResizeHandle?
        let movesCalloutTarget: Bool
    }
    private var layerDrag: LayerDrag?
    private(set) var textInputAnchor: CGPoint = .zero
    private var isPendingSmartText: Bool = false
    private var startPoint: CGPoint = .zero
    private var lastDragPoint: CGPoint = .zero
    private var dragStartScreenPoint: CGPoint = .zero
    private var dragStartWindowOrigin: CGPoint = .zero
    private var isDraggingWindow: Bool = false
    private var textInputCommitHandler: (() -> Void)?

    init(annotationService: AnnotationService) {
        self.annotationService = annotationService
    }

    func setWindow(
        _ window: NSWindow,
        coordinateView: NSView? = nil,
        allowsWindowDragging: Bool = true
    ) {
        self.window = window
        self.coordinateView = coordinateView
        self.allowsWindowDragging = allowsWindowDragging
        window.acceptsMouseMovedEvents = true
        setupMouseMonitor(for: window)
    }

    func setTextInputCommitHandler(_ handler: @escaping () -> Void) {
        textInputCommitHandler = handler
    }

    func commitPendingTextInput() {
        if isTextInput { textInputCommitHandler?() }
    }

    func detachWindow() {
        setResizeCursor(nil)
        localMouseMonitor.map { NSEvent.removeMonitor($0) }
        localMouseMonitor = nil
        textInputCommitHandler = nil
        coordinateView = nil
        window = nil
    }

    // MARK: - NSEvent 鼠标监听（比 DragGesture 更顺滑）

    private func setupMouseMonitor(for window: NSWindow) {
        localMouseMonitor.map { NSEvent.removeMonitor($0) }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self, weak window] event in
            guard let self, let window, self.inlineOCR == nil, event.window === window else { return event }
            if event.type == .mouseMoved {
                guard !self.isTextInput, self.editingNumberLayerID == nil,
                      self.selectedLayerID != nil || self.resizeCursor != nil else { return event }
            }

            let targetView = self.coordinateView ?? window.contentView
            guard let targetView else { return event }
            let localPoint = targetView.convert(event.locationInWindow, from: nil)
            let imagePoint = AnnotationCoordinateMapper.imagePoint(
                from: localPoint,
                boundsHeight: targetView.bounds.height,
                isFlipped: targetView.isFlipped
            )
            let hover = event.type == .mouseMoved ? self.resizeHit(at: imagePoint)?.handle : nil
            if event.type == .leftMouseDown || hover != nil {
                guard targetView.bounds.contains(localPoint) else {
                    self.setResizeCursor(nil)
                    return event
                }
                if let hit = window.contentView?.hitTest(event.locationInWindow),
                   hit !== targetView, !hit.isDescendant(of: targetView) {
                    self.setResizeCursor(nil)
                    return event
                }
            }

            switch event.type {
            case .mouseMoved:
                self.setResizeCursor(hover)
            case .leftMouseDown:
                self.beginInteraction(at: imagePoint, event: event)
            case .leftMouseDragged:
                if let handle = self.layerDrag?.handle { self.setResizeCursor(handle) }
                self.updateInteraction(at: imagePoint, event: event)
            case .leftMouseUp:
                let wasResizing = self.layerDrag?.handle != nil
                self.endInteraction(at: imagePoint, event: event)
                if wasResizing { self.setResizeCursor(self.resizeHit(at: imagePoint)?.handle) }
            default:
                break
            }
            return event
        }
    }

    /// 框选切入标注时直接转交首次按下，后续事件走与普通画布相同的交互。
    func beginInteraction(at point: CGPoint, event: NSEvent) {
        guard inlineOCR == nil, editingNumberLayerID == nil else { return }
        if isTextInput {
            if !textInputRect.contains(point) { commitPendingTextInput() }
            return
        }
        let tool = annotationService.selectedTool
        if let drag = layerHit(at: point, tool: tool),
           !tool.isStroke || !drag.original.tool.isStroke || tool == drag.original.tool || selectedLayerID == drag.original.id {
            // 换工具后从旧线条起笔仍可画新图形。单击则在松手时选中旧线条。
            selectLayer(drag.original)
            if event.clickCount >= 2, selectedTextLayerID != nil, !drag.movesCalloutTarget {
                enterTextEdit()
            } else {
                layerDrag = drag
            }
            return
        }
        clearSelection()
        isDrawing = true
        startPoint = point
        lastDragPoint = point
        currentPoint = point

        if annotationService.selectedTool == .cursor {
            guard allowsWindowDragging else {
                isDrawing = false
                return
            }
            isDraggingWindow = true
            if let window {
                dragStartScreenPoint = screenPoint(for: event, in: window)
                dragStartWindowOrigin = window.frame.origin
            }
        } else if annotationService.selectedTool == .text {
            isPendingSmartText = true
            isDrawing = false
        } else if annotationService.selectedTool == .number {
            annotationService.addNumber(at: point)
            if let layer = annotationService.layers.last { selectLayer(layer) }
            isDrawing = false
        }
    }

    func updateInteraction(at point: CGPoint, event: NSEvent) {
        if let layerDrag {
            previewTransform(layerDrag, to: point, shiftHeld: event.modifierFlags.contains(.shift))
            return
        }

        // 智能文字工具：拖拽超过 6pt 时显示框选目标预览
        if isPendingSmartText {
            currentPoint = point
            let distance = hypot(point.x - startPoint.x, point.y - startPoint.y)
            if distance > 6 {
                let rect = createRect(from: startPoint, to: point)
                annotationService.currentDrawingLayer = AnnotationLayer(
                    tool: .rectangle, rect: rect,
                    color: annotationService.selectedColor, lineWidth: annotationService.lineWidth
                )
            } else {
                annotationService.currentDrawingLayer = nil
            }
            return
        }

        if isDraggingWindow {
            if let window {
                let currentScreenPoint = screenPoint(for: event, in: window)
                let dx = currentScreenPoint.x - dragStartScreenPoint.x
                let dy = currentScreenPoint.y - dragStartScreenPoint.y
                var frame = window.frame
                frame.origin.x = dragStartWindowOrigin.x + dx
                frame.origin.y = dragStartWindowOrigin.y + dy
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0
                    window.setFrameOrigin(frame.origin)
                }
            }
            return
        }

        guard isDrawing else { return }
        currentPoint = snappedPoint(from: startPoint, to: point, tool: annotationService.selectedTool, shiftHeld: event.modifierFlags.contains(.shift))
        updateCurrentDrawing()
    }

    func endInteraction(at point: CGPoint, event: NSEvent) {
        if let drag = layerDrag {
            layerDrag = nil
            if drag.original.tool == .number, annotationService.selectedTool == .number,
               drag.handle == nil, hypot(point.x - drag.anchor.x, point.y - drag.anchor.y) <= 3 {
                // 点击编辑序号，拖动则移动编号，避免输入框截获后续拖动。
                previewTransform(drag, to: drag.anchor, shiftHeld: false)
                editingNumberLayerID = drag.original.id
                return
            }
            previewTransform(drag, to: point, shiftHeld: event.modifierFlags.contains(.shift))
            if let changed = selectedLayer {
                annotationService.commitLayerTransform(from: drag.original, to: changed)
            }
            return
        }

        if isPendingSmartText {
            isPendingSmartText = false
            annotationService.currentDrawingLayer = nil
            let rect = createRect(from: startPoint, to: point)
            if hypot(point.x - startPoint.x, point.y - startPoint.y) > 6, rect.width > 8, rect.height > 8 {
                let canvas = coordinateView?.bounds.size ?? window?.contentView?.bounds.size ?? CGSize(width: rect.maxX + 200, height: rect.maxY + 100)
                beginCallout(target: rect, canvas: canvas)
            } else {
                textInputPoint = startPoint
                textInputAnchor = startPoint
                let size = AnnotationTextLayout.size(for: "", fontSize: annotationService.fontSize,
                                                     isCallout: false, maxWidth: canvasWidth)
                textInputRect = CGRect(origin: startPoint, size: size)
                isTextInput = true
            }
            return
        }

        isDraggingWindow = false
        lastDragPoint = .zero
        dragStartScreenPoint = .zero
        dragStartWindowOrigin = .zero

        guard isDrawing else { return }
        currentPoint = snappedPoint(from: startPoint, to: point, tool: annotationService.selectedTool, shiftHeld: event.modifierFlags.contains(.shift))
        isDrawing = false
        commitDrawing()
    }

    private var canvasWidth: CGFloat {
        coordinateView?.bounds.width ?? window?.contentView?.bounds.width ?? .greatestFiniteMagnitude
    }

    private var selectedLayer: AnnotationLayer? {
        guard let id = selectedLayerID else { return nil }
        return annotationService.layers.first { $0.id == id }
    }

    var activeStyleTool: AnnotationTool {
        if isTextInput { return isCalloutTextInput ? .callout : .text }
        return selectedLayer?.tool ?? annotationService.selectedTool
    }

    func clearSelection() {
        setResizeCursor(nil)
        if editingNumberLayerID != nil { editingNumberLayerID = nil }
        selectedLayerID = nil
        selectedTextLayerID = nil
    }

    private func selectLayer(_ layer: AnnotationLayer) {
        selectedLayerID = layer.id
        selectedTextLayerID = layer.tool == .text || layer.tool == .callout ? layer.id : nil
        if layer.tool != .mosaic { annotationService.selectedColor = layer.color }
        switch layer.tool {
        case .rectangle, .ellipse, .arrow, .line:
            annotationService.lineWidth = layer.lineWidth
        case .number:
            annotationService.numberBadgeSize = layer.rect.width
        case .mosaic:
            annotationService.mosaicBlockSize = layer.lineWidth
        case .text, .callout:
            annotationService.fontSize = layer.fontSize
            if layer.tool == .callout { annotationService.lineWidth = layer.lineWidth }
        case .cursor:
            break
        }
    }

    private func setResizeCursor(_ handle: ResizeHandle?) {
        guard let handle else {
            if let resizeCursor, NSCursor.current === resizeCursor { NSCursor.arrow.set() }
            resizeCursor = nil
            return
        }
        let cursor = handle.cursor
        if NSCursor.current !== cursor { cursor.set() }
        resizeCursor = cursor
    }

    /// 悬停和鼠标按下共用同一组控制点及命中范围。
    private func resizeHit(at point: CGPoint) -> LayerDrag? {
        guard let layer = selectedLayer else { return nil }
        switch layer.tool {
        case .line, .arrow:
            let start = layer.segmentStart, end = layer.segmentEnd
            let a = hypot(start.x - point.x, start.y - point.y)
            let b = hypot(end.x - point.x, end.y - point.y)
            guard min(a, b) <= min(12, hypot(start.x - end.x, start.y - end.y) / 3) else { return nil }
            return LayerDrag(original: layer, anchor: point, handle: a < b ? .start : .end, movesCalloutTarget: false)
        case .rectangle, .ellipse, .text, .callout, .number, .mosaic:
            if let handle = TextResizeHandle.hit(at: point, in: layer.rect) {
                return LayerDrag(original: layer, anchor: point, handle: .box(handle), movesCalloutTarget: false)
            }
            if let target = layer.calloutRect, let handle = TextResizeHandle.hit(at: point, in: target) {
                return LayerDrag(original: layer, anchor: point, handle: .box(handle), movesCalloutTarget: true)
            }
        default:
            break
        }
        return nil
    }

    /// 控制点优先。相邻线条选距离最近的，距离相同则选顶层。
    private func layerHit(at point: CGPoint, tool: AnnotationTool) -> LayerDrag? {
        if let drag = resizeHit(at: point) { return drag }
        let editsBox = tool == .rectangle || tool == .text || tool == .callout
        var nearest: LayerDrag?
        var bestDistance: CGFloat = .infinity
        for layer in annotationService.layers.reversed() {
            var target = false
            var distance: CGFloat = 0
            switch layer.tool {
            case .text, .callout:
                guard tool == .cursor || editsBox else { continue }
                target = !layer.rect.contains(point)
                if target {
                    guard let rect = layer.calloutRect, hitsBorder(point, of: rect, width: layer.lineWidth) else { continue }
                }
            case .rectangle, .ellipse, .line, .arrow:
                guard tool == .cursor || tool.isStroke || (editsBox && layer.tool == .rectangle),
                      let gap = strokeDistance(to: layer, at: point) else { continue }
                distance = gap
            case .number, .mosaic:
                guard tool == .cursor || tool == layer.tool, layer.rect.contains(point) else { continue }
            case .cursor:
                continue
            }
            guard distance < bestDistance else { continue }
            bestDistance = distance
            nearest = LayerDrag(original: layer, anchor: point, handle: nil, movesCalloutTarget: target)
            if distance == 0 { break }
        }
        return nearest
    }

    private func previewTransform(_ drag: LayerDrag, to point: CGPoint, shiftHeld: Bool) {
        let original = drag.original
        guard let index = annotationService.layers.firstIndex(where: { $0.id == original.id }) else { return }
        var changed = original
        let rect = drag.movesCalloutTarget ? original.calloutRect ?? original.rect : original.rect
        let updated: CGRect
        let dx = point.x - drag.anchor.x
        let dy = point.y - drag.anchor.y
        switch drag.handle {
        case .start, .end:
            let movesStart = drag.handle == .start
            let fixed = movesStart ? original.segmentEnd : original.segmentStart
            let moving = movesStart ? original.segmentStart : original.segmentEnd
            let next = snappedPoint(from: fixed, to: CGPoint(x: moving.x + dx, y: moving.y + dy),
                                    tool: original.tool, shiftHeld: shiftHeld && (dx != 0 || dy != 0))
            guard hypot(next.x - fixed.x, next.y - fixed.y) > 3 else { return }
            changed.startPoint = movesStart ? next : fixed
            changed.endPoint = movesStart ? fixed : next
            updated = createRect(from: fixed, to: next)
        case .box(let handle):
            if original.tool == .number {
                let center = handle.center(in: rect)
                let x = center.x - rect.midX, y = center.y - rect.midY
                let scale = 1 + (dx * x + dy * y) / max(1, x * x + y * y)
                let size = min(48, max(20, (rect.width * scale).rounded()))
                changed.resizeNumber(to: size)
                updated = changed.rect
                if annotationService.numberBadgeSize != size { annotationService.numberBadgeSize = size }
            } else if !drag.movesCalloutTarget, original.tool == .text || original.tool == .callout {
                let scaled = handle.resizedText(in: rect, fontSize: original.fontSize, from: drag.anchor, to: point)
                updated = scaled.rect
                changed.fontSize = scaled.fontSize
                if annotationService.fontSize != scaled.fontSize { annotationService.fontSize = scaled.fontSize }
            } else {
                updated = handle.resizedRect(from: rect, startPoint: drag.anchor, currentPoint: point,
                                             minSize: CGSize(width: min(rect.width, 8), height: min(rect.height, 8)))
            }
        case nil:
            updated = rect.offsetBy(dx: dx, dy: dy)
            if let p = original.startPoint { changed.startPoint = CGPoint(x: p.x + dx, y: p.y + dy) }
            if let p = original.endPoint { changed.endPoint = CGPoint(x: p.x + dx, y: p.y + dy) }
        }
        if drag.movesCalloutTarget { changed.calloutRect = updated }
        else { changed.rect = updated }
        let current = annotationService.layers[index]
        guard current.rect != changed.rect || current.calloutRect != changed.calloutRect ||
              current.startPoint != changed.startPoint || current.endPoint != changed.endPoint ||
              current.fontSize != changed.fontSize else { return }
        annotationService.layers[index] = changed
    }

    /// 双击复用首次输入的原位编辑器，不再另开一张编辑卡片。
    func enterTextEdit() {
        guard !isTextInput, let layerID = selectedTextLayerID,
              let layer = annotationService.layers.first(where: { $0.id == layerID }) else { return }
        setResizeCursor(nil)
        selectLayer(layer)
        layerDrag = nil
        textInputAnchor = CGPoint(x: layer.tool == .callout ? layer.rect.midX : layer.rect.minX, y: layer.rect.minY)
        editingTextLayerID = layerID
        textInputRect = layer.rect
        textInputPoint = layer.rect.origin
        isTextInput = true
    }

    var initialTextValue: String {
        annotationService.layers.first(where: { $0.id == editingTextLayerID })?.text ?? ""
    }

    // MARK: - 文字输入

    var isCalloutTextInput: Bool {
        pendingCalloutRect != nil || annotationService.layers.first(where: { $0.id == editingTextLayerID })?.tool == .callout
    }

    func commitText(_ text: String) {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isTextInput, !trimmedText.isEmpty else {
            cancelTextInput()
            return
        }
        if let id = editingTextLayerID,
           let original = annotationService.layers.first(where: { $0.id == id }) {
            var changed = original
            changed.text = trimmedText
            changed.rect = textInputRect
            changed.fontSize = annotationService.fontSize
            changed.color = annotationService.selectedColor
            annotationService.commitTextChange(from: original, to: changed)
        } else if let target = pendingCalloutRect {
            annotationService.addCallout(target: target, label: textInputRect, text: trimmedText)
        } else {
            annotationService.addText(in: textInputRect, text: trimmedText)
        }
        let edited = editingTextLayerID == nil ? annotationService.layers.last : selectedLayer
        pendingCalloutRect = nil
        editingTextLayerID = nil
        annotationService.currentDrawingLayer = nil
        isTextInput = false
        if let edited { selectLayer(edited) }
    }

    func cancelTextInput() {
        let original = editingTextLayerID == nil ? nil : selectedLayer
        editingTextLayerID = nil
        isTextInput = false
        pendingCalloutRect = nil
        annotationService.currentDrawingLayer = nil
        if let original { selectLayer(original) }
    }

    func beginCallout(target: CGRect, canvas: CGSize) {
        pendingCalloutRect = target
        textInputRect = CalloutGeometry.textRect(for: target, canvas: canvas, fontSize: annotationService.fontSize)
        textInputPoint = textInputRect.origin
        textInputAnchor = CGPoint(x: textInputRect.midX, y: textInputRect.minY)
        isTextInput = true
        updateCalloutPreview()
    }

    func updateCalloutPreview() {
        guard let target = pendingCalloutRect else { return }
        annotationService.currentDrawingLayer = AnnotationLayer(tool: .callout, rect: textInputRect,
            color: annotationService.selectedColor, lineWidth: annotationService.lineWidth, calloutRect: target)
    }

    func commitEditText(_ text: String) { commitText(text) }

    func cancelEditText() { cancelTextInput() }

    func deleteSelectedTextLayer() {
        guard let id = selectedTextLayerID ?? selectedLayerID else { return }
        annotationService.removeLayer(id: id)
        clearSelection()
    }

    func hitTestGenericLayer(at point: CGPoint) -> AnnotationLayer? {
        layerHit(at: point, tool: .cursor)?.original
    }

    private func hitsBorder(_ point: CGPoint, of rect: CGRect, width: CGFloat) -> Bool {
        let radius = max(6, width / 2 + 2)
        guard rect.insetBy(dx: -radius, dy: -radius).contains(point) else { return false }
        return rect.width <= 2 * radius || rect.height <= 2 * radius ||
               !rect.insetBy(dx: radius, dy: radius).contains(point)
    }

    /// 只扩大鼠标命中带，不扩大可见线宽。椭圆按真实轮廓判断，避免占用空心区域和外接矩形四角。
    private func strokeDistance(to layer: AnnotationLayer, at point: CGPoint) -> CGFloat? {
        let margin: CGFloat = 14
        let halfWidth = layer.lineWidth / 2
        let radius = margin + halfWidth
        let rect = layer.rect
        guard point.x >= rect.minX - radius, point.x <= rect.maxX + radius,
              point.y >= rect.minY - radius, point.y <= rect.maxY + radius else { return nil }
        let distance: CGFloat
        switch layer.tool {
        case .rectangle:
            let dx = abs(point.x - rect.midX) - rect.width / 2
            let dy = abs(point.y - rect.midY) - rect.height / 2
            distance = dx <= 0 && dy <= 0 ? -max(dx, dy) : hypot(max(0, dx), max(0, dy))
        case .ellipse:
            let path = CGPath(ellipseIn: rect, transform: nil)
            func contains(_ band: CGFloat) -> Bool {
                path.copy(strokingWithWidth: band * 2, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
            }
            guard contains(radius) else { return nil }
            if contains(halfWidth) { return 0 }
            // 仅在按下时对命中的椭圆求距离，精度小于一个逻辑点。
            var low = halfWidth, high = radius
            while high - low > 0.5 {
                let mid = (low + high) / 2
                if contains(mid) { high = mid } else { low = mid }
            }
            distance = high
        case .line, .arrow:
            distance = distanceFromPoint(point, toSegmentFrom: layer.segmentStart, to: layer.segmentEnd)
        default:
            return nil
        }
        return distance <= radius ? max(0, distance - halfWidth) : nil
    }

    private func distanceFromPoint(_ p: CGPoint, toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSq = dx * dx + dy * dy
        guard lengthSq > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }

    private func snappedPoint(from start: CGPoint, to end: CGPoint, tool: AnnotationTool, shiftHeld: Bool) -> CGPoint {
        guard shiftHeld else { return end }
        let dx = end.x - start.x
        let dy = end.y - start.y
        switch tool {
        case .rectangle, .ellipse:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: start.x + (dx >= 0 ? side : -side), y: start.y + (dy >= 0 ? side : -side))
        case .arrow, .line:
            let length = hypot(dx, dy)
            guard length > 0 else { return end }
            let angle = atan2(dy, dx)
            let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
            return CGPoint(x: start.x + length * cos(snapped), y: start.y + length * sin(snapped))
        default:
            return end
        }
    }

    // MARK: - 绘制

    private func updateCurrentDrawing() {
        let rect = createRect(from: startPoint, to: currentPoint)

        switch annotationService.selectedTool {
        case .cursor, .text, .number:
            annotationService.currentDrawingLayer = nil
        case .rectangle, .callout:
            annotationService.currentDrawingLayer = AnnotationLayer(
                tool: .rectangle, rect: rect,
                color: annotationService.selectedColor, lineWidth: annotationService.lineWidth
            )
        case .line:
            annotationService.currentDrawingLayer = AnnotationLayer(
                tool: .line, rect: rect,
                color: annotationService.selectedColor, lineWidth: annotationService.lineWidth,
                startPoint: startPoint, endPoint: currentPoint
            )
        case .ellipse:
            annotationService.currentDrawingLayer = AnnotationLayer(
                tool: .ellipse, rect: rect,
                color: annotationService.selectedColor, lineWidth: annotationService.lineWidth
            )
        case .arrow:
            annotationService.currentDrawingLayer = AnnotationLayer(
                tool: .arrow, rect: rect,
                color: annotationService.selectedColor, lineWidth: annotationService.lineWidth,
                startPoint: startPoint, endPoint: currentPoint
            )
        case .mosaic:
            annotationService.currentDrawingLayer = AnnotationLayer(
                tool: .mosaic, rect: rect,
                color: .clear, lineWidth: annotationService.mosaicBlockSize
            )
        }
    }

    private func commitDrawing() {
        let rect = createRect(from: startPoint, to: currentPoint)
        let tool = annotationService.selectedTool
        let isSegment = tool == .line || tool == .arrow
        if tool.isStroke, max(rect.width, rect.height) <= 3,
           let hit = layerHit(at: startPoint, tool: tool) {
            annotationService.currentDrawingLayer = nil
            selectLayer(hit.original)
            return
        }
        guard max(rect.width, rect.height) > 3, isSegment || min(rect.width, rect.height) > 0 else {
            annotationService.currentDrawingLayer = nil
            return
        }

        switch tool {
        case .cursor, .text, .number: return
        case .callout:
            beginCallout(target: rect, canvas: coordinateView?.bounds.size ?? window?.contentView?.bounds.size ?? CGSize(width: rect.maxX + 200, height: rect.maxY + 100))
            return
        case .rectangle: annotationService.addRectangle(rect)
        case .ellipse: annotationService.addEllipse(rect)
        case .line: annotationService.addLine(from: startPoint, to: currentPoint)
        case .arrow: annotationService.addArrow(from: startPoint, to: currentPoint)
        case .mosaic: annotationService.addMosaic(rect)
        }

        annotationService.currentDrawingLayer = nil
        if let layer = annotationService.layers.last { selectLayer(layer) }
    }

    func undo() {
        annotationService.undo()
        syncSelectionAfterHistoryChange()
    }

    func redo() {
        annotationService.redo()
        syncSelectionAfterHistoryChange()
    }

    private func syncSelectionAfterHistoryChange() {
        if let layer = selectedLayer { selectLayer(layer) }
        let validIDs = Set(annotationService.layers.map(\.id))
        if let id = selectedLayerID, !validIDs.contains(id) {
            selectedLayerID = nil
        }
        if let id = selectedTextLayerID, !validIDs.contains(id) {
            selectedTextLayerID = nil
        }
        if let id = editingTextLayerID, !validIDs.contains(id) {
            editingTextLayerID = nil
            isTextInput = false
        }
        if let id = editingNumberLayerID, !validIDs.contains(id) {
            editingNumberLayerID = nil
        }
    }

    func selectTool(forNumberKey key: UInt16) -> Bool {
        let mapping: [UInt16: AnnotationTool] = [
            18: .cursor,
            19: .rectangle,
            20: .ellipse,
            21: .arrow,
            23: .line,
            22: .text,
            26: .number,
            28: .mosaic,
            25: .callout,
        ]
        guard let tool = mapping[key] else { return false }
        selectTool(tool)
        return true
    }

    func selectTool(_ tool: AnnotationTool) {
        commitPendingTextInput()
        clearSelection()
        annotationService.selectedTool = tool
    }

    func setColor(_ color: NSColor) {
        if editingNumberLayerID != nil { editingNumberLayerID = nil }
        annotationService.selectedColor = color
        if !isTextInput, let id = selectedLayerID {
            annotationService.updateLayerStyle(id: id, color: color)
        }
    }

    func cycleColorBackward() {
        annotationService.cyclePresetColorBackward()
        setColor(annotationService.selectedColor)
    }

    func incrementStyleValue() {
        annotationService.incrementStyleValue(for: activeStyleTool)
        applySelectedLayerStyle()
    }

    func decrementStyleValue() {
        annotationService.decrementStyleValue(for: activeStyleTool)
        applySelectedLayerStyle()
    }

    /// 只在用户主动调样式时回写，选择图层或撤销时同步工具栏不修改图层。
    func applySelectedLayerStyle() {
        guard !isTextInput, let layer = selectedLayer else { return }
        switch layer.tool {
        case .text, .callout:
            let font = annotationService.fontSize
            guard layer.fontSize != font else { return }
            var changed = layer
            changed.fontSize = font
            let size = AnnotationTextLayout.size(for: layer.text ?? "", fontSize: font,
                                                 isCallout: layer.tool == .callout, maxWidth: canvasWidth)
            changed.rect.size = size
            if layer.tool == .callout { changed.rect.origin.x = layer.rect.midX - size.width / 2 }
            annotationService.commitTextChange(from: layer, to: changed)
        case .number:
            if editingNumberLayerID != nil { editingNumberLayerID = nil }
            annotationService.updateLayerStyle(id: layer.id, numberBadgeSize: annotationService.numberBadgeSize)
        case .mosaic:
            annotationService.updateLayerStyle(id: layer.id, mosaicBlockSize: annotationService.mosaicBlockSize)
        case .rectangle, .ellipse, .arrow, .line:
            annotationService.updateLayerStyle(id: layer.id, lineWidth: annotationService.lineWidth)
        case .cursor:
            break
        }
    }

    private func createRect(from: CGPoint, to: CGPoint) -> CGRect {
        CGRect(
            x: min(from.x, to.x),
            y: min(from.y, to.y),
            width: abs(to.x - from.x),
            height: abs(to.y - from.y)
        )
    }

    private func screenPoint(for event: NSEvent, in window: NSWindow) -> CGPoint {
        window.convertPoint(toScreen: event.locationInWindow)
    }
}

enum TextResizeHandle: CaseIterable, Hashable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    @MainActor var cursor: NSCursor {
        switch self {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .bottomRight: return .frameResize(position: .topLeft, directions: .all)
        case .topRight, .bottomLeft: return .frameResize(position: .topRight, directions: .all)
        }
    }

    func center(in rect: CGRect) -> CGPoint {
        let center: CGPoint
        switch self {
        case .topLeft: center = CGPoint(x: rect.minX, y: rect.minY)
        case .top: center = CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: center = CGPoint(x: rect.maxX, y: rect.minY)
        case .right: center = CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: center = CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: center = CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: center = CGPoint(x: rect.minX, y: rect.maxY)
        case .left: center = CGPoint(x: rect.minX, y: rect.midY)
        }
        return center
    }

    static func hit(at point: CGPoint, in rect: CGRect) -> Self? {
        let radius = min(11, rect.width / 3, rect.height / 3)
        return allCases.first {
            let center = $0.center(in: rect)
            return abs(center.x - point.x) <= radius && abs(center.y - point.y) <= radius
        }
    }

    /// 将拖拽投影到固定对边中点或对角点与手柄之间的轴上。字号和文字框同步等比变化。
    func resizedText(in rect: CGRect, fontSize: CGFloat, from start: CGPoint, to point: CGPoint) -> (rect: CGRect, fontSize: CGFloat) {
        let handle = center(in: rect)
        let fixed = CGPoint(x: 2 * rect.midX - handle.x, y: 2 * rect.midY - handle.y)
        let dx = handle.x - fixed.x
        let dy = handle.y - fixed.y
        let lengthSquared = dx * dx + dy * dy
        guard fontSize > 0, lengthSquared > 0, start != point else { return (rect, fontSize) }
        let delta = ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared
        let newFont = min(25, max(15, (fontSize * (1 + delta)).rounded()))
        let scale = newFont / fontSize
        let resized = CGRect(x: fixed.x + (rect.minX - fixed.x) * scale,
                             y: fixed.y + (rect.minY - fixed.y) * scale,
                             width: rect.width * scale, height: rect.height * scale)
        return (resized, newFont)
    }

    func resizedRect(from rect: CGRect, startPoint: CGPoint, currentPoint: CGPoint, minSize: CGSize) -> CGRect {
        let dx = currentPoint.x - startPoint.x
        let dy = currentPoint.y - startPoint.y
        var minX = rect.minX
        var minY = rect.minY
        var maxX = rect.maxX
        var maxY = rect.maxY

        switch self {
        case .topLeft:
            minX += dx
            minY += dy
        case .top:
            minY += dy
        case .topRight:
            maxX += dx
            minY += dy
        case .right:
            maxX += dx
        case .bottomRight:
            maxX += dx
            maxY += dy
        case .bottom:
            maxY += dy
        case .bottomLeft:
            minX += dx
            maxY += dy
        case .left:
            minX += dx
        }

        if maxX - minX < minSize.width {
            if adjustsLeftEdge {
                minX = maxX - minSize.width
            } else {
                maxX = minX + minSize.width
            }
        }
        if maxY - minY < minSize.height {
            if adjustsTopEdge {
                minY = maxY - minSize.height
            } else {
                maxY = minY + minSize.height
            }
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private var adjustsLeftEdge: Bool {
        self == .topLeft || self == .bottomLeft || self == .left
    }

    private var adjustsTopEdge: Bool {
        self == .topLeft || self == .top || self == .topRight
    }
}
