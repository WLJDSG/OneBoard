import AppKit
import ImageIO
import SwiftUI

final class TopClipboardDockPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum TopClipboardFilter: String, CaseIterable {
    case all = "全部"
    case text = "文本"
    case image = "图片"
    case link = "链接"
    case file = "文件"
    case favorites = "收藏"
}

@MainActor
final class TopAcrylicClipboardState: ObservableObject {
    @Published var filter: TopClipboardFilter = .all
    @Published var selectedIndex: Int = 0
    @Published var scrollRequestToken: Int = 0
    @Published var isWheelScrolling: Bool = false
    @Published var quickLookEntry: ClipboardEntry?
    weak var searchField: NSTextField?

    func selectByMouse(_ index: Int) {
        selectedIndex = index
    }

    func selectByKeyboard(_ index: Int) {
        selectedIndex = index
        scrollRequestToken &+= 1
    }

    func resetSelectionToStart() {
        selectedIndex = 0
        scrollRequestToken &+= 1
    }
}

@MainActor
enum TopClipboardMetadataCache {
    private static var apps: [String: (name: String, icon: NSImage?, expiry: Date)] = [:]
    static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    static func appDisplayName(for bundleId: String?) -> String {
        guard let bundleId, !bundleId.isEmpty else { return "系统" }
        if let cached = apps[bundleId], cached.expiry > Date() { return cached.name }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
        let name = url?.deletingPathExtension().lastPathComponent ?? bundleId.components(separatedBy: ".").last ?? bundleId
        if apps.count >= 96, let oldest = apps.min(by: { $0.value.expiry < $1.value.expiry }) {
            apps.removeValue(forKey: oldest.key)
        }
        apps[bundleId] = (name, nil, Date().addingTimeInterval(600))
        return name
    }

    static func icon(for id: String?) async -> NSImage? {
        guard let id, !id.isEmpty else { return nil }
        _ = appDisplayName(for: id)
        if let icon = apps[id]?.icon { return icon }
        let icon = await Task.detached(priority: .utility) {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
        }.value
        apps[id]?.icon = icon
        return icon
    }

    static func relativeTime(for date: Date, relativeTo now: Date = Date()) -> String {
        relativeDateFormatter.localizedString(for: date, relativeTo: now)
    }

    static func cardPreviewText(for entry: ClipboardEntry, maxCharacters: Int = 240) -> String {
        if entry.contentTypeEnum == .fileURL { return entry.previewText }
        let source = entry.plainText ?? entry.previewText
        guard source.count > maxCharacters else { return source }
        return String(source.prefix(maxCharacters))
    }
}

struct TopClipboardDisplayItem: Identifiable {
    let stableID: Int64
    let index: Int
    let entry: ClipboardEntry
    let metrics: (cordLength: CGFloat, tiltDegrees: Double)
    let appDisplayName: String
    let relativeTimeText: String
    let cardPreviewText: String

    var id: Int64 { stableID }
}

enum TopClipboardKeyAction: Equatable {
    case passThrough
    case consumeNoOp
    case closeQuickLook
    case closePanel
    case selectIndex(Int)
    case pasteSelected(Int)
    case toggleQuickLook(Int)
}

@MainActor
final class TopAcrylicClipboardWindowManager {
    static let shared = TopAcrylicClipboardWindowManager()

    var panel: NSPanel?
    var quickLookPanel: NSPanel?
    var localKeyMonitor: Any?
    var localWheelMonitor: HorizontalWheelScrollMonitor?
    var globalMouseMonitor: Any?
    var localMouseMonitor: Any?
    let viewModel: ClipboardListViewModel
    let state = TopAcrylicClipboardState()
    var onCloseCallback: (() -> Void)?

    init(viewModel: ClipboardListViewModel? = nil) {
        self.viewModel = viewModel ?? ClipboardListViewModel()
    }

    static func hasMarkedText(in window: NSWindow?) -> Bool {
        guard let responder = window?.firstResponder else { return false }
        if let inputClient = responder as? NSTextInputClient, inputClient.hasMarkedText() {
            return true
        }
        if let textField = responder as? NSTextField,
           let editor = textField.currentEditor() as? NSTextInputClient,
           editor.hasMarkedText() {
            return true
        }
        return false
    }

    static func resolveKeyAction(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags = [],
        isEditingSearch: Bool,
        isSearchEmpty: Bool,
        hasMarkedText: Bool,
        isQuickLookVisible: Bool,
        filteredCount: Int,
        selectedIndex: Int
    ) -> TopClipboardKeyAction {
        if hasMarkedText {
            return .passThrough
        }

        let flags = modifierFlags.intersection([.command, .option, .control, .shift])

        switch keyCode {
        case 53: // Esc
            return isQuickLookVisible ? .closeQuickLook : .closePanel
        case 123: // Left arrow
            guard flags.isEmpty else { return .passThrough }
            return filteredCount > 0 ? .selectIndex(max(0, selectedIndex - 1)) : .consumeNoOp
        case 124: // Right arrow
            guard flags.isEmpty else { return .passThrough }
            return filteredCount > 0 ? .selectIndex(min(filteredCount - 1, selectedIndex + 1)) : .consumeNoOp
        case 36, 76: // Return / Numpad Enter
            guard flags.isEmpty, filteredCount > 0 else { return .passThrough }
            return .pasteSelected(min(max(0, selectedIndex), filteredCount - 1))
        case 49: // Space
            guard flags.isEmpty, (isQuickLookVisible || !isEditingSearch || isSearchEmpty), filteredCount > 0 else {
                return .passThrough
            }
            return .toggleQuickLook(min(max(0, selectedIndex), filteredCount - 1))
        case 16: // Y
            guard flags == .command, filteredCount > 0 else { return .passThrough }
            return .toggleQuickLook(min(max(0, selectedIndex), filteredCount - 1))
        default:
            return .passThrough
        }
    }

    func focusSearchField() {
        guard let panel, panel.isVisible, quickLookPanel?.isVisible != true, let field = state.searchField else {
            return
        }
        if field.currentEditor() == nil || panel.firstResponder !== field.currentEditor() {
            panel.makeFirstResponder(field)
        }
    }

    func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        guard event.window === panel || event.window === quickLookPanel else {
            return event
        }
        if event.window === quickLookPanel {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "c":
                    NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                    return nil
                case "a":
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    return nil
                default:
                    break
                }
            }
        }

        let hasMarked = Self.hasMarkedText(in: event.window) || Self.hasMarkedText(in: panel)
        let isEditingSearch = (panel?.firstResponder is NSTextView)
        let currentFieldText = (panel?.firstResponder as? NSTextView)?.string
            ?? state.searchField?.stringValue
            ?? viewModel.searchText
        let isSearchEmpty = currentFieldText.isEmpty && viewModel.searchText.isEmpty
        let filtered = TopAcrylicClipboardView.filteredEntries(
            from: viewModel.entries,
            filter: state.filter
        )
        let action = Self.resolveKeyAction(
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags,
            isEditingSearch: isEditingSearch,
            isSearchEmpty: isSearchEmpty,
            hasMarkedText: hasMarked,
            isQuickLookVisible: quickLookPanel?.isVisible == true,
            filteredCount: filtered.count,
            selectedIndex: state.selectedIndex
        )

        switch action {
        case .passThrough:
            if !isEditingSearch,
               event.window === panel,
               quickLookPanel?.isVisible != true,
               let field = state.searchField,
               event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
               let ch = event.characters?.first,
               !ch.isNewline,
               ch.isLetter || ch.isNumber || ch.isPunctuation || ch.isSymbol {
                if panel?.makeFirstResponder(field) == true, let editor = field.currentEditor() {
                    editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
                    editor.keyDown(with: event)
                    return nil
                }
            }
            return event
        case .consumeNoOp:
            return nil
        case .closeQuickLook:
            closeQuickLook()
            return nil
        case .closePanel:
            close(notify: true)
            return nil
        case .selectIndex(let index):
            localWheelMonitor?.cancelAnimation()
            state.selectByKeyboard(index)
            return nil
        case .pasteSelected(let index):
            viewModel.selectFromPanel(filtered[index])
            let directPaste = UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.directPaste) as? Bool ?? true
            close(notify: true, restoreFocus: !directPaste)
            return nil
        case .toggleQuickLook(let index):
            toggleQuickLook(for: filtered[index])
            return nil
        }
    }

    var isVisible: Bool { panel?.isVisible == true }

    func prewarm() {
        Task {
            await viewModel.loadEntries()
            let repo = ClipboardRepository()
            let imageEntries = viewModel.entries.filter(\.isImage).prefix(20)
            for entry in imageEntries {
                if TopClipboardImageCache.shared.image(for: entry.id) != nil { continue }
                let rawData = await repo.resolveData(for: entry)
                guard !rawData.isEmpty else { continue }
                let entryID = entry.id
                let img = await Task.detached(priority: .utility) {
                    TopClipboardImageCache.decodeThumbnail(from: rawData)
                }.value
                if let img { TopClipboardImageCache.shared.store(img, for: entryID) }
            }
            _ = ensurePanel()
        }
    }

    func show(onClose: @escaping () -> Void) {
        if let panel, panel.isVisible {
            PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .transientPopover, activateApp: true)
            focusSearchField()
            return
        }
        ClipboardPopoverHostController.shared.capturePasteTarget()
        onCloseCallback = onClose

        let vm = self.viewModel
        state.filter = .all
        state.resetSelectionToStart()
        state.isWheelScrolling = false
        state.quickLookEntry = nil
        Task { await vm.loadEntries() }

        let panel = ensurePanel()
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let horizontalInset: CGFloat = 16
        let panelWidth = max(560, visible.width - horizontalInset * 2)
        let panelHeight: CGFloat = 296
        let frame = NSRect(
            x: visible.minX + horizontalInset,
            y: visible.maxY - panelHeight - 6,
            width: panelWidth,
            height: panelHeight
        )
        panel.setFrame(frame, display: false)

        PluginAuxiliaryWindowFocus.registerWindow(
            panel,
            role: .transientPopover,
            windowID: "TopAcrylicClipboard",
            dismissHandler: { [weak self] in
                self?.close(notify: true, restoreFocus: false)
            }
        )
        PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .transientPopover, activateApp: true)
        focusSearchField()
        DispatchQueue.main.async { [weak self] in
            self?.focusSearchField()
        }
        installMonitors(for: panel, viewModel: vm)
    }

    @discardableResult
    func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(
            x: visible.minX + 16,
            y: visible.maxY - 296 - 6,
            width: max(560, visible.width - 32),
            height: 296
        )
        let rootView = TopAcrylicClipboardView(
            viewModel: viewModel,
            state: state,
            onPaste: { [weak self] entry in
                self?.viewModel.selectFromPanel(entry)
                let directPaste = UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.directPaste) as? Bool ?? true
                self?.close(notify: true, restoreFocus: !directPaste)
            },
            onQuickLook: { [weak self] entry in
                self?.toggleQuickLook(for: entry)
            },
            onClose: { [weak self] in
                self?.close(notify: true)
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]

        let panel = TopClipboardDockPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView = hostingView
        self.panel = panel
        return panel
    }

    func panelContains(_ point: NSPoint) -> Bool {
        if let panel, panel.isVisible, NSPointInRect(point, panel.frame) { return true }
        if let ql = quickLookPanel, ql.isVisible, NSPointInRect(point, ql.frame) { return true }
        return false
    }

    func close(notify: Bool = false, restoreFocus: Bool = true) {
        closeQuickLook()
        panel?.orderOut(nil)
        removeMonitors()
        state.isWheelScrolling = false
        if notify {
            let cb = onCloseCallback
            onCloseCallback = nil
            cb?()
        } else {
            onCloseCallback = nil
        }
        if let panel {
            PluginAuxiliaryWindowFocus.endPresentation(
                window: panel,
                restoreFocus: restoreFocus,
                previous: ClipboardPopoverHostController.shared.lastExternalApplication
            )
        }
    }

    private func removeMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let localWheelMonitor {
            localWheelMonitor.invalidate()
            self.localWheelMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    func installMonitors(for panel: NSPanel, viewModel: ClipboardListViewModel) {
        removeMonitors()
        localWheelMonitor = HorizontalWheelScrollSupport.installMonitor(for: panel) { [weak self] active in
            self?.state.isWheelScrolling = active
        }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVisible else { return }
                if !self.panelContains(NSEvent.mouseLocation) {
                    self.close(notify: true, restoreFocus: false)
                }
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if event.window === self.panel || event.window === self.quickLookPanel {
                return event
            }
            if let level = event.window?.level, level == .popUpMenu {
                return event
            }
            if !self.panelContains(NSEvent.mouseLocation) {
                self.close(notify: true, restoreFocus: false)
            }
            return event
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalKeyDown(event)
        }
    }

    nonisolated static func imagePixelSize(from data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = props[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else {
            return nil
        }
        let orientation = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        if orientation >= 5 && orientation <= 8 {
            return CGSize(width: height, height: width)
        }
        return CGSize(width: width, height: height)
    }

    static func quickLookPanelSize(
        for entry: ClipboardEntry,
        imagePixelSize: CGSize?,
        in visibleFrame: NSRect
    ) -> NSSize {
        if entry.isImage {
            let maxW = min(1160, floor(visibleFrame.width * 0.78))
            let maxH = min(820, floor(visibleFrame.height * 0.76))
            let minW = min(680, maxW)
            let minH = min(460, maxH)
            let chromeW: CGFloat = 32
            let chromeH: CGFloat = 108

            if let px = imagePixelSize, px.width > 0, px.height > 0 {
                let availW = max(200, maxW - chromeW)
                let availH = max(200, maxH - chromeH)
                let scale = min(availW / px.width, availH / px.height)
                let fittedW = ceil(px.width * min(scale, 1.0)) + chromeW
                let fittedH = ceil(px.height * min(scale, 1.0)) + chromeH
                let finalW = min(maxW, max(minW, fittedW))
                let finalH = min(maxH, max(minH, fittedH))
                return NSSize(width: finalW, height: finalH)
            }
            return NSSize(width: min(920, maxW), height: min(640, maxH))
        }

        let width = min(780, max(560, floor(visibleFrame.width * 0.62)))
        let height = min(560, max(400, floor(visibleFrame.height * 0.66)))
        return NSSize(
            width: min(width, max(320, visibleFrame.width - 32)),
            height: min(height, max(280, visibleFrame.height - 32))
        )
    }

    func toggleQuickLook(for entry: ClipboardEntry) {
        if quickLookPanel?.isVisible == true {
            if state.quickLookEntry?.id == entry.id {
                closeQuickLook()
                return
            }
            closeQuickLook()
        }
        state.quickLookEntry = entry

        let screen = panel?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let resolvedImageData = entry.isImage ? ClipboardRepository().resolveDataSync(for: entry) : Data()
        let pixelSize = entry.isImage ? Self.imagePixelSize(from: resolvedImageData) : nil
        let size = Self.quickLookPanelSize(for: entry, imagePixelSize: pixelSize, in: visible)

        let originX = visible.midX - size.width / 2
        let idealY = visible.midY - size.height / 2
        let originY = min(max(visible.minY + 12, idealY), visible.maxY - size.height - 12)
        let frame = NSRect(x: originX, y: originY, width: size.width, height: size.height)

        let qlPanel = TopClipboardDockPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        qlPanel.level = .floating
        qlPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        qlPanel.backgroundColor = .clear
        qlPanel.isOpaque = false
        qlPanel.hasShadow = true
        qlPanel.contentView = NSHostingView(
            rootView: TopClipboardQuickLookView(
                entry: entry,
                pixelSize: pixelSize,
                onPaste: { [weak self] in
                    self?.viewModel.selectFromPanel(entry)
                    let directPaste = UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.directPaste) as? Bool ?? true
                    self?.close(notify: true, restoreFocus: !directPaste)
                },
                onClose: { [weak self] in
                    self?.closeQuickLook()
                }
            )
        )
        qlPanel.makeKeyAndOrderFront(nil)
        self.quickLookPanel = qlPanel
    }

    func closeQuickLook() {
        quickLookPanel?.close()
        quickLookPanel = nil
        state.quickLookEntry = nil
        if let panel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
            focusSearchField()
        }
    }
}

