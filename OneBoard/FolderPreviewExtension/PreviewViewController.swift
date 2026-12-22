import AppKit
import QuickLookUI
import SwiftUI

private final class FolderPreviewSurface: NSView {
    var onNavigationKey: ((NSEvent) -> Bool)?
    override var acceptsFirstResponder: Bool { true }
    override var needsPanelToBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), onNavigationKey?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if onNavigationKey?(event) != true { super.keyDown(with: event) }
    }
    override func selectAll(_ sender: Any?) {
        // 拦截 ⌘A，避免未处理时回传给 QLUIServiceBaseViewController 触发无限递归栈溢出。
        nextResponder?.tryToPerform(#selector(FolderPreviewViewController.handleFolderSelectAll), with: sender)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }
}

@objc(FolderPreviewViewController)
@MainActor
final class FolderPreviewViewController: NSViewController, QLPreviewingController,
    NSTableViewDataSource, NSTableViewDelegate, NSCollectionViewDataSource,
    NSCollectionViewDelegate, @preconcurrency QLPreviewPanelDelegate {
    private let session = FolderPreviewSession()
    private let table = NSTableView()
    private let collection = NSCollectionView()
    private let listScroll = NSScrollView()
    private let iconScroll = NSScrollView()
    private let breadcrumbs = NSStackView()
    private let backButton = NSButton()
    private let mode = NSSegmentedControl()
    private let hiddenButton = NSButton()
    private let status = NSTextField(labelWithString: "")
    private let continueSizeButton = NSButton()
    private let folderContainer = NSView()
    private let archiveHost = NSHostingView(rootView: AnyView(EmptyView()))
    private let singleDocumentPreview = FormattedDocumentPreviewView()
    private var singleDocumentScopedURL: URL?
    private let emptyLabel = NSTextField(labelWithString: "")
    private let filePreview = FilePreviewController()
    private let thumbnails = FolderThumbnailProvider()
    private var localEvents: Any?
    private var rendering = false

    override func loadView() {
        let container = FolderPreviewSurface()
        container.onNavigationKey = { [weak self] event in self?.handleNavigationKey(event) ?? false }
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        let toolbar = NSStackView()
        toolbar.spacing = 10
        backButton.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: FPText.tr("返回"))
        backButton.bezelStyle = .texturedRounded
        backButton.target = self
        backButton.action = #selector(goBack)
        backButton.setAccessibilityLabel(FPText.tr("返回"))
        toolbar.addArrangedSubview(backButton)
        let folderIcon = NSImageView(image: NSWorkspace.shared.icon(for: .folder))
        folderIcon.imageScaling = .scaleProportionallyUpOrDown
        folderIcon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        folderIcon.heightAnchor.constraint(equalToConstant: 22).isActive = true
        toolbar.addArrangedSubview(folderIcon)
        breadcrumbs.spacing = 3
        breadcrumbs.setContentHuggingPriority(.defaultLow, for: .horizontal)
        toolbar.addArrangedSubview(breadcrumbs)
        breadcrumbs.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        toolbar.addArrangedSubview(spacer)
        hiddenButton.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: FPText.tr("显示隐藏文件"))
        hiddenButton.bezelStyle = .texturedRounded
        hiddenButton.setButtonType(.toggle)
        hiddenButton.toolTip = FPText.tr("显示隐藏文件")
        hiddenButton.setAccessibilityLabel(FPText.tr("显示隐藏文件"))
        hiddenButton.target = self
        hiddenButton.action = #selector(toggleHidden)
        toolbar.addArrangedSubview(hiddenButton)
        let refresh = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: FPText.tr("刷新"))!, target: self, action: #selector(reload))
        refresh.bezelStyle = .texturedRounded
        refresh.toolTip = FPText.tr("刷新")
        toolbar.addArrangedSubview(refresh)
        mode.segmentCount = 2
        mode.setImage(NSImage(systemSymbolName: "list.bullet", accessibilityDescription: FPText.tr("列表")), forSegment: 0)
        mode.setImage(NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: FPText.tr("图标")), forSegment: 1)
        mode.setToolTip(FPText.tr("列表"), forSegment: 0)
        mode.setToolTip(FPText.tr("图标"), forSegment: 1)
        mode.setAccessibilityLabel(FPText.tr("显示方式"))
        mode.target = self
        mode.action = #selector(changeViewMode)
        toolbar.addArrangedSubview(mode)

        for (id, title, width) in [("name", "名称", 250.0), ("size", "大小", 85.0), ("modified", "修改时间", 140.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = FPText.tr(title)
            column.width = width
            column.minWidth = id == "name" ? 100 : 65
            table.addTableColumn(column)
        }
        table.style = .plain
        table.rowHeight = 39
        table.intercellSpacing = NSSize(width: 8, height: 0)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.allowsMultipleSelection = false
        table.allowsColumnReordering = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(enterSelected)
        table.setAccessibilityLabel(FPText.tr("文件夹内容"))
        listScroll.documentView = table
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.drawsBackground = false

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 112, height: 118)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 12
        layout.sectionInset = NSEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        collection.collectionViewLayout = layout
        collection.isSelectable = true
        collection.allowsMultipleSelection = false
        collection.backgroundColors = [.controlBackgroundColor]
        collection.dataSource = self
        collection.delegate = self
        collection.register(FolderIconItem.self, forItemWithIdentifier: NSUserInterfaceItemIdentifier("icon"))
        collection.setAccessibilityLabel(FPText.tr("文件夹内容"))
        iconScroll.documentView = collection
        iconScroll.hasVerticalScroller = true
        iconScroll.autohidesScrollers = true
        let browser = NSView()
        for child in [listScroll, iconScroll] {
            browser.addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([child.leadingAnchor.constraint(equalTo: browser.leadingAnchor), child.trailingAnchor.constraint(equalTo: browser.trailingAnchor), child.topAnchor.constraint(equalTo: browser.topAnchor), child.bottomAnchor.constraint(equalTo: browser.bottomAnchor)])
        }
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.maximumNumberOfLines = 3
        browser.addSubview(emptyLabel)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([emptyLabel.centerXAnchor.constraint(equalTo: browser.centerXAnchor), emptyLabel.centerYAnchor.constraint(equalTo: browser.centerYAnchor), emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: browser.widthAnchor, constant: -32)])

        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(browser)
        split.addArrangedSubview(filePreview.view)
        let previewWidth = filePreview.view.widthAnchor.constraint(equalToConstant: 330)
        previewWidth.priority = .defaultHigh
        previewWidth.isActive = true
        browser.widthAnchor.constraint(greaterThanOrEqualToConstant: 330).isActive = true
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        continueSizeButton.title = FPText.tr("继续计算")
        continueSizeButton.bezelStyle = .inline
        continueSizeButton.font = .systemFont(ofSize: 11, weight: .medium)
        continueSizeButton.target = self
        continueSizeButton.action = #selector(continueSizeCalculation)
        continueSizeButton.isHidden = true

        let headerRule = NSBox(), footerRule = NSBox()
        headerRule.boxType = .separator
        footerRule.boxType = .separator
        for child in [toolbar, split, status, continueSizeButton, headerRule, footerRule] {
            folderContainer.addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            headerRule.leadingAnchor.constraint(equalTo: folderContainer.leadingAnchor),
            headerRule.trailingAnchor.constraint(equalTo: folderContainer.trailingAnchor),
            headerRule.bottomAnchor.constraint(equalTo: split.topAnchor),
            footerRule.leadingAnchor.constraint(equalTo: folderContainer.leadingAnchor),
            footerRule.trailingAnchor.constraint(equalTo: folderContainer.trailingAnchor),
            footerRule.topAnchor.constraint(equalTo: split.bottomAnchor),
            toolbar.leadingAnchor.constraint(equalTo: folderContainer.leadingAnchor, constant: 20), toolbar.trailingAnchor.constraint(equalTo: folderContainer.trailingAnchor, constant: -20), toolbar.topAnchor.constraint(equalTo: folderContainer.topAnchor, constant: 12), toolbar.heightAnchor.constraint(equalToConstant: 30),
            split.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12), split.leadingAnchor.constraint(equalTo: folderContainer.leadingAnchor), split.trailingAnchor.constraint(equalTo: folderContainer.trailingAnchor), split.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -8),
            status.leadingAnchor.constraint(equalTo: folderContainer.leadingAnchor, constant: 14), status.trailingAnchor.constraint(lessThanOrEqualTo: continueSizeButton.leadingAnchor, constant: -8), status.bottomAnchor.constraint(equalTo: folderContainer.bottomAnchor, constant: -8), status.heightAnchor.constraint(equalToConstant: 16),
            continueSizeButton.trailingAnchor.constraint(equalTo: folderContainer.trailingAnchor, constant: -14), continueSizeButton.centerYAnchor.constraint(equalTo: status.centerYAnchor)
        ])

        singleDocumentPreview.isHidden = true
        archiveHost.isHidden = true
        for sub in [folderContainer, singleDocumentPreview, archiveHost] {
            container.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                sub.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                sub.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                sub.topAnchor.constraint(equalTo: container.topAnchor),
                sub.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }

        view = container
        preferredContentSize = NSSize(width: 900, height: 560)
        session.onChange = { [weak self] in self?.render() }
        session.onSizeUpdate = { [weak self] in self?.renderSizeUpdates() }
        installLocalEvents()
    }

    func preparePreviewOfFile(at url: URL) async throws {
        _ = view
        thumbnails.cancelAll()
        filePreview.show(nil)
        archiveHost.isHidden = true
        archiveHost.rootView = AnyView(EmptyView())
        singleDocumentScopedURL?.stopAccessingSecurityScopedResource()
        singleDocumentScopedURL = nil

        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let isFolder = (values?.isDirectory == true) && (values?.isPackage != true)
        if isFolder {
            singleDocumentPreview.isHidden = true
            singleDocumentPreview.clear()
            folderContainer.isHidden = false
            session.prepare(url)
        } else {
            session.close()
            folderContainer.isHidden = true
            singleDocumentPreview.isHidden = false
            singleDocumentScopedURL = url.startAccessingSecurityScopedResource() ? url : nil
            if SpaceArchiveReader.extensions.contains(url.pathExtension.lowercased()) {
                singleDocumentPreview.clear()
                singleDocumentPreview.isHidden = true
                archiveHost.rootView = AnyView(SpaceArchivePreview(url: url).id(url))
                archiveHost.isHidden = false
                return
            }
            let kind = FormattedDocumentKind.detect(url: url) ?? .code
            singleDocumentPreview.load(url: url, kind: kind)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        QLPreviewPanel.shared()?.updateController()
        if let window = view.window {
            window.makeKey()
            window.makeFirstResponder(view)
        }
        if localEvents == nil { installLocalEvents() }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        if let localEvents { NSEvent.removeMonitor(localEvents); self.localEvents = nil }
        thumbnails.cancelAll()
        filePreview.show(nil)
        singleDocumentPreview.clear()
        archiveHost.isHidden = true
        archiveHost.rootView = AnyView(EmptyView())
        singleDocumentScopedURL?.stopAccessingSecurityScopedResource()
        singleDocumentScopedURL = nil
        session.close()
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.delegate = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        if panel.delegate === self { panel.delegate = nil }
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard archiveHost.isHidden else { return false }
        if (event.type == .leftMouseDown || event.type == .leftMouseUp), event.clickCount >= 2 {
            if event.type == .leftMouseDown { doubleClick(event) }
            return true
        }
        return handleNavigationKey(event)
    }

    private func installLocalEvents() {
        localEvents = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyDown]) { [weak self] event in
            guard let self, self.archiveHost.isHidden, event.window === self.view.window else { return event }
            if event.type == .keyDown { return self.handleNavigationKey(event) ? nil : event }
            if event.clickCount >= 2 {
                if event.type == .leftMouseDown { self.doubleClick(event) }
                return nil
            }
            return event
        }
    }

    private func handleNavigationKey(_ event: NSEvent) -> Bool {
        guard archiveHost.isHidden, event.type == .keyDown else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers.isEmpty, [123, 124, 125, 126].contains(event.keyCode), !session.entries.isEmpty {
            let current = session.entries.firstIndex { $0.url == session.current?.selected }
            let columns = (collection.collectionViewLayout as? NSCollectionViewFlowLayout).map {
                FolderGridNavigation.columnCount(width: collection.bounds.width, layout: $0)
            } ?? 1
            let step = session.preferences.mode == .icons && [125, 126].contains(event.keyCode) ? columns : 1
            let forward = event.keyCode == 124 || event.keyCode == 125
            let index = min(session.entries.count - 1, max(0, current.map { $0 + (forward ? step : -step) } ?? 0))
            if session.preferences.mode == .list {
                table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                table.scrollRowToVisible(index)
            } else {
                let path = IndexPath(item: index, section: 0)
                collection.selectionIndexPaths = [path]
                collection.scrollToItems(at: [path], scrollPosition: .nearestVerticalEdge)
            }
            selectionChanged(session.entries[index])
            return true
        }
        guard modifiers == .command else { return false }
        switch event.keyCode {
        case 126: goBack(); return true
        case 125: enterSelected(); return true
        case 15: reload(); return true
        default: return false
        }
    }

    private func doubleClick(_ event: NSEvent) {
        if !listScroll.isHidden {
            let row = table.row(at: table.convert(event.locationInWindow, from: nil))
            if session.entries.indices.contains(row) { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false); enterSelected() }
        } else {
            let point = collection.convert(event.locationInWindow, from: nil)
            if let index = collection.indexPathForItem(at: point), session.entries.indices.contains(index.item) {
                collection.selectionIndexPaths = [index]
                selectionChanged(session.entries[index.item])
                enterSelected()
            }
        }
    }

    private var selectedEntry: FolderEntry? {
        let url = session.current?.selected
        return session.entries.first { $0.url == url }
    }
    private var activeScroll: NSScrollView { session.preferences.mode == .list ? listScroll : iconScroll }
    private func remember() { session.remember(selected: selectedEntry?.url, scrollY: FolderScrollPosition.capture(in: activeScroll)) }
    @objc private func goBack() { remember(); session.back() }
    @objc private func jump(_ sender: NSButton) { remember(); session.back(to: sender.tag) }
    @objc private func reload() { remember(); thumbnails.cancelAll(); filePreview.refresh(); session.reload() }
    @objc private func continueSizeCalculation() { session.continueSizeCalculation() }
    @objc private func enterSelected() {
        remember()
        if session.enterCurrentSelection() { thumbnails.cancelAll() }
    }
    @objc private func toggleHidden() {
        session.preferences.showHidden = hiddenButton.state == .on
        reload()
    }
    @objc private func changeViewMode() {
        remember()
        session.preferences.mode = mode.selectedSegment == 0 ? .list : .icons
        thumbnails.cancelAll()
        render()
    }

    private func render() {
        rendering = true
        defer { rendering = false }
        let items = session.entries
        mode.selectedSegment = session.preferences.mode == .list ? 0 : 1
        hiddenButton.state = session.preferences.showHidden ? .on : .off
        backButton.isEnabled = session.history.count > 1
        backButton.isHidden = !backButton.isEnabled
        breadcrumbs.arrangedSubviews.forEach { breadcrumbs.removeArrangedSubview($0); $0.removeFromSuperview() }
        for (index, location) in session.history.enumerated() {
            if index > 0 { let separator = NSTextField(labelWithString: "›"); separator.textColor = .tertiaryLabelColor; breadcrumbs.addArrangedSubview(separator) }
            if index == session.history.count - 1 {
                let label = NSTextField(labelWithString: location.url.lastPathComponent)
                label.font = .systemFont(ofSize: 13, weight: .semibold)
                label.lineBreakMode = .byTruncatingMiddle
                label.toolTip = location.url.path
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                breadcrumbs.addArrangedSubview(label)
                continue
            }
            let button = NSButton(title: location.url.lastPathComponent, target: self, action: #selector(jump(_:)))
            button.isBordered = false
            button.font = .systemFont(ofSize: 12, weight: index == session.history.count - 1 ? .medium : .regular)
            button.tag = index
            button.isEnabled = index < session.history.count - 1
            button.toolTip = location.url.path
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            breadcrumbs.addArrangedSubview(button)
        }
        listScroll.isHidden = session.preferences.mode != .list || session.loading || session.error != nil || items.isEmpty
        iconScroll.isHidden = session.preferences.mode != .icons || session.loading || session.error != nil || items.isEmpty
        emptyLabel.isHidden = !session.loading && session.error == nil && !items.isEmpty
        if session.loading { emptyLabel.stringValue = FPText.tr("读取中…") }
        else if let error = session.error { emptyLabel.stringValue = FPText.error(error) }
        else { emptyLabel.stringValue = FPText.tr("此文件夹为空") }
        updateStatusLabel()
        if session.preferences.mode == .list { table.reloadData() }
        else { collection.reloadData() }
        if let url = session.current?.selected, let index = items.firstIndex(where: { $0.url == url }) {
            if session.preferences.mode == .list { table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false) }
            else { collection.selectionIndexPaths = [IndexPath(item: index, section: 0)] }
        } else if session.preferences.mode == .list { table.deselectAll(nil) }
        else { collection.selectionIndexPaths = [] }
        for column in table.tableColumns {
            let key = column.identifier.rawValue
            let title = key == "name" ? "名称" : key == "size" ? "大小" : "修改时间"
            column.title = FPText.tr(title) + (key == session.preferences.sort.rawValue ? (session.preferences.ascending ? " ↑" : " ↓") : "")
        }
        FolderScrollPosition.restore(session.current?.scrollY ?? 0, in: activeScroll)
        let selected = selectedEntry
        filePreview.show(selected, directorySize: selected.flatMap { session.directorySizes[$0.url] })
        if !session.loading { view.window?.makeFirstResponder(view) }
    }

    @objc func handleFolderSelectAll() {
        selectAll(nil)
    }

    override func selectAll(_ sender: Any?) {
        if !singleDocumentPreview.isHidden {
            func findTextView(in root: NSView) -> NSTextView? {
                if let tv = root as? NSTextView { return tv }
                for child in root.subviews {
                    if let tv = findTextView(in: child) { return tv }
                }
                return nil
            }
            if let tv = findTextView(in: singleDocumentPreview) {
                tv.selectAll(nil)
            }
            return
        }
        if session.preferences.mode == .list {
            table.selectAll(nil)
        } else {
            collection.selectAll(nil)
        }
    }

    private func renderSizeUpdates() {
        updateStatusLabel()
        if session.preferences.mode == .list {
            table.reloadData()
            if let url = session.current?.selected, let index = session.entries.firstIndex(where: { $0.url == url }) {
                table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            }
        }
        if let selected = selectedEntry, selected.isDirectory {
            filePreview.show(selected, directorySize: session.directorySizes[selected.url])
        }
    }

    private func updateStatusLabel() {
        guard !session.loading, session.error == nil else {
            status.stringValue = ""
            continueSizeButton.isHidden = true
            return
        }
        let itemsText = String(format: FPText.tr("%d 个项目"), session.entries.count)
        let total = session.currentTotalSize
        if total.isComputing {
            status.stringValue = "\(itemsText) · \(FPText.tr("计算中…"))"
            continueSizeButton.isHidden = true
        } else {
            let formatted = ByteCountFormatter.string(fromByteCount: max(0, total.bytes), countStyle: .file)
            let sizeText = total.isPartial ? "> \(formatted)" : formatted
            status.stringValue = "\(itemsText) · \(String(format: FPText.tr("总计 %@"), sizeText))"
            continueSizeButton.isHidden = !total.isPartial
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { session.entries.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard session.entries.indices.contains(row) else { return nil }
        let entry = session.entries[row]
        let id = column?.identifier ?? NSUserInterfaceItemIdentifier("name")
        if id.rawValue == "name" {
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? NSTableCellView()
            cell.identifier = id
            if cell.textField == nil {
                let icon = NSImageView(); let label = NSTextField(labelWithString: "")
                label.lineBreakMode = .byTruncatingMiddle
                cell.addSubview(icon); cell.addSubview(label)
                icon.translatesAutoresizingMaskIntoConstraints = false; label.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6), icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor), icon.widthAnchor.constraint(equalToConstant: 20), icon.heightAnchor.constraint(equalToConstant: 20), label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8), label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6), label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
                cell.imageView = icon; cell.textField = label
            }
            cell.textField?.stringValue = entry.name
            cell.imageView?.image = FolderThumbnailProvider.icon(entry)
            return cell
        }
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? NSTableCellView()
        cell.identifier = id
        if cell.textField == nil {
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            cell.addSubview(label)
            label.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6), label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6), label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            cell.textField = label
        }
        let label = cell.textField!
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.stringValue = id.rawValue == "size"
            ? FPText.size(entry, directorySize: session.directorySizes[entry.url])
            : entry.modified.map { FPText.date.string(from: $0) } ?? "—"
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !rendering else { return }
        selectionChanged(session.entries.indices.contains(table.selectedRow) ? session.entries[table.selectedRow] : nil)
    }
    private func selectionChanged(_ entry: FolderEntry?) {
        view.window?.makeFirstResponder(view)
        session.remember(selected: entry?.url, scrollY: FolderScrollPosition.capture(in: activeScroll))
        filePreview.show(entry, directorySize: entry.flatMap { session.directorySizes[$0.url] })
    }
    func tableView(_ tableView: NSTableView, didClick column: NSTableColumn) {
        guard let sort = FolderSort(rawValue: column.identifier.rawValue) else { return }
        remember()
        session.preferences.ascending = sort == session.preferences.sort ? !session.preferences.ascending : sort == .name
        session.preferences.sort = sort
        session.resort()
    }
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { session.entries.count }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: NSUserInterfaceItemIdentifier("icon"), for: indexPath) as! FolderIconItem
        item.configure(session.entries[indexPath.item], thumbnails: thumbnails)
        return item
    }
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard !rendering, let index = indexPaths.first, session.entries.indices.contains(index.item) else { return }
        selectionChanged(session.entries[index.item])
    }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        guard !rendering, collectionView.selectionIndexPaths.isEmpty else { return }
        selectionChanged(nil)
    }
}
