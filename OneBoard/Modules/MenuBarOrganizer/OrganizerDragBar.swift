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
    private var insertion: CGRect?
    private weak var previewSource: OrganizerDragIcon?
    private var previewIndex: Int?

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
        needsLayout = true
        invalidateIntrinsicContentSize()
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: max(80, buttons.reduce(0) { $0 + ($1.item?.displayWidth ?? 30) + 4 }), height: 30)
    }
    override func layout() {
        super.layout()
        guard previewIndex == nil else { return }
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
        let remaining = buttons.filter { $0 !== sender.draggingSource as? OrganizerDragIcon }
        guard let previewIndex, previewIndex < remaining.count else { return nil }
        return remaining[previewIndex]
    }
    private func clearPreview() {
        previewSource?.isHidden = false
        previewSource = nil
        previewIndex = nil
        insertion = nil
        layout()
        needsDisplay = true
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
        insertion = arrangement.placeholder
        let frames = zip(remaining, arrangement.items)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.28
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.25, 1)
            for (button, frame) in frames { button.animator().frame = frame }
        }
        needsDisplay = true
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard payload(sender) != nil, model?.busy == false else { return [] }
        preview(sender)
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { clearPreview() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { payload(sender) != nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearPreview() }
        guard let value = payload(sender), let model else { return false }
        return model.receiveDrop([value], hidden: hiddenGroup, before: target(sender)?.item?.id)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let insertion {
            NSColor.controlAccentColor.setStroke()
            let path = NSBezierPath(roundedRect: insertion.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            path.lineWidth = 1
            path.setLineDash([3, 3], count: 2, phase: 0)
            path.stroke()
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
    private var insertion: CGRect?
    private var previews: [CGWindowID: NSImageView] = [:]
    private let backdrop = NSVisualEffectView()
    private let outline = CAShapeLayer()
    private let snapshot: [OrganizedMenuItem]
    init(model: MenuBarOrganizer) {
        self.model = model
        snapshot = model.items.filter { !model.isHidden($0) }
        super.init(frame: .zero)
        backdrop.material = .menu
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.isHidden = true
        addSubview(backdrop)
        wantsLayer = true
        outline.fillColor = NSColor.clear.cgColor
        outline.strokeColor = NSColor.controlAccentColor.cgColor
        outline.lineWidth = 1.5
        outline.lineDashPattern = [4, 3]
        outline.zPosition = 10
        layer?.addSublayer(outline)
        for item in snapshot {
            let view = NSImageView()
            view.image = item.image ?? MenuBarOrganizerSystem.statusImage(item)
            view.imageScaling = .scaleProportionallyDown
            view.contentTintColor = .labelColor
            backdrop.addSubview(view)
            previews[item.id] = view
        }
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
        let target = snapshot.first { $0.id != source.item?.id && $0.frame.midX > point.x }
        let width = source.item?.frame.width ?? 24
        let boundary = target?.frame.minX ?? snapshot.last?.frame.maxX ?? point.x
        // 菜单栏右侧固定；落点左侧让位，预览保持与原生最终布局相同的右侧锚点。
        let left = min(snapshot.first?.frame.minX ?? boundary, boundary) - width
        let right = max(snapshot.last?.frame.maxX ?? boundary, boundary)
        backdrop.frame = CGRect(x: left - window.frame.minX, y: 0, width: right - left, height: bounds.height)
        backdrop.isHidden = !snapshot.allSatisfy { previews[$0.id]?.image != nil }
        if insertion == nil {
            for item in snapshot {
                previews[item.id]?.frame = CGRect(x: item.frame.minX - left, y: 0, width: item.frame.width, height: bounds.height)
            }
        }
        let next = CGRect(x: boundary - width - window.frame.minX, y: 3, width: width, height: max(12, bounds.height - 6))
        if insertion != next {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.28
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.25, 1)
                for item in snapshot {
                    let x = item.frame.minX - (item.frame.minX < boundary ? width : 0) - left
                    previews[item.id]?.animator().frame = CGRect(x: x, y: 0, width: item.frame.width, height: bounds.height)
                }
            }
        }
        insertion = next
        outline.path = CGPath(roundedRect: next.insetBy(dx: 1, dy: 1), cornerWidth: 5, cornerHeight: 5, transform: nil)
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        insertion = nil
        backdrop.isHidden = true
        outline.path = nil
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { source(sender) != nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let item = source(sender)?.item, let model, let window else { return false }
        model.finishDragOnMenuBar(item, at: window.convertPoint(toScreen: sender.draggingLocation))
        return true
    }
}

/// 原生视图动画与落点虚线共用逻辑几何；widths 不包含正在拖动的项目。
enum OrganizerReorderPreview {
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
