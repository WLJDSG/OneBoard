import AppKit
import SwiftUI
import LaunchAtLogin
import OneBoardCore


final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 菜单栏 + 浮动窗口管理器
public final class MenuBarManager: NSObject, NSMenuDelegate {
    public static let shared = MenuBarManager()

    var statusItem: NSStatusItem?
    var calendarStatusItem: NSStatusItem?
    var macStatusItem: NSStatusItem?
    var macStatusTimer: Timer?
    var lastRenderedMacStatusMode: String?
    var lastCalendarDay: Int?
    var calendarDayObserver: NSObjectProtocol?
    var activeMenu: NSMenu?
    var clipboardFloatingWindow: NSPanel?
    var clipboardGlobalMouseMonitor: Any?
    var clipboardLocalPasteTarget: ClipboardLocalPasteTarget?
    var clipboardAppDeactivateObserver: NSObjectProtocol?
    var clipboardTargetApplication: NSRunningApplication?
    var gatewayPanel: NSPanel?
    var gatewayGlobalMouseMonitor: Any?
    var gatewayAppDeactivateObserver: NSObjectProtocol?
    var mainMenuPanel: NSPanel?
    var mainMenuGlobalMouseMonitor: Any?
    var mainMenuAppDeactivateObserver: NSObjectProtocol?

    override init() { super.init() }

    // MARK: - 菜单栏配置（statusItem 由 main.swift 预创建后传入）

    @MainActor public func configure(statusItem: NSStatusItem, calendarItem: NSStatusItem, macItem: NSStatusItem) {
        self.statusItem = statusItem
        guard let button = statusItem.button else { return }
        button.image = createMenuBarIcon()
        button.imagePosition = .imageOnly
        button.title = ""
        button.contentTintColor = nil
        button.toolTip = Constants.appName
        button.setAccessibilityLabel(Constants.appName)
        button.setAccessibilityIdentifier("OneBoard.Main")
        button.target = self
        button.action = #selector(handleClick)
        button.sendAction(on: [.leftMouseUp])
        statusItem.isVisible = true
        configureAuxiliaryStatusItems(calendar: calendarItem, macStatus: macItem)
        calendarDayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateCalendarIconIfNeeded(force: true) }
        }
        macStatusTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateMacStatusLabel()
                self?.updateCalendarIconIfNeeded()
            }
        }
        macStatusTimer?.tolerance = 0.25
    }

    @MainActor private func updateMacStatusLabel() {
        guard let item = macStatusItem, item.isVisible, let button = item.button else { return }
        let defaults = UserDefaults.standard
        let mode = defaults.string(forKey: "macStatus.menuMode") ?? "network"
        if mode == "icon" {
            if lastRenderedMacStatusMode == "icon" { return }
            lastRenderedMacStatusMode = "icon"
            button.title = ""
            button.imagePosition = .imageOnly
            button.image = Self.macStatusFallbackIcon()
            item.length = NSStatusItem.squareLength
            return
        }
        lastRenderedMacStatusMode = mode
        let model = MacStatusModel.shared
        model.start()
        button.title = ""
        button.imagePosition = .imageOnly
        let image: NSImage
        switch mode {
        case "cpu":
            image = Self.macStatusMetricImage(
                symbolName: "cpu",
                text: "\(Int((model.cpu * 100).rounded()))%",
                reservedTemplate: "100%"
            )
            item.length = image.size.width + 4
        case "memory":
            image = Self.macStatusMetricImage(
                symbolName: "memorychip",
                text: "\(Int((model.memory * 100).rounded()))%",
                reservedTemplate: "100%"
            )
            item.length = image.size.width + 4
        default:
            image = Self.networkImage(upload: model.upload, download: model.download)
            item.length = image.size.width + 2
        }
        button.image = image
    }

    @MainActor @objc private func handleClick() {
        guard NSApp.currentEvent?.type != .rightMouseUp else { return }
        showMenu()
    }

    @MainActor func showMenu(anchor: NSView? = nil) {
        if let mainMenuPanel, mainMenuPanel.isVisible {
            closeMainMenuPanel()
            return
        }
        showMainMenuPanel(anchor: anchor ?? statusItem?.button)
    }

    @MainActor
    func showMainMenuPanel(anchor: NSView? = nil) {
        if let mainMenuPanel, mainMenuPanel.isVisible {
            mainMenuPanel.makeKeyAndOrderFront(nil)
            return
        }
        if FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.aiAccounts) {
            Task { @MainActor in
                _ = await GeminiAccountViewModel.shared.syncExternalAntigravityAccount()
            }
        }

        let panel: NSPanel
        let panelSize: CGSize
        if let existing = mainMenuPanel, let hostingView = existing.contentView as? NSHostingView<MainMenuPopoverView> {
            hostingView.rootView = MainMenuPopoverView()
            let fittingSize = hostingView.fittingSize
            panelSize = CGSize(width: MainMenuPopoverLayout.size.width, height: max(280, fittingSize.height))
            existing.setContentSize(panelSize)
            panel = existing
        } else {
            let hostingView = NSHostingView(rootView: MainMenuPopoverView())
            hostingView.wantsLayer = true
            hostingView.layer?.cornerRadius = InterfaceMetrics.panelRadius
            hostingView.layer?.masksToBounds = true
            let fittingSize = hostingView.fittingSize
            panelSize = CGSize(width: MainMenuPopoverLayout.size.width, height: max(280, fittingSize.height))

            let created = ClipboardPanel(
                contentRect: NSRect(origin: .zero, size: panelSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.level = .floating
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            created.isFloatingPanel = true
            created.hidesOnDeactivate = false
            created.backgroundColor = .clear
            created.isOpaque = false
            created.hasShadow = true
            created.contentView = hostingView
            panel = created
            mainMenuPanel = created
        }

        if let anchor, let anchorWindow = anchor.window {
            let anchorRect = anchor.convert(anchor.bounds, to: nil)
            let screenRect = anchorWindow.convertToScreen(anchorRect)
            let screenFrame = anchorWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
            let x = min(max(screenFrame.minX + 8, screenRect.midX - panelSize.width / 2), screenFrame.maxX - panelSize.width - 8)
            let y = screenRect.minY - panelSize.height - 6
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            FloatingWindowManager.positionAtTopRight(panel)
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        if mainMenuAppDeactivateObserver == nil {
            mainMenuAppDeactivateObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard self?.activeMenu == nil else { return }
                    self?.closeMainMenuPanel()
                }
            }
        }

        if mainMenuGlobalMouseMonitor == nil {
            mainMenuGlobalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let panel = self.mainMenuPanel, panel.isVisible, self.activeMenu == nil else { return }
                    let mouse = NSEvent.mouseLocation
                    if !NSPointInRect(mouse, panel.frame),
                       !MenuBarSubmenuCoordinator.shared.isMouseInsideAnyPanel(point: mouse) {
                        self.closeMainMenuPanel()
                    }
                }
            }
        }
    }

    @MainActor func closeMainMenuPanel() {
        MenuBarSubmenuCoordinator.shared.closeAll()
        mainMenuPanel?.orderOut(nil)
        if let monitor = mainMenuGlobalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            mainMenuGlobalMouseMonitor = nil
        }
        if let observer = mainMenuAppDeactivateObserver {
            NotificationCenter.default.removeObserver(observer)
            mainMenuAppDeactivateObserver = nil
        }
    }

    @MainActor func openClipboardFromPopover() { closeMainMenuPanel(); openClipboard() }
    @MainActor func openTodoFromPopover() { closeMainMenuPanel(); openTodoPanel() }
    @MainActor func openTextToolsFromPopover() { closeMainMenuPanel(); openTextTools() }
    @MainActor func openNetworkCaptureFromPopover() { closeMainMenuPanel(); openNetworkCapture() }
    @MainActor func openGatewayFromPopover() { closeMainMenuPanel(); openGatewaySwitcher() }
    @MainActor func openCommandPaletteFromPopover() {
        closeMainMenuPanel()
        guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.launcher) else { return }
        LauncherCoordinator.shared.openCommandPalette()
    }
    @MainActor func openLaunchpadFromPopover() {
        closeMainMenuPanel()
        guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.launcher) else { return }
        LauncherCoordinator.shared.openLaunchpad()
    }
    @MainActor func openScreenshotHistoryFromPopover() { closeMainMenuPanel(); ScreenshotHistoryTimelineWindowManager.shared.show() }
    @MainActor func openScreenRecordingFromPopover() { closeMainMenuPanel(); ScreenRecordingOverlayController.shared.toggleOrStart() }
    @MainActor func openSettingsFromPopover() { closeMainMenuPanel(); openSettings() }
    @MainActor func quitFromPopover() { closeMainMenuPanel(); quitApp() }

    @MainActor func popupDesktopNewFileMenu(from anchor: NSView) {
        MenuBarSubmenuCoordinator.shared.openLevel2(.desktopNewFile, anchor: anchor)
    }

    @MainActor func popupAIModelMenu(from anchor: NSView) {
        MenuBarSubmenuCoordinator.shared.openLevel2(.aiModels, anchor: anchor)
    }

    @MainActor func popupAccountMenu(from anchor: NSView) {
        MenuBarSubmenuCoordinator.shared.openLevel2(.accounts, anchor: anchor)
    }

    @MainActor func popupMaintenanceMenu(from anchor: NSView) {
        MenuBarSubmenuCoordinator.shared.openLevel2(.maintenance, anchor: anchor)
    }

    @MainActor func createDesktopFileFromPopover(kind: FinderFileKind) {
        closeMainMenuPanel()
        DesktopFileCreation.create(kind: kind)
    }

    @MainActor func openCodexSettingsFromPopover() {
        closeMainMenuPanel()
        SettingsWindowManager.shared.show(selectedTab: .codexAccounts)
    }

    @MainActor func openClaudeSettingsFromPopover() {
        closeMainMenuPanel()
        SettingsWindowManager.shared.show(selectedTab: .claudeAccounts)
    }

    @MainActor func openGeminiSettingsFromPopover() {
        closeMainMenuPanel()
        SettingsWindowManager.shared.show(selectedTab: .geminiAccounts)
    }

    @MainActor func openAIModelSettingsFromPopover() {
        closeMainMenuPanel()
        SettingsWindowManager.shared.show(selectedTab: .aiModels)
    }

    @MainActor func switchAIModelFromPopover(profileID: UUID) {
        closeMainMenuPanel()
        Task { @MainActor in
            let message = await AIModelSwitcherViewModel.shared.switchProfile(id: profileID)
            let alert = NSAlert()
            alert.messageText = L10n.tr("AI 模型")
            alert.informativeText = message
            alert.alertStyle = .informational
            alert.addButton(withTitle: L10n.tr("好"))
            alert.runModal()
        }
    }

    @MainActor func switchCodexAccountFromPopover(id: UUID) {
        closeMainMenuPanel()
        Task { @MainActor in
            let message = await CodexAccountViewModel.shared.requestSwitch(id: id)
            let alert = NSAlert()
            alert.messageText = L10n.tr("Codex 账号")
            alert.informativeText = message
            alert.alertStyle = .informational
            alert.addButton(withTitle: L10n.tr("好"))
            alert.runModal()
        }
    }

    @MainActor func switchGeminiAccountFromPopover(id: UUID) {
        closeMainMenuPanel()
        Task { @MainActor in
            if GeminiAccountViewModel.shared.requiresAntigravityLogin(id: id) {
                SettingsWindowManager.shared.show(selectedTab: .geminiAccounts)
            }
            let message = await GeminiAccountViewModel.shared.switchAccount(id: id)
            let alert = NSAlert()
            alert.messageText = L10n.tr("Gemini 账号")
            alert.informativeText = message
            alert.alertStyle = .informational
            alert.addButton(withTitle: L10n.tr("好"))
            alert.runModal()
        }
    }

    @MainActor func exportDiagnosticLogsFromPopover() {
        closeMainMenuPanel()
        Task { @MainActor in
            do {
                let result = try await DiagnosticLogExporter.exportRecentLogs()
                NSWorkspace.shared.activateFileViewerSelecting([result.fileURL])
            } catch {
                let alert = NSAlert()
                alert.messageText = L10n.tr("导出诊断日志失败")
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.addButton(withTitle: L10n.tr("好"))
                alert.runModal()
            }
        }
    }

    @MainActor func clearPrivacyAuthorizationsFromPopover() {
        closeMainMenuPanel()
        clearPrivacyAuthorizations()
    }

    @MainActor func runUninstallerFromPopover() {
        closeMainMenuPanel()
        runUninstaller()
    }

    /// 原生菜单负责快捷操作，配置和维护集中放在末尾。
    func makeMainMenu() -> NSMenu {
        let menu = NSMenu()
        let tools = actionItem(L10n.tr("工具箱"), icon: "curlybraces", action: #selector(openTextTools))
        menu.addItem(actionItem(L10n.tr("剪贴板历史…"), icon: "doc.on.clipboard", action: #selector(openClipboard)))
        let desktop = NSMenuItem(title: L10n.tr("在桌面新建文件"), action: nil, keyEquivalent: "")
        let desktopMenu = NSMenu()
        let enabledTypes = UserDefaults(suiteName: Constants.appGroupIdentifier)?.stringArray(forKey: Constants.UserDefaultsKeys.enabledFileTypes) ?? ["txt", "docx", "xlsx"]
        for kind in enabledTypes.compactMap(FinderFileKind.init(rawValue:)) {
            let item = actionItem(L10n.format("新建 .%@ 文件", String(describing: kind.rawValue)), icon: "doc.badge.plus", action: #selector(createDesktopFile(_:)))
            item.representedObject = kind.rawValue
            desktopMenu.addItem(item)
        }
        desktop.submenu = desktopMenu
        desktop.image = NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: nil)
        menu.addItem(actionItem(L10n.tr("日程…"), icon: "calendar.badge.clock", action: #selector(openTodoPanel)))
        menu.addItem(tools)
        menu.addItem(actionItem(L10n.tr("文件处理…"), icon: "wand.and.stars", action: #selector(openFileProcessing)))
        menu.addItem(actionItem(L10n.tr("网络抓包…"), icon: "network", action: #selector(openNetworkCapture)))
        menu.addItem(desktop)
        menu.addItem(.separator())
        menu.addItem(actionItem(L10n.tr("网关切换…"), icon: "network", action: #selector(openGatewaySwitcher), key: "g"))
        menu.addItem(.separator())
        menu.addItem(actionItem(L10n.tr("设置…"), icon: "gearshape", action: #selector(openSettings), key: ","))
        let maintenance = NSMenuItem(title: L10n.tr("维护"), action: nil, keyEquivalent: "")
        maintenance.image = NSImage(systemSymbolName: "wrench.and.screwdriver", accessibilityDescription: nil)
        let maintenanceMenu = NSMenu()
        maintenanceMenu.addItem(actionItem(L10n.tr("清除 OneBoard 授权…"), icon: "lock.slash", action: #selector(clearPrivacyAuthorizations)))
        maintenanceMenu.addItem(actionItem(L10n.tr("彻底卸载并清理残留…"), icon: "trash", action: #selector(runUninstaller)))
        maintenance.submenu = maintenanceMenu
        menu.addItem(maintenance)
        menu.addItem(actionItem(L10n.tr("退出 OneBoard"), icon: "power", action: #selector(quitApp), key: "q"))
        return menu
    }

    func actionItem(_ title: String, icon: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
        return item
    }

    @MainActor @objc private func createDesktopFile(_ sender: NSMenuItem) {
        guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.finderEnhancements),
              let value = sender.representedObject as? String,
              let kind = FinderFileKind(rawValue: value) else { return }
        DesktopFileCreation.create(kind: kind)
    }

    @MainActor @objc private func captureScreenshot() {
        guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.screenshot) else { return }
        BasicInteractionHost.shared.capture()
    }

    @objc private func openTranslation() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.translation) else { return }
            TranslationPanelWindowManager.shared.show(sourceText: "")
        }
    }

    @objc private func openNetworkCapture() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.networkCapture) else { return }
            CaptureWindowManager.shared.show()
        }
    }
    @objc private func openTextTools() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.textTools) else { return }
            TextToolsWindowManager.shared.show()
        }
    }
    @objc private func openLocalIP() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.textTools) else { return }
            TextToolsWindowManager.shared.show(tool: .ip)
        }
    }

    @objc private func openClipboard() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.clipboard) else { return }
            showClipboardAsFloatingWindow()
        }
    }

    @objc private func openFileShelf() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.fileStaging) else { return }
            FileStagingViewModel.shared.showFloatingShelf()
        }
    }

    @objc private func openFileProcessing() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.fileStaging) else { return }
            FileProcessingWindowManager.shared.show()
        }
    }

    @objc private func openCalendar() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.calendar) || FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.todo) else { return }
            CalendarPanelWindowManager.shared.show()
        }
    }
    @objc private func openMacStatus() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.systemStatus) else { return }
            MacStatusWindowManager.shared.card.toggle()
        }
    }

    @MainActor func configureAuxiliaryStatusItems(calendar: NSStatusItem, macStatus: NSStatusItem) {
        calendarStatusItem = calendar
        macStatusItem = macStatus
        updateCalendarIconIfNeeded(force: true)
        calendar.button?.target = self
        calendar.button?.action = #selector(openCalendar)
        calendar.button?.toolTip = L10n.tr("OneBoard 日程")
        calendar.button?.setAccessibilityLabel(L10n.tr("OneBoard 日程"))
        calendar.button?.setAccessibilityIdentifier("OneBoard.Calendar")
        macStatus.button?.target = self
        macStatus.button?.action = #selector(openMacStatus)
        macStatus.button?.toolTip = L10n.tr("Mac 状态")
        macStatus.button?.setAccessibilityLabel(L10n.tr("Mac 状态"))
        macStatus.button?.setAccessibilityIdentifier("OneBoard.MacStatus")
        updateCalendarStatusItemVisibility()
        updateMacStatusItemVisibility()
    }

    @MainActor private func updateCalendarIconIfNeeded(force: Bool = false) {
        let now = Date()
        let day = Calendar.current.component(.day, from: now)
        guard force || lastCalendarDay != day else { return }
        lastCalendarDay = day
        calendarStatusItem?.button?.image = Self.calendarIcon(for: now)
    }

    @MainActor func updateMacStatusItemVisibility() {
        guard let item = macStatusItem else { return }
        let pluginEnabled = FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.systemStatus)
        let defaults = UserDefaults.standard
        let prefVisible = defaults.object(forKey: Constants.UserDefaultsKeys.macStatusShowInMenuBar) == nil
            || defaults.bool(forKey: Constants.UserDefaultsKeys.macStatusShowInMenuBar)
        let visible = pluginEnabled && prefVisible
        item.isVisible = visible
        if visible {
            updateMacStatusLabel()
            if let button = item.button { MacStatusWindowManager.shared.card.attach(to: button) }
        } else {
            MacStatusWindowManager.shared.card.detach()
        }
    }

    @MainActor func updateCalendarStatusItemVisibility() {
        guard let item = calendarStatusItem else { return }
        let pluginEnabled = FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.calendar)
        let defaults = UserDefaults.standard
        let prefVisible = defaults.object(forKey: Constants.UserDefaultsKeys.calendarShowInMenuBar) == nil
            || defaults.bool(forKey: Constants.UserDefaultsKeys.calendarShowInMenuBar)
        let visible = pluginEnabled && prefVisible
        item.isVisible = visible
        if visible {
            if let button = item.button { CalendarPanelWindowManager.shared.attach(to: button) }
        } else {
            CalendarPanelWindowManager.shared.card.detach()
        }
    }

    public func menuDidClose(_ menu: NSMenu) {
        if activeMenu === menu { activeMenu = nil }
    }

    @objc private func openSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show()
        }
    }

    @objc func openCodexAccountSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show(selectedTab: .codexAccounts)
        }
    }

    @objc func openClaudeAccountSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show(selectedTab: .claudeAccounts)
        }
    }

    @objc func openGeminiAccountSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show(selectedTab: .geminiAccounts)
        }
    }

    @objc func openAIModelSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show(selectedTab: .aiModels)
        }
    }

    @objc func selectAIModel(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
              let profileID = UUID(uuidString: value) else { return }
        Task { @MainActor in
            let message = await AIModelSwitcherViewModel.shared.switchProfile(id: profileID)
            let alert = NSAlert()
            alert.messageText = L10n.tr("AI 模型")
            alert.informativeText = message
            alert.alertStyle = .informational
            alert.addButton(withTitle: L10n.tr("好"))
            alert.runModal()
        }
    }

    @objc func selectCodexAccount(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
              let accountID = UUID(uuidString: value) else { return }
        Task { @MainActor in
            let message = await CodexAccountViewModel.shared.requestSwitch(id: accountID)
            let alert = NSAlert()
            alert.messageText = L10n.tr("Codex 账号")
            alert.informativeText = message
            alert.alertStyle = .informational
            alert.addButton(withTitle: L10n.tr("好"))
            alert.runModal()
        }
    }

    @objc func selectGeminiAccount(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
              let accountID = UUID(uuidString: value) else { return }
        Task { @MainActor in
            if GeminiAccountViewModel.shared.requiresAntigravityLogin(id: accountID) {
                SettingsWindowManager.shared.show(selectedTab: .geminiAccounts)
            }
            let message = await GeminiAccountViewModel.shared.switchAccount(id: accountID)
            let alert = NSAlert()
            alert.messageText = L10n.tr("Gemini 账号")
            alert.informativeText = message
            alert.alertStyle = .informational
            alert.addButton(withTitle: L10n.tr("好"))
            alert.runModal()
        }
    }

    @objc private func openGatewaySwitcher() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isEnabled(OneBoardPluginID.gateway) else { return }
            showGatewaySwitcherPanel()
        }
    }

}

private final class ClipboardTrackingHostingView<Content: View>: NSHostingView<Content> {
    private var trackingArea: NSTrackingArea?
    private var onMouseExit: (() -> Void)?

    @MainActor required init(rootView: Content) {
        super.init(rootView: rootView)
    }

    convenience init(rootView: Content, onMouseExit: @escaping () -> Void) {
        self.init(rootView: rootView)
        self.onMouseExit = onMouseExit
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingArea {
            removeTrackingArea(old)
        }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExit?()
    }
}
