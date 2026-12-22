import AppKit
import SwiftUI
#if !FINDER_PLUGIN
import OneBoardCore
#endif

enum SettingsReorder {
    static func moving<ID: Equatable>(_ source: ID, relativeTo target: ID, after: Bool, in ids: [ID]) -> [ID] {
        guard source != target, ids.contains(source), ids.contains(target) else { return ids }
        var result = ids.filter { $0 != source }
        let index = result.firstIndex(of: target)!
        result.insert(source, at: index + (after ? 1 : 0))
        return result
    }
}

/// 只在投放成功时持久化。原生拖拽会话结束回调覆盖 Esc、窗口外松手和取消。
struct SettingsReorderList<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let title: (Item) -> String
    private let onCommit: (Item.ID, [Item.ID]) -> Void
    private var canMove: (Item) -> Bool = { _ in true }
    var showsSeparators = false
    var rowSpacing: CGFloat?
    private let embedsHandle: Bool
    private let rowContent: (Item, AnyView) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draggedID: Item.ID?
    @State private var previewIDs: [Item.ID] = []

    init(
        items: [Item],
        title: @escaping (Item) -> String,
        onCommit: @escaping ([Item.ID]) -> Void,
        showsSeparators: Bool = false,
        @ViewBuilder content: @escaping (Item) -> Content
    ) {
        self.items = items
        self.title = title
        self.onCommit = { _, ids in onCommit(ids) }
        self.showsSeparators = showsSeparators
        self.embedsHandle = false
        self.rowContent = { item, _ in content(item) }
    }

    init(
        items: [Item],
        title: @escaping (Item) -> String,
        onCommit: @escaping ([Item.ID]) -> Void,
        showsSeparators: Bool = false,
        rowSpacing: CGFloat? = nil,
        @ViewBuilder content: @escaping (Item, AnyView) -> Content
    ) {
        self.items = items
        self.title = title
        self.onCommit = { _, ids in onCommit(ids) }
        self.showsSeparators = showsSeparators
        self.rowSpacing = rowSpacing
        self.embedsHandle = true
        self.rowContent = content
    }

    init(
        items: [Item],
        title: @escaping (Item) -> String,
        canMove: @escaping (Item) -> Bool = { _ in true },
        onMove: @escaping (Item.ID, Item.ID) -> Void,
        @ViewBuilder content: @escaping (Item, AnyView) -> Content
    ) {
        self.items = items
        self.title = title
        self.canMove = canMove
        self.embedsHandle = true
        self.rowSpacing = 0
        self.rowContent = content
        self.onCommit = { source, ids in
            guard let index = ids.firstIndex(of: source), items.indices.contains(index),
                  items[index].id != source, canMove(items[index]) else { return }
            onMove(source, items[index].id)
        }
    }

    private var ordered: [Item] {
        guard draggedID != nil else { return items }
        return previewIDs.compactMap { id in items.first { $0.id == id } }
    }

    var body: some View {
        VStack(spacing: rowSpacing ?? (embedsHandle ? 12 : 16)) {
            ForEach(ordered) { item in
                if showsSeparators, item.id != ordered.first?.id {
                    Divider().padding(.vertical, 8)
                }
                rowView(for: item)
                .opacity(draggedID == item.id ? 0.08 : 1)
                .overlay {
                    if draggedID == item.id {
                        RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                            .strokeBorder(SettingsPalette.accent.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                            .background(SettingsPalette.accent.opacity(0.035), in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
                            .overlay(Text(L10n.tr("放在这里")).font(.callout).foregroundStyle(SettingsPalette.accent))
                            .allowsHitTesting(false)
                    }
                }
                .onDrop(of: [SettingsReorderHandle.pasteboardType.rawValue], delegate: SettingsReorderDrop(
                    target: item.id, draggedID: $draggedID, previewIDs: $previewIDs,
                    animate: !reduceMotion, movable: canMove(item), onCommit: onCommit))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: previewIDs)
        .onChange(of: items.map(\.id)) { _, _ in draggedID = nil; previewIDs = [] }
        .onDisappear { draggedID = nil; previewIDs = [] }
    }

    @ViewBuilder
    private func rowView(for item: Item) -> some View {
        let handle = SettingsReorderHandle(
            title: title(item),
            id: String(describing: item.id),
            subtle: embedsHandle,
            onBegin: {
                previewIDs = items.map(\.id)
                draggedID = item.id
            },
            onEnd: {
                draggedID = nil
                previewIDs = []
            }
        )
        .frame(width: embedsHandle ? 18 : 24, height: embedsHandle ? 28 : 38)
        .help(L10n.tr("拖拽调整顺序，也可右键上移或下移"))
        .contextMenu {
            Button(L10n.tr("上移")) { step(item.id, direction: -1) }.disabled(items.first?.id == item.id)
            Button(L10n.tr("下移")) { step(item.id, direction: 1) }.disabled(items.last?.id == item.id)
        }

        if embedsHandle {
            rowContent(item, AnyView(handle))
        } else {
            HStack(alignment: .top, spacing: 8) {
                handle
                rowContent(item, AnyView(EmptyView()))
            }
        }
    }

    private func step(_ id: Item.ID, direction: Int) {
        let ids = items.map(\.id)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + direction) else { return }
        onCommit(id, SettingsReorder.moving(id, relativeTo: ids[index + direction], after: direction > 0, in: ids))
    }
}

private struct SettingsReorderDrop<ID: Hashable>: DropDelegate {
    let target: ID
    @Binding var draggedID: ID?
    @Binding var previewIDs: [ID]
    let animate: Bool
    let movable: Bool
    let onCommit: (ID, [ID]) -> Void

    func validateDrop(info: DropInfo) -> Bool { movable && draggedID != nil }
    func dropEntered(info: DropInfo) {
        guard movable, let source = draggedID, let from = previewIDs.firstIndex(of: source),
              let to = previewIDs.firstIndex(of: target), source != target else { return }
        let updated = SettingsReorder.moving(source, relativeTo: target, after: from < to, in: previewIDs)
        withAnimation(animate ? .spring(response: 0.28, dampingFraction: 0.86) : nil) { previewIDs = updated }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        guard movable, let dragged = draggedID else { return false }
        onCommit(dragged, previewIDs)
        draggedID = nil
        previewIDs = []
        return true
    }
}

private struct SettingsReorderHandle: NSViewRepresentable {
    static let pasteboardType = NSPasteboard.PasteboardType.string
    let title: String
    let id: String
    let subtle: Bool
    let onBegin: () -> Void
    let onEnd: () -> Void

    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {
        view.title = title; view.itemID = id; view.subtle = subtle; view.onBegin = onBegin; view.onEnd = onEnd
        view.setAccessibilityLabel("拖拽排序：" + title)
        view.needsDisplay = true
    }

    final class HandleView: NSView, NSDraggingSource {
        var title = ""
        var itemID = ""
        var subtle = false
        var onBegin: () -> Void = {}
        var onEnd: () -> Void = {}
        private var dragging = false
        private var isHovered = false
        private var trackingArea: NSTrackingArea?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            isHovered = true
            needsDisplay = true
        }

        override func mouseExited(with event: NSEvent) {
            isHovered = false
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            let config = NSImage.SymbolConfiguration(pointSize: subtle ? 11 : 13, weight: .medium)
            guard let symbol = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { return }
            let tintColor: NSColor = isHovered ? .secondaryLabelColor : (subtle ? .tertiaryLabelColor : .secondaryLabelColor)
            let tinted = NSImage(size: symbol.size, flipped: false) { rect in
                symbol.draw(in: rect)
                tintColor.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            let origin = NSPoint(
                x: (bounds.width - symbol.size.width) * 0.5,
                y: (bounds.height - symbol.size.height) * 0.5
            )
            tinted.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDragged(with event: NSEvent) {
            guard !dragging else { return }
            dragging = true
            let pasteboard = NSPasteboardItem()
            pasteboard.setString(itemID, forType: SettingsReorderHandle.pasteboardType)
            let item = NSDraggingItem(pasteboardWriter: pasteboard)
            let image = NSImage(size: NSSize(width: 240, height: 42), flipped: false) { rect in
                NSColor.windowBackgroundColor.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
                (self.title as NSString).draw(in: rect.insetBy(dx: 14, dy: 12), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor
                ])
                return true
            }
            item.setDraggingFrame(NSRect(origin: convert(event.locationInWindow, from: nil), size: image.size), contents: image)
            onBegin()
            beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .withinApplication ? .move : [] }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging = false
            onEnd()
        }
    }
}
