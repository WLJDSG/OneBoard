import AppKit
import Foundation
@testable import OneBoardCore
@testable import OneBoardKit

private struct Inventory: Decodable, Sendable {
    struct Host: Decodable {
        let settings: [String]
        let menu: [String: String]
        let shortcut: [String: String]
        let destinations: [String: [String]]
        let finder: [String]
    }
    let host: Host
    let aliases: [String: String]
    let providers: [String]
    let calls: [String: [String]]
}

@MainActor func exerciseSurfaces(_ c: Checks) async throws {
    let home = c.home
    let inventory = try await Task.detached {
        try JSONDecoder().decode(Inventory.self, from: Data(contentsOf: home.appendingPathComponent("surface.json")))
    }.value
    let registry = FeaturePluginRegistry.shared
    let store = InstalledPluginStore.shared
    try c.require(store.pluginsRootURL.path.hasPrefix(home.path + "/"), "surface_home")
    store.stagingDirectory = home.appendingPathComponent("tmp")
    let prefix = "com.oneboard.plugin."
    let ids = Set(inventory.providers.map { prefix + $0 })
    let bridge = OneBoardNativeHostContextAdapter.shared
    store.nativeHostContext = bridge
    store.bootstrapOnly(pluginIDs: ids)
    defer { store.shutdownAllHelpers() }
    try c.require(Set(store.installedPlugins.map(\.id)) == ids && ids.allSatisfy { store.canRunFeature($0) }, "all_providers")
    for (key, owner) in inventory.aliases {
        try c.require(registry.canonicalID(prefix + key) == prefix + owner, "alias_identity")
    }
    // These probes measure dispatch and runtime disablement. The receiver does not perform the operation.
    for (pair, actions) in inventory.calls.sorted(by: { $0.key < $1.key }) {
        let members = pair.components(separatedBy: " -> ")
        try c.require(members.count == 2 && !actions.isEmpty && (members[0] == "host" || ids.contains(prefix + members[0])), "link_source")
        let id = prefix + members[1]
        try c.require(ids.contains(id), "link_target")
        func forward(_ action: String) -> String? {
            bridge.performPluginAction(pluginID: id, action: action, payloadJSON: #"{"requestID":"probe","id":"probe"}"#)
        }
        for action in actions { try c.require(forward(action) != nil, "link_dispatch") }
        registry.disable(id)
        try c.require(actions.allSatisfy { forward($0) == nil }, "link_stopped")
        registry.enable(id)
        try c.require(store.canRunFeature(id), "link_enabled")
    }
    try settings(c, inventory.host)
    try menu(c, inventory.host)
    try shortcuts(c, inventory.host)
    try finder(c, inventory.host, Array(ids))
}

@MainActor private func settings(_ c: Checks, _ host: Inventory.Host) throws {
    let old = ["general": "history", "recognition": "translation", "todo": "schedule", "calendar": "schedule",
               "contextMenu": "files", "iCloud": "storage", "mouseScrolling": "launcher", "about": "appSettings"]
    try c.require(SettingsTab.allCases.map(\.rawValue) == host.settings, "settings_inventory")
    for tab in SettingsTab.allCases {
        try c.require(SettingsTab.resolve(tab.id).rawValue == (old[tab.id] ?? tab.id), "page_route")
        try c.require(!tab.title.isEmpty && !tab.systemImage.isEmpty, "page_label")
    }
    try c.require(SettingsTab.resolve("removed") == .history && SettingsTab.resolve("folderPreview") == .authorization,
                  "settings_fallback")
    let remote = OneBoardPluginSettingsPageManifest(id: "remoteDesktop", title: "Remote", slot: "remote")
    let pages = SettingsView.pageDescriptors(pluginPages: [
        (PanelTool.remoteID, .nativeBundle, remote), (PanelTool.remoteID, .nativeBundle, remote),
    ], isTabVisible: { _ in true })
    let missing = SettingsView.pageDescriptors(pluginPages: [], isTabVisible: { $0 != .gateway })
    try c.require(pages.count == Set(pages.map(\.id)).count && pages.count == missing.count + 2, "unique_page")
    try c.require(!missing.contains { $0.id == "gateway" }, "missing_provider")
    let remoteID = SettingsPageDescriptor.pluginPageID(pluginID: PanelTool.remoteID, pageID: "remoteDesktop")
    try c.require(pages.first { $0.id == remoteID }?.defaultGroup == .system, "remote_page")
    for (id, query, target) in [("aiModels", "OpenAI", "aiAccounts"), ("gateway", " dns ", "gateway"),
                                 ("translation", "optical character recognition", "translation")] {
        guard let page = pages.first(where: { $0.id == id }) else { throw Failure("MISSING_PAGE") }
        try c.require(SettingsView.matches(page, query: query, appManagement: false)
                      && SettingsView.searchDestination(page, query: query) == target, "settings_search")
    }
    try c.require(L10n.translate("授权", language: "en") != "授权" && L10n.translate("授权", language: "zh-Hant") == "授權", "language")
    let prefs = UserDefaults(suiteName: "dev.fixture.pages." + UUID().uuidString)!
    let layout = SettingsLayoutStore(userDefaults: prefs)
    layout.movePage(remoteID, toGroup: .dailyTools, before: "history", allDescriptors: pages)
    layout.setHidden(true, for: remoteID, isCoreLocked: false)
    for page in pages where page.isCoreLocked {
        layout.setHidden(true, for: page.id, isCoreLocked: page.isCoreLocked)
        try c.require(!layout.isHidden(page.id), "locked_page")
    }
    layout.movePage("history", toGroup: .system, allDescriptors: missing)
    let next = SettingsLayoutStore(userDefaults: prefs)
    try c.require(next.hiddenCount(in: pages) == 1 && next.isHidden(remoteID), "layout_read")
    try c.require(!next.resolvedGroups(from: pages, includeHidden: false).flatMap(\.pages).contains { $0.id == remoteID }, "layout_hidden")
    next.setHidden(false, for: remoteID, isCoreLocked: false)
    let visible = next.resolvedGroups(from: pages, includeHidden: false)
    try c.require(visible.first(where: { $0.id == .dailyTools })?.pages.first?.id == remoteID, "layout_restore")
    next.resetToDefault()
    try c.require(next.resolvedGroups(from: pages, includeHidden: false).first(where: { $0.id == .system })?.pages.contains { $0.id == remoteID } == true, "layout_reset")
}

@MainActor private func menu(_ c: Checks, _ host: Inventory.Host) throws {
    let prefs = UserDefaults(suiteName: "dev.fixture.menu." + UUID().uuidString)!
    prefs.set(true, forKey: "lanDrop.enabled")
    let registry = FeaturePluginRegistry.shared
    let ids = Set(PanelTool.allCases.map(\.id))
    try c.require(ids == Set(host.menu.keys).subtracting(["staging"]), "menu_inventory")
    for tool in PanelTool.allCases {
        let provider = tool.info.plugin
        try c.require(provider == "com.oneboard.plugin." + host.menu[tool.id]! && tool.available(registry, defaults: prefs), "menu_provider_" + tool.id)
        var layout = MenuPanelLayout()
        let zone: PanelZone = layout.zone(tool) == .grid ? .list : .grid
        try c.require(layout.move(tool, to: zone) && layout.zone(tool) == zone, "menu_placement")
        layout.hidden.insert(tool.id)
        let roundtrip = try MenuPanelLayout.load(JSONEncoder().encode(layout))
        try c.require(roundtrip == layout && !roundtrip.tools(zone).contains(tool), "menu_hide")
        registry.disable(provider)
        try c.require(!tool.available(registry, defaults: prefs), "menu_stopped")
        registry.enable(provider)
        try c.require(tool.available(registry, defaults: prefs), "menu_reopened")
    }
    var layout = MenuPanelLayout()
    let options = PanelTool.allCases.filter { layout.zone($0) != .grid }
    for tool in options.prefix(8 - layout.tools(.grid).count) { try c.require(layout.move(tool, to: .grid), "add_card") }
    let eight = layout
    try c.require(!layout.move(options.last!, to: .grid) && layout == eight && layout.tools(.grid).count == 8, "ninth_card")
    try c.require(!layout.apply(layout.order + ["unknown"], active: ids) && layout == eight, "bad_order")
    layout.order += [layout.order[1], "invalid"]
    try c.require(try MenuPanelLayout.load(JSONEncoder().encode(layout)) == eight, "repair_order")
    try c.require(MenuPanelLayout.load(Data("broken".utf8)) == MenuPanelLayout(), "reset_order")
    prefs.set(false, forKey: "lanDrop.enabled")
    try c.require(!PanelTool.transfer.available(registry, defaults: prefs) && PanelTool.staging.available(registry, defaults: prefs), "independent_transfer")
}

@MainActor private final class Events {
    var actions = [(String, String)]()
    func observe() -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: .init("FixtureRoute"), object: nil, queue: nil) { [weak self] item in
            guard let id = item.object as? String, let action = item.userInfo?["action"] as? String else { return }
            MainActor.assumeIsolated { self?.actions.append((id, action)) }
        }
    }
}

@MainActor private func shortcuts(_ c: Checks, _ host: Inventory.Host) throws {
    typealias Q = QuickLaunchBindings
    let registry = FeaturePluginRegistry.shared
    Q.refreshFeatureCatalog()
    let events = Events()
    let listener = events.observe()
    defer { NotificationCenter.default.removeObserver(listener) }
    try c.require(Set(Q.tools.map(\.0)) == Set(host.shortcut.keys), "shortcut_inventory")
    for (id, target) in host.destinations {
        let expected: Q.PluginTool.Destination = target[0] == "action" ? .action(target[1]) : .settings(target[1])
        try c.require(Q.catalog.byID[id]?.destination == expected, "destination")
    }
    let actions = [
        "clipboard": "toggleTopClipboard", "screenshotHistory": "openHistory", "screenRecording": "startScreenRecording",
        "screenMemory": "openWindow", "knowledgeBase": "openWindow", "fileIndex": "openWindow",
        "webArchive": "triggerArchive", "translate": "translateSelectedText", "polish": "showSelected",
        "summarize": "showSelected", "explainError": "showSelected", "gateway": "toggle", "networkCapture": "show",
        "fileProcessing": "openFileProcessing", "todo": "toggle", "addTodo": "addTodo", "calendar": "toggle",
        "status": "toggle", "commandPalette": "toggleCommandPalette", "launchpad": "toggleLaunchpad",
    ]
    for (key, provider) in host.shortcut.sorted(by: { $0.key < $1.key }) {
        let owner = "com.oneboard.plugin." + provider
        try c.require(Q.pluginID(forTool: key).map { registry.canonicalID($0) } == owner && Q.isToolEnabled(key), "shortcut_owner")
        let request = QuickLaunchBinding(kind: "tool", target: key)
        // Capture requires a second process, and the settings destination opens a real window.
        if key != "screenshot" && key != "remoteDesktopSettings" {
            Q.run(request)
            let expected = host.destinations[key]?.last ?? actions[key] ?? "showFromShortcut"
            try c.require(events.actions.count == 1 && events.actions.first?.0 == owner && events.actions.first?.1 == expected,
                          "shortcut_" + key)
            events.actions.removeAll()
        }
        registry.disable(owner)
        try c.require(!Q.isToolEnabled(key), "shortcut_stopped")
        Q.run(request)
        try c.require(events.actions.isEmpty, "shortcut_no_delivery")
        registry.enable(owner)
    }
    try c.require(!Q.isToolEnabled("oneboard.feature:invalid:unknown"), "invalid_feature")
}

@MainActor private func finder(_ c: Checks, _ host: Inventory.Host, _ ids: [String]) throws {
    let top = c.home.appendingPathComponent("tmp", isDirectory: true)
    let file = top.appendingPathComponent("sample.md")
    let image = top.appendingPathComponent("frame.png")
    let archive = top.appendingPathComponent("bundle.zip")
    for url in [file, image, archive] { try Data().write(to: url) }
    func available(_ items: [URL], enabled: [String]? = nil, trash: Bool = false) -> Set<FinderActionKind> {
        let context = FinderMenuContext(targetedURL: top, selectedItemURLs: items).forMenu(trash: trash)
        return FinderMenuBuilder.availableActions(context: context, enabledPluginIDs: enabled ?? ids)
    }
    let kinds = [available([]), available([file]), available([top]), available([image]), available([archive])]
        .reduce(into: Set<FinderActionKind>()) { $0.formUnion($1) }
    try c.require(Set(host.finder) == Set(FinderActionKind.allCases.map(\.rawValue)), "finder_inventory")
    for kind in FinderActionKind.allCases { try c.require(kinds.contains(kind), "finder_kind") }
    try c.require(available([]) == [.terminal, .newFile, .copyPath] && available([], trash: true).isEmpty, "finder_trash")
    try c.require(!available([image, image]).contains(.ocr) && available([image]).contains(.ocr), "finder_count")
    try c.require(available([file], enabled: []).isEmpty && available([image], enabled: []).isEmpty, "finder_off")
    try c.require(!available([archive], enabled: [OneBoardPluginID.finderEnhancements]).contains(.extract), "finder_without_archive")
    var events = [String]()
    func route(_ enabled: Bool, _ candidate: Bool, _ external: Bool, _ success: Bool) -> Bool {
        events.removeAll()
        return FinderMenuRuntime.route(enabled: enabled, candidate: candidate, wasExternal: external,
            stopLocal: { events.append("stop") }, disconnect: { events.append("disconnect") },
            connect: { events.append("connect"); return success }, startLocal: { events.append("start") })
    }
    try c.require(route(true, true, false, true) && events == ["stop", "connect"], "finder_external")
    try c.require(!route(true, true, true, false) && events == ["connect", "disconnect", "start"], "finder_fallback")
    try c.require(!route(true, false, true, false) && events == ["disconnect", "start"], "finder_legacy")
    try c.require(!route(false, true, true, true) && events == ["disconnect", "stop"], "finder_stop")
}

@MainActor func exerciseWidgets(_ c: Checks) async throws {
    let dir = c.home.appendingPathComponent("private-group")
    let files = WidgetSnapshotFiles(directory: dir)
    let now = Date(timeIntervalSince1970: 1_735_689_600)
    let device = WidgetBatteryDevice(id: "pair", name: "Sample", kindRaw: "airpods", percent: 50,
        isCharging: false, detailText: nil, sourceLabel: "test", airPods: .init(left: 41, right: 58, caseLevel: 3))
    let battery = WidgetBatterySnapshot(devices: [device], uptimeText: "1h", updatedAt: now)
    let quota = WidgetQuotaSnapshot(items: [.init(id: "g", vendorKey: "gemini", vendorTitle: "Sample",
        accountTitle: "Test", isActive: true, rings: [
            .init(id: "w", label: "Gemini Models", percent: 0, isDisabled: true, resetText: nil, window: "weekly"),
            .init(id: "h", label: "Gemini Models", percent: 34, isDisabled: false, resetText: nil, window: "5h"),
        ], badgeText: nil, balanceText: nil)], updatedAt: now)
    let schedule = WidgetScheduleSnapshot(todayDateText: "Jan", lunarText: "old", countdowns: [
        .init(id: "far", title: "Later", daysRemaining: 12, targetDateText: "2025/01/13"),
        .init(id: "next", title: "Soon", daysRemaining: 1, targetDateText: "2025/01/02"),
    ], todos: [], pendingCount: 0, updatedAt: now)
    typealias Store = WidgetSnapshotStore
    let results = try await Task.detached {
        func check<T: Codable & Equatable>(_ snapshot: T, _ name: String, fields: Set<String>) throws -> [Bool] {
            let absent = files.load(T.self, fileName: name) == nil
            files.save(snapshot, fileName: name)
            let read = files.load(T.self, fileName: name) == snapshot
            let url = dir.appendingPathComponent(name)
            guard read else { throw Failure("SNAPSHOT_ROUNDTRIP") }
            let body = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
            let clean = Set((body ?? [:]).keys) == fields
            try Data("{".utf8).write(to: url)
            return [absent, read, clean, files.load(T.self, fileName: name) == nil]
        }
        return try [
            check(battery, Store.batteryFileName, fields: ["devices", "uptimeText", "updatedAt"]),
            check(quota, Store.quotaFileName, fields: ["items", "updatedAt"]),
            check(schedule, Store.scheduleFileName, fields: ["todayDateText", "lunarText", "countdowns", "todos", "pendingCount", "updatedAt"]),
        ]
    }.value
    for result in results {
        try c.require(result[0], "widget_missing")
        try c.require(result[1], "snapshot_read")
        try c.require(result[2], "snapshot_fields")
        try c.require(result[3], "snapshot_invalid")
    }
    try c.require(device.resolvedAirPods?.earLevel == 41, "battery_min")
    let row = quota.items.first?.quotaRows.first
    try c.require(row?.weekly?.percent == 0 && row?.short?.percent == 34, "quota_sort")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let tomorrow = schedule.forDisplay(at: now.addingTimeInterval(86400), calendar: calendar)
    try c.require(tomorrow.countdowns.first?.daysRemaining == 0 && tomorrow.lunarText.isEmpty, "midnight")
    var cache = WidgetConfigurationCache()
    for (kind, signature) in [(OneBoardWidgetKind.battery, battery.displaySignature), (.quota, quota.displaySignature),
                              (.schedule, schedule.displaySignature)] {
        var budget = WidgetReloadBudget(kind: kind)
        try c.require(budget.consider(signature, now: now) == .reload, "reload")
        try c.require(budget.consider(signature, now: now) == .unchanged, "unchanged")
        let delayed = budget.consider("changed", now: now)
        if case .wait(let interval) = delayed {
            try c.require(interval > 0 && budget.consider("changed", now: now.addingTimeInterval(interval + 1)) == .reload, "reload_throttled")
        } else { throw Failure("WIDGET_BUDGET") }
        cache.update([], at: now)
        try c.require(!cache.contains(kind), "unconfigured")
        cache.update(nil, at: now)
        try c.require(cache.contains(kind) && cache.needsRefresh(at: now.addingTimeInterval(61)), "widget_query_failed")
    }
}
