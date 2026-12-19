import AppKit
import Foundation
import SwiftUI

final class ClipboardPopoverHostController {
    static let shared = ClipboardPopoverHostController()
    private var panel: PluginFloatingPanel?
    private(set) var lastExternalApplication: NSRunningApplication?
    @MainActor private(set) var localTarget: ClipboardLocalPasteTarget?

    @MainActor
    func capturePasteTarget() {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApplication = front
            localTarget = nil
        } else {
            lastExternalApplication = nil
            localTarget = ClipboardLocalPasteTarget(window: NSApp.keyWindow)
        }
    }

    @MainActor
    func closeAll() {
        panel?.orderOut(nil)
        TopAcrylicClipboardWindowManager.shared.close()
    }

    @MainActor
    func togglePopover(initialTemplates: Bool = false) {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        openPopover(initialTemplates: initialTemplates)
    }

    @MainActor
    func openPopover(initialTemplates: Bool = false) {
        capturePasteTarget()
        let rootView = ClipboardPopoverHostView(initialTemplates: initialTemplates)
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: 920, height: 680)
        if let panel {
            panel.contentView = hosting
            panel.center()
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let created = PluginFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 680),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true
        created.isFloatingPanel = true
        created.level = .floating
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        created.backgroundColor = .clear
        created.isOpaque = false
        created.contentView = hosting
        created.center()
        created.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.panel = created
    }
}

private struct ClipboardPopoverHostView: View {
    let initialTemplates: Bool
    var body: some View {
        ClipboardPopoverView()
            .frame(width: 920, height: 680)
    }
}

private struct ClipboardRetentionSettingsSection: View {
    @AppStorage(Constants.UserDefaultsKeys.maxClipboardItems) private var maxClipboardItems = Constants.defaultMaxClipboardItems
    @AppStorage(Constants.UserDefaultsKeys.retentionDays) private var clipboardRetentionDays = Constants.defaultRetentionDays

    var body: some View {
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
        PasteboardMonitor.shared.stop()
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
        case "togglePopover", "openBrowser":
            ClipboardPopoverHostController.shared.togglePopover()
            return "{\"ok\":true}"
        case "openTemplates":
            ClipboardPopoverHostController.shared.openPopover(initialTemplates: true)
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
            let limit = dict["limit"] as? Int ?? 20
            let repo = ClipboardRepository()
            let entries = query.isEmpty ? repo.fetchAllSync(limit: limit) : repo.searchSync(query: query, limit: limit)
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
            return "{\"items\":[]}"
        case "listTemplates":
            let store = ClipboardTemplateStore()
            let sem = DispatchSemaphore(value: 0)
            var templates: [ClipboardTemplate] = []
            Task.detached {
                templates = (try? await store.all()) ?? []
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 1.5)
            let mapped: [[String: Any]] = templates.map { tpl in
                [
                    "id": tpl.id,
                    "title": tpl.title,
                    "groupName": tpl.groupName,
                    "content": tpl.content
                ]
            }
            if let data = try? JSONSerialization.data(withJSONObject: ["items": mapped]),
               let json = String(data: data, encoding: .utf8) {
                return json
            }
            return "{\"items\":[]}"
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
