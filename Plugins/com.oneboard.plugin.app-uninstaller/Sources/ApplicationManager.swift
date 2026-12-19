import AppKit
import SwiftUI

@MainActor
final class ApplicationManager: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = ApplicationManager()
    enum Scope: CaseIterable { case all, removable, system, removed
        var title: String {
            switch self {
            case .all: PluginHostBridge.localize("全部")
            case .removable: PluginHostBridge.localize("可卸载")
            case .system: PluginHostBridge.localize("系统")
            case .removed: PluginHostBridge.localize("已移除")
            }
        }
    }
    private var window: NSWindow?
    private var load: Task<Void, Never>?
    private var scan: Task<Void, Never>?
    @Published private(set) var apps: [ManagedApplication] = []
    @Published private(set) var removed: [ManagedApplication] = []
    @Published private(set) var selection: ManagedApplication?
    @Published var result: AppUninstallScanResult?
    @Published var query = ""
    @Published var scope: Scope = .all
    @Published var sizes: [String: Int64] = [:]
    @Published var loading = false
    @Published var scanning = false
    @Published var working = false
    @Published var message = ""

    var visible: [ManagedApplication] {
        (scope == .removed ? removed : apps).filter { item in
            (scope != .system || item.system) && (scope != .removable || item.removable)
            && (query.isEmpty || item.title.localizedCaseInsensitiveContains(query) ||
                item.bundleID.localizedCaseInsensitiveContains(query))
        }
    }

    func show(path: String? = nil, id: String? = nil) {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680),
                styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.title = PluginHostBridge.localize("应用管理")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: ApplicationManagerView(model: self))
            window.minSize = NSSize(width: 930, height: 580)
            window.center()
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard !working else { return }
        query = ""
        scope = .all
        reload(path: path, id: id)
    }

    func close() { window?.close() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { !working }
    func windowWillClose(_ notification: Notification) {
        load?.cancel()
        scan?.cancel()
        window?.contentView = nil
        window = nil
        apps = []
        removed = []
        result = nil
        selection = nil
        loading = false
        scanning = false
        sizes = [:]
        message = ""
        query = ""
    }

    func reload(path: String? = nil, id: String? = nil) {
        load?.cancel()
        select(nil)
        loading = true
        let orphaned = scope == .removed
        load = Task {
            let installed = await ApplicationCatalog.shared.applications()
            guard !Task.isCancelled else { return }
            self.apps = installed
            let currentIDs = Set(installed.map(\.id))
            sizes = sizes.filter { currentIDs.contains($0.key) }
            if orphaned {
                let candidates = await ApplicationCatalog.shared.removedCandidates(installed: Set(installed.map(\.bundleID)))
                guard !Task.isCancelled else { return }
                self.removed = candidates
            }
            loading = false
            if let path {
                let target = installed.first { $0.id == path && $0.bundleID == id }
                select(target)
                if target == nil { message = PluginHostBridge.localize("未找到该应用，请重新扫描") }
            } else { select(visible.first) }
        }
    }

    func changeScope(_ newValue: Scope) {
        scope = newValue
        query = ""
        if newValue == .removed || loading { reload() } else { select(visible.first) }
    }

    func select(_ row: ManagedApplication?) {
        scan?.cancel()
        selection = row
        scanning = row != nil
        result = nil
        message = ""
        guard let row else { return }
        let include = UserDefaults.standard.bool(forKey: "app_uninstaller_include_system_library")
        scan = Task {
            do { try await Task.sleep(nanoseconds: 140_000_000) } catch { return }
            let (snapshot, bytes) = await ApplicationCatalog.shared.scan(row, includeSystem: include)
            guard !Task.isCancelled, selection == row else { return }
            if !row.removed { sizes[row.id] = bytes }
            result = snapshot
            scanning = false
        }
    }

    func perform(uninstall: Bool) {
        guard let row = selection, !working, !loading, !scanning else { return }
        if !row.removed && !NSRunningApplication.runningApplications(withBundleIdentifier: row.bundleID).isEmpty {
            message = PluginHostBridge.localize("请先退出该应用")
            return
        }
        let snapshot = result
        working = true
        Task {
            defer { working = false }
            do {
                if uninstall {
                    AppTrashSentinel.shared.markManaged(row.bundleID)
                    try await ApplicationCatalog.shared.uninstall(row)
                    PluginHostBridge.publishEvent(topic: "application.uninstalled")
                    guard window != nil else { return }
                    apps.removeAll { $0.id == row.id }
                    var previous = row
                    previous.removed = true
                    removed.removeAll { $0.bundleID == row.bundleID }
                    removed.insert(previous, at: 0)
                    scope = .removed
                    query = ""
                    selection = previous
                    message = PluginHostBridge.localize("已移入废纸篓")
                } else if let snapshot {
                    let report = try await ApplicationCatalog.shared.clean(snapshot, row: row)
                    guard window != nil else { return }
                    select(row)
                    message = report.summaryText
                }
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
