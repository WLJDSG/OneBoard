import Foundation

@main
struct LauncherKnowledgeRegression {
    @MainActor
    static func main() {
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
