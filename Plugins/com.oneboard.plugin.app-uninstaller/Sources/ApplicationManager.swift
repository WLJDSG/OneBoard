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
    private let catalog: ApplicationCatalog
    init(catalog: ApplicationCatalog = .shared) {
        self.catalog = catalog
        super.init()
    }

    private var window: NSWindow?
    private var load: Task<Void, Never>?
    private var discovery: Task<Void, Never>?
    private var sizeTask: Task<Void, Never>?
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
    @Published private(set) var cleanupFailed = false

    var visible: [ManagedApplication] {
        (scope == .removed ? removed : apps).filter { item in
            (scope != .system || item.system) && (scope != .removable || item.removable)
            && (query.isEmpty || item.title.localizedCaseInsensitiveContains(query) ||
                item.bundleID.localizedCaseInsensitiveContains(query))
        }
    }

    func show(path: String? = nil, id: String? = nil) {
        if window == nil {
            let window = PluginManagedWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680),
                styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.title = PluginHostBridge.localize("应用管理")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: ApplicationManagerView(model: self))
            window.minSize = NSSize(width: 930, height: 580)
            window.center()
            self.window = window
            PluginAuxiliaryWindowFocus.registerWindow(window, role: .persistent, windowID: "ApplicationManagerWindow")
        }
        if let window {
            PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
        }
        guard !working else { return }
        query = ""
        scope = .all
        reload(path: path, id: id)
    }

    func toggleFromShortcut() {
        if let window, window.isVisible, NSApp.isActive, window.isKeyWindow {
            window.orderOut(nil)
            PluginAuxiliaryWindowFocus.endPresentation(window: window, restoreFocus: true)
            return
        }
        show()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // 从访达或系统设置返回时复核当前结果，不打断勾选或确认。
        guard !working, !loading, !scanning else { return }
        if let row = selection, row.removed || result?.permissions.isEmpty == false || result?.missingFullDiskAccess == true {
            select(row, feedback: message, immediate: true, preservingChecks: true)
        }
        guard scope != .removed else { return }
        let snapshot = apps
        Task.detached(priority: .utility) { [weak self] in
            let fm = FileManager()
            let missing = snapshot.contains { !fm.fileExists(atPath: $0.url.path) }
            guard missing else { return }
            let target = self
            await MainActor.run {
                guard let target, !target.working, !target.loading, !target.scanning, target.scope != .removed else { return }
                target.reload()
            }
        }
    }

    func close() { window?.close() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { !working }
    func windowWillClose(_ notification: Notification) {
        load?.cancel()
        discovery?.cancel()
        discovery = nil
        sizeTask?.cancel()
        sizeTask = nil
        scan?.cancel()
        if let closed = notification.object as? NSWindow {
            PluginAuxiliaryWindowFocus.endPresentation(window: closed, restoreFocus: true)
            PluginAuxiliaryWindowFocus.unregisterWindow(closed)
        }
        window?.contentView = nil
        window = nil
        PluginAuxiliaryWindowFocus.postDidClose(restoreFocus: true)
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
        discovery?.cancel()
        discovery = nil
        sizeTask?.cancel()
        sizeTask = nil
        select(nil)
        loading = true
        load = Task {
            let installed = await catalog.applications()
            guard !Task.isCancelled else { return }
            self.apps = installed
            let currentIDs = Set(installed.map(\.id))
            sizes = sizes.filter { currentIDs.contains($0.key) }
            loadSizes(for: installed)
            discoverRemoved()
            guard scope != .removed else { return }
            loading = false
            if let path {
                let target = installed.first { $0.id == path && $0.bundleID == id }
                select(target)
                if target == nil { message = PluginHostBridge.localize("未找到该应用，请重新扫描") }
            } else { select(visible.first) }
        }
    }

    // 后台低优先级分批估算应用大小，不占用 ApplicationCatalog actor 以免阻塞当前选中项扫描。
    private func loadSizes(for installed: [ManagedApplication]) {
        sizeTask?.cancel()
        let pending = installed.filter { sizes[$0.id] == nil }
        guard !pending.isEmpty else { return }
        sizeTask = Task.detached(priority: .utility) { [weak self] in
            let fm = FileManager()
            for app in pending {
                guard !Task.isCancelled else { return }
                let bytes = AppLeftoverScanner.directoryOrFileSize(at: app.url, fileManager: fm)
                guard !Task.isCancelled else { return }
                let target = self
                await MainActor.run {
                    guard let target, target.apps.contains(where: { $0.id == app.id }) else { return }
                    target.sizes[app.id] = bytes
                }
                await Task.yield()
            }
        }
    }

    // 打开窗口即发现候选，详情只扫描当前行。切换筛选时复用正在运行的任务。
    private func discoverRemoved(preserving: ManagedApplication? = nil) {
        guard discovery == nil else { return }
        let installed = Set(apps.map(\.bundleID))
        discovery = Task {
            var candidates = await catalog.removedCandidates(installed: installed, knownNames: AppTrashSentinel.shared.knownDisplayNames)
            guard !Task.isCancelled else { return }
            discovery = nil
            if let preserving {
                candidates.removeAll { $0.bundleID == preserving.bundleID }
                candidates.insert(preserving, at: 0)
            }
            removed = candidates
            if scope == .removed {
                loading = false
                if let current = selection, visible.contains(where: { $0.id == current.id }) {
                    // 保留当前选中项，不打断正在查看或已卸载的详情。
                } else {
                    select(visible.first)
                }
            }
        }
    }

    func changeScope(_ newValue: Scope) {
        guard newValue != scope else { return }
        scope = newValue
        query = ""
        if loading && discovery == nil { return }
        if newValue == .removed && discovery != nil {
            loading = true
            select(nil)
        } else {
            loading = false
            select(visible.first)
        }
    }

    func select(_ row: ManagedApplication?, feedback: String = "", immediate: Bool = false, preservingChecks: Bool = false) {
        scan?.cancel()
        let previous = preservingChecks && selection == row ? result : nil
        selection = row
        scanning = row != nil
        result = nil
        if feedback.isEmpty { cleanupFailed = false }
        message = feedback
        guard let row else { return }
        let include = UserDefaults.standard.bool(forKey: "app_uninstaller_include_system_library")
        scan = Task {
            if !immediate {
                do { try await Task.sleep(nanoseconds: 140_000_000) } catch { return }
            }
            let (snapshot, bytes) = await catalog.scan(row, includeSystem: include)
            guard !Task.isCancelled, selection == row else { return }
            if row.removed, snapshot?.isEmpty != false {
                // 废纸篓中仍有应用本体时，候选发现仍会命中。以文件和权限的实际复扫结果为准。
                let index = visible.firstIndex(of: row) ?? 0
                removed.removeAll { $0.id == row.id }
                let remaining = visible
                select(remaining.indices.contains(index) ? remaining[index] : remaining.last, feedback: feedback, immediate: true)
                return
            }
            if !row.removed { sizes[row.id] = bytes }
            result = snapshot
            if let previous { result?.restoreSelections(from: previous) }
            scanning = false
        }
    }

    func perform(uninstall: Bool, confirmed: AppUninstallScanResult? = nil, cleanLeftovers: Bool = false) {
        guard let row = selection, !working, !loading, !scanning else { return }
        if !row.removed && !NSRunningApplication.runningApplications(withBundleIdentifier: row.bundleID).isEmpty {
            message = PluginHostBridge.localize("请先退出该应用")
            return
        }
        let snapshot = uninstall ? confirmed : result
        guard let snapshot, snapshot.app.bundleID == row.bundleID else { return }
        cleanupFailed = false
        working = true
        Task {
            defer { working = false }
            do {
                if uninstall {
                    let destination = try await catalog.uninstall(row, confirmed: snapshot)
                    PluginHostBridge.publishEvent(topic: "application.uninstalled")
                    guard window != nil else { return }
                    apps.removeAll { $0.id == row.id }
                    sizes.removeValue(forKey: row.id)
                    var previous = row
                    discovery?.cancel()
                    discovery = nil
                    if let destination { previous.url = destination }
                    previous.removed = true
                    previous.removedInfo = snapshot.app
                    if cleanLeftovers && !snapshot.leftovers.isEmpty {
                        var batch = snapshot
                        for i in batch.leftovers.indices { batch.leftovers[i].isSelected = true }
                        for i in batch.permissions.indices { batch.permissions[i].isSelected = false }
                        let report = try await catalog.clean(batch, row: previous)
                        if report.failedPaths.isEmpty {
                            removed.removeAll { $0.bundleID == row.bundleID }
                            discoverRemoved()
                            select(visible.first, feedback: PluginHostBridge.localize("已卸载并清理残留"), immediate: true)
                            return
                        }
                        cleanupFailed = true
                        removed.removeAll { $0.bundleID == row.bundleID }
                        removed.insert(previous, at: 0)
                        scope = .removed
                        query = ""
                        discoverRemoved(preserving: previous)
                        select(previous, feedback: row.title + " · " + report.summaryText, immediate: true)
                        return
                    }
                    removed.removeAll { $0.bundleID == row.bundleID }
                    removed.insert(previous, at: 0)
                    scope = .removed
                    query = ""
                    self.result = snapshot
                    discoverRemoved(preserving: previous)
                    select(previous, feedback: PluginHostBridge.localize("已移入废纸篓"), immediate: true)
                } else {
                    let report = try await catalog.clean(snapshot, row: row)
                    guard selection == row else { return }
                    cleanupFailed = !report.failedPaths.isEmpty
                    select(row, feedback: row.title + " · " + report.summaryText, immediate: true)
                }
            } catch {
                cleanupFailed = true
                if uninstall && selection == row {
                    select(row, feedback: error.localizedDescription, immediate: true)
                } else {
                    message = error.localizedDescription
                }
            }
        }
    }
}
