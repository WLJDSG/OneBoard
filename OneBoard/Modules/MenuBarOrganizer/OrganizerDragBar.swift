import AppKit
import SwiftUI

/// 原生拖放贯穿按下、拖动和投放，不让 SwiftUI 更新替换正在拖动的视图。
struct OrganizerDragBar: NSViewRepresentable {
    @ObservedObject var model: MenuBarOrganizer
    let hidden: Bool

    func makeNSView(context: Context) -> OrganizerDragRow { OrganizerDragRow() }
    func updateNSView(_ view: OrganizerDragRow, context: Context) { view.update(model: model, hidden: hidden) }
}

final class OrganizerDragRow: NSView {
    static let pasteboardType = NSPasteboard.PasteboardType("com.oneboard.menu-item")
    weak var model: MenuBarOrganizer?
    var hiddenGroup = false
    private var buttons: [OrganizerDragIcon] = []
    private var insertion: CGFloat?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([Self.pasteboardType])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    func update(model: MenuBarOrganizer, hidden: Bool) {
        self.model = model
        self.hiddenGroup = hidden
        guard !model.dragging else { return }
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
        needsLayout = true
        invalidateIntrinsicContentSize()
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: max(80, buttons.reduce(0) { $0 + ($1.item?.displayWidth ?? 30) + 4 }), height: 30)
    }
    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for button in buttons {
            let width = button.item?.displayWidth ?? 30
            button.frame = NSRect(x: x, y: 0, width: width, height: 30)
            x += width + 4
        }
    }
    private func payload(_ sender: NSDraggingInfo) -> String? {
        guard let source = sender.draggingSource as? OrganizerDragIcon,
              source.model === model else { return nil }
        return sender.draggingPasteboard.string(forType: Self.pasteboardType)
    }
    private func target(_ sender: NSDraggingInfo) -> OrganizerDragIcon? {
        let point = convert(sender.draggingLocation, from: nil)
        return buttons.first { $0.frame.midX > point.x && $0 !== sender.draggingSource as? OrganizerDragIcon }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard payload(sender) != nil, model?.busy == false else { return [] }
        insertion = target(sender)?.frame.minX ?? intrinsicContentSize.width - 3
        needsDisplay = true
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { insertion = nil; needsDisplay = true }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { payload(sender) != nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { insertion = nil; needsDisplay = true }
        guard let value = payload(sender), let model else { return false }
        return model.receiveDrop([value], hidden: hiddenGroup, before: target(sender)?.item?.id)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let insertion {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: insertion, y: 3, width: 2, height: 28), xRadius: 1, yRadius: 1).fill()
        }
    }
}

final class OrganizerDragIcon: NSImageView, NSDraggingSource {
    weak var model: MenuBarOrganizer?
    var item: OrganizedMenuItem?
    private var start: NSPoint?
    private var didDrag = false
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
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow; didDrag = false; pressed = true; updateHighlight() }
    override func mouseDragged(with event: NSEvent) {
        if !didDrag { model?.traceDrag("panel drag id=\(item?.id ?? 0) configurable=\(item.map { model?.canConfigure($0) ?? false } ?? false)") }
        guard !didDrag, let start, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4,
              let model, let item, model.canConfigure(item), !model.busy else { return }
        didDrag = true
        pressed = false; hovered = false; updateHighlight()
        model.beginPanelDrag()
        let payload = NSPasteboardItem()
        payload.setString(model.dragPayload(item), forType: OrganizerDragRow.pasteboardType)
        let drag = NSDraggingItem(pasteboardWriter: payload)
        drag.setDraggingFrame(bounds, contents: image)
        let session = beginDraggingSession(with: [drag], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false
    }
    override func mouseUp(with event: NSEvent) {
        defer { start = nil; pressed = false; updateHighlight() }
        if !didDrag, let item, bounds.contains(convert(event.locationInWindow, from: nil)) { model?.activate(item, right: false) }
    }
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) { if let item { model?.activate(item, right: true) } }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .move }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        model?.endPanelDrag()
        if operation.isEmpty, let item { model?.finishDragOnMenuBar(item, at: screenPoint) }
        if let row = superview as? OrganizerDragRow, let model { row.update(model: model, hidden: row.hiddenGroup) }
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        guard let item else { return false }
        model?.activate(item, right: false)
        return true
    }
}

/// 仅本应用拖出图标时存在的透明投放层，提供系统菜单栏的真实插入位置反馈。
final class OrganizerMenuDropTarget: NSView {
    weak var model: MenuBarOrganizer?
    private var insertion: CGFloat?
    init(model: MenuBarOrganizer) {
        self.model = model
        super.init(frame: .zero)
        registerForDraggedTypes([OrganizerDragRow.pasteboardType])
    }
    required init?(coder: NSCoder) { fatalError() }
    private func source(_ sender: NSDraggingInfo) -> OrganizerDragIcon? {
        guard let source = sender.draggingSource as? OrganizerDragIcon, source.model === model else { return nil }
        return source
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let source = source(sender), let model, !model.busy, let window else { return [] }
        let point = window.convertPoint(toScreen: sender.draggingLocation)
        let target = model.items.first { !model.isHidden($0) && $0.id != source.item?.id && $0.frame.midX > point.x }
        insertion = (target?.frame.minX ?? point.x) - window.frame.minX
        needsDisplay = true
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { insertion = nil; needsDisplay = true }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { source(sender) != nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let item = source(sender)?.item, let model, let window else { return false }
        model.finishDragOnMenuBar(item, at: window.convertPoint(toScreen: sender.draggingLocation))
        return true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let insertion else { return }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: insertion, y: 6, width: 3, height: max(12, bounds.height - 12)), xRadius: 1.5, yRadius: 1.5).fill()
    }
}
