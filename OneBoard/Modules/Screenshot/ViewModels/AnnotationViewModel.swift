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
    private var pendingCalloutRect: CGRect?
    private var textTransformOriginal: AnnotationLayer?
    private var textDragStartRect: CGRect = .zero
    private var isDraggingGenericLayer: Bool = false
    private var genericLayerOriginal: AnnotationLayer?
    private var isPendingSmartText: Bool = false
    private var startPoint: CGPoint = .zero
    private var lastDragPoint: CGPoint = .zero
    private var dragStartScreenPoint: CGPoint = .zero
    private var dragStartWindowOrigin: CGPoint = .zero
    private var isDraggingWindow: Bool = false
    private var isDraggingTextLayer: Bool = false
    private var isResizingTextLayer: Bool = false
    private var resizingTextLayerID: UUID?
    private var resizingTextHandle: TextResizeHandle?
    private var resizeStartRect: CGRect = .zero
    private var resizeStartPoint: CGPoint = .zero
    private let textResizeHitWidth: CGFloat = 8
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
        setupMouseMonitor(for: window)
    }

    func setTextInputCommitHandler(_ handler: @escaping () -> Void) {
        textInputCommitHandler = handler
    }

    func commitPendingTextInput() {
        if isTextInput { textInputCommitHandler?() }
    }

    func closeWindow() {
        localMouseMonitor.map { NSEvent.removeMonitor($0) }
        localMouseMonitor = nil
        window?.close()
    }

    // MARK: - NSEvent 鼠标监听（比 DragGesture 更顺滑）

    private func setupMouseMonitor(for window: NSWindow) {
        localMouseMonitor.map { NSEvent.removeMonitor($0) }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, event.window === window else { return event }

            let targetView = self.coordinateView ?? window.contentView
            guard let targetView else { return event }
            let localPoint = targetView.convert(event.locationInWindow, from: nil)
            if event.type == .leftMouseDown {
                guard targetView.bounds.contains(localPoint) else { return event }
                if let hit = window.contentView?.hitTest(event.locationInWindow),
                   hit !== targetView, !hit.isDescendant(of: targetView) { return event }
            }
            let imagePoint = AnnotationCoordinateMapper.imagePoint(
                from: localPoint,
                boundsHeight: targetView.bounds.height,
                isFlipped: targetView.isFlipped
            )

            switch event.type {
            case .leftMouseDown:
                self.onMouseDown(at: imagePoint, event: event)
            case .leftMouseDragged:
                self.onMouseDragged(at: imagePoint, event: event)
            case .leftMouseUp:
                self.onMouseUp(at: imagePoint, event: event)
            default:
                break
            }
            return event
        }
    }

    private func onMouseDown(at point: CGPoint, event: NSEvent) {
        // 文字标注编辑中 → 不处理鼠标
        if editingTextLayerID != nil || editingNumberLayerID != nil { return }
        if isTextInput {
            if !expandedTextInputRect.contains(point) {
                textInputCommitHandler?()
            }
            return
        }

        // 移动/文字模式：检查是否点中了文字标注（可拖动/编辑）
        if annotationService.selectedTool == .cursor || annotationService.selectedTool == .text || annotationService.selectedTool == .callout {
            for layer in annotationService.layers.reversed() where layer.tool == .text || layer.tool == .callout {
                if selectedTextLayerID == layer.id, let handle = textResizeHandle(at: point, in: layer.rect) {
                    textTransformOriginal = layer
                    selectedTextLayerID = layer.id
                    resizingTextLayerID = layer.id
                    resizingTextHandle = handle
                    resizeStartRect = layer.rect
                    resizeStartPoint = point
                    isResizingTextLayer = true
                    return
                }

                let moveHandle = CGRect(x: layer.rect.midX - 15, y: layer.rect.minY - 16, width: 30, height: 16)
                if layer.rect.contains(point) || (selectedTextLayerID == layer.id && moveHandle.contains(point)) {
                    selectTextLayer(layer)
                    if event.clickCount >= 2 { enterTextEdit(); return }
                    textTransformOriginal = layer
                    startPoint = point
                    textDragStartRect = layer.rect
                    isDraggingTextLayer = true
                    return
                }
            }
            if annotationService.selectedTool == .cursor {
                selectedTextLayerID = nil
                if let hitLayer = hitTestGenericLayer(at: point) {
                    selectGenericLayer(hitLayer)
                    genericLayerOriginal = hitLayer
                    startPoint = point
                    isDraggingGenericLayer = true
                    return
                }
                selectedLayerID = nil
            }
        }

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
            selectedLayerID = nil
            isPendingSmartText = true
            isDrawing = false
        } else if annotationService.selectedTool == .number {
            if let layer = annotationService.layers.reversed().first(where: { $0.tool == .number && $0.rect.contains(point) }) {
                selectGenericLayer(layer)
                editingNumberLayerID = layer.id
            } else {
                selectedLayerID = nil
                annotationService.addNumber(at: point)
            }
            isDrawing = false
            return
        } else {
            selectedLayerID = nil
        }
    }

    /// 框选阶段的第一次落笔发生在画布安装之前，显式转交该事件，避免丢失首个鼠标按下。
    func beginInteraction(at point: CGPoint, event: NSEvent) {
        onMouseDown(at: point, event: event)
    }

    private func onMouseDragged(at point: CGPoint, event: NSEvent) {
        if isResizingTextLayer, let layerID = resizingTextLayerID {
            resizeTextLayer(id: layerID, to: point)
            return
        }

        // 拖拽文字标注
        if isDraggingTextLayer, let layerID = selectedTextLayerID,
           let index = annotationService.layers.firstIndex(where: { $0.id == layerID }) {
            let dx = point.x - startPoint.x
            let dy = point.y - startPoint.y
            var layer = annotationService.layers[index]
            layer.rect.origin = CGPoint(x: textDragStartRect.origin.x + dx, y: textDragStartRect.origin.y + dy)
            annotationService.layers[index] = layer
            return
        }

        // 拖拽通用标注图层（矩形/椭圆/箭头/直线/序号/马赛克）
        if isDraggingGenericLayer, let original = genericLayerOriginal,
           let index = annotationService.layers.firstIndex(where: { $0.id == original.id }) {
            let dx = point.x - startPoint.x
            let dy = point.y - startPoint.y
            var moved = original
            moved.rect.origin = CGPoint(x: original.rect.origin.x + dx, y: original.rect.origin.y + dy)
            if let s = original.startPoint { moved.startPoint = CGPoint(x: s.x + dx, y: s.y + dy) }
            if let e = original.endPoint { moved.endPoint = CGPoint(x: e.x + dx, y: e.y + dy) }
            if let c = original.calloutRect { moved.calloutRect = CGRect(x: c.origin.x + dx, y: c.origin.y + dy, width: c.width, height: c.height) }
            annotationService.layers[index] = moved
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

    private func onMouseUp(at point: CGPoint, event: NSEvent) {
        if isResizingTextLayer {
            resizeTextLayer(id: resizingTextLayerID, to: point)
            finishTextTransform()
            isResizingTextLayer = false
            resizingTextLayerID = nil
            resizingTextHandle = nil
            return
        }

        // 单击选中文字标注（双击编辑由外部处理）
        if selectedTextLayerID != nil, !isDraggingTextLayer {
            // 仅选中，不拖拽
        }
        if isDraggingTextLayer {
            finishTextTransform()
            isDraggingTextLayer = false
            return
        }

        if isDraggingGenericLayer {
            if let original = genericLayerOriginal,
               let changed = annotationService.layers.first(where: { $0.id == original.id }) {
                annotationService.commitLayerTransform(from: original, to: changed)
            }
            genericLayerOriginal = nil
            isDraggingGenericLayer = false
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
                let fs = annotationService.fontSize
                let initialWidth: CGFloat = max(fs * 8, 120)
                let initialHeight: CGFloat = max(fs * 1.8, 30)
                textInputRect = CGRect(x: startPoint.x, y: startPoint.y, width: initialWidth, height: initialHeight)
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

    private func selectTextLayer(_ layer: AnnotationLayer) {
        selectedTextLayerID = layer.id
        selectedLayerID = layer.id
        annotationService.selectedTool = layer.tool
        annotationService.fontSize = layer.fontSize
        annotationService.selectedColor = layer.color
    }

    private func selectGenericLayer(_ layer: AnnotationLayer) {
        selectedLayerID = layer.id
        selectedTextLayerID = nil
        if layer.tool != .mosaic {
            annotationService.selectedColor = layer.color
        }
        switch layer.tool {
        case .rectangle, .ellipse, .arrow, .line, .callout:
            annotationService.lineWidth = layer.lineWidth
        case .number:
            annotationService.numberBadgeSize = layer.rect.width
        case .mosaic:
            annotationService.mosaicBlockSize = layer.lineWidth
        case .text, .cursor:
            break
        }
    }

    private func finishTextTransform() {
        guard let original = textTransformOriginal,
              let changed = annotationService.layers.first(where: { $0.id == original.id }) else { return }
        textTransformOriginal = nil
        annotationService.commitTextChange(from: original, to: changed)
    }

    /// 双击复用首次输入的原位编辑器，不再另开一张编辑卡片。
    func enterTextEdit() {
        guard !isTextInput, let layerID = selectedTextLayerID,
              let layer = annotationService.layers.first(where: { $0.id == layerID }) else { return }
        selectTextLayer(layer)
        isDraggingTextLayer = false
        textTransformOriginal = nil
        editingTextLayerID = layerID
        textInputRect = layer.rect
        textInputPoint = layer.rect.origin
        isTextInput = true
    }

    var initialTextValue: String {
        annotationService.layers.first(where: { $0.id == editingTextLayerID })?.text ?? ""
    }

    func applySelectedTextStyle() {
        guard !isTextInput, let id = selectedTextLayerID,
              let original = annotationService.layers.first(where: { $0.id == id }),
              annotationService.selectedTool == original.tool else { return }
        var changed = original
        changed.fontSize = annotationService.fontSize
        changed.color = annotationService.selectedColor
        annotationService.commitTextChange(from: original, to: changed)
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
            if original.tool == .callout, let target = original.calloutRect {
                changed.rect = tightenedCalloutRect(text: trimmedText, current: textInputRect, target: target, fontSize: annotationService.fontSize)
            } else {
                changed.rect = textInputRect
            }
            changed.fontSize = annotationService.fontSize
            changed.color = annotationService.selectedColor
            annotationService.commitTextChange(from: original, to: changed)
        } else if let target = pendingCalloutRect {
            let tightRect = tightenedCalloutRect(text: trimmedText, current: textInputRect, target: target, fontSize: annotationService.fontSize)
            annotationService.addCallout(target: target, label: tightRect, text: trimmedText)
        } else { annotationService.addText(in: textInputRect, text: trimmedText) }
        pendingCalloutRect = nil
        editingTextLayerID = nil
        annotationService.currentDrawingLayer = nil
        selectedTextLayerID = nil
        isTextInput = false
    }

    func cancelTextInput() {
        editingTextLayerID = nil
        isTextInput = false
        pendingCalloutRect = nil
        annotationService.currentDrawingLayer = nil
    }

    func beginCallout(target: CGRect, canvas: CGSize) {
        pendingCalloutRect = target
        textInputRect = CalloutGeometry.textRect(for: target, canvas: canvas, fontSize: annotationService.fontSize)
        textInputPoint = textInputRect.origin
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

    private func tightenedCalloutRect(text: String, current: CGRect, target: CGRect, fontSize: CGFloat) -> CGRect {
        let font = NSFont.systemFont(ofSize: fontSize)
        let measured = (text as NSString).boundingRect(
            with: CGSize(width: max(44, current.width), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let tightWidth = min(current.width, max(44, ceil(measured.width) + 16))
        let tightHeight = max(28, ceil(measured.height) + 10)
        var x = current.origin.x
        if current.minX >= target.maxX {
            x = current.minX
        } else if current.maxX <= target.minX {
            x = current.maxX - tightWidth
        } else {
            x = current.midX - tightWidth / 2
        }
        return CGRect(x: max(0, x), y: current.origin.y, width: tightWidth, height: tightHeight)
    }

    func deleteSelectedTextLayer() {
        guard let id = selectedTextLayerID ?? selectedLayerID else { return }
        annotationService.removeLayer(id: id)
        selectedTextLayerID = nil
        selectedLayerID = nil
    }

    func applySelectedLayerStyle() {
        guard !isTextInput, let id = selectedLayerID ?? selectedTextLayerID else { return }
        annotationService.updateLayerStyle(
            id: id,
            color: annotationService.selectedColor,
            lineWidth: annotationService.lineWidth,
            fontSize: annotationService.fontSize,
            numberBadgeSize: annotationService.numberBadgeSize,
            mosaicBlockSize: annotationService.mosaicBlockSize
        )
    }

    private func hitTestGenericLayer(at point: CGPoint) -> AnnotationLayer? {
        for layer in annotationService.layers.reversed() {
            switch layer.tool {
            case .rectangle:
                let outer = layer.rect.insetBy(dx: -6, dy: -6)
                let inner = layer.rect.insetBy(dx: 8, dy: 8)
                if outer.contains(point) && (inner.isEmpty || !inner.contains(point)) { return layer }
            case .ellipse:
                let outer = layer.rect.insetBy(dx: -6, dy: -6)
                if outer.contains(point) { return layer }
            case .line, .arrow:
                let s = layer.startPoint ?? CGPoint(x: layer.rect.minX, y: layer.rect.minY)
                let e = layer.endPoint ?? CGPoint(x: layer.rect.maxX, y: layer.rect.maxY)
                if distanceFromPoint(point, toSegmentFrom: s, to: e) <= max(8, layer.lineWidth + 5) { return layer }
            case .number, .mosaic:
                if layer.rect.insetBy(dx: -4, dy: -4).contains(point) { return layer }
            case .cursor, .text, .callout:
                break
            }
        }
        return nil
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
        guard rect.width > 3 || rect.height > 3 else { return }

        switch annotationService.selectedTool {
        case .cursor, .text, .number: break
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
        annotationService.selectedTool = tool
        return true
    }

    func cycleColorBackward() {
        annotationService.cyclePresetColorBackward()
    }

    func incrementStyleValue() {
        annotationService.incrementStyleValue()
    }

    private func createRect(from: CGPoint, to: CGPoint) -> CGRect {
        CGRect(
            x: min(from.x, to.x),
            y: min(from.y, to.y),
            width: abs(to.x - from.x),
            height: abs(to.y - from.y)
        )
    }

    private var expandedTextInputRect: CGRect {
        textInputRect.insetBy(dx: -16, dy: -16)
    }

    private func textResizeHandle(at point: CGPoint, in rect: CGRect) -> TextResizeHandle? {
        let handles = [TextResizeHandle.bottomRight].map { handle in
            (handle, handle.hitRect(in: rect, hitWidth: textResizeHitWidth))
        }
        return handles.first { $0.1.contains(point) }?.0
    }

    private func resizeTextLayer(id: UUID?, to point: CGPoint) {
        guard let id, let resizingTextHandle else { return }
        let minSize = CGSize(width: 40, height: 24)
        let rect = resizingTextHandle.resizedRect(
            from: resizeStartRect,
            startPoint: resizeStartPoint,
            currentPoint: point,
            minSize: minSize
        )
        annotationService.updateTextLayer(id: id, rect: rect)
    }

    private func screenPoint(for event: NSEvent, in window: NSWindow) -> CGPoint {
        window.convertPoint(toScreen: event.locationInWindow)
    }
}

private enum TextResizeHandle: CaseIterable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    func hitRect(in rect: CGRect, hitWidth: CGFloat) -> CGRect {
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
        return CGRect(
            x: center.x - hitWidth,
            y: center.y - hitWidth,
            width: hitWidth * 2,
            height: hitWidth * 2
        )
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
