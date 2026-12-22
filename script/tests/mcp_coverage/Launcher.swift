import AppKit
import Foundation

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["launcher": exercise]
    private static func exercise(_ c: Checks) async throws {
        let entries = [SearchIndexEntry(text: "文件处理工具")]
        try c.require(FuzzyPinyinMatcher.matchScore(query: "wjcl", against: entries) > 0 &&
                      FuzzyPinyinMatcher.matchScore(query: "文件", against: entries) > 0, "pinyin")
        try c.require(FuzzyPinyinMatcher.matchScore(query: "   ", against: entries) == 0 &&
                      InlineToolEvaluator.evaluate("").isEmpty, "empty")
        try c.require(InlineToolEvaluator.evaluateArithmetic("(3+5)*4") == 32 &&
                      InlineToolEvaluator.evaluateArithmetic("1/0") == nil, "arithmetic")
        try c.require(InlineToolEvaluator.evaluate("uuid").first.flatMap { UUID(uuidString: $0.copyValue) } != nil, "inline")
        let commands = ShellCommandCatalog.search("git log")
        try c.require(commands.contains { $0.id == "git.log" } && Set(commands.map(\.id)).count == commands.count, "command_search")
        for (suffix, category) in [("zip", LaunchpadCategory.archives), ("mov", .videos), ("mp3", .audio),
                                   ("pdf", .documents), ("png", .images), ("dir", .directories)] {
            let file = c.home.appendingPathComponent("sample." + suffix)
            let isFolder = suffix == "dir"
            if isFolder { try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false) }
            else { try Data("sample".utf8).write(to: file) }
            let candidate = SpotlightFileEntry(url: file, displayName: file.lastPathComponent, relativePath: suffix,
                isDirectory: isFolder, typeBadge: suffix, lastUsedDate: nil, contentModificationDate: nil)
            try c.require(category.includes(candidate) && LaunchpadCategory.files.includes(candidate) != isFolder &&
                          LaunchpadCategory.directories.includes(candidate) == isFolder, "directory")
        }

        typealias Provider = CommandPaletteProviders
        try c.require(Provider.extractPortFilter("端口 8080") == "8080" && Provider.extractPortFilter("100000") == nil &&
                      Provider.extractKnowledgePrefix("知识库 样本") == "样本", "prefix")
        try c.require(!Provider.shouldSearchScreenMemoryInline("s") && !Provider.shouldSearchScreenMemoryInline("步骤") &&
                      Provider.shouldSearchScreenMemoryInline("样本"), "search_scope")
        var recall = PaletteRecall()
        var actions = [String]()
        recall.send = { action, body in
            actions.append(action)
            guard action == "searchPaletteAsync" else { return nil }
            return (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["id"]
        }
        func reply(_ id: UUID) -> String {
            #"{"id":"\#(id.uuidString)","hits":[],"facts":[{"id":"k","subject":"sample","fact":"ok","category":"project","evidenceCount":2,"updatedAt":1}]}"#
        }
        recall.start(query: "first")
        guard let first = recall.activeID else { throw Failure("RECALL") }
        recall.cancel()
        recall.start(query: "second")
        guard let second = recall.activeID else { throw Failure("RETRY") }
        let stale = recall.accept(reply(first))
        let current = recall.accept(reply(second))
        try c.require(actions == ["searchPaletteAsync", "cancelPaletteSearch", "searchPaletteAsync"] &&
                      first != second && stale == nil && current?.facts.first?.evidenceCount == 2 &&
                      recall.accept(reply(second)) == nil, "recall_latest")
        recall.send = { _, _ in nil }
        recall.start(query: "third")
        try c.require(recall.activeID == nil, "no_provider")

        let ids = ["a", "b", "c", "d", "e"]
        let apps = ids.map { name in
            InstalledAppEntry(bundleID: name, appURL: c.home.appendingPathComponent(name + ".app"),
                localizedName: name, englishName: name, isUtility: ["d", "e"].contains(name),
                searchEntry: SearchIndexEntry(text: name))
        }
        let folder = LaunchpadFolder(name: "Fixtures", appBundleIDs: ["c", "d", "z", "d"])
        let old = LaunchpadLayoutState(pages: [[.app(bundleID: "a"), .app(bundleID: "a"), .folder(folder),
                                               .app(bundleID: "z")]], hiddenBundleIDs: ["b", "gone"])
        var layout = LauncherStore.reconcileLayout(old, apps: apps)
        try c.require(layout.groupingIDs(includeFolders: true).sorted() == ["a", "c", "d", "e"] &&
                      layout.hiddenBundleIDs == ["b"], "layout_reconcile")
        layout.dissolve(folder.id)
        let custom = layout.looseApps
        let names = Dictionary(uniqueKeysWithValues: ids.map { ($0, $0) })
        layout.arrange(.name, names: names, dates: [:], descending: true)
        try c.require(layout.looseApps == ["e", "d", "c", "a"], "sort_names")
        layout.arrange(.custom, names: names, dates: [:])
        try c.require(layout.looseApps == custom, "sort_restore")
        let groups = LaunchpadLayoutState.validatedGroups(#"[{"name":"X","items":[0,1,1,-1,99]},{"name":"Y","items":[0,2,3]}]"#, ids: ids)
        let members = groups.flatMap(\.appBundleIDs)
        try c.require(groups.count == 2 && Set(members).count == members.count &&
                      LaunchpadLayoutState.validatedGroups("{}", ids: ids).isEmpty, "group_validation")
        let next = LaunchpadPagingPhysics.resolveSettle(currentPage: 0, pageCount: 3, offsetX: -750, velocityX: -800, pageWidth: 800)
        let last = LaunchpadPagingPhysics.resolveSettle(currentPage: 2, pageCount: 3, offsetX: -750, velocityX: -800, pageWidth: 800)
        try c.require(next.targetPage == 1 && last.targetPage == 2, "page_edge")

        let db = PluginSQLiteDatabase(databaseURL: c.home.appendingPathComponent("launcher.db"))
        let store = LauncherStore(database: db)
        try c.require(try store.loadLayout() == nil, "layout_empty")
        try store.saveLayout(layout)
        try c.require(try LauncherStore(database: db).loadLayout() == layout, "layout_restore")
        store.recordUsage(itemID: "a")
        store.recordUsage(itemID: "a")
        try c.require(store.usageMap()["a"]?.useCount == 2, "frequency")
        try db.performSync { try db.execute($0, sql: "UPDATE launcher_layout_state SET payload_json='broken'") }
        try c.require(try store.loadLayout() == layout && store.restoreLayoutFromCloudIfAvailable() == layout, "layout_fallback")
        try db.performSync { try db.execute($0, sql: "UPDATE launcher_layout_state SET payload_json='broken'; UPDATE application_state SET value=X'00'") }
        try c.require(try store.loadLayout() == nil && store.restoreLayoutFromCloudIfAvailable() == nil, "layout_broken")
        let reset = LauncherStore.reconcileLayout(nil, apps: apps, columns: 1, rows: 100)
        try c.require(Set(reset.groupingIDs(includeFolders: true)) == Set(ids) && reset.itemsPerPage == 35, "default_layout")
    }
}

