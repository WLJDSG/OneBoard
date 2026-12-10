import OneBoardCore
import OneBoardDesignSystem
import AppKit

/// A persistent native inspector. Selection changes replace data, never the scroll views.
final class CaptureMessageInspectorView: NSView {
    private let sections = NSSegmentedControl(labels: ["正文", "响应头"], trackingMode: .selectOne, target: nil, action: nil)
    private let styles = NSSegmentedControl(labels: ["文本", "JSON", "十六进制"], trackingMode: .selectOne, target: nil, action: nil)
    private let sizeLabel = NSTextField(labelWithString: "")
    private let expand = NSButton(title: "展开", target: nil, action: nil)
    private let collapse = NSButton(title: "折叠", target: nil, action: nil)
    private let copyJSON = NSButton(title: "复制 JSON", target: nil, action: nil)
    private let enlarge = NSButton(title: "放大阅读", target: nil, action: nil)
    private let lineCount = NSTextField(labelWithString: "")
    let headersViewport = CaptureHeaderViewport()
    let jsonViewport = CaptureJSONViewport()
    private let textViewport = CapturePreviewTextView.makeScrollView()
    private let imageView = NSImageView()
    private var flow: CaptureFlow?
    private var request = false
    private var section = 0
    private var mode = "文本"
    private var preview: CaptureBodyPreview?
    private var previewData: Data?
    private var previewMode: String?
    private var preparation: Task<Void, Never>?
    private var generation = 0
    private var documentID = UUID()
    private var collapsed: Set<Int> = []
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        sections.target = self; sections.action = #selector(sectionChanged)
        styles.target = self; styles.action = #selector(styleChanged)
        sections.selectedSegment = 0
        for control in [sections, styles] { control.controlSize = .small }
        sizeLabel.font = .systemFont(ofSize: 11); sizeLabel.textColor = .secondaryLabelColor
        lineCount.font = .systemFont(ofSize: 11); lineCount.textColor = .secondaryLabelColor
        for (button, action) in [(expand, #selector(expandAll)), (collapse, #selector(collapseAll)),
                                 (copyJSON, #selector(copyBody)), (enlarge, #selector(enlargeBody))] {
            button.bezelStyle = .rounded; button.controlSize = .small
            button.target = self; button.action = action
        }
        imageView.imageScaling = .scaleProportionallyUpOrDown
        for view in [sections, styles, sizeLabel, expand, collapse, copyJSON, enlarge, lineCount,
                     headersViewport, jsonViewport, textViewport, imageView] { addSubview(view) }
        jsonViewport.toggle = { [weak self] id in
            guard let self else { return }
            if !self.collapsed.insert(id).inserted { self.collapsed.remove(id) }
            self.refreshJSON()
        }
        showContent()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { preparation?.cancel() }

    private var headers: [CaptureHeader] { request ? flow?.requestHeaders ?? [] : flow?.responseHeaders ?? [] }
    private var parameters: [CaptureHeader] {
        (URLComponents(string: flow?.url ?? "")?.queryItems ?? []).map { .init(name: $0.name, value: $0.value ?? "") }
    }
    private var bytes: Data {
        guard let flow else { return Data() }
        return request ? flow.requestDecoded ?? flow.requestBody : flow.responseDecoded ?? flow.responseBody
    }
    private var contentType: String {
        request ? headers.first { $0.name.lowercased() == "content-type" }?.value ?? "" : flow?.contentType ?? ""
    }

    func update(flow: CaptureFlow, request: Bool) {
        guard self.flow != flow || self.request != request else { return }
        let changed = self.flow?.id != flow.id || self.request != request
        self.flow = flow; self.request = request
        if changed {
            mode = contentType.lowercased().hasPrefix("image/") ? "图片" : contentType.localizedCaseInsensitiveContains("json") ? "JSON" : "文本"
            for scroll in [headersViewport, jsonViewport, textViewport] {
                scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        sections.segmentCount = request && !parameters.isEmpty ? 3 : 2
        sections.setLabel("正文", forSegment: 0)
        sections.setLabel("\(request ? "请求头" : "响应头") · \(headers.count)", forSegment: 1)
        if sections.segmentCount == 3 { sections.setLabel("参数 · \(parameters.count)", forSegment: 2) }
        if section >= sections.segmentCount { section = 0 }
        sections.selectedSegment = section
        let image = contentType.lowercased().hasPrefix("image/")
        if mode == "图片" && !image { mode = "文本" }
        styles.segmentCount = image ? 4 : 3
        for (index, label) in ["文本", "JSON", "十六进制", "图片"].prefix(styles.segmentCount).enumerated() { styles.setLabel(label, forSegment: index) }
        styles.selectedSegment = ["文本", "JSON", "十六进制", "图片"].firstIndex(of: mode) ?? 0
        let truncated = (request ? flow.requestTruncated : flow.responseTruncated) ?? flow.truncated
        sizeLabel.stringValue = ByteCountFormatter.string(fromByteCount: Int64(bytes.count), countStyle: .file) + (truncated ? " · 已截断" : "")
        renderSelection()
    }

    func selectSection(_ index: Int) {
        guard (0..<sections.segmentCount).contains(index) else { return }
        section = index; sections.selectedSegment = index
        renderSelection()
    }
    @objc private func sectionChanged() { selectSection(sections.selectedSegment) }
    @objc private func styleChanged() {
        mode = ["文本", "JSON", "十六进制", "图片"][styles.selectedSegment]
        renderSelection()
    }

    private func renderSelection() {
        generation &+= 1; preparation?.cancel(); preparation = nil
        if section != 0 {
            headersViewport.update(headers: section == 1 ? headers : parameters)
            showContent()
            return
        }
        let data = bytes, style = mode
        if previewData == data && previewMode == style, preview != nil { showContent(); return }
        preview = nil; previewData = nil; previewMode = nil
        setText(data.isEmpty ? (flow?.completed == false && !request ? "等待响应" : "无正文") : "正在准备预览…")
        showContent()
        guard !data.isEmpty else { return }
        let token = generation
        preparation = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { CaptureBodyPreview.prepare(data: data, style: style) }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.preview = result; self.previewData = data; self.previewMode = style
            self.documentID = UUID(); self.collapsed = []
            if result.document == nil && result.image == nil { self.setText(result.text) }
            self.imageView.image = result.image.map { NSImage(cgImage: $0, size: .zero) }
            self.refreshJSON(); self.showContent()
        }
    }

    private func setText(_ text: String) {
        guard let view = textViewport.documentView as? NSTextView, view.string != text else { return }
        view.string = text
        view.setSelectedRange(NSRange(location: 0, length: 0))
        textViewport.contentView.scroll(to: .zero)
        textViewport.reflectScrolledClipView(textViewport.contentView)
    }
    private func refreshJSON() {
        guard let preview, let document = preview.document else { return }
        jsonViewport.update(document: document, id: documentID, collapsed: collapsed, width: preview.width)
        expand.isEnabled = !collapsed.isEmpty
        collapse.isEnabled = collapsed != document.foldableIDs
        lineCount.stringValue = "\(document.lines.count) 行"
    }
    @objc private func expandAll() { collapsed = []; refreshJSON() }
    @objc private func collapseAll() { collapsed = preview?.document?.foldableIDs ?? []; refreshJSON() }
    @objc private func copyBody() {
        guard let preview else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(preview.text, forType: .string)
    }
    @objc private func enlargeBody() {
        guard let preview else { return }
        CaptureJSONWindowController.shared.open(source: preview.text)
    }
    private var showsJSON: Bool { section == 0 && preview?.document != nil }
    private func showContent() {
        headersViewport.isHidden = section == 0
        jsonViewport.isHidden = !showsJSON
        imageView.isHidden = section != 0 || preview?.image == nil
        textViewport.isHidden = section != 0 || showsJSON || preview?.image != nil
        styles.isHidden = section != 0 || bytes.isEmpty
        for view in [expand, collapse, copyJSON, enlarge, lineCount] { view.isHidden = !showsJSON }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let width = bounds.width
        let wrapsStyles = sections.segmentCount == 3 && width < 660 && !styles.isHidden
        let toolbarHeight: CGFloat = wrapsStyles ? 66 : 36
        sections.frame = NSRect(x: 12, y: 6, width: sections.segmentCount == 3 ? 270 : 190, height: 24)
        sizeLabel.frame = NSRect(x: max(210, width - 120), y: 10, width: 110, height: 18)
        styles.frame = NSRect(x: wrapsStyles ? 12 : max(210, width - 344), y: wrapsStyles ? 36 : 6, width: 214, height: 24)
        expand.frame = NSRect(x: 12, y: toolbarHeight + 6, width: 66, height: 24)
        collapse.frame = NSRect(x: 84, y: toolbarHeight + 6, width: 66, height: 24)
        enlarge.frame = NSRect(x: width - 94, y: toolbarHeight + 6, width: 82, height: 24)
        copyJSON.frame = NSRect(x: width - 188, y: toolbarHeight + 6, width: 88, height: 24)
        lineCount.frame = NSRect(x: max(156, width - 290), y: toolbarHeight + 10, width: 95, height: 18)
        let top: CGFloat = showsJSON ? toolbarHeight + 38 : toolbarHeight
        for view in [headersViewport, jsonViewport, textViewport, imageView] {
            view.frame = NSRect(x: 0, y: top, width: width, height: max(0, bounds.height - top))
        }
    }
}

/// Native cell values keep even header inspection free of SwiftUI grid materialization.
final class CaptureHeaderViewport: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private var headers: [CaptureHeader] = []
    init() {
        super.init(frame: .zero)
        hasVerticalScroller = true; hasHorizontalScroller = true; autohidesScrollers = true
        backgroundColor = .textBackgroundColor
        table.headerView = nil; table.rowHeight = 28
        table.backgroundColor = .textBackgroundColor
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.intercellSpacing = NSSize(width: 12, height: 0)
        for (name, width) in [("name", CGFloat(180)), ("value", CGFloat(640))] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(name)); column.width = width
            let cell = NSTextFieldCell(textCell: "")
            cell.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            cell.textColor = name == "name" ? .secondaryLabelColor : .labelColor
            cell.isSelectable = true; cell.isEditable = false; cell.lineBreakMode = .byClipping
            column.dataCell = cell; table.addTableColumn(column)
        }
        table.delegate = self; table.dataSource = self
        table.menu = NSMenu()
        let copy = NSMenuItem(title: "复制请求头或参数", action: #selector(copyHeader), keyEquivalent: "")
        copy.target = self; table.menu?.addItem(copy)
        documentView = table
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func update(headers: [CaptureHeader]) {
        guard self.headers != headers else { return }
        self.headers = headers
        table.tableColumns[0].width = max(180, CGFloat(headers.map { $0.name.utf16.count }.max() ?? 0) * 8 + 16)
        table.tableColumns[1].width = max(640, CGFloat(headers.map { $0.value.utf16.count }.max() ?? 0) * 8 + 16)
        table.reloadData()
        contentView.scroll(to: .zero); reflectScrolledClipView(contentView)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { headers.count }
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard headers.indices.contains(row) else { return nil }
        return tableColumn?.identifier.rawValue == "name" ? headers[row].name : headers[row].value
    }
    @objc private func copyHeader() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard headers.indices.contains(row) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(headers[row].name): \(headers[row].value)", forType: .string)
    }
}
