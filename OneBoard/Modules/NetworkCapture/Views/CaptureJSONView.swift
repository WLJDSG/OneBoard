import AppKit
import SwiftUI

/// Native row reuse keeps JSON scrolling proportional to the viewport, not the body size.
struct CaptureJSONView: View {
    let source: String
    var onEnlarge: (() -> Void)? = nil
    @State private var document: FoldableJSONDocument?
    @State private var collapsed: Set<Int> = []
    @State private var foldable: Set<Int> = []
    @State private var contentWidth: CGFloat = 640
    @State private var documentID = UUID()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { collapsed = [] } label: { Label("展开", systemImage: "arrow.up.left.and.arrow.down.right") }
                    .disabled(collapsed.isEmpty)
                Button { collapsed = foldable } label: { Label("折叠", systemImage: "arrow.down.right.and.arrow.up.left") }
                    .disabled(document == nil || collapsed == foldable)
                Spacer()
                Text(document.map { "\($0.lines.count) 行" } ?? "JSON").foregroundStyle(.secondary)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(source, forType: .string)
                } label: { Label("复制 JSON", systemImage: "doc.on.doc") }
                if let onEnlarge {
                    Button(action: onEnlarge) { Label("放大阅读", systemImage: "arrow.up.left.and.arrow.down.right") }
                }
            }.font(.system(size: 11)).buttonStyle(SettingsActionStyle()).padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            if let document {
                CaptureJSONTable(document: document, documentID: documentID, collapsed: collapsed, contentWidth: contentWidth) { id in
                    if !collapsed.insert(id).inserted { collapsed.remove(id) }
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.task(id: source) {
            document = nil; collapsed = []
            let source = source
            let result = await Task.detached(priority: .userInitiated) {
                let document = FoldableJSONDocument(formattedText: source)
                // A conservative width avoids measuring every glyph on the main thread.
                let width = CGFloat(document.lines.map { $0.text.utf16.count }.max() ?? 0) * 13 + 80
                return (document, document.foldableIDs, max(640, width))
            }.value
            guard !Task.isCancelled else { return }
            foldable = result.1; contentWidth = result.2; documentID = UUID(); document = result.0
        }
    }
}

struct CaptureJSONTable: NSViewRepresentable {
    let document: FoldableJSONDocument
    let documentID: UUID
    let collapsed: Set<Int>
    let contentWidth: CGFloat
    let toggle: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true; scroll.drawsBackground = false
        let table = NSTableView()
        table.headerView = nil; table.rowHeight = 26
        table.intercellSpacing = NSSize(width: 4, height: 0)
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.selectionHighlightStyle = .none
        for (name, width) in [("number", CGFloat(56)), ("fold", CGFloat(28)), ("body", contentWidth)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(name))
            column.width = width; column.minWidth = width
            table.addTableColumn(column)
        }
        table.delegate = context.coordinator; table.dataSource = context.coordinator
        scroll.documentView = table
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let coordinator = context.coordinator
        coordinator.toggle = toggle
        // The wrapper is recreated only for a changed body or fold state.
        guard coordinator.documentID != documentID || coordinator.collapsed != collapsed else { return }
        coordinator.documentID = documentID; coordinator.document = document; coordinator.collapsed = collapsed; coordinator.contentWidth = contentWidth
        coordinator.lines = document.visibleLines(collapsed: collapsed)
        table.tableColumns.last?.width = contentWidth
        table.reloadData()
    }
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var document: FoldableJSONDocument?
        var documentID: UUID?
        var lines: [FoldableJSONDocument.Line] = []
        var collapsed: Set<Int> = []
        var contentWidth: CGFloat = 0
        var toggle: ((Int) -> Void)?
        func numberOfRows(in tableView: NSTableView) -> Int { lines.count }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let column = tableColumn, let document, lines.indices.contains(row) else { return nil }
            let line = lines[row]
            if column.identifier.rawValue == "fold" {
                let button = (tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSButton) ?? NSButton()
                button.identifier = column.identifier; button.isBordered = false
                button.image = NSImage(systemSymbolName: collapsed.contains(line.id) ? "chevron.right" : "chevron.down", accessibilityDescription: collapsed.contains(line.id) ? "展开" : "折叠")
                button.isHidden = line.closingLine == nil
                button.tag = line.id; button.target = self; button.action = #selector(toggleLine(_:))
                return button
            }
            let field = (tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTextField) ?? NSTextField(labelWithString: "")
            field.identifier = column.identifier
            field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            field.maximumNumberOfLines = 1; field.lineBreakMode = .byClipping
            field.isSelectable = column.identifier.rawValue == "body"
            field.textColor = field.isSelectable ? .labelColor : .secondaryLabelColor
            field.alignment = field.isSelectable ? .left : .right
            field.stringValue = field.isSelectable ? document.displayText(for: line, collapsed: collapsed) : String(line.id + 1)
            return field
        }
        @objc private func toggleLine(_ sender: NSButton) { toggle?(sender.tag) }
    }
}

@MainActor
final class CaptureJSONWindowController {
    static let shared = CaptureJSONWindowController()
    private var window: NSWindow?
    func open(source: String) {
        let window = self.window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720),
                                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                             backing: .buffered, defer: false)
        if self.window == nil { window.center() }
        window.isReleasedWhenClosed = false
        window.title = "JSON · 放大阅读"
        window.contentView = NSHostingView(rootView: CaptureJSONView(source: source).frame(minWidth: 600, minHeight: 400))
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }
}
