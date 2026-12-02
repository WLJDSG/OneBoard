import AppKit
import SwiftUI
import LaunchAtLogin

/// 剪贴板 / 网关浮动面板（复用类型）
private final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 菜单栏 + 浮动窗口管理器
public final class MenuBarManager: NSObject, NSMenuDelegate {
    public static let shared = MenuBarManager()

    private var statusItem: NSStatusItem?
    private var calendarStatusItem: NSStatusItem?
    private var macStatusItem: NSStatusItem?
    private var macStatusTimer: Timer?
    private var lastCalendarDay: Int?
    private var calendarDayObserver: NSObjectProtocol?
    private var activeMenu: NSMenu?
    private var clipboardFloatingWindow: NSPanel?
    private var clipboardGlobalMouseMonitor: Any?
    private var clipboardLocalPasteTarget: ClipboardLocalPasteTarget?
    private var clipboardAppDeactivateObserver: NSObjectProtocol?
    private var clipboardTargetApplication: NSRunningApplication?
    private var gatewayPanel: NSPanel?
    private var gatewayGlobalMouseMonitor: Any?
    private var gatewayAppDeactivateObserver: NSObjectProtocol?
    private var mainMenuPanel: NSPanel?
    private var mainMenuGlobalMouseMonitor: Any?
    private var mainMenuAppDeactivateObserver: NSObjectProtocol?

    private override init() { super.init() }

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
    }

    @MainActor private func updateMacStatusLabel() {
        guard let item = macStatusItem, let button = item.button else { return }
        let model = MacStatusModel.shared
        model.start()
        let defaults = UserDefaults.standard
        let mode = defaults.string(forKey: "macStatus.menuMode") ?? "network"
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
        case "icon":
            image = Self.macStatusFallbackIcon()
            item.length = NSStatusItem.squareLength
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
        Task { @MainActor in
            _ = await GeminiAccountViewModel.shared.syncExternalAntigravityAccount()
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
    @MainActor func openCommandPaletteFromPopover() { closeMainMenuPanel(); LauncherCoordinator.shared.openCommandPalette() }
    @MainActor func openLaunchpadFromPopover() { closeMainMenuPanel(); LauncherCoordinator.shared.openLaunchpad() }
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

    private func actionItem(_ title: String, icon: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
        return item
    }

    @MainActor @objc private func createDesktopFile(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let kind = FinderFileKind(rawValue: value) else { return }
        DesktopFileCreation.create(kind: kind)
    }

    @MainActor @objc private func captureScreenshot() {
        BasicInteractionHost.shared.capture()
    }

    @objc private func openTranslation() {
        Task { @MainActor in TranslationPanelWindowManager.shared.show(sourceText: "") }
    }

    @objc private func openNetworkCapture() { Task { @MainActor in CaptureWindowManager.shared.show() } }
    @objc private func openTextTools() { Task { @MainActor in TextToolsWindowManager.shared.show() } }
    @objc private func openLocalIP() { Task { @MainActor in TextToolsWindowManager.shared.show(tool: .ip) } }

    @objc private func openClipboard() {
        Task { @MainActor in showClipboardAsFloatingWindow() }
    }

    @objc private func openFileShelf() {
        Task { @MainActor in FileStagingViewModel.shared.showFloatingShelf() }
    }

    @objc private func openCalendar() {
        Task { @MainActor in CalendarPanelWindowManager.shared.show() }
    }
    @objc private func openMacStatus() { Task { @MainActor in MacStatusWindowManager.shared.card.toggle() } }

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
        let defaults = UserDefaults.standard
        let visible = defaults.object(forKey: Constants.UserDefaultsKeys.macStatusShowInMenuBar) == nil
            || defaults.bool(forKey: Constants.UserDefaultsKeys.macStatusShowInMenuBar)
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
        let defaults = UserDefaults.standard
        let visible = defaults.object(forKey: Constants.UserDefaultsKeys.calendarShowInMenuBar) == nil
            || defaults.bool(forKey: Constants.UserDefaultsKeys.calendarShowInMenuBar)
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

    @objc private func openCodexAccountSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show(selectedTab: .codexAccounts)
        }
    }

    @objc private func openClaudeAccountSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show(selectedTab: .claudeAccounts)
        }
    }

    @objc private func openGeminiAccountSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show(selectedTab: .geminiAccounts)
        }
    }

    @objc private func openAIModelSettings() {
        Task { @MainActor in
            SettingsWindowManager.shared.show(selectedTab: .aiModels)
        }
    }

    @objc private func selectAIModel(_ sender: NSMenuItem) {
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

    @objc private func selectCodexAccount(_ sender: NSMenuItem) {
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

    @objc private func selectGeminiAccount(_ sender: NSMenuItem) {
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
            showGatewaySwitcherPanel()
        }
    }

    private func makeCodexAccountMenu() -> NSMenu {
        let submenu = NSMenu(title: L10n.tr("Codex 账号"))
        let store = CodexAccountStore.shared
        let profiles = store.profiles
        let activeID = store.activeAccountID
        let pendingID = store.pendingAccountID

        if profiles.isEmpty {
            let emptyItem = NSMenuItem(title: L10n.tr("暂无已保存账号"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        } else {
            for profile in profiles {
                let item = NSMenuItem(
                    title: profile.displayTitle,
                    action: #selector(selectCodexAccount(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = profile.id.uuidString
                item.state = activeID == profile.id ? .on : .off
                if pendingID == profile.id {
                    item.image = NSImage(systemSymbolName: "hourglass", accessibilityDescription: L10n.tr("Codex 账号正在切换"))
                }
                item.isEnabled = pendingID == nil && activeID != profile.id
                submenu.addItem(item)
            }
        }

        submenu.addItem(NSMenuItem.separator())
        let manageItem = NSMenuItem(
            title: L10n.tr("管理 Codex 账号..."),
            action: #selector(openCodexAccountSettings),
            keyEquivalent: ""
        )
        manageItem.target = self
        manageItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: L10n.tr("管理 Codex 账号"))
        submenu.addItem(manageItem)
        return submenu
    }

    private func makeGeminiAccountMenu() -> NSMenu {
        let submenu = NSMenu(title: L10n.tr("Gemini 账号"))
        let store = GeminiAccountStore.shared
        let profiles = store.profiles
        let activeID = store.activeAccountID

        if profiles.isEmpty {
            let emptyItem = NSMenuItem(title: L10n.tr("暂无已保存账号"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        } else {
            for profile in profiles {
                let item = NSMenuItem(
                    title: profile.menuBarSummaryTitle,
                    action: #selector(selectGeminiAccount(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = profile.id.uuidString
                item.state = activeID == profile.id ? .on : .off
                item.isEnabled = activeID != profile.id
                submenu.addItem(item)
            }
        }

        submenu.addItem(NSMenuItem.separator())
        let manageItem = NSMenuItem(
            title: L10n.tr("管理 Gemini 账号..."),
            action: #selector(openGeminiAccountSettings),
            keyEquivalent: ""
        )
        manageItem.target = self
        manageItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: L10n.tr("管理 Gemini 账号"))
        submenu.addItem(manageItem)
        return submenu
    }

    private func makeAIModelMenu() -> NSMenu {
        let root = NSMenu(title: L10n.tr("AI 模型"))
        let store = AIProviderStore.shared
        let profiles = store.profiles

        for client in AIClient.allCases {
            let clientItem = NSMenuItem(title: client.title, action: nil, keyEquivalent: "")
            let clientMenu = NSMenu(title: client.title)
            let clientProfiles = profiles.filter { $0.client == client }
            let activeID = store.activeID(for: client)
            if clientProfiles.isEmpty {
                let empty = NSMenuItem(title: L10n.tr("暂无配置"), action: nil, keyEquivalent: "")
                empty.isEnabled = false
                clientMenu.addItem(empty)
            } else {
                for profile in clientProfiles {
                    let item = NSMenuItem(
                        title: "\(profile.title) · \(profile.model)",
                        action: #selector(selectAIModel(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = profile.id.uuidString
                    item.state = activeID == profile.id ? .on : .off
                    item.isEnabled = activeID != profile.id
                    clientMenu.addItem(item)
                }
            }
            clientItem.submenu = clientMenu
            root.addItem(clientItem)
        }

        root.addItem(NSMenuItem.separator())
        let manage = NSMenuItem(title: L10n.tr("管理 AI 模型..."), action: #selector(openAIModelSettings), keyEquivalent: "")
        manage.target = self
        manage.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: L10n.tr("管理 AI 模型"))
        root.addItem(manage)
        return root
    }

    @objc private func openTodoPanel() {
        Task { @MainActor in
            CalendarPanelWindowManager.shared.show()
        }
    }

    @objc private func runUninstaller() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("彻底卸载 OneBoard？")
        alert.informativeText = L10n.tr("将清理 Codex 账号凭据、AI 供应商密钥、隐私权限、菜单栏状态、偏好设置、缓存和当前 OneBoard.app，并退出应用。")
        alert.alertStyle = .critical
        alert.addButton(withTitle: L10n.tr("彻底卸载"))
        alert.addButton(withTitle: L10n.tr("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task { @MainActor in
            do {
                try await SensitiveOperationAuthorizer().authorize(reason: L10n.tr("确认彻底卸载 OneBoard 并清理本机数据"))
                LaunchAtLogin.isEnabled = false
                UserDefaults.standard.set(false, forKey: Constants.UserDefaultsKeys.launchAtLogin)
                try launchDeferredUninstaller()
                if let appDelegate = AppDelegate.shared {
                    appDelegate.requestTermination()
                } else {
                    NSApp.terminate(nil)
                }
            } catch {
                let failure = NSAlert()
                failure.messageText = L10n.tr("未能开始卸载")
                failure.informativeText = error.localizedDescription
                failure.alertStyle = .warning
                failure.addButton(withTitle: L10n.tr("好"))
                failure.runModal()
            }
        }
    }

    private func launchDeferredUninstaller() throws {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.oneboard.mac"
        let appPath = Bundle.main.bundlePath
        let pid = ProcessInfo.processInfo.processIdentifier
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-uninstall-\(UUID().uuidString).sh")
        let script = deferredUninstallScript()

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [scriptURL.path, "\(pid)", bundleID, appPath]
        try task.run()
    }

    private func deferredUninstallScript() -> String {
        #"""
        #!/bin/bash
        set +e

        APP_PID="$1"
        CURRENT_BUNDLE_ID="$2"
        APP_PATH="$3"

        while kill -0 "$APP_PID" 2>/dev/null; do
            sleep 0.2
        done

        BUNDLE_IDS=(
            "$CURRENT_BUNDLE_ID"
            "com.oneboard.mac"
            "com.oneboard.mac.dev"
            "com.oneboard.mac.dev2"
            "com.oneboard.mac.Findersync"
            "com.oneboard.mac.Findersync.dev"
            "com.oneboard.mac.Findersync.dev2"
            "com.oneboard.mac-LaunchAtLoginHelper"
            "com.oneboard.mac.dev-LaunchAtLoginHelper"
            "com.oneboard.mac.dev2-LaunchAtLoginHelper"
        )
        TCC_SERVICES=(All Accessibility ScreenCapture ListenEvent PostEvent SystemPolicyAllFiles SystemPolicyAppBundles SystemPolicyDesktopFolder SystemPolicyDocumentsFolder SystemPolicyDownloadsFolder SystemPolicyRemovableVolumes SystemPolicyNetworkVolumes AppleEvents UserNotifications Microphone Camera Calendar Reminders)

        # 恢复触控板四指/五指捏合系统原生手势
        /usr/bin/defaults write com.apple.dock showLaunchpadGestureEnabled -bool true >/dev/null 2>&1
        /usr/bin/defaults write com.apple.AppleMultitouchTrackpad TrackpadFourFingerPinchGesture -int 2 >/dev/null 2>&1
        /usr/bin/defaults write com.apple.AppleMultitouchTrackpad TrackpadFiveFingerPinchGesture -int 2 >/dev/null 2>&1
        /usr/bin/defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFourFingerPinchGesture -int 2 >/dev/null 2>&1
        /usr/bin/defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadFiveFingerPinchGesture -int 2 >/dev/null 2>&1
        /usr/bin/defaults -currentHost write -g com.apple.trackpad.fourFingerPinchSwipeGesture -int 2 >/dev/null 2>&1
        /usr/bin/defaults -currentHost write -g com.apple.trackpad.fiveFingerPinchSwipeGesture -int 2 >/dev/null 2>&1
        if [ -x /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings ]; then
            /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u >/dev/null 2>&1
        fi
        /usr/bin/killall Dock >/dev/null 2>&1

        # 每个 Codex 账号对应一个同服务名的通用密码项；限制循环次数避免异常状态下无限重试。
        for ((INDEX=0; INDEX<100; INDEX++)); do
            /usr/bin/security delete-generic-password -s "com.oneboard.mac.codex-auth-cache" >/dev/null 2>&1 || break
        done
        for ((INDEX=0; INDEX<100; INDEX++)); do
            /usr/bin/security delete-generic-password -s "com.oneboard.mac.ai-provider-key" >/dev/null 2>&1 || break
        done

        for BID in "${BUNDLE_IDS[@]}"; do
            [ -z "$BID" ] && continue
            for SERVICE in "${TCC_SERVICES[@]}"; do
                /usr/bin/tccutil reset "$SERVICE" "$BID" >/dev/null 2>&1
            done
            /usr/bin/defaults delete "$BID" >/dev/null 2>&1
            /bin/rm -rf "$HOME/Library/Caches/$BID" >/dev/null 2>&1
            /bin/rm -rf "$HOME/Library/Application Support/$BID" >/dev/null 2>&1
            /bin/rm -rf "$HOME/Library/Saved Application State/$BID.savedState" >/dev/null 2>&1
            /bin/rm -rf "$HOME/Library/HTTPStorages/$BID" >/dev/null 2>&1
            /bin/rm -rf "$HOME/Library/Containers/$BID" >/dev/null 2>&1
            /bin/rm -f "$HOME/Library/Preferences/$BID.plist" >/dev/null 2>&1
        done

        # 辅助功能列表单独重试主 Bundle ID；此时 App 仍存在，tccutil 可解析代码签名。
        /usr/bin/tccutil reset Accessibility "$CURRENT_BUNDLE_ID" >/tmp/oneboard-uninstall-tcc.log 2>&1

        # 注销 Finder 扩展（清掉系统扩展登记里的启用记录；重装后会自动重新登记）。
        for FSBID in "com.oneboard.mac.Findersync" "com.oneboard.mac.Findersync.dev" "com.oneboard.mac.Findersync.dev2"; do
            /usr/sbin/pluginkit -r -i "$FSBID" >/dev/null 2>&1
        done

        /bin/rm -rf "$HOME/Library/Group Containers/group.com.oneboard.mac" >/dev/null 2>&1
        /bin/rm -rf "$HOME/Library/Application Scripts/group.com.oneboard.mac" >/dev/null 2>&1
        /bin/rm -rf "$HOME/Library/Application Support/OneBoard" >/dev/null 2>&1

        # 注意：iCloud 中的配置备份（CloudKit 私有库 app/oneboard）刻意保留，
        # 不删除任何 Mobile Documents / CloudKit / iCloud 容器路径，重装后可用于恢复。

        # 当前 Helper 可在 sudoers 允许范围内自卸载，不再弹管理员密码框。
        /usr/bin/sudo -n /usr/local/bin/oneboard-gateway-helper --uninstall >/dev/null 2>&1

        /usr/bin/python3 - <<'PY' >/dev/null 2>&1
        import os
        import plistlib

        files = [
            os.path.expanduser('~/Library/Preferences/com.apple.controlcenter.plist'),
            os.path.expanduser('~/Library/Preferences/com.apple.universalaccessAuthWarning.plist'),
            os.path.expanduser('~/Library/Preferences/com.apple.corespotlightui.plist'),
        ]

        for path in files:
            if not os.path.exists(path):
                continue
            try:
                with open(path, 'rb') as f:
                    plist = plistlib.load(f)
            except Exception:
                continue

            changed = False
            if isinstance(plist.get('CSReceiverBundleIdentifierState'), dict):
                before = len(plist['CSReceiverBundleIdentifierState'])
                plist['CSReceiverBundleIdentifierState'] = {
                    k: v for k, v in plist['CSReceiverBundleIdentifierState'].items()
                    if 'oneboard' not in str(k).lower()
                }
                changed = changed or len(plist['CSReceiverBundleIdentifierState']) != before

            before = len(plist)
            plist = {
                k: v for k, v in plist.items()
                if 'oneboard' not in str(k).lower()
            }
            changed = changed or len(plist) != before

            if changed:
                try:
                    with open(path, 'wb') as f:
                        plistlib.dump(plist, f)
                except Exception:
                    pass
        PY

        /usr/bin/killall cfprefsd ControlCenter Dock >/dev/null 2>&1

        if [[ "$APP_PATH" == *.app && -d "$APP_PATH" ]]; then
            /bin/rm -rf "$APP_PATH" >/dev/null 2>&1
        fi

        /bin/rm -f "$0" >/dev/null 2>&1
        """#
    }

    /// 清理系统 plist 中的 OneBoard 条目
    private func plistCleanHelper() {
        let home = NSHomeDirectory()
        let files = [
            "\(home)/Library/Preferences/com.apple.controlcenter.plist",
            "\(home)/Library/Preferences/com.apple.universalaccessAuthWarning.plist",
            "\(home)/Library/Preferences/com.apple.corespotlightui.plist",
        ]
        for filePath in files {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)),
                  var plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { continue }
            var changed = false
            if var dict = plist["CSReceiverBundleIdentifierState"] as? [String: Any] {
                let before = dict.count
                dict = dict.filter { !$0.key.lowercased().contains("oneboard") }
                if dict.count != before { changed = true; plist["CSReceiverBundleIdentifierState"] = dict }
            }
            let before = plist.count
            plist = plist.filter { !$0.key.lowercased().contains("oneboard") }
            if plist.count != before { changed = true }
            if changed {
                let newData = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
                try? newData?.write(to: URL(fileURLWithPath: filePath))
            }
        }
    }

    @MainActor @objc private func quitApp() {
        if let delegate = AppDelegate.shared { delegate.requestTermination() }
        else { NSApp.terminate(nil) }
    }

    // MARK: - 图标

    private func createMenuBarIcon() -> NSImage {
        Self.oneBoardMenuBarIcon()
    }

    static func oneBoardMenuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.black.setStroke()
            ctx.setLineWidth(1.4)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Lucide layers 风格：干净细腻的等距叠层线条
            let topDiamond = CGMutablePath()
            topDiamond.move(to: CGPoint(x: 9.0, y: 15.6))
            topDiamond.addLine(to: CGPoint(x: 15.4, y: 12.2))
            topDiamond.addLine(to: CGPoint(x: 9.0, y: 8.8))
            topDiamond.addLine(to: CGPoint(x: 2.6, y: 12.2))
            topDiamond.closeSubpath()
            ctx.addPath(topDiamond)
            ctx.strokePath()

            let midChevron = CGMutablePath()
            midChevron.move(to: CGPoint(x: 2.6, y: 9.0))
            midChevron.addLine(to: CGPoint(x: 9.0, y: 5.6))
            midChevron.addLine(to: CGPoint(x: 15.4, y: 9.0))
            ctx.addPath(midChevron)
            ctx.strokePath()

            let bottomChevron = CGMutablePath()
            bottomChevron.move(to: CGPoint(x: 2.6, y: 5.8))
            bottomChevron.addLine(to: CGPoint(x: 9.0, y: 2.4))
            bottomChevron.addLine(to: CGPoint(x: 15.4, y: 5.8))
            ctx.addPath(bottomChevron)
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }

    static func calendarIcon(for date: Date = Date()) -> NSImage {
        let dayText = "\(Calendar.current.component(.day, from: date))"
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.black.setStroke()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Tabler / Lucide calendar 风格：细线轮廓 + 顶部装订针 + 分割线
            let bodyRect = NSRect(x: 2.2, y: 1.8, width: 13.6, height: 12.6)
            let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 2.8, yRadius: 2.8)
            bodyPath.lineWidth = 1.35
            bodyPath.stroke()

            ctx.setLineWidth(1.25)
            ctx.move(to: CGPoint(x: bodyRect.minX + 0.5, y: 11.1))
            ctx.addLine(to: CGPoint(x: bodyRect.maxX - 0.5, y: 11.1))
            ctx.move(to: CGPoint(x: 6.0, y: 13.5))
            ctx.addLine(to: CGPoint(x: 6.0, y: 16.0))
            ctx.move(to: CGPoint(x: 12.0, y: 13.5))
            ctx.addLine(to: CGPoint(x: 12.0, y: 16.0))
            ctx.strokePath()

            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 8.4, weight: .semibold),
                .foregroundColor: NSColor.black,
            ]
            let attr = NSAttributedString(string: dayText, attributes: attributes)
            let size = attr.size()
            let lowerHeight: CGFloat = 9.3
            attr.draw(at: NSPoint(x: (18.0 - size.width) / 2.0, y: bodyRect.minY + (lowerHeight - size.height) / 2.0))
            return true
        }
        image.isTemplate = true
        return image
    }

    static func macStatusFallbackIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let bezel = NSBezierPath(roundedRect: NSRect(x: 1.7, y: 1.7, width: 14.6, height: 14.6), xRadius: 3.2, yRadius: 3.2)
            bezel.lineWidth = 1.35
            bezel.stroke()

            guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
            ctx.setLineWidth(1.45)
            ctx.setLineCap(.round)
            let bars: [(CGFloat, CGFloat, CGFloat)] = [
                (5.6, 6.0, 11.2),
                (9.0, 5.0, 13.0),
                (12.4, 6.8, 11.8),
            ]
            for (x, y0, y1) in bars {
                ctx.move(to: CGPoint(x: x, y: y0))
                ctx.addLine(to: CGPoint(x: x, y: y1))
            }
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }

    static func macStatusMetricImage(symbolName: String, text: String, reservedTemplate: String) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.black,
        ]
        let reservedWidth = ceil((reservedTemplate as NSString).size(withAttributes: attributes).width)
        let padding: CGFloat = 2.0
        let symbolWidth: CGFloat = 13.0
        let gap: CGFloat = 3.5
        let width = ceil(padding + symbolWidth + gap + reservedWidth + padding)
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11.5, weight: .medium))

        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            if let symbol {
                let scale = min(symbolWidth / symbol.size.width, 13.0 / symbol.size.height)
                let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                symbol.draw(in: NSRect(x: padding + (symbolWidth - size.width) / 2.0, y: (18.0 - size.height) / 2.0, width: size.width, height: size.height))
            }
            let textSize = (text as NSString).size(withAttributes: attributes)
            let x = width - padding - textSize.width
            let y = (18.0 - textSize.height) / 2.0
            (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }

    static func menuSymbol(_ name: String) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium)) else { return nil }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let scale = min(16 / symbol.size.width, 16 / symbol.size.height)
            let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            symbol.draw(in: NSRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            return true
        }
        image.isTemplate = true
        return image
    }

    static func networkImage(upload: Double, download: Double) -> NSImage {
        func speed(_ value: Double) -> String {
            guard value.isFinite, value > 0 else { return "0 K/s" }
            var amount = value / 1024
            let units = ["K/s", "M/s", "G/s", "T/s"]
            var index = 0
            while amount >= 1000 && index < units.count - 1 { amount /= 1024; index += 1 }
            if amount >= 1000 { return "999 " + units[index] }
            return index == 0 || amount >= 10
                ? String(format: "%d %@", Int(amount), units[index])
                : String(format: "%.1f %@", amount, units[index])
        }
        let lines = [speed(upload), speed(download)]
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8.6, weight: .medium),
            .foregroundColor: NSColor.black,
        ]
        let width: CGFloat = 53
        let rightEdge: CGFloat = 50.5
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.88).cgColor)
                ctx.setLineWidth(1.2)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                // Sleek Lucide-style up arrow (top row)
                ctx.move(to: CGPoint(x: 4.5, y: 10.6))
                ctx.addLine(to: CGPoint(x: 4.5, y: 15.2))
                ctx.move(to: CGPoint(x: 2.7, y: 13.4))
                ctx.addLine(to: CGPoint(x: 4.5, y: 15.2))
                ctx.addLine(to: CGPoint(x: 6.3, y: 13.4))
                // Sleek Lucide-style down arrow (bottom row)
                ctx.move(to: CGPoint(x: 4.5, y: 7.4))
                ctx.addLine(to: CGPoint(x: 4.5, y: 2.8))
                ctx.move(to: CGPoint(x: 2.7, y: 4.6))
                ctx.addLine(to: CGPoint(x: 4.5, y: 2.8))
                ctx.addLine(to: CGPoint(x: 6.3, y: 4.6))
                ctx.strokePath()
            }
            for (index, line) in lines.enumerated() {
                let textWidth = (line as NSString).size(withAttributes: attributes).width
                let x = max(9.5, rightEdge - textWidth)
                (line as NSString).draw(at: NSPoint(x: x, y: index == 0 ? 8.8 : 0.0), withAttributes: attributes)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - 网关切换窗口

    @MainActor
    func toggleGatewaySwitcherPanel() {
        if let gatewayPanel, gatewayPanel.isVisible {
            closeGatewaySwitcherPanel()
        } else {
            showGatewaySwitcherPanel()
        }
    }

    @MainActor
    func showGatewaySwitcherPanel() {
        if let gatewayPanel, gatewayPanel.isVisible {
            gatewayPanel.makeKeyAndOrderFront(nil)
            return
        }

        let size = GatewaySwitcherPanelLayout.size(for: GatewayViewModel.shared.profiles.count)
        let hostingView = NSHostingView(rootView: GatewaySwitcherPanelView())
        hostingView.wantsLayer = true
        hostingView.layer?.cornerRadius = 20
        hostingView.layer?.masksToBounds = true

        let panel = ClipboardPanel(
            contentRect: NSRect(origin: .zero, size: size),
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
        panel.hasShadow = true
        panel.contentView = hostingView

        FloatingWindowManager.positionAtTopRight(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        gatewayPanel = panel

        gatewayAppDeactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard !GatewayViewModel.shared.isSwitching else { return }
                self?.closeGatewaySwitcherPanel()
            }
        }

        gatewayGlobalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            guard let self, let panel = self.gatewayPanel, panel.isVisible else { return }
            guard !GatewayViewModel.shared.isSwitching else { return }
            if !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.closeGatewaySwitcherPanel()
            }
        }
    }

    func closeGatewaySwitcherPanel() {
        gatewayPanel?.close()
        gatewayPanel = nil
        if let monitor = gatewayGlobalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            gatewayGlobalMouseMonitor = nil
        }
        if let observer = gatewayAppDeactivateObserver {
            NotificationCenter.default.removeObserver(observer)
            gatewayAppDeactivateObserver = nil
        }
    }

    // MARK: - 浮动剪贴板窗口

    @MainActor
    func showClipboardAsFloatingWindow() {
        if TopAcrylicClipboardWindowManager.shared.isVisible {
            closeClipboardFloatingWindow()
            return
        }
        let frontmostApplication = NSWorkspace.shared.frontmostApplication
        let isOwnApplication = frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        clipboardLocalPasteTarget = isOwnApplication ? ClipboardLocalPasteTarget(window: NSApp.keyWindow) : nil
        clipboardTargetApplication = isOwnApplication ? nil : frontmostApplication

        TopAcrylicClipboardWindowManager.shared.show { [weak self] in
            self?.closeClipboardFloatingWindow()
        }

        clipboardAppDeactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.closeClipboardFloatingWindow()
        }

        clipboardGlobalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            guard let self, TopAcrylicClipboardWindowManager.shared.isVisible else { return }
            let clickLocation = NSEvent.mouseLocation
            if !TopAcrylicClipboardWindowManager.shared.panelContains(clickLocation) {
                self.closeClipboardFloatingWindow()
            }
        }
    }

    func closeClipboardFloatingWindow() {
        clipboardLocalPasteTarget = nil
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                TopAcrylicClipboardWindowManager.shared.close(notify: false)
            }
        } else {
            Task { @MainActor in
                TopAcrylicClipboardWindowManager.shared.close(notify: false)
            }
        }
        clipboardFloatingWindow?.close()
        clipboardFloatingWindow = nil
        if let monitor = clipboardGlobalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            clipboardGlobalMouseMonitor = nil
        }
        if let observer = clipboardAppDeactivateObserver {
            NotificationCenter.default.removeObserver(observer)
            clipboardAppDeactivateObserver = nil
        }
    }

    @MainActor
    func localActionForClipboardPaste() -> (() -> Void)? {
        guard let target = clipboardLocalPasteTarget else { return nil }
        return { target.paste() }
    }

    func targetApplicationForClipboardPaste() -> NSRunningApplication? {
        if let clipboardTargetApplication, !clipboardTargetApplication.isTerminated {
            return clipboardTargetApplication
        }
        return NSWorkspace.shared.runningApplications.first { app in
            app.isActive && app.bundleIdentifier != Bundle.main.bundleIdentifier
        }
    }

    // MARK: - 授权管理

    @MainActor
    func clearPrivacyAuthorizationsFromMenu() {
        clearPrivacyAuthorizations()
    }

    @objc private func clearPrivacyAuthorizations() {
        let confirm = NSAlert()
        confirm.messageText = L10n.tr("清除 OneBoard 授权？")
        confirm.informativeText = L10n.tr("可以仅清除辅助功能和屏幕录制，也可以同时卸载网关免密 Helper 并关闭开机自启。普通配置和网关 Profile 不会被删除。")
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: L10n.tr("仅清除隐私权限"))
        confirm.addButton(withTitle: L10n.tr("清除全部授权"))
        confirm.addButton(withTitle: L10n.tr("取消"))

        let choice = confirm.runModal()
        guard choice != .alertThirdButtonReturn else { return }

        var failures: [String] = []
        do {
            try PermissionManager.shared.resetPrivacyAuthorizations()
            plistCleanHelper()
        } catch {
            failures.append(error.localizedDescription)
        }

        if choice == .alertSecondButtonReturn {
            do {
                try OneBoardGatewayHelper().uninstall()
            } catch {
                failures.append(L10n.format("网关 Helper 卸载失败：%@", String(describing: error.localizedDescription)))
            }
            LaunchAtLogin.isEnabled = false
            UserDefaults.standard.set(false, forKey: Constants.UserDefaultsKeys.launchAtLogin)
        }

        PermissionManager.shared.syncStoredPermissionStates()
        Task { @MainActor in
            SystemCapabilityViewModel.shared.refresh()
            GatewayViewModel.shared.refreshHelperStatus()
            NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
        }

        if failures.isEmpty {
            showPrivacyResetResult(
                title: L10n.tr("已清除 OneBoard 授权"),
                message: choice == .alertSecondButtonReturn
                    ? L10n.tr("隐私权限、网关免密 Helper 和开机自启已清理。")
                    : L10n.tr("辅助功能和屏幕录制授权记录已清除。")
            )
        } else {
            showPrivacyResetResult(title: L10n.tr("部分授权清除失败"), message: failures.joined(separator: "\n"))
        }
    }

    private func showPrivacyResetResult(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.tr("好"))
        alert.runModal()
    }
}

/// 带鼠标追踪的 NSHostingView —— 光标离开时触发回调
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
