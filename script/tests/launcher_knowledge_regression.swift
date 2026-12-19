import Foundation

@main
struct LauncherKnowledgeRegression {
    @MainActor
    static func testPaletteRecall() {
        for query in ["step", "STEP", "步骤", "操作指南"] {
            precondition(CommandPaletteProviders.isStepGuideQuery(query))
            precondition(!CommandPaletteProviders.shouldSearchScreenMemoryInline(query))
        }
        precondition(!CommandPaletteProviders.isStepGuideQuery("录屏"))
        precondition(!CommandPaletteProviders.shouldSearchScreenMemoryInline("s"))
        precondition(!CommandPaletteProviders.shouldSearchScreenMemoryInline("f report"))
        precondition(CommandPaletteProviders.shouldSearchScreenMemoryInline("sa"))
        precondition(CommandPaletteProviders.shouldSearchScreenMemoryInline("文件"))

        var actions: [String] = []
        var recall = PaletteRecall()
        recall.send = { action, payload in
            actions.append(action)
            guard action == "searchPaletteAsync" else { return nil }
            let request = try! JSONDecoder().decode([String: String].self, from: Data(payload.utf8))
            precondition(request["query"] == "sa")
            return request["id"]
        }
        func response(_ id: UUID) -> String {
            #"""
            {"id":"\#(id.uuidString)","hits":[{"frame":{"id":"f","capturedAt":1,"appBundleID":"","appName":"Finder","windowTitle":"sample","sourceType":1,"imageRelPath":"","isEncrypted":0},"matchedSnippet":"sample","score":1}],"facts":[{"id":"k","subject":"sa","fact":"sample","category":"project","evidenceCount":2,"updatedAt":1}]}
            """#
        }
        recall.start(query: "sa")
        let first = recall.activeID!
        recall.cancel()
        precondition(recall.accept(response(first)) == nil)
        recall.start(query: "sa")
        let second = recall.activeID!
        precondition(first != second && recall.accept(response(first)) == nil)
        precondition(recall.accept(#"{"ok":true}"#) == nil)
        let result = recall.accept(response(second))
        precondition(result?.hits.first?.frame.sourceType == 1 && result?.facts.first?.evidenceCount == 2)
        precondition(recall.accept(response(second)) == nil)
        precondition(actions == ["searchPaletteAsync", "cancelPaletteSearch", "searchPaletteAsync"])
        recall.send = { _, _ in nil }
        recall.start(query: "sa")
        precondition(recall.activeID == nil)
    }

    @MainActor
    static func testLaunchpadOrganization() {
        let ids = ["c", "a", "b", "d"]
        var state = LaunchpadLayoutState(pages: [ids.map { .app(bundleID: $0) }], hiddenBundleIDs: ["hidden"])
        state.arrange(.name, names: [:], dates: [:])
        precondition(state.looseApps == ["a","b","c","d"])
        state.arrange(.name, names: [:], dates: [:], descending: true)
        precondition(state.looseApps == ["d","c","b","a"])
        let dates = ["a": Date(timeIntervalSince1970: 10), "c": Date(timeIntervalSince1970: 30)]
        for mode in [LaunchpadSort.installed, .used] {
            for descending in [true, false] {
                state.arrange(mode, names: [:], dates: dates, descending: descending)
                precondition(state.looseApps == (descending ? ["c","a","b","d"] : ["a","c","b","d"]))
                let saved = try! JSONDecoder().decode(LaunchpadLayoutState.self, from: JSONEncoder().encode(state))
                precondition(saved.sortDescending == descending && saved.sortMode == mode)
            }
        }
        state.arrange(.used, names: [:], dates: ["d": Date()])
        precondition(state.looseApps.first == "d")
        state.arrange(.installed, names: [:], dates: ["b": Date()])
        precondition(state.looseApps.first == "b")
        state.arrange(.custom, names: [:], dates: [:])
        precondition(state.looseApps == ids)
        let groups = LaunchpadLayoutState.validatedGroups(
            #"[{"name":"开发","items":[0,1,1,9,-1]},{"name":"其他","items":[0,2]}]"#, ids: ids)
        precondition(groups.count == 2 && groups[0].appBundleIDs == ["c", "a"])
        precondition(groups[1].appBundleIDs == ["b", "d"])
        precondition(LaunchpadLayoutState.validatedGroups("[]", ids: ids).isEmpty)
        precondition(LaunchpadLayoutState.validatedGroups("garbage", ids: ids).isEmpty)
        let single = LaunchpadLayoutState.validatedGroups(#"[{"name":"工作","items":[0,1,2]}]"#, ids: ids)
        precondition(single.count == 1 && single[0].appBundleIDs == ids)
        let sources = PluginModelSource.grouped([
            .init(id: "codex:00000000-0000-0000-0000-000000000001:a", title: "a", group: "OpenAI · aa@example.invalid"),
            .init(id: "codex:00000000-0000-0000-0000-000000000001:b", title: "b", group: "OpenAI · aa@example.invalid"),
            .init(id: "codex:00000000-0000-0000-0000-000000000002:a", title: "a", group: "OpenAI · aa@example.invalid")
        ])
        precondition(sources.count == 2 && sources[0].options.count == 2)
        precondition(sources[0].title != sources[1].title && !sources[0].title.contains("@"))
        precondition(!state.group([groups[0]]))
        precondition(!state.group([LaunchpadFolder(name: "bad", appBundleIDs: ["a","hidden"])]))
        precondition(state.group(groups))
        precondition(!state.group(groups))
        precondition(state.looseApps.isEmpty)
        var rebuilt = state
        precondition(rebuilt.group(single, includeFolders: true))
        precondition(rebuilt.groupingIDs(includeFolders: true) == ids && rebuilt.looseApps.isEmpty)
        for folder in groups { state.dissolve(folder.id) }
        precondition(state.looseApps == ids && state.hiddenBundleIDs == ["hidden"])
        let file = SpotlightFileEntry(url: URL(fileURLWithPath: "/tmp/test.png"), displayName: "test.png",
            relativePath: "", isDirectory: false, typeBadge: "PNG", lastUsedDate: nil, contentModificationDate: nil)
        precondition(LaunchpadCategory.images.includes(file) && !LaunchpadCategory.directories.includes(file))
        for width in [1024.0, 1440, 1712, 2560] {
            for columns in [5, 7, 9] {
                let grid = LaunchpadGridGeometry(containerSize: CGSize(width: width, height: 900), columns: columns, rows: 5)
                let firstIconLeft = grid.iconCenter(at: 0).x - grid.iconSize / 2
                precondition(abs(grid.gridOriginX + grid.firstIconInset - firstIconLeft) < 0.001)
            }
        }
        let examples: [(String, LaunchpadCategory)] = [
            ("test.png", .directories), ("README", .files), ("test.PDF", .documents),
            ("test.HEIC", .images), ("test.mkv", .videos), ("test.m4a", .audio), ("test.7z", .archives)
        ]
        for (name, kind) in examples {
            let entry = SpotlightFileEntry(url: URL(fileURLWithPath: "/tmp/" + name), displayName: name,
                relativePath: "", isDirectory: kind == .directories, typeBadge: "", lastUsedDate: nil, contentModificationDate: nil)
            for category in LaunchpadCategory.allCases {
                let included = category == .all || category == kind || (category == .files && kind != .directories)
                precondition(category.includes(entry) == included, "Unexpected category for " + name)
            }
        }
        let item = InstalledAppEntry(bundleID: "demo.test", appURL: URL(fileURLWithPath: "/Applications/Test.app"),
            localizedName: "Test", englishName: "Test", isUtility: false, searchEntry: SearchIndexEntry(text: "Test"))
        let tiles = LaunchpadDock.append(item, tiles: [])!
        precondition(tiles.count == 1 && LaunchpadDock.append(item, tiles: tiles) == nil)
        let old = #"{"pages":[],"hiddenBundleIDs":[],"columns":7,"rows":5}"#
        let decoded = try! JSONDecoder().decode(LaunchpadLayoutState.self, from: Data(old.utf8))
        precondition(decoded.aliases == nil && decoded.customOrder == nil)
    }

    @MainActor
    static func main() {
        testLaunchpadOrganization()
        testPaletteRecall()
        let tabs = BrowserTabFetcher.parseTabLines(
            "1\t1\t1\t1\t0\t文件检索\thttps://www.example.com/docs/\n1\t1\t2\t2\t1\t文档\thttps://example.org",
            browser: .safari, isFrontmostBrowser: true
        )
        precondition(tabs.count == 2 && tabs.allSatisfy { $0.searchFields != nil })
        let unindexed = tabs.map { tab in
            var copy = tab
            copy.searchFields = nil
            return copy
        }
        for query in ["文件", "wjjs", "docs", "safari", "example", ""] {
            let cached = CommandPaletteProviders.rankBrowserTabs(tabs: tabs, query: query, limit: 3)
            let original = CommandPaletteProviders.rankBrowserTabs(tabs: unindexed, query: query, limit: 3)
            precondition(!cached.isEmpty && cached.map(\.tab.id) == original.map(\.tab.id))
            precondition(cached.map(\.score) == original.map(\.score))
        }
        for query in ["蓝牙", "Bluetooth", "系统设置 蓝牙", "lanya"] {
            let hits = CommandPaletteProviders.systemSettingsItems(query: query, dismissPalette: {})
            precondition(hits.first?.id == "system-settings:com.apple.BluetoothSettings")
        }
        precondition(CommandPaletteProviders.systemSettingsItems(query: "a", dismissPalette: {}).isEmpty)
        precondition(CommandPaletteProviders.systemSettingsItems(query: "wifi", dismissPalette: {}).first?.id == "system-settings:com.apple.wifi-settings-extension")
        precondition(ScreenMemoryImageIndex.extensions == ["png", "jpg", "jpeg", "heic", "webp"])
        let text = ScreenMemoryImageIndex.searchableText(lines: ["Nginx"], labels: ["diagram"])
        precondition(text.contains("服务器架构图") && text.contains("Nginx"))
        var wheel = LaunchpadWheelAccumulator()
        precondition(wheel.consume(dx: -1, dy: 0, precise: false, now: 1) == -1)
        precondition(wheel.consume(dx: 8, dy: 0, precise: true, now: 2) == nil)
        precondition(wheel.consume(dx: 8, dy: 0, precise: true, now: 2.05) == 16)
        precondition(wheel.consume(dx: -10, dy: 0, precise: true, now: 3) == nil)
        precondition(wheel.consume(dx: 10, dy: 0, precise: true, now: 3.1) == nil)
        precondition(wheel.consume(dx: 10, dy: 0, precise: true, now: 4) == nil)

        let model = LaunchpadViewModel(appIndex: .shared, store: .shared)
        let items = (0..<70).map { LaunchpadItem.app(bundleID: String($0)) }
        model.layoutState.pages = [Array(items.prefix(35)), Array(items.suffix(35))]
        let reversedPages = model.layoutState.pages.map { Array($0.reversed()) }
        var swapped = model.layoutState
        swapped.pages = reversedPages
        let initial = model.layoutState
        model.presentSortedLayout(swapped)
        if !model.listMode {
            precondition(model.tileKeys[0] == reversedPages[0].map(\.id))
            precondition(model.tileKeys[1] == initial.pages[1].map(\.id))
            model.currentPage = 1
            model.presentSortedLayout(initial)
            precondition(model.tileKeys[1] == reversedPages[1].map(\.id))
            model.currentPage = 0
        }
        model.layoutState = initial
        precondition(model.tileKeys.isEmpty)
        let directory = model.directoryColumns
        precondition(directory.flatMap { $0.map(\.item) } == items)
        precondition(directory.flatMap { $0.map(\.number) } == Array(1...70))
        model.selectedItemID = items.first?.id
        model.moveInDirectory(.right)
        precondition(model.selectedItemID == directory[1].first?.id)
        model.selectedItemID = nil
        model.layoutState.aliases = ["0": "微信", "1": "备忘录"]
        model.layoutState.sortMode = .name
        precondition(model.directoryColumns.flatMap { $0.compactMap(\.heading) }.suffix(2) == ["B", "W"])
        model.layoutState.aliases = nil
        model.layoutState.sortMode = nil
        let geometry = LaunchpadGridGeometry(containerSize: CGSize(width: 1440, height: 734), columns: 7, rows: 5)
        model.selectApps(in: geometry.tileFrame(at: 0).union(geometry.tileFrame(at: 2)), geometry: geometry)
        precondition(model.selectedIDs == Set(items.prefix(3).map(\.id)))
        var preview = LaunchpadDragProjection(page: 0, items: model.layoutState.pages[0],
            draggedID: items[1].id, selection: model.selectedIDs, capacity: 35)
        let original = model.layoutState.pages
        precondition(preview.insertionIndex(batch: true) == nil)
        for gap in Array(0...32) + Array((0...32).reversed()) {
            preview.shift(to: gap)
            let occupied = (0..<35).compactMap { preview.slot(for: $0) }
            precondition(occupied == (0...32).filter { $0 != gap })
            precondition(preview.item(at: gap) == nil)
            let slot = gap < 32 ? gap + 1 : gap - 1
            let target = preview.target(at: geometry.iconCenter(at: slot), geometry: geometry, canMerge: true, hover: nil)
            precondition(target == .merge(index: slot))
            precondition(preview.item(at: slot) == items[slot > gap ? slot + 2 : slot + 3])
        }
        precondition(model.layoutState.pages == original)
        preview.shift(to: 5)
        let boundary = preview.insertionIndex(batch: true)!
        precondition(model.moveItem(draggedID: items[1].id, toPage: 0, index: boundary, persist: false))
        precondition(Array(model.layoutState.pages[0][5...7]) == Array(items.prefix(3)))
        // 抓住中间项跨行落下，检查三个图标的坐标都能从锚点还原。
        let anchor = geometry.tileCenter(at: 6)
        for slot in 5...7 {
            let center = geometry.tileCenter(at: slot)
            let offset = LaunchpadStackFlight.offset(from: anchor, to: center)
            precondition(abs(anchor.x + offset.width - center.x) < 0.001)
            precondition(abs(anchor.y + offset.height - center.y) < 0.001)
        }
        model.layoutState.pages = original
        var crossPage = LaunchpadDragProjection(page: 1, items: original[1], draggedID: items[1].id,
            selection: model.selectedIDs, capacity: 35)
        precondition(crossPage.item(at: 34) == items[69])
        crossPage.shift(to: 4)
        precondition(crossPage.item(at: 4) == nil && crossPage.item(at: 5) == items[39])
        let group = [items[1], items[4], items[9]]
        model.selectedIDs = Set(group.map(\.id))
        precondition(model.moveItem(draggedID: items[4].id, toPage: 0, index: 15, persist: false))
        precondition(Array(model.layoutState.pages[0][12...14]) == group)
        precondition(model.moveItem(draggedID: items[4].id, toPage: 1, index: 35, persist: false))
        precondition(Array(model.layoutState.pages[1].suffix(3)) == group)
        precondition(model.layoutState.pages.map(\.count) == [32, 35, 3])
        precondition(Set(model.layoutState.pages.joined().map(\.id)) == Set(items.map(\.id)))
        model.selectedIDs = []
        precondition(model.moveItem(draggedID: items[4].id, toPage: 1, index: 0, persist: false))
        precondition(model.layoutState.pages[1][0] == items[4])

        model.layoutState.pages = [Array(items.prefix(35)), Array(items.suffix(35))]
        model.selectedIDs = Set(group.map(\.id))
        precondition(model.mergeIntoFolder(draggedAppID: items[4].id, targetItemID: items[1].id, persist: false) == nil)
        let created = model.mergeIntoFolder(draggedAppID: items[4].id, targetItemID: items[6].id, persist: false)!
        precondition(created.appBundleIDs == ["6", "1", "4", "9"])
        model.selectedIDs = [items[36].id, items[38].id]
        let appended = model.mergeIntoFolder(draggedAppID: items[38].id, targetItemID: LaunchpadItem.folder(created).id, persist: false)!
        precondition(appended.id == created.id && appended.appBundleIDs == ["6", "1", "4", "9", "36", "38"])
        precondition(model.layoutState.pages.map(\.count) == [32, 33] && model.selectedIDs.isEmpty)

        for heading in ["直接回答：\n", "**直接回答**: ", "### 直接回答：", "**直接回答：**\n"] {
            precondition(ScreenMemoryTextIndex.removingAnswerHeading(heading + "正文") == "正文")
        }
        precondition(ScreenMemoryTextIndex.removingAnswerHeading("请直接回答：问题") == "请直接回答：问题")
        let filler = String(repeating: "无关段落", count: 260)
        for separator in ["", "\n"] {
            let body = filler + separator + "验收期限为十五天" + filler
            let excerpt = ScreenMemoryTextIndex.matchedContextWindow(
                in: body, matching: ["验收期限"], maxChars: 120)
            precondition(excerpt?.contains("验收期限为十五天") == true)
            precondition((excerpt?.count ?? 0) <= 120)
        }
    }
}
