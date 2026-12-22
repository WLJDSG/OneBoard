import AppKit
import Foundation
@testable import OneBoardCore
@testable import OneBoardKit

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = [
        "routes": exerciseRoutes,
        "surfaces": exerciseSurfaces,
        "widgets": exerciseWidgets,
        "storage": exerciseStorage,
        "sync": exerciseSync,
        "services": exerciseServices,
        "updates": exerciseUpdates,
        "access": exerciseAccess,
        "theme": exerciseTheme,
    ]
}

@MainActor
private final class Routes {
    typealias ID = OneBoardPluginID
    let store = InstalledPluginStore.shared
    let registry = FeaturePluginRegistry.shared
    let c: Checks
    let third = "dev.fixture.receiver"
    let bridge = OneBoardNativeHostContextAdapter.shared
    var listener: NSObjectProtocol?
    var events = [(provider: String, action: String, payload: String)]()

    init(_ checks: Checks) { c = checks }

    func start() throws {
        let ids: Set<String> = [ID.todo, ID.calendar, ID.screenshot, ID.textTools, ID.localIntelligence,
            ID.screenMemory, ID.launcher, ID.fileStaging, ID.gateway, ID.appUninstaller, ID.aiHub, third]
        try c.require(store.pluginsRootURL.path.hasPrefix(c.home.path + "/"), "isolated_store")
        store.stagingDirectory = c.home.appendingPathComponent("tmp")
        store.nativeHostContext = bridge
        store.bootstrapOnly(pluginIDs: ids)
        try c.require(Set(store.installedPlugins.map(\.id)) == ids, "loaded")
        for id in ids.sorted() {
            try c.require(store.canRunFeature(id), "active_" + id.components(separatedBy: ".").last!)
        }
        listener = NotificationCenter.default.addObserver(forName: Notification.Name("FixtureRoute"),
                                                           object: nil, queue: nil) { [weak self] event in
            guard let id = event.object as? String, let action = event.userInfo?["action"] as? String,
                  let payload = event.userInfo?["payload"] as? String else { return }
            MainActor.assumeIsolated { self?.events.append((id, action, payload)) }
        }
        QuickLaunchBindings.refreshFeatureCatalog()
    }

    func stop() {
        if let listener { NotificationCenter.default.removeObserver(listener) }
        store.shutdownAllHelpers()
    }

    func take(_ id: String, _ action: String, _ step: String) throws -> String {
        try c.require(events.first?.provider == id && events.first?.action == action, step)
        return events.removeFirst().payload
    }

    func empty(_ step: String) throws { try c.require(events.isEmpty, step) }

    func set(_ id: String, _ active: Bool) throws {
        try c.require(registry.setEnabled(active, for: id) && registry.isActive(id) == active, "switch")
    }

    func aliases() throws {
        let legacy = [
            (ID.translation, ID.screenshot, "translateSelectedText"), (ID.ocr, ID.screenshot, "startAreaCapture"),
            (ID.screenRecording, ID.screenshot, "startScreenRecording"), (ID.aiModels, ID.aiHub, "openModels"),
            (ID.aiAccounts, ID.aiHub, "openAccounts"), (ID.screenMemoryClipboard, ID.screenMemory, "openWindow"),
        ]
        for (old, owner, action) in legacy {
            try c.require(bridge.performPluginAction(pluginID: old, action: action, payloadJSON: "{}") == "ok", "bridge")
            try c.require(try take(owner, action, "alias_owner") == "{}", "alias_payload")
            try set(old, false)
            try c.require(!store.canRunFeature(owner), "owner_disabled")
            try c.require(bridge.performPluginAction(pluginID: old, action: action, payloadJSON: nil) == nil, "alias_denied")
            try c.require(bridge.performPluginAction(pluginID: owner, action: action, payloadJSON: nil) == nil, "owner_denied")
            try empty("bridge_stopped")
            try set(old, true)
        }
        let action = "searchMemory"
        try c.require(store.performAction(forPluginID: ID.localIntelligence, action: action) == "ok", "legacy_memory")
        _ = try take(ID.screenMemory, action, "memory_owner")
        try set(ID.screenMemory, false)
        try c.require(store.performAction(forPluginID: ID.localIntelligence, action: action) == nil, "memory_separate")
        try c.require(registry.isActive(ID.localIntelligence), "knowledge_remains")
        try set(ID.screenMemory, true)
        try empty("memory_stopped")
    }

    func schedule() throws {
        func fire() { MenuBarManager.routeSchedule("toggle", registry: registry) }
        fire()
        _ = try take(ID.calendar, "toggle", "calendar")
        try empty("calendar_once")
        UserDefaults.standard.set("unavailable", forKey: "fixture.reply")
        fire()
        _ = try take(ID.calendar, "toggle", "no_calendar_runtime")
        _ = try take(ID.todo, "toggle", "calendar_fallback")
        UserDefaults.standard.removeObject(forKey: "fixture.reply")
        try set(ID.calendar, false)
        fire()
        _ = try take(ID.todo, "toggle", "todo_only")
        try set(ID.todo, false)
        fire()
        try empty("schedule_stopped")
        try set(ID.calendar, true)
        try set(ID.todo, true)
    }

    func panel() throws {
        let routes: [(PanelTool, String, String, String)] = [
            (.memory, ID.screenMemory, "openWindow", ""),
            (.knowledge, ID.localIntelligence, "openWindow", #"{"initialTab":"knowledge"}"#),
        ]
        for (panel, provider, action, body) in routes {
            try c.require(panel.available(registry), "panel_visible")
            panel.run()
            try c.require(try take(provider, action, "panel_owner") == body, "panel_payload")
            try set(provider, false)
            try c.require(!panel.available(registry), "panel_hidden")
            panel.run()
            try empty("panel_stopped")
            try set(provider, true)
        }
    }

    func shortcuts() throws {
        typealias Q = QuickLaunchBindings
        let old = ["openSummarize": "summarize", "openPolish": "polish", "openExplainError": "explainError", "calendar": "calendar"]
        try c.require(Q.hiddenAliasIDs == Set(old.keys), "legacy_inventory")
        let defaults = UserDefaults(suiteName: "dev.fixture.migration." + UUID().uuidString)!
        for (alias, tool) in old {
            let binding = QuickLaunchBinding(kind: "tool", target: alias)
            let loaded = ["K": binding, "L": QuickLaunchBinding(kind: "tool", target: "json")]
            defaults.set(try JSONEncoder().encode(loaded), forKey: Q.storageKey)
            let previous = Q.load(defaults: defaults)
            try c.require(previous["K"]?.target == alias, "legacy_load")
            Q.run(previous["K"]!)
            let calendar = alias == "calendar"
            let id = calendar ? ID.calendar : ID.textTools
            let payload = try take(id, calendar ? "toggle" : "showFromShortcut", "legacy_dispatch")
            try c.require(payload == (calendar ? "" : "{\"tool\":\"\(tool)\"}"), "legacy_target")
            let updated = Q.assign(QuickLaunchBinding(kind: "tool", target: tool), to: "J", in: previous)
            try c.require(updated["K"] == nil && updated["J"]?.target == tool && updated["L"]?.target == "json", "deduplicated")
            let restored = Q.assign(binding, to: "K", in: updated)
            try c.require(restored.mapValues(\.target) == loaded.mapValues(\.target), "legacy_roundtrip")
            try set(id, false)
            Q.run(binding)
            try empty("legacy_disabled")
            try set(id, true)
        }
        let key = "oneboard.feature:" + third + ":current"
        let binding = QuickLaunchBinding(kind: "tool", target: key)
        Q.run(binding)
        _ = try take(third, "execute", "shortcut")
        try set(third, false)
        Q.run(binding)
        try empty("shortcut_unavailable")
        try set(third, true)
        Q.refreshFeatureCatalog()
        Q.run(binding)
        _ = try take(third, "execute", "shortcut_restored")
        try empty("shortcut_once")
    }

    func finder() async throws {
        let service = FinderServices()
        let files = ["A 夹具", "B #2"].map { c.home.appendingPathComponent($0) }
        for url in files { try Data().write(to: url) }
        func item(_ selection: [URL]) -> NSMenuItem? {
            let menu = NSMenu()
            service.appendFinderFeatures(menu, files: selection, store: store, tools: QuickLaunchBindings.catalog.finder)
            return menu.items.first?.submenu?.items.first
        }
        try c.require(item([]) == nil && item(Array(repeating: files[0], count: 513)) == nil, "selection_bounds")
        try c.require(item([URL(string: "https://fixture.invalid/")!]) == nil, "selection_source")
        guard let first = item(files), let stale = item(files) else { throw Failure("MISSING_MENU") }
        await service.performFinderFeature(first, store: store)
        let body = try take(third, "receive", "finder")
        let received = try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        try c.require(received?["paths"] as? [String] == files.map(\.path), "selection_paths")
        try set(third, false)
        await service.performFinderFeature(stale, store: store)
        try c.require(item(files) == nil, "menu_gone")
        try set(third, true)
        await service.performFinderFeature(stale, store: store)
        try empty("selection_revoked")
        guard let before = item(files) else { throw Failure("MISSING_MENU") }
        _ = try store.reloadPlugin(id: third)
        await service.performFinderFeature(before, store: store)
        try empty("selection_reloaded")
        guard let current = item(files) else { throw Failure("MISSING_MENU") }
        await service.performFinderFeature(current, store: store)
        _ = try take(third, "receive", "finder_restored")
        try empty("finder_once")
    }

    func launcher() throws {
        func launch(_ action: String) -> String? { store.performAction(forPluginID: ID.launcher, action: action) }
        let token = launch("start")
        let raw = try take(ID.localIntelligence, "searchPaletteAsync", "launcher_search")
        let payload = try JSONDecoder().decode([String: String].self, from: Data(raw.utf8))
        try c.require(token != nil && token == payload["id"] && payload["query"] == "fixture", "launcher_id")
        try c.require(launch("cancel") == "cancelled", "launcher_cancel")
        try c.require(try take(ID.localIntelligence, "cancelPaletteSearch", "launcher_correlation") == token, "launcher_token")
        try set(ID.localIntelligence, false)
        try c.require(launch("start") == nil, "launcher_disabled")
        try empty("search_stopped")
        try set(ID.localIntelligence, true)
        try c.require(launch("forward") == "ok", "launcher_forward")
        try c.require(try take(ID.todo, "summary", "launcher_destination") == "{}", "launcher_body")
        try set(ID.todo, false)
        try c.require(launch("forward") == nil, "launcher_revoked")
        try empty("launcher_stopped")
        try set(ID.todo, true)
    }

    func helpers() async throws {
        for id in [ID.appUninstaller, ID.gateway] {
            let gateway = id == ID.gateway
            let modes = ["ok", "denied", "disabled"] + (gateway
                ? ["legacy", "legacy-denied", "legacy-bad", "mismatch", "malformed", "rejected"] : [])
            for mode in modes {
                if mode == "disabled" { try set(id, false) }
                UserDefaults.standard.set(mode, forKey: "fixture.reply")
                for install in [true, false] {
                    let error = await Task.detached {
                        do {
                            let helper: any GatewayHelperStatusProviding = gateway
                                ? PluginGatewayHelperStatusProvider() : PluginUninstallerHelperStatusProvider()
                            if install { try helper.installHelper() } else { try helper.uninstallHelper() }
                            return ""
                        } catch { return error.localizedDescription }
                    }.value
                    let action = install ? "installHelper" : "uninstallHelper"
                    if mode != "disabled" {
                        _ = try take(id, action + "Async", gateway ? "gateway_async" : "uninstaller_async")
                    }
                    if mode.hasPrefix("legacy") { _ = try take(id, action, "gateway_legacy") }
                    if mode.hasSuffix("denied") || mode == "rejected" {
                        try c.require(error == "fixture-denied", "helper_denied")
                    } else if ["disabled", "legacy-bad", "mismatch", "malformed"].contains(mode) {
                        try c.require(!error.isEmpty, mode == "disabled" ? "helper_disabled" : "bad_receipt")
                    } else {
                        try c.require(error.isEmpty, "helper_success")
                    }
                    try empty("helper_once")
                }
                if mode == "disabled" { try set(id, true) }
            }
        }
    }
}

@MainActor private func exerciseRoutes(_ c: Checks) async throws {
    let probe = Routes(c)
    defer { probe.stop() }
    try probe.start()
    try probe.aliases()
    try probe.schedule()
    try probe.panel()
    try probe.shortcuts()
    try await probe.finder()
    try probe.launcher()
    try await probe.helpers()
}
