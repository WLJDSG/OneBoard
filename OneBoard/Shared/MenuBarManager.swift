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
    private var activeMenu: NSMenu?
    private var clipboardFloatingWindow: NSPanel?
    private var clipboardGlobalMouseMonitor: Any?
    private var clipboardLocalPasteTarget: ClipboardLocalPasteTarget?
    private var clipboardAppDeactivateObserver: NSObjectProtocol?
    private var clipboardTargetApplication: NSRunningApplication?
    private var gatewayPanel: NSPanel?
    private var gatewayGlobalMouseMonitor: Any?
    private var gatewayAppDeactivateObserver: NSObjectProtocol?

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
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.isVisible = true
        configureAuxiliaryStatusItems(calendar: calendarItem, macStatus: macItem)
        macStatusTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateMacStatusLabel() }
        }
    }

    @MainActor private func updateMacStatusLabel() {
        guard let item = macStatusItem, let button = item.button else { return }
        let model = MacStatusModel.shared
        model.start()
        let defaults = UserDefaults.standard
        let mode = defaults.string(forKey: "macStatus.menuMode") ?? "icon"
        let symbol = defaults.string(forKey: "macStatus.menuIcon") ?? "gauge.with.dots.needle.50percent"
        // 先固定占位再更新内容，避免清空旧图像的中间状态挤动相邻菜单栏项。
        let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        switch mode {
        case "network": item.length = 44
        case "cpu": item.length = ceil(("CPU 100%" as NSString).size(withAttributes: [.font: labelFont]).width) + 16
        case "memory": item.length = ceil((L10n.format("内存 %@%", "100") as NSString).size(withAttributes: [.font: labelFont]).width) + 16
        default: item.length = NSStatusItem.squareLength
        }
        button.image = mode == "icon" ? Self.menuSymbol(symbol) : nil
        button.imagePosition = mode == "cpu" || mode == "memory" ? .noImage : .imageOnly
        switch mode {
        case "cpu": button.title = "CPU \(Int(model.cpu * 100))%"
        case "memory": button.title = L10n.format("内存 %@%", String(describing: Int(model.memory * 100)))
        case "network":
            button.title = ""
            button.image = Self.networkImage(upload: model.upload, download: model.download)
            button.imagePosition = .imageOnly
        default: button.title = ""
        }
        button.font = .monospacedDigitSystemFont(ofSize: mode == "network" ? 8 : 11, weight: .medium)
    }

    @MainActor @objc private func handleClick() {
        if MenuBarOrganizer.shared.preferences.enabled && NSApp.currentEvent?.type != .rightMouseUp {
            MenuBarOrganizer.shared.togglePanel()
        } else { showMenu() }
    }

    func showMenu(anchor: NSView? = nil) {
        let menu = makeMainMenu()
        menu.delegate = self

        let anchorView = anchor ?? statusItem?.button
        if let anchorView {
            activeMenu = menu
            let previousAppearance = anchorView.appearance
            anchorView.appearance = NSApp.effectiveAppearance
            defer { anchorView.appearance = previousAppearance }
            NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchorView.bounds.minY - 4), in: anchorView)
            }
        }
    }

    /// 原生菜单负责快捷操作，配置和维护集中放在末尾。
    func makeMainMenu() -> NSMenu {
        let menu = NSMenu()
        let tools = actionItem(L10n.tr("工具箱"), icon: "curlybraces", action: #selector(openTextTools))
        menu.addItem(actionItem(L10n.tr("剪贴板历史…"), icon: "doc.on.clipboard", action: #selector(openClipboard)))
        menu.addItem(actionItem(L10n.tr("文件暂存区…"), icon: "tray.full", action: #selector(openFileShelf)))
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
        menu.addItem(actionItem(L10n.tr("待办列表…"), icon: "checklist", action: #selector(openTodoPanel)))
        menu.addItem(tools)
        menu.addItem(desktop)
        menu.addItem(.separator())
        let models = NSMenuItem(title: L10n.tr("AI 模型"), action: nil, keyEquivalent: "")
        models.image = NSImage(systemSymbolName: "point.3.connected.trianglepath.dotted", accessibilityDescription: nil)
        models.submenu = makeAIModelMenu()
        menu.addItem(models)
        let accounts = NSMenuItem(title: L10n.tr("Codex 账号"), action: nil, keyEquivalent: "")
        accounts.image = NSImage(systemSymbolName: "person.2", accessibilityDescription: nil)
        accounts.submenu = makeCodexAccountMenu()
        let accountRoot = NSMenuItem(title: L10n.tr("账号"), action: nil, keyEquivalent: "")
        accountRoot.image = NSImage(systemSymbolName: "person.2", accessibilityDescription: nil)
        let accountMenu = NSMenu()
        accountMenu.addItem(accounts)
        accountMenu.addItem(actionItem(L10n.tr("Claude Code 账号…"), icon: "person.crop.rectangle.stack", action: #selector(openClaudeAccountSettings)))
        accountRoot.submenu = accountMenu
        menu.addItem(accountRoot)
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

    @objc private func captureScreenshot() {
        Task { @MainActor in await ScreenshotViewModel.shared.startCapture() }
    }

    @objc private func openTranslation() {
        Task { @MainActor in TranslationPanelWindowManager.shared.show(sourceText: "") }
    }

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
        calendar.button?.image = Self.menuSymbol("calendar")
        calendar.button?.target = self
        calendar.button?.action = #selector(openCalendar)
        calendar.button?.toolTip = L10n.tr("OneBoard 日历")
        calendar.button?.setAccessibilityLabel(L10n.tr("OneBoard 日历"))
        calendar.button?.setAccessibilityIdentifier("OneBoard.Calendar")
        macStatus.button?.target = self
        macStatus.button?.action = #selector(openMacStatus)
        macStatus.button?.toolTip = L10n.tr("Mac 状态")
        macStatus.button?.setAccessibilityLabel(L10n.tr("Mac 状态"))
        macStatus.button?.setAccessibilityIdentifier("OneBoard.MacStatus")
        MenuBarOrganizerSystem.ownItems = [(statusItem, "OneBoard.Main", "OneBoard", "square.stack.3d.up"), (calendar, "OneBoard.Calendar", "OneBoard 日历", "calendar"), (macStatus, "OneBoard.MacStatus", "Mac 状态", "gauge.with.dots.needle.50percent")]
        updateCalendarStatusItemVisibility()
        updateMacStatusItemVisibility()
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
            TodoSlidePanelWindowManager.shared.toggle()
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
        TCC_SERVICES=(All Accessibility ScreenCapture ListenEvent SystemPolicyAllFiles SystemPolicyDesktopFolder SystemPolicyDocumentsFolder SystemPolicyDownloadsFolder AppleEvents UserNotifications)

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

        /bin/rm -rf "$HOME/Library/Group Containers/group.com.oneboard.mac" >/dev/null 2>&1
        /bin/rm -rf "$HOME/Library/Application Scripts/group.com.oneboard.mac" >/dev/null 2>&1
        /bin/rm -rf "$HOME/Library/Application Support/OneBoard" >/dev/null 2>&1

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
        Self.menuSymbol("square.stack.3d.up") ?? NSImage(size: NSSize(width: 18, height: 18))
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
            guard value.isFinite, value > 0 else { return "  0K/s" }
            var amount = value / 1024
            let units = ["K/s", "M/s", "G/s", "T/s"]
            var index = 0
            while amount >= 1000 && index < units.count - 1 { amount /= 1024; index += 1 }
            if amount >= 1000 { return "999" + units[index] }
            return index == 0 || amount >= 10 ? String(format: "%3d%@", Int(amount), units[index]) : String(format: "%3.1f%@", amount, units[index])
        }
        let lines = ["↑ " + speed(upload), "↓ " + speed(download)]
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 8, weight: .medium), .foregroundColor: NSColor.black]
        let width: CGFloat = 40
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            // 两行固定在与图标相同的 18pt 画布内，避免 NSButton 多行标题基线偏移。
            for (index, line) in lines.enumerated() {
                let x = (width - (line as NSString).size(withAttributes: attributes).width) / 2
                (line as NSString).draw(at: NSPoint(x: x, y: index == 0 ? 8 : 0), withAttributes: attributes)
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

        let hostingView = NSHostingView(rootView: GatewaySwitcherPanelView())
        hostingView.wantsLayer = true
        hostingView.layer?.cornerRadius = 20
        hostingView.layer?.masksToBounds = true

        let panel = ClipboardPanel(
            contentRect: NSRect(origin: .zero, size: GatewaySwitcherPanelLayout.size),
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
        if let existing = clipboardFloatingWindow, existing.isVisible {
            closeClipboardFloatingWindow(); return
        }
        let frontmostApplication = NSWorkspace.shared.frontmostApplication
        let isOwnApplication = frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        clipboardLocalPasteTarget = isOwnApplication ? ClipboardLocalPasteTarget(window: NSApp.keyWindow) : nil
        clipboardTargetApplication = isOwnApplication ? nil : frontmostApplication

        let hostingView = ClipboardTrackingHostingView(
            rootView: ClipboardPopoverView(),
            onMouseExit: { }
        )
        hostingView.wantsLayer = true

        let panel = ClipboardPanel(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 680),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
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
        clipboardFloatingWindow = panel

        clipboardAppDeactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.closeClipboardFloatingWindow()
        }

        clipboardGlobalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            guard let self, let panel = self.clipboardFloatingWindow, panel.isVisible else { return }
            let clickLocation = NSEvent.mouseLocation
            if !NSPointInRect(clickLocation, panel.frame) {
                self.closeClipboardFloatingWindow()
            }
        }
    }

    func closeClipboardFloatingWindow() {
        clipboardLocalPasteTarget = nil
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
