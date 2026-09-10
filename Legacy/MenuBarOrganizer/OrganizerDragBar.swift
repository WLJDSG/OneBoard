import AppKit
import SwiftUI

/// 原生拖放贯穿按下、拖动和投放，不让 SwiftUI 更新替换正在拖动的视图。
struct OrganizerDragBar: NSViewRepresentable {
    @ObservedObject var model: MenuBarOrganizer
    let hidden: Bool

    func makeNSView(context: Context) -> OrganizerDragRow { OrganizerDragRow() }
    func updateNSView(_ view: OrganizerDragRow, context: Context) { view.update(model: model, hidden: hidden) }
}

/// 固定 30pt 视口，不为滚动条保留空间；超宽内容仍支持水平滚动。
struct OrganizerScrollableBar: NSViewRepresentable {
    @ObservedObject var model: MenuBarOrganizer
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .none
        scroll.verticalScrollElasticity = .none
        scroll.documentView = OrganizerDragRow()
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let row = scroll.documentView as? OrganizerDragRow else { return }
        row.update(model: model, hidden: true)
        row.setFrameSize(row.intrinsicContentSize)
        row.layoutSubtreeIfNeeded()
        let x = min(scroll.contentView.bounds.minX, max(0, row.frame.width - scroll.contentSize.width))
        scroll.contentView.scroll(to: CGPoint(x: x, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

final class OrganizerDragRow: NSView {
    static let pasteboardType = NSPasteboard.PasteboardType("com.oneboard.menu-item")
    weak var model: MenuBarOrganizer?
    var hiddenGroup = false
    private var buttons: [OrganizerDragIcon] = []
    private weak var previewSource: OrganizerDragIcon?
    private var previewIndex: Int?
    private var departingID: CGWindowID?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([Self.pasteboardType])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    func update(model: MenuBarOrganizer, hidden: Bool) {
        self.model = model
        self.hiddenGroup = hidden
        if model.dragging {
            updateDeparture(model.panelDepartureID)
            return
        }
        if previewIndex != nil { clearPreview() }
        let values = model.items.filter { $0.title != "OneBoard.Main" && model.isHidden($0) == hidden }
        for button in buttons where !values.contains(where: { $0.id == button.item?.id }) { button.removeFromSuperview() }
        buttons = values.map { item in
            let button = buttons.first(where: { $0.item?.id == item.id }) ?? OrganizerDragIcon()
            button.item = item
            button.model = model
            button.image = item.image
            button.toolTip = item.name
            button.setAccessibilityLabel(item.name)
            if button.superview == nil { addSubview(button) }
            return button
        }
        updateDeparture(model.panelDepartureID)
        needsLayout = true
        invalidateIntrinsicContentSize()
    }
    private func updateDeparture(_ id: CGWindowID?) {
        guard departingID != id else { return }
        clearPreview()
        departingID = id
        var x: CGFloat = 0
        for button in buttons {
            button.isHidden = button.item?.id == id
            guard !button.isHidden else { continue }
            let width = button.item?.displayWidth ?? 30
            OrganizerReorderPreview.move(button, to: CGRect(x: x, y: 0, width: width, height: 30))
            x += width + 4
        }
        invalidateIntrinsicContentSize()
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: max(0, buttons.filter { $0.item?.id != departingID }.reduce(0) { $0 + ($1.item?.displayWidth ?? 30) + 4 }), height: 30)
    }
    override func layout() {
        super.layout()
        guard previewIndex == nil else { return }
        var x: CGFloat = 0
        for button in buttons where button.item?.id != departingID {
            let width = button.item?.displayWidth ?? 30
            let target = NSRect(x: x, y: 0, width: width, height: 30)
            if button.frame != target {
                button.layer?.removeAnimation(forKey: "reorder")
                button.frame = target
            }
            x += width + 4
        }
    }
    private func payload(_ sender: NSDraggingInfo) -> String? {
        guard let source = sender.draggingSource as? OrganizerDragIcon,
              source.model === model else { return nil }
        return sender.draggingPasteboard.string(forType: Self.pasteboardType)
    }
    private func target(_ sender: NSDraggingInfo) -> OrganizerDragIcon? {
        let remaining = buttons.filter { $0 !== sender.draggingSource as? OrganizerDragIcon }
        guard let previewIndex, previewIndex < remaining.count else { return nil }
        return remaining[previewIndex]
    }
    private func clearPreview() {
        guard previewSource != nil || previewIndex != nil else { return }
        if let previewSource { previewSource.isHidden = previewSource.item?.id == departingID }
        previewSource = nil
        previewIndex = nil
        layout()
        needsDisplay = true
    }
    /// 隐藏区同样由源驱动，避免拖动源隐藏、窗口缩短后 destination 回调缺失。
    func updateSourcePosition(_ source: OrganizerDragIcon, at point: CGPoint) {
        if visibleRect.contains(point) { preview(source, at: point) }
        else { clearPreview() }
    }
    private func preview(_ sender: NSDraggingInfo) {
        guard let source = sender.draggingSource as? OrganizerDragIcon else { return }
        preview(source, at: convert(sender.draggingLocation, from: nil))
    }
    func preview(_ source: OrganizerDragIcon, at point: CGPoint) {
        // 用未动画的逻辑槽位命中，避免让位后的图标反复触发相反方向的重排。
        var x: CGFloat = 0
        var slot = buttons.count
        for (index, button) in buttons.enumerated() {
            let width = button.item?.displayWidth ?? 30
            if point.x < x + width + 2 { slot = index; break }
            x += width + 4
        }
        let remaining = buttons.filter { $0 !== source }
        let index = min(slot, remaining.count)
        guard previewSource !== source || previewIndex != index else { return }
        previewSource?.isHidden = false
        previewSource = source
        previewIndex = index
        source.isHidden = buttons.contains { $0 === source }
        let width = source.item?.displayWidth ?? 30
        let arrangement = OrganizerReorderPreview.frames(widths: remaining.map { $0.item?.displayWidth ?? 30 }, insertion: index, draggedWidth: width)
        let frames = zip(remaining, arrangement.items)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.2
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.25, 1)
            for (button, frame) in frames { OrganizerReorderPreview.move(button, to: frame) }
        }
        needsDisplay = true
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard payload(sender) != nil, model?.busy == false else { return [] }
        preview(sender)
        return .move
    }
    // 源位置负责离开清理，避免窗口缩短后的迟到退出回调覆盖让位。
    override func draggingExited(_ sender: NSDraggingInfo?) {}
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { payload(sender) != nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearPreview() }
        guard let value = payload(sender), let model else { return false }
        return model.receiveDrop([value], hidden: hiddenGroup, before: target(sender)?.item?.id)
    }
}

final class OrganizerDragIcon: NSImageView, NSDraggingSource {
    weak var model: MenuBarOrganizer?
    var item: OrganizedMenuItem?
    private var start: NSPoint?
    private var didDrag = false
    private var commandAtPress = false
    private var moved = false
    private var hovered = false
    private var pressed = false
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateHighlight() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateHighlight() }
    private func updateHighlight() {
        wantsLayer = true
        layer?.cornerRadius = 7
        let color = NSColor.labelColor.withAlphaComponent(pressed ? 0.12 : hovered ? 0.06 : 0).cgColor
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let animation = CABasicAnimation(keyPath: "backgroundColor")
            animation.fromValue = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
            animation.toValue = color
            animation.duration = 0.15
            layer?.add(animation, forKey: "highlight")
        }
        layer?.backgroundColor = color
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageScaling = .scaleProportionallyDown
        contentTintColor = .labelColor
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow; didDrag = false; moved = false; commandAtPress = event.modifierFlags.contains(.command); pressed = true; updateHighlight() }
    override func mouseDragged(with event: NSEvent) {
        if let start, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 { moved = true }
        guard commandAtPress, event.modifierFlags.contains(.command) else { return }
        if !didDrag { model?.traceDrag("panel drag id=\(item?.id ?? 0) configurable=\(item.map { model?.canConfigure($0) ?? false } ?? false)") }
        guard !didDrag, let start, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4,
              let model, let item, model.canConfigure(item), !model.busy else { return }
        didDrag = true
        pressed = false; hovered = false; updateHighlight()
        model.beginPanelDrag()
        let payload = NSPasteboardItem()
        payload.setString(model.dragPayload(item), forType: OrganizerDragRow.pasteboardType)
        let drag = makeDraggingItem(payload: payload)
        let session = beginDraggingSession(with: [drag], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false
    }
    func makeDraggingItem(payload: NSPasteboardWriting) -> NSDraggingItem {
        let drag = NSDraggingItem(pasteboardWriter: payload)
        // 点击区域包含留白；拖动位图必须等比缩放并保持原来的可见位置。
        let size = image?.size ?? .zero
        let scale = size.width > 0 && size.height > 0 ? min(1, min(bounds.width / size.width, bounds.height / size.height)) : 1
        let frame = CGRect(x: bounds.midX - size.width * scale / 2, y: bounds.midY - size.height * scale / 2,
                           width: size.width * scale, height: size.height * scale)
        drag.setDraggingFrame(frame, contents: image)
        return drag
    }
    override func mouseUp(with event: NSEvent) {
        defer { start = nil; pressed = false; updateHighlight() }
        if !didDrag, !moved, !commandAtPress, let item, bounds.contains(convert(event.locationInWindow, from: nil)) { model?.activate(item, right: false) }
    }
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) { if let item { model?.activate(item, right: true) } }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .move }
    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        guard let model, let item else { return }
        model.updatePanelDrag(item, at: screenPoint)
        if let row = superview as? OrganizerDragRow, let window = row.window {
            row.update(model: model, hidden: row.hiddenGroup)
            let point = row.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            row.updateSourcePosition(self, at: point)
        }
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // Escape 会在鼠标仍按下时结束会话，此时不能把取消当作原生菜单栏投放。
        if operation.isEmpty, NSEvent.pressedMouseButtons & 1 == 0, let item {
            model?.finishDragOnMenuBar(item, at: screenPoint)
        }
        model?.endPanelDrag()
        if let row = superview as? OrganizerDragRow, let model { row.update(model: model, hidden: row.hiddenGroup) }
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        guard let item else { return false }
        model?.activate(item, right: false)
        return true
    }
}

/// 原生视图让位与落点共用逻辑几何；widths 不包含正在拖动的项目。
enum OrganizerReorderPreview {
    /// 最终几何立即生效，绘制位置从当前 presentation 接续；反向拖动不排队等旧动画。
    @MainActor static func move(_ view: NSView, to frame: CGRect) {
        guard view.frame != frame else { return }
        view.wantsLayer = true
        let position = view.layer?.presentation()?.position ?? view.layer?.position
        view.frame = frame
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer = view.layer, let position else { return }
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = position
        animation.toValue = layer.position
        animation.duration = 0.2
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
        layer.add(animation, forKey: "reorder")
    }

    static func frames(widths: [CGFloat], insertion: Int, draggedWidth: CGFloat) -> (items: [CGRect], placeholder: CGRect) {
        var x: CGFloat = 0
        var frames: [CGRect] = []
        var placeholder = CGRect.zero
        for index in 0...widths.count {
            if index == min(max(0, insertion), widths.count) {
                placeholder = CGRect(x: x, y: 1, width: draggedWidth, height: 28)
                x += draggedWidth + 4
            }
            if index < widths.count {
                frames.append(CGRect(x: x, y: 0, width: widths[index], height: 30))
                x += widths[index] + 4
            }
        }
        return (frames, placeholder)
    }
}
