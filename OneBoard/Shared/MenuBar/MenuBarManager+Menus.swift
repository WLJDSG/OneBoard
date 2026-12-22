import AppKit
import SwiftUI
import LaunchAtLogin
import OneBoardCore


extension MenuBarManager {
    private func fetchAIHubSubmenuJSON() -> [String: Any] {
        guard let json = MainActor.assumeIsolated({
            InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.aiHub, action: "listSubmenuData")
        }),
              let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict
    }

    func makeCodexAccountMenu() -> NSMenu {
        let submenu = NSMenu(title: L10n.tr("Codex 账号"))
        let accounts = (fetchAIHubSubmenuJSON()["codexAccounts"] as? [[String: Any]]) ?? []

        if accounts.isEmpty {
            let emptyItem = NSMenuItem(title: L10n.tr("暂无已保存账号"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        } else {
            let hasPending = accounts.contains { ($0["isPending"] as? Bool) == true }
            for account in accounts {
                let id = account["id"] as? String ?? ""
                let title = account["title"] as? String ?? ""
                let isActive = (account["isActive"] as? Bool) ?? false
                let isPending = (account["isPending"] as? Bool) ?? false
                let item = NSMenuItem(
                    title: title,
                    action: #selector(selectCodexAccount(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = id
                item.state = isActive ? NSControl.StateValue.on : NSControl.StateValue.off
                if isPending {
                    item.image = NSImage(systemSymbolName: "hourglass", accessibilityDescription: L10n.tr("Codex 账号正在切换"))
                }
                item.isEnabled = !hasPending && !isActive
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

    func makeGeminiAccountMenu() -> NSMenu {
        let submenu = NSMenu(title: L10n.tr("Gemini 账号"))
        let accounts = (fetchAIHubSubmenuJSON()["geminiAccounts"] as? [[String: Any]]) ?? []

        if accounts.isEmpty {
            let emptyItem = NSMenuItem(title: L10n.tr("暂无已保存账号"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        } else {
            for account in accounts {
                let id = account["id"] as? String ?? ""
                let title = account["title"] as? String ?? ""
                let isActive = (account["isActive"] as? Bool) ?? false
                let item = NSMenuItem(
                    title: title,
                    action: #selector(selectGeminiAccount(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = id
                item.state = isActive ? NSControl.StateValue.on : NSControl.StateValue.off
                item.isEnabled = !isActive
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

    func makeAIModelMenu() -> NSMenu {
        let root = NSMenu(title: L10n.tr("AI 模型"))
        let clients = (fetchAIHubSubmenuJSON()["clients"] as? [[String: Any]]) ?? []

        for client in clients {
            let clientTitle = client["title"] as? String ?? ""
            let clientItem = NSMenuItem(title: clientTitle, action: nil, keyEquivalent: "")
            let clientMenu = NSMenu(title: clientTitle)
            let profiles = (client["profiles"] as? [[String: Any]]) ?? []
            if profiles.isEmpty {
                let empty = NSMenuItem(title: L10n.tr("暂无配置"), action: nil, keyEquivalent: "")
                empty.isEnabled = false
                clientMenu.addItem(empty)
            } else {
                for profile in profiles {
                    let id = profile["id"] as? String ?? ""
                    let title = profile["title"] as? String ?? ""
                    let model = profile["model"] as? String ?? ""
                    let isActive = (profile["isActive"] as? Bool) ?? false
                    let item = NSMenuItem(
                        title: "\(title) · \(model)",
                        action: #selector(selectAIModel(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = id
                    item.state = isActive ? NSControl.StateValue.on : NSControl.StateValue.off
                    item.isEnabled = !isActive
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

    @objc func openTodoPanel() {
        Task { @MainActor in Self.routeSchedule("show", registry: .shared) }
    }

    @MainActor
    static func routeSchedule(
        _ action: String,
        registry: FeaturePluginRegistry,
        perform: @MainActor (String, String) -> String? = {
            InstalledPluginStore.shared.performAction(forPluginID: $0, action: $1)
        }
    ) {
        // Prefer the combined panel. A registered calendar can still have no loaded runtime.
        if registry.isActive(OneBoardPluginID.calendar) {
            if perform(OneBoardPluginID.calendar, action) != nil { return }
            AppLogger.app.debug("[Schedule] calendar action unavailable")
        }
        if registry.isActive(OneBoardPluginID.todo) {
            _ = perform(OneBoardPluginID.todo, action)
        }
    }

    @objc func runUninstaller() {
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

    func launchDeferredUninstaller() throws {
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

    func deferredUninstallScript() -> String {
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
            "com.oneboard.mac.folder-preview"
            "com.oneboard.mac.dev.folder-preview"
            "com.oneboard.mac.dev2.folder-preview"
            "com.oneboard.mac.widgets"
            "com.oneboard.mac.widgets.dev"
            "com.oneboard.mac.widgets.dev2"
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

        # 注销所有系统扩展（FinderSync、Quick Look 文件夹预览、Widgets）与 LaunchServices 登记。
        for PLUGIN_PATH in "$APP_PATH"/Contents/PlugIns/*.appex; do
            [ -d "$PLUGIN_PATH" ] && /usr/bin/pluginkit -r "$PLUGIN_PATH" >/dev/null 2>&1
        done
        for EXTBID in \
            "com.oneboard.mac.Findersync" "com.oneboard.mac.Findersync.dev" "com.oneboard.mac.Findersync.dev2" \
            "com.oneboard.mac.folder-preview" "com.oneboard.mac.dev.folder-preview" "com.oneboard.mac.dev2.folder-preview" \
            "com.oneboard.mac.widgets" "com.oneboard.mac.widgets.dev" "com.oneboard.mac.widgets.dev2"; do
            /usr/bin/pluginkit -r -i "$EXTBID" >/dev/null 2>&1
        done
        if [[ "$APP_PATH" == *.app && -d "$APP_PATH" ]]; then
            /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP_PATH" >/dev/null 2>&1
        fi

        /bin/rm -rf "$HOME/Library/Group Containers/group.com.oneboard.mac" >/dev/null 2>&1
        /bin/rm -rf "$HOME/Library/Group Containers/2P7R7KYFWG.com.oneboard.mac.widgets" >/dev/null 2>&1
        /bin/rm -rf "$HOME/Library/Application Scripts/group.com.oneboard.mac" >/dev/null 2>&1
        /bin/rm -rf "$HOME/Library/Application Support/OneBoard" >/dev/null 2>&1
        /bin/rm -rf "$HOME/Library/Caches/OneBoard" >/dev/null 2>&1

        # 注意：iCloud 中的配置备份（CloudKit 私有库 app/oneboard）刻意保留，
        # 不删除任何 Mobile Documents / CloudKit / iCloud 容器路径，重装后可用于恢复。

        # 当前 Helper 可在 sudoers 允许范围内自卸载，不再弹管理员密码框。
        /usr/bin/sudo -n /usr/local/bin/oneboard-gateway-helper --uninstall >/dev/null 2>&1
        /usr/bin/sudo -n /usr/local/bin/oneboard-uninstaller-helper --uninstall >/dev/null 2>&1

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
    func plistCleanHelper() {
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

    @MainActor @objc func quitApp() {
        if let delegate = AppDelegate.shared { delegate.requestTermination() }
        else { NSApp.terminate(nil) }
    }

}
