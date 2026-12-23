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
            }.font(.system(size: 11)).buttonStyle(PluginActionStyle()).padding(.horizontal, 12).padding(.vertical, 8)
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

    func makeNSView(context: Context) -> CaptureJSONViewport { CaptureJSONViewport() }
    func updateNSView(_ view: CaptureJSONViewport, context: Context) {
        view.toggle = toggle
        view.update(document: document, id: documentID, collapsed: collapsed, width: contentWidth)
    }
}

/// Cell-based drawing exposes values to accessibility without constructing offscreen NSViews.
final class CaptureJSONViewport: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = JSONTable()
    private var document: FoldableJSONDocument?
    private var documentID: UUID?
    private var collapsed: Set<Int> = []
    private var lines: [FoldableJSONDocument.Line] = []
    var toggle: ((Int) -> Void)?

    init() {
        super.init(frame: .zero)
        hasVerticalScroller = true; hasHorizontalScroller = true; autohidesScrollers = true
        drawsBackground = true; backgroundColor = .textBackgroundColor
        table.headerView = nil; table.rowHeight = 26
        table.intercellSpacing = NSSize(width: 4, height: 0)
        table.backgroundColor = .textBackgroundColor
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.selectionHighlightStyle = .none
        for (name, width) in [("number", CGFloat(56)), ("fold", CGFloat(28)), ("body", CGFloat(640))] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(name))
            column.width = width; column.minWidth = width
            let cell = NSTextFieldCell(textCell: "")
            cell.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            cell.isEditable = false; cell.isSelectable = name == "body"
            cell.lineBreakMode = .byClipping
            cell.textColor = name == "body" ? .labelColor : .secondaryLabelColor
            cell.alignment = name == "number" ? .right : .left
            column.dataCell = cell
            table.addTableColumn(column)
        }
        table.dataSource = self; table.delegate = self
        table.fold = { [weak self] row in
            guard let self, self.lines.indices.contains(row), self.lines[row].closingLine != nil else { return }
            self.toggle?(self.lines[row].id)
        }
        documentView = table
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(document: FoldableJSONDocument, id: UUID, collapsed: Set<Int>, width: CGFloat) {
        guard documentID != id || self.collapsed != collapsed else { return }
        let changed = documentID != id
        self.document = document; documentID = id; self.collapsed = collapsed
        lines = document.visibleLines(collapsed: collapsed)
        table.tableColumns.last?.width = width
        table.reloadData()
        if changed { contentView.scroll(to: .zero); reflectScrolledClipView(contentView) }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { lines.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard lines.indices.contains(row), let document else { return nil }
        let line = lines[row]
        switch tableColumn?.identifier.rawValue {
        case "number": return String(line.id + 1)
        case "fold": return line.closingLine == nil ? "" : collapsed.contains(line.id) ? "▸" : "▾"
        default: return document.displayText(for: line, collapsed: collapsed)
        }
    }
    private final class JSONTable: NSTableView {
        var fold: ((Int) -> Void)?
        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if column(at: point) == 1, row(at: point) >= 0 { fold?(row(at: point)) }
            else { super.mouseDown(with: event) }
        }
    }
}

@MainActor
final class CaptureJSONWindowController {
    static let shared = CaptureJSONWindowController()
    private var window: NSWindow?
    func open(source: String) {
        let isNew = self.window == nil
        let window = self.window ?? PluginManagedWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720),
                                                        styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                                        backing: .buffered, defer: false)
        if isNew {
            window.center()
            PluginAuxiliaryWindowFocus.registerWindow(window, role: .persistent, windowID: "CaptureJSONWindow")
        }
        window.isReleasedWhenClosed = false
        window.title = "JSON · 放大阅读"
        window.contentView = NSHostingView(rootView: CaptureJSONView(source: source).frame(minWidth: 600, minHeight: 400))
        self.window = window
        PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
    }
}
