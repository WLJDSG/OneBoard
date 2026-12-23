import AppKit
import SwiftUI
import LaunchAtLogin
import OneBoardCore
import OneBoardDesignSystem


final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 菜单栏 + 浮动窗口管理器
public final class MenuBarManager: NSObject, NSMenuDelegate {
    public static let shared = MenuBarManager()

    var statusItem: NSStatusItem?
    var activeMenu: NSMenu?
    var clipboardFloatingWindow: NSPanel?
    var clipboardGlobalMouseMonitor: Any?
    var clipboardAppDeactivateObserver: NSObjectProtocol?
    var clipboardTargetApplication: NSRunningApplication?
    var gatewayPanel: NSPanel?
    var gatewayGlobalMouseMonitor: Any?
    var gatewayAppDeactivateObserver: NSObjectProtocol?
    var mainMenuPanel: NSPanel?
    var mainMenuGlobalMouseMonitor: Any?
    var mainMenuLocalMouseMonitor: Any?
    var mainMenuLocalKeyMonitor: Any?
    var mainMenuAppDeactivateObserver: NSObjectProtocol?
    private var themeObserver: NSObjectProtocol?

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
        if themeObserver == nil {
            themeObserver = NotificationCenter.default.addObserver(
                forName: .oneBoardThemeDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.statusItem?.button?.image = self?.createMenuBarIcon()
                }
            }
        }
        configureAuxiliaryStatusItems(calendar: calendarItem, macStatus: macItem)
    }

    @MainActor @objc private func handleClick() {
        guard NSApp.currentEvent?.type != .rightMouseUp else { return }
        showMenu()
    }

    @MainActor func showMenu(anchor: NSView? = nil) {
        if let mainMenuPanel, mainMenuPanel.isVisible {
            closeMainMenuPanel(restoreFocus: true)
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
        if FeaturePluginRegistry.shared.isActive(OneBoardPluginID.aiHub) {
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.aiHub, action: "syncAntigravity")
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
            WindowSessionCoordinator.shared.register(
                window: created,
                role: .transientPopover,
                windowID: "MainMenuPanel",
                dismissHandler: { [weak self] in
                    self?.closeMainMenuPanel(restoreFocus: false)
                }
            )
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

        WindowSessionCoordinator.shared.beginPresentation(for: panel, role: .transientPopover, activateApp: true)

        if mainMenuAppDeactivateObserver == nil {
            mainMenuAppDeactivateObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard self?.activeMenu == nil else { return }
                    self?.closeMainMenuPanel(restoreFocus: false)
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
                        self.closeMainMenuPanel(restoreFocus: false)
                    }
                }
            }
        }

        if mainMenuLocalMouseMonitor == nil {
            mainMenuLocalMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, let panel = self.mainMenuPanel, panel.isVisible, self.activeMenu == nil else { return event }
                let mouse = NSEvent.mouseLocation
                if event.window !== panel,
                   !NSPointInRect(mouse, panel.frame),
                   !MenuBarSubmenuCoordinator.shared.isMouseInsideAnyPanel(point: mouse),
                   event.window?.level != .popUpMenu {
                    self.closeMainMenuPanel(restoreFocus: false)
                }
                return event
            }
        }

        if mainMenuLocalKeyMonitor == nil {
            mainMenuLocalKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let panel = self.mainMenuPanel, panel.isVisible, event.keyCode == 53 else { return event }
                if let inputClient = panel.firstResponder as? NSTextInputClient, inputClient.hasMarkedText() {
                    return event
                }
                self.closeMainMenuPanel(restoreFocus: true)
                return nil
            }
        }
    }

    @MainActor func closeMainMenuPanel(restoreFocus: Bool = false) {
        let panel = mainMenuPanel
        MenuBarSubmenuCoordinator.shared.closeAll()
        panel?.orderOut(nil)
        if let monitor = mainMenuGlobalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            mainMenuGlobalMouseMonitor = nil
        }
        if let monitor = mainMenuLocalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            mainMenuLocalMouseMonitor = nil
        }
        if let monitor = mainMenuLocalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            mainMenuLocalKeyMonitor = nil
        }
        if let observer = mainMenuAppDeactivateObserver {
            NotificationCenter.default.removeObserver(observer)
            mainMenuAppDeactivateObserver = nil
        }
        if let panel {
            WindowSessionCoordinator.shared.endPresentation(for: panel, restoreFocus: restoreFocus)
        }
    }

    @MainActor func openClipboardFromPopover() { closeMainMenuPanel(); openClipboard() }
    @MainActor func openTodoFromPopover() { closeMainMenuPanel(); openTodoPanel() }
    @MainActor func openTextToolsFromPopover() { closeMainMenuPanel(); openTextTools() }
    @MainActor func openNetworkCaptureFromPopover() { closeMainMenuPanel(); openNetworkCapture() }
    @MainActor func openAppManagerFromPopover() { closeMainMenuPanel(); openApplicationManager() }
    @MainActor func openGatewayFromPopover() { closeMainMenuPanel(); openGatewaySwitcher() }
    @MainActor func openCommandPaletteFromPopover() {
        closeMainMenuPanel()
        guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.launcher) else { return }
        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.launcher, action: "openCommandPalette")
    }
    @MainActor func openLaunchpadFromPopover() {
        closeMainMenuPanel()
        guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.launcher) else { return }
        _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.launcher, action: "openLaunchpad")
    }
    @MainActor func openScreenshotHistoryFromPopover() { closeMainMenuPanel(); _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "openHistory") }
    @MainActor func openScreenRecordingFromPopover() { closeMainMenuPanel(); _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "startScreenRecording") }
    @MainActor func openFileProcessingFromPopover() {
        closeMainMenuPanel()
        openFileProcessing()
    }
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
        _ = InstalledPluginStore.shared.performAction(
            forPluginID: OneBoardPluginID.aiHub,
            action: "switchAIProfile",
            payloadJSON: "{\"id\":\"\(profileID.uuidString)\"}"
        )
    }

    @MainActor func switchCodexAccountFromPopover(id: UUID) {
        closeMainMenuPanel()
        _ = InstalledPluginStore.shared.performAction(
            forPluginID: OneBoardPluginID.aiHub,
            action: "switchCodexAccount",
            payloadJSON: "{\"id\":\"\(id.uuidString)\"}"
        )
    }

    @MainActor func switchGeminiAccountFromPopover(id: UUID) {
        closeMainMenuPanel()
        _ = InstalledPluginStore.shared.performAction(
            forPluginID: OneBoardPluginID.aiHub,
            action: "switchGeminiAccount",
            payloadJSON: "{\"id\":\"\(id.uuidString)\"}"
        )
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
    @MainActor func makeMainMenu() -> NSMenu {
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
        if FeaturePluginRegistry.shared.isActive(OneBoardPluginID.fileProcessing) {
            menu.addItem(actionItem(L10n.tr("文件处理…"), icon: "square.stack.3d.up.fill", action: #selector(openFileProcessing)))
        }
        menu.addItem(actionItem(L10n.tr("网络抓包…"), icon: "network", action: #selector(openNetworkCapture)))
        if FeaturePluginRegistry.shared.isActive(OneBoardPluginID.appUninstaller) {
            menu.addItem(actionItem(L10n.tr("应用管理…"), icon: "square.grid.2x2.fill", action: #selector(openApplicationManager)))
        }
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
        guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.screenshot) else { return }
        BasicInteractionHost.shared.capture()
    }

    @objc private func openTranslation() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.translation) else { return }
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.screenshot, action: "openTranslationPanel", payloadJSON: "{\"text\":\"\"}")
        }
    }

    @objc private func openNetworkCapture() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.networkCapture) else { return }
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.networkCapture, action: "show")
        }
    }
    @objc private func openTextTools() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.textTools) else { return }
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.textTools, action: "show")
        }
    }
    @objc private func openLocalIP() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.textTools) else { return }
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.textTools, action: "localIP")
        }
    }

    @objc private func openClipboard() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.clipboard) else { return }
            showClipboardAsFloatingWindow()
        }
    }

    @objc private func openFileShelf() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.fileStaging) else { return }
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.fileStaging, action: "openShelf")
        }
    }

    @objc private func openFileProcessing() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.fileProcessing) else { return }
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.fileProcessing, action: "openFileProcessing")
        }
    }

    @objc private func openApplicationManager() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.appUninstaller) else { return }
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.appUninstaller, action: "openApplicationManager")
        }
    }

    @objc private func openCalendar() {
        Task { @MainActor in Self.routeSchedule("toggle", registry: .shared) }
    }

    @objc private func openMacStatus() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.systemStatus) else { return }
            _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.systemStatus, action: "toggle")
        }
    }

    @MainActor func configureAuxiliaryStatusItems(calendar: NSStatusItem, macStatus: NSStatusItem) {
        calendar.isVisible = false
        macStatus.isVisible = false
    }

    public func menuDidClose(_ menu: NSMenu) {
        if activeMenu === menu { activeMenu = nil }
    }

    @objc private func openSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show(pageID: UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.selectedSettingsTab) ?? SettingsTab.history.rawValue)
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
        guard let value = sender.representedObject as? String else { return }
        Task { @MainActor in
            _ = InstalledPluginStore.shared.performAction(
                forPluginID: OneBoardPluginID.aiHub,
                action: "switchAIProfile",
                payloadJSON: "{\"id\":\"\(value)\"}"
            )
        }
    }

    @objc func selectCodexAccount(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        Task { @MainActor in
            _ = InstalledPluginStore.shared.performAction(
                forPluginID: OneBoardPluginID.aiHub,
                action: "switchCodexAccount",
                payloadJSON: "{\"id\":\"\(value)\"}"
            )
        }
    }

    @objc func selectGeminiAccount(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        Task { @MainActor in
            _ = InstalledPluginStore.shared.performAction(
                forPluginID: OneBoardPluginID.aiHub,
                action: "switchGeminiAccount",
                payloadJSON: "{\"id\":\"\(value)\"}"
            )
        }
    }

    @objc private func openGatewaySwitcher() {
        Task { @MainActor in
            guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.gateway) else { return }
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
