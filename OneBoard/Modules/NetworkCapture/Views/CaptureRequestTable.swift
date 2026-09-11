import AppKit
import SwiftUI

/// Cell-based drawing lets accessibility inspect offscreen requests without constructing
/// a SwiftUI hosting view for every field, or tearing those views down on selection.
struct CaptureRequestTable: NSViewRepresentable {
    let flows: [CaptureFlow]
    let selectedIDs: Set<String>
    let favoriteIDs: Set<String>
    @Binding var sortOrder: [KeyPathComparator<CaptureFlow>]
    let select: (Set<String>) -> Void
    let contextActions: (Set<String>) -> [MenuEntry]

    struct MenuEntry {
        var title: String?
        var enabled = true
        var action: (() -> Void)?
        static var separator: Self { Self() }
    }

    private static let columns: [(String, String, CGFloat, CGFloat)] = [
        ("method", "方法", 58, 58), ("status", "状态", 62, 62),
        ("path", "路径", 340, 160), ("host", "域名", 180, 110),
        ("duration", "耗时", 72, 72), ("responseBytes", "大小", 66, 66)
    ]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true; scroll.drawsBackground = false
        let table = RequestTable()
        table.wantsLayer = true
        table.style = .inset; table.rowHeight = 24
        table.intercellSpacing = NSSize(width: 10, height: 0)
        table.backgroundColor = .controlBackgroundColor; table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true; table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle
        for (key, title, width, minimum) in Self.columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            column.title = L10n.tr(title); column.width = width; column.minWidth = minimum
            column.headerCell.textColor = .labelColor
            column.headerCell.font = .systemFont(ofSize: 12)
            column.resizingMask = ["path", "host"].contains(key) ? [.autoresizingMask, .userResizingMask] : []
            if !["path", "host"].contains(key) { column.maxWidth = width }
            column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
            let cell = RequestCell(textCell: "")
            cell.isEditable = false; cell.isSelectable = false
            cell.lineBreakMode = key == "path" ? .byTruncatingMiddle : .byTruncatingTail
            cell.font = key == "method" ? .monospacedSystemFont(ofSize: 11, weight: .semibold) : .systemFont(ofSize: 12)
            cell.alignment = ["duration", "responseBytes"].contains(key) ? .right : .left
            column.dataCell = cell
            table.addTableColumn(column)
        }
        table.delegate = context.coordinator; table.dataSource = context.coordinator
        table.actions = { [weak coordinator = context.coordinator] ids in coordinator?.menu(for: ids) }
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? RequestTable else { return }
        context.coordinator.update(self, table: table)
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private var parent: CaptureRequestTable?
        private var rows: [[String: String]] = []
        private var updating = false
        private var menuEntries: [MenuEntry] = []
        private struct IconKey: Hashable {
            let symbol: String
            let color: NSColor
            let appearance: NSAppearance.Name
        }
        private var icons: [IconKey: NSImage] = [:]

        private func icon(_ symbol: String, color: NSColor, table: NSTableView) -> NSImage? {
            let key = IconKey(symbol: symbol, color: color, appearance: table.effectiveAppearance.name)
            if let cached = icons[key] { return cached }
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [color]))
            icons[key] = image
            return image
        }

        func update(_ value: CaptureRequestTable, table: RequestTable) {
            let changed = parent?.flows != value.flows || parent?.favoriteIDs != value.favoriteIDs
            parent = value
            updating = true
            defer { updating = false }
            if changed {
                rows = value.flows.map { flow in
                    ["method": flow.method, "status": flow.completed == false ? "等待" : flow.status == 0 ? "失败" : String(flow.status),
                     "path": flow.path.isEmpty ? "/" : flow.path, "host": flow.host,
                     "duration": flow.completed == false ? "—" : "\(Int(flow.duration)) ms",
                     "responseBytes": ByteCountFormatter.string(fromByteCount: Int64(flow.responseBytes), countStyle: .file)]
                }
                table.ids = value.flows.map(\.id)
                table.reloadData()
            }
            let selected = IndexSet(value.flows.indices.filter { value.selectedIDs.contains(value.flows[$0].id) })
            if table.selectedRowIndexes != selected { table.selectRowIndexes(selected, byExtendingSelection: false) }
            let descriptors = value.sortOrder.compactMap { comparator -> NSSortDescriptor? in
                let key: String
                switch comparator.keyPath {
                case \CaptureFlow.method: key = "method"
                case \CaptureFlow.status: key = "status"
                case \CaptureFlow.path: key = "path"
                case \CaptureFlow.host: key = "host"
                case \CaptureFlow.duration: key = "duration"
                case \CaptureFlow.responseBytes: key = "responseBytes"
                default: return nil
                }
                return NSSortDescriptor(key: key, ascending: comparator.order == .forward)
            }
            if table.sortDescriptors != descriptors { table.sortDescriptors = descriptors }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
        func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
            guard rows.indices.contains(row), let key = tableColumn?.identifier.rawValue else { return nil }
            return rows[row][key]
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? RequestTable else { return }
            parent?.select(Set(table.selectedRowIndexes.compactMap { table.ids.indices.contains($0) ? table.ids[$0] : nil }))
        }
        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !updating else { return }
            parent?.sortOrder = tableView.sortDescriptors.compactMap { descriptor in
                let order: SortOrder = descriptor.ascending ? .forward : .reverse
                switch descriptor.key {
                case "method": return KeyPathComparator(\CaptureFlow.method, order: order)
                case "status": return KeyPathComparator(\CaptureFlow.status, order: order)
                case "path": return KeyPathComparator(\CaptureFlow.path, order: order)
                case "host": return KeyPathComparator(\CaptureFlow.host, order: order)
                case "duration": return KeyPathComparator(\CaptureFlow.duration, order: order)
                case "responseBytes": return KeyPathComparator(\CaptureFlow.responseBytes, order: order)
                default: return nil
                }
            }
        }
        func tableView(_ tableView: NSTableView, willDisplayCell cell: Any, for tableColumn: NSTableColumn?, row: Int) {
            guard let cell = cell as? RequestCell, let parent, parent.flows.indices.contains(row) else { return }
            let flow = parent.flows[row], key = tableColumn?.identifier.rawValue
            let selected = tableView.selectedRowIndexes.contains(row)
            let failed = !flow.error.isEmpty || flow.completed != false && (flow.status == 0 || flow.status >= 400)
            cell.textColor = selected ? .selectedControlTextColor : ["host", "duration", "responseBytes"].contains(key ?? "") ? .secondaryLabelColor : .labelColor
            cell.icon = nil
            if key == "method", flow.method == "GET", !selected { cell.textColor = NSColor(SettingsPalette.accent) }
            if key == "status" {
                let color: NSColor = selected ? .selectedControlTextColor : failed ? .systemOrange : flow.completed == false ? .secondaryLabelColor : NSColor(SettingsPalette.accent)
                cell.textColor = color
                cell.icon = icon(flow.completed == false ? "clock" : failed ? "exclamationmark.circle" : "checkmark.circle",
                                 color: color, table: tableView)
            } else if key == "path", parent.favoriteIDs.contains(flow.id) {
                cell.icon = icon("star.fill", color: .systemOrange, table: tableView)
            }
        }
        func tableView(_ tableView: NSTableView, toolTipFor cell: NSCell, rect: NSRectPointer,
                       tableColumn: NSTableColumn?, row: Int, mouseLocation: NSPoint) -> String {
            guard let parent, parent.flows.indices.contains(row) else { return "" }
            switch tableColumn?.identifier.rawValue {
            case "path": return parent.flows[row].url
            case "host": return parent.flows[row].host
            default: return ""
            }
        }
        func menu(for ids: Set<String>) -> NSMenu? {
            menuEntries = parent?.contextActions(ids) ?? []
            guard !menuEntries.isEmpty else { return nil }
            let menu = NSMenu(); menu.autoenablesItems = false
            for (index, entry) in menuEntries.enumerated() {
                guard let title = entry.title else { menu.addItem(.separator()); continue }
                let item = NSMenuItem(title: L10n.tr(title), action: #selector(runMenuAction(_:)), keyEquivalent: "")
                item.target = self; item.tag = index; item.isEnabled = entry.enabled
                menu.addItem(item)
            }
            return menu
        }
        @objc private func runMenuAction(_ item: NSMenuItem) {
            guard menuEntries.indices.contains(item.tag) else { return }
            menuEntries[item.tag].action?()
        }
    }

    final class RequestTable: NSTableView {
        var ids: [String] = []
        var actions: ((Set<String>) -> NSMenu?)?
        override func menu(for event: NSEvent) -> NSMenu? {
            let row = row(at: convert(event.locationInWindow, from: nil))
            guard ids.indices.contains(row) else { return nil }
            let indexes = selectedRowIndexes.contains(row) ? selectedRowIndexes : IndexSet(integer: row)
            return actions?(Set(indexes.compactMap { ids.indices.contains($0) ? ids[$0] : nil }))
        }
    }

    final class RequestCell: NSTextFieldCell {
        var icon: NSImage?
        override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
            var textFrame = cellFrame
            if let icon {
                icon.draw(in: NSRect(x: cellFrame.minX, y: cellFrame.midY - 5.5, width: 11, height: 11),
                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                textFrame.origin.x += 17; textFrame.size.width -= 17
            }
            textFrame = textFrame.insetBy(dx: 0, dy: max(0, (cellFrame.height - cellSize.height) / 2))
            super.drawInterior(withFrame: textFrame, in: controlView)
        }
    }
}
