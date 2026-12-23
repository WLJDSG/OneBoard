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

@MainActor
final class TopAcrylicClipboardWindowManager {
    static let shared = TopAcrylicClipboardWindowManager()

    var panel: NSPanel?
    var quickLookPanel: NSPanel?
    var localKeyMonitor: Any?
    var localWheelMonitor: HorizontalWheelScrollMonitor?
    var globalMouseMonitor: Any?
    var localMouseMonitor: Any?
    let viewModel = ClipboardListViewModel()
    let state = TopAcrylicClipboardState()
    var onCloseCallback: (() -> Void)?

    init() {}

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
            panel.makeKeyAndOrderFront(nil)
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

        NotificationCenter.default.post(name: .oneBoardWillActivateAuxiliaryWindow, object: nil)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak panel] in
            if panel?.firstResponder is NSTextView {
                panel?.makeFirstResponder(nil)
            }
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
        NotificationCenter.default.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": restoreFocus]
        )
        if restoreFocus,
           NSApp.isActive,
           NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
           NSApp.keyWindow == nil,
           let previous = ClipboardPopoverHostController.shared.lastExternalApplication,
           !previous.isTerminated {
            previous.activate(options: [])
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
            guard let self, event.window === self.panel || event.window === self.quickLookPanel else {
                return event
            }
            if event.window === self.quickLookPanel {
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
            let filtered = TopAcrylicClipboardView.filteredEntries(
                from: viewModel.entries,
                filter: self.state.filter
            )
            let isEditingSearch = (self.panel?.firstResponder is NSTextView)

            switch event.keyCode {
            case 53: // Esc
                if self.quickLookPanel?.isVisible == true {
                    self.closeQuickLook()
                } else {
                    self.close(notify: true)
                }
                return nil
            case 123 where !isEditingSearch: // Left arrow
                if !filtered.isEmpty {
                    self.localWheelMonitor?.cancelAnimation()
                    self.state.selectByKeyboard(max(0, self.state.selectedIndex - 1))
                }
                return nil
            case 124 where !isEditingSearch: // Right arrow
                if !filtered.isEmpty {
                    self.localWheelMonitor?.cancelAnimation()
                    self.state.selectByKeyboard(min(filtered.count - 1, self.state.selectedIndex + 1))
                }
                return nil
            case 36: // Enter
                if !filtered.isEmpty {
                    let idx = min(max(0, self.state.selectedIndex), filtered.count - 1)
                    viewModel.selectFromPanel(filtered[idx])
                    let directPaste = UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.directPaste) as? Bool ?? true
                    self.close(notify: true, restoreFocus: !directPaste)
                    return nil
                }
                return event
            case 49 where !isEditingSearch: // Space
                if !filtered.isEmpty {
                    let idx = min(max(0, self.state.selectedIndex), filtered.count - 1)
                    self.toggleQuickLook(for: filtered[idx])
                    return nil
                }
                return event
            default:
                return event
            }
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
    }
}

