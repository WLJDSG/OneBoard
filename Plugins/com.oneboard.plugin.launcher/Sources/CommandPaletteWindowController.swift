import AppKit
import QuickLookUI
import SwiftUI

private final class CommandPalettePanel: NSPanel, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    var previewURLProvider: (() -> URL?)?
    var quickLookKeyHandler: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        if panel.dataSource === self {
            panel.dataSource = nil
        }
        if panel.delegate === self {
            panel.delegate = nil
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURLProvider?() != nil ? 1 : 0
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        previewURLProvider?() as NSURL?
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event else { return false }
        return quickLookKeyHandler?(event) ?? false
    }
}

/// 居中命令面板窗口控制器：跟随鼠标所在屏幕，支持键盘全流导航与外部点击关闭。
@MainActor
final class CommandPaletteWindowController {
    static let shared = CommandPaletteWindowController()

    private let viewModel = CommandPaletteViewModel()
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalMouseMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var resignKeyObserver: NSObjectProtocol?
    private var previousApplication: NSRunningApplication?

    var isVisible: Bool {
        panel?.isVisible == true
    }

    private init() {
        viewModel.onDismiss = { [weak self] in
            self?.hide(restoreFocus: false)
        }
        viewModel.onSwitchToLaunchpad = {
            LauncherCoordinator.shared.switchPaletteToLaunchpad()
        }
        viewModel.onSelectionChanged = { [weak self] in
            self?.refreshQuickLookIfVisible()
        }
    }

    func receivePaletteResults(_ json: String) {
        guard isVisible else { return }
        viewModel.receivePaletteResults(json)
    }

    func toggle() {
        if isVisible {
            hide(restoreFocus: true)
        } else {
            show()
        }
    }

    func show() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let previousApp = (frontmost?.processIdentifier == ownPID) ? nil : frontmost
        previousApplication = previousApp

        viewModel.prepareForDisplay(previousApp: previousApp)

        let panel = ensurePanel()
        positionOnActiveScreen(panel)

        NotificationCenter.default.post(name: .oneBoardWillActivateAuxiliaryWindow, object: nil)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        viewModel.requestSearchFocus()
        claimSearchFocus(in: panel)
        installMonitors()
    }

    /// 把第一响应者交回搜索框：SwiftUI 的 @FocusState 在窗口重新 makeKey 后偶发不生效，
    /// 这里补一层 AppKit 兜底，并重试几帧直到 NSTextField 真的拿到焦点（激活是异步的）。
    private func claimSearchFocus(in panel: NSPanel, remaining: Int = 4) {
        panel.makeKey()
        if let field = Self.firstEditableTextField(in: panel.contentView),
           panel.makeFirstResponder(field) {
            return
        }
        guard remaining > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak panel] in
            guard let self, let panel, panel.isVisible else { return }
            self.claimSearchFocus(in: panel, remaining: remaining - 1)
        }
    }

    private static func firstEditableTextField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField,
           field.isEditable, !field.isHidden, field.alphaValue > 0.01 {
            return field
        }
        for subview in view.subviews {
            if let found = firstEditableTextField(in: subview) { return found }
        }
        return nil
    }

    func hide(restoreFocus: Bool = false) {
        let previous = previousApplication
        previousApplication = nil
        removeMonitors()
        viewModel.dismissCleanup()
        if isQuickLookVisible, let qlPanel = QLPreviewPanel.shared() {
            qlPanel.orderOut(nil)
        }
        panel?.orderOut(nil)
        NotificationCenter.default.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": restoreFocus]
        )
        if restoreFocus,
           NSApp.isActive,
           NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
           NSApp.keyWindow == nil,
           let previous,
           !previous.isTerminated {
            previous.activate(options: [])
        }
    }

    private var isQuickLookVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    func toggleQuickLook() {
        guard let qlPanel = QLPreviewPanel.shared() else { return }
        if isQuickLookVisible {
            qlPanel.orderOut(nil)
            panel?.makeKeyAndOrderFront(nil)
            return
        }
        guard viewModel.selectedPreviewURL != nil else { return }
        panel?.makeKeyAndOrderFront(nil)
        qlPanel.updateController()
        qlPanel.reloadData()
        qlPanel.makeKeyAndOrderFront(nil)
    }

    private func refreshQuickLookIfVisible() {
        guard isQuickLookVisible, let qlPanel = QLPreviewPanel.shared() else { return }
        if viewModel.selectedPreviewURL != nil {
            qlPanel.reloadData()
        } else {
            qlPanel.orderOut(nil)
            panel?.makeKeyAndOrderFront(nil)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }
        let hostingView = NSHostingView(rootView: CommandPaletteView(viewModel: viewModel))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.cornerRadius = 20
        hostingView.layer?.masksToBounds = true

        let size = NSSize(width: 640, height: 420)
        let newPanel = CommandPalettePanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.previewURLProvider = { [weak self] in
            self?.viewModel.selectedPreviewURL
        }
        newPanel.quickLookKeyHandler = { [weak self] event in
            self?.handleQuickLookEvent(event) ?? false
        }
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.contentView = hostingView
        self.panel = newPanel
        return newPanel
    }

    private func positionOnActiveScreen(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = panel.frame.size
        let x = frame.midX - size.width / 2
        let y = frame.minY + frame.height * 0.58 - size.height / 2
        panel.setFrameOrigin(NSPoint(x: x, y: max(frame.minY + 24, y)))
    }

    private func handleQuickLookEvent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        switch event.keyCode {
        case 125: // Down arrow
            viewModel.moveSelection(1)
            return true
        case 126: // Up arrow
            viewModel.moveSelection(-1)
            return true
        case 53: // Esc
            if isQuickLookVisible, let qlPanel = QLPreviewPanel.shared() {
                qlPanel.orderOut(nil)
                panel?.makeKeyAndOrderFront(nil)
                return true
            }
            return false
        case 16 where event.modifierFlags.contains(.command): // Cmd+Y
            toggleQuickLook()
            return true
        default:
            return false
        }
    }

    private func installMonitors() {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.isVisible else { return event }
            switch event.keyCode {
            case 53: // Esc
                if self.isQuickLookVisible, let qlPanel = QLPreviewPanel.shared() {
                    qlPanel.orderOut(nil)
                    self.panel?.makeKeyAndOrderFront(nil)
                    return nil
                }
                self.hide(restoreFocus: true)
                return nil
            case 125: // Down arrow
                self.viewModel.moveSelection(1)
                return nil
            case 126: // Up arrow
                self.viewModel.moveSelection(-1)
                return nil
            case 1: // S
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if flags == [.command, .shift], self.viewModel.selectedItem?.kind == .browserTab {
                    self.viewModel.archiveSelectedBrowserTab()
                    return nil
                }
                return event
            case 8: // C
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if flags == [.command, .shift], self.viewModel.selectedItem?.kind == .file {
                    self.viewModel.copySelectedFilePath()
                    return nil
                }
                if flags == [.command], self.viewModel.selectedItem?.kind == .browserTab {
                    let selectedLength = (self.panel?.firstResponder as? NSTextView)?.selectedRange().length ?? 0
                    if selectedLength == 0 {
                        self.viewModel.copySelectedItemSecondaryURL()
                        return nil
                    }
                }
                return event
            case 13: // W
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if flags == [.command], self.viewModel.selectedItem?.kind == .browserTab {
                    self.viewModel.closeSelectedBrowserTab()
                    return nil
                }
                return event
            case 16: // Y
                if event.modifierFlags.contains(.command),
                   (self.viewModel.selectedPreviewURL != nil || self.isQuickLookVisible) {
                    self.toggleQuickLook()
                    return nil
                }
                return event
            case 36, 76: // Return / Enter
                if event.modifierFlags.contains(.command) {
                    if self.viewModel.selectedItem?.kind == .screenMemory {
                        self.viewModel.showSelectedScreenMemoryInWindow()
                    } else {
                        self.viewModel.revealSelectedInFinder()
                    }
                    return nil
                }
                return event
            default:
                return event
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            let location = NSEvent.mouseLocation
            let inPalette = NSPointInRect(location, panel.frame)
            let inQuickLook = self.isQuickLookVisible && NSPointInRect(location, QLPreviewPanel.shared().frame)
            if event.window !== panel && !inPalette && !inQuickLook {
                self.hide()
            }
            return event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let location = NSEvent.mouseLocation
                let inPalette = NSPointInRect(location, panel.frame)
                let inQuickLook = self.isQuickLookVisible && NSPointInRect(location, QLPreviewPanel.shared().frame)
                if !inPalette && !inQuickLook {
                    self.hide()
                }
            }
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isQuickLookVisible else { return }
                self.hide()
            }
        }

        if let panel {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: panel,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isQuickLookVisible else { return }
                    self.hide()
                }
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
    }
}
