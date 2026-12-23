import AppKit
import Foundation
import SwiftUI

final class ClipboardPopoverHostController: NSObject, NSWindowDelegate {
    static let shared = ClipboardPopoverHostController()
    private var panel: PluginManagedPanel?
    private(set) var lastExternalApplication: NSRunningApplication?
    @MainActor private(set) var localTarget: ClipboardLocalPasteTarget?

    @MainActor
    func capturePasteTarget() {
        let front = NSWorkspace.shared.frontmostApplication
        let isOwnApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            || (Bundle.main.bundleIdentifier != nil && front?.bundleIdentifier == Bundle.main.bundleIdentifier)
        if let front, !isOwnApp {
            lastExternalApplication = front
            localTarget = nil
        } else {
            lastExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
            localTarget = ClipboardLocalPasteTarget(window: NSApp.keyWindow)
        }
    }

    @MainActor
    func closeAll() {
        let hadPanel = panel?.isVisible == true
        panel?.orderOut(nil)
        TopAcrylicClipboardWindowManager.shared.close(restoreFocus: false)
        if hadPanel {
            PluginAuxiliaryWindowFocus.postDidClose(restoreFocus: false, previous: lastExternalApplication)
        }
    }

    @MainActor
    func togglePopover() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            PluginAuxiliaryWindowFocus.endPresentation(window: panel, restoreFocus: true, previous: lastExternalApplication)
            return
        }
        openPopover()
    }

    @MainActor
    func openPopover() {
        capturePasteTarget()
        let rootView = ClipboardPopoverHostView()
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: 920, height: 680)
        if let panel {
            panel.contentView = hosting
            panel.center()
            PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .persistent, activateApp: true)
            return
        }
        let created = PluginManagedPanel(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 680),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true
        created.isFloatingPanel = false
        created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        created.backgroundColor = .clear
        created.isOpaque = false
        created.isReleasedWhenClosed = false
        created.delegate = self
        created.contentView = hosting
        created.center()
        self.panel = created
        PluginAuxiliaryWindowFocus.registerWindow(created, role: .persistent, windowID: "ClipboardBrowserPanel")
        PluginAuxiliaryWindowFocus.beginPresentation(window: created, role: .persistent, activateApp: true)
    }

    @MainActor
    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === panel else { return }
        PluginAuxiliaryWindowFocus.endPresentation(window: closed, restoreFocus: true, previous: lastExternalApplication)
    }
}

private struct ClipboardPopoverHostView: View {
    var body: some View {
        ClipboardPopoverView()
            .frame(width: 920, height: 680)
    }
}

private struct ClipboardRetentionSettingsSection: View {
    @AppStorage(Constants.UserDefaultsKeys.maxClipboardItems) private var maxClipboardItems = Constants.defaultMaxClipboardItems
    @AppStorage(Constants.UserDefaultsKeys.retentionDays) private var clipboardRetentionDays = Constants.defaultRetentionDays

    @AppStorage(Constants.UserDefaultsKeys.images) private var images = true
    @AppStorage(Constants.UserDefaultsKeys.files) private var files = true
    @AppStorage(Constants.UserDefaultsKeys.formatted) private var formatted = true
    @AppStorage(Constants.UserDefaultsKeys.protectFavorites) private var protect = true
    @AppStorage(Constants.UserDefaultsKeys.ignorePasswords) private var ignorePasswords = true
    @AppStorage(Constants.UserDefaultsKeys.directPaste) private var direct = true
    @State private var confirmRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            retention
            PluginSectionCard {
                Toggle(L10n.tr("记录图片"), isOn: $images)
                Toggle(L10n.tr("记录文件"), isOn: $files)
                Toggle(L10n.tr("记录富文本格式"), isOn: $formatted)
            } header: { Text(L10n.tr("记录内容")) }
            PluginSectionCard {
                Toggle(L10n.tr("保留收藏项目"), isOn: Binding(get: { protect }, set: {
                    if $0 { protect = true } else { confirmRemoval = true }
                }))
                Toggle(L10n.tr("忽略密码管理器"), isOn: $ignorePasswords)
                    .help(L10n.tr("跳过标记为机密的内容和常见密码管理器的复制记录"))
            } header: { Text(L10n.tr("内容过滤")) }
            PluginSectionCard {
                Toggle(L10n.tr("选中项目后直接粘贴"), isOn: $direct)
                    .help(L10n.tr("关闭后，快捷面板选中的内容只复制到剪贴板"))
            } header: { Text(L10n.tr("粘贴行为")) }
        }.alert(L10n.tr("超出容量或保留时长的收藏项目也将被删除"), isPresented: $confirmRemoval) {
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("关闭收藏保护"), role: .destructive) { protect = false }
        }
    }

    private var retention: some View {
        PluginSectionCard {
            SettingsDropdownPicker(
                title: L10n.tr("历史记录容量"),
                selection: $maxClipboardItems,
                options: [
                    PluginPickerOption(100, L10n.tr("100 条")),
                    PluginPickerOption(200, L10n.tr("200 条（默认）")),
                    PluginPickerOption(500, L10n.tr("500 条")),
                    PluginPickerOption(1000, L10n.tr("1000 条")),
                ]
            )
            SettingsDropdownPicker(
                title: L10n.tr("保留时长"),
                selection: $clipboardRetentionDays,
                options: [
                    PluginPickerOption(7, L10n.tr("7 天")),
                    PluginPickerOption(14, L10n.tr("14 天")),
                    PluginPickerOption(30, L10n.tr("30 天（默认）")),
                    PluginPickerOption(90, L10n.tr("90 天")),
                    PluginPickerOption(-1, L10n.tr("永久")),
                ]
            )
        } header: {
            Text(L10n.tr("剪贴板历史"))
        }
        .onChange(of: maxClipboardItems) { _, _ in applyRetention() }
        .onChange(of: clipboardRetentionDays) { _, _ in applyRetention() }
    }

    private func applyRetention() {
        Task {
            await ClipboardRepository().applyRetentionPolicy()
        }
    }
}

@objc(OneBoardClipboardPluginEntry)
public final class OneBoardClipboardPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    @MainActor private let automation = PluginAutomationTasks()

    public required override init() {
        super.init()
    }

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor
    public func activate() {
        PasteboardMonitor.shared.start()
    }

    @MainActor
    public func deactivate() {
        automation.cancelAll()
        PasteboardMonitor.shared.stop()
        ClipboardPopoverHostController.shared.closeAll()
    }

    @MainActor
    public func performAutomation(_ id: String, requestJSON: String, beginCommit: @escaping @Sendable () -> Bool,
                                  completion: @escaping @Sendable (String) -> Void) {
        automation.start(id, completion: completion) {
            try await ClipboardAutomationService.shared.perform(requestJSON, beginCommit: beginCommit)
        }
    }

    @MainActor
    public func cancelAutomation(_ id: String) {
        automation.cancel(id)
    }

    @MainActor
    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "settings.history.clipboard":
            return NSHostingController(rootView: ClipboardRetentionSettingsSection())
        case "popover.clipboard":
            return NSHostingController(rootView: ClipboardPopoverView())
        default:
            return nil
        }
    }

    @MainActor
    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        let payloadData = payloadJSON?.data(using: .utf8)
        let dict = (payloadData.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]

        switch action {
        case "togglePopover":
            ClipboardPopoverHostController.shared.togglePopover()
            return "{\"ok\":true}"
        case "openBrowser":
            ClipboardPopoverHostController.shared.openPopover()
            return "{\"ok\":true}"
        case "openTopClipboard":
            TopAcrylicClipboardWindowManager.shared.show(onClose: {})
            return "{\"ok\":true}"
        case "toggleTopClipboard":
            if TopAcrylicClipboardWindowManager.shared.isVisible {
                TopAcrylicClipboardWindowManager.shared.close()
            } else {
                TopAcrylicClipboardWindowManager.shared.show(onClose: {})
            }
            return "{\"ok\":true}"
        case "applyRetentionPolicy":
            Task {
                await ClipboardRepository().applyRetentionPolicy()
            }
            return "{\"ok\":true}"
        case "setIgnorePasteboard":
            let ignore = (dict["ignore"] as? Bool) ?? false
            PasteboardMonitor.shared.setIgnoringChanges(ignore)
            return "{\"ok\":true}"
        case "search":
            let query = (dict["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let limit = max(1, min(100, dict["limit"] as? Int ?? 20))
            let repo = ClipboardRepository()
            let passwordManagers: Set<String> = [
                "com.apple.Passwords", "com.1password.1password", "com.agilebits.onepassword7",
                "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.Dashlane",
                "org.keepassxc.keepassxc", "com.apple.keychainaccess",
            ]
            let entries = (query.isEmpty ? repo.fetchAllSync(limit: limit) : repo.searchSync(query: query, limit: limit))
                .filter { entry in
                    guard let bundleID = entry.sourceAppBundleId else { return true }
                    return !passwordManagers.contains(bundleID)
                }
            let mapped: [[String: Any]] = entries.map { entry in
                [
                    "id": entry.id ?? 0,
                    "contentType": entry.contentType,
                    "plainText": entry.plainText ?? "",
                    "ocrText": entry.ocrText ?? "",
                    "sourceAppBundleId": entry.sourceAppBundleId ?? "",
                    "isPinned": entry.isPinned,
                    "createdAt": entry.createdAt.timeIntervalSince1970
                ]
            }
            if let data = try? JSONSerialization.data(withJSONObject: ["items": mapped]),
               let json = String(data: data, encoding: .utf8) {
                return json
            }
            return "{\"error\":\"ENCODE_FAILED\"}"
        case "copyEntry", "pasteEntry":
            let id = (dict["id"] as? NSNumber)?.int64Value ?? 0
            guard id > 0 else { return "{\"ok\":false}" }
            let entries = ClipboardRepository().fetchAllSync(limit: 200)
            guard let entry = entries.first(where: { $0.id == id }) else {
                return "{\"ok\":false}"
            }
            let vm = ClipboardListViewModel()
            if action == "pasteEntry" {
                ClipboardPopoverHostController.shared.capturePasteTarget()
                vm.selectAndPaste(entry)
            } else {
                vm.copy(entry)
            }
            return "{\"ok\":true}"
        default:
            return nil
        }
    }
}
