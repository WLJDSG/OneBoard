import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class Batch6FeatureTests: XCTestCase {
    func testScreenshotHistoryStoreRetentionDaysMaxCountAndLosslessPNG() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardBatch6Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "com.oneboard.tests.batch6.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(7, forKey: Constants.UserDefaultsKeys.screenshotHistoryRetentionDays)
        defaults.set(2, forKey: Constants.UserDefaultsKeys.screenshotHistoryMaxCount)

        let store = ScreenshotHistoryStore(rootDirectory: tempRoot, userDefaults: defaults, observeDistributedChanges: false)

        let img = NSImage(size: NSSize(width: 40, height: 40))
        img.lockFocus()
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: 40, height: 40).fill()
        img.unlockFocus()

        let now = Date()
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: now)!

        // 过期记录应被 7 天策略清理
        store.save(baseImage: img, renderedImage: img, displaySize: CGSize(width: 40, height: 40), layers: [], isLongScreenshot: false, sourceAction: "截图", now: tenDaysAgo)
        // 3 条新记录应受 maxCount=2 限制
        let r1 = store.save(baseImage: img, renderedImage: img, displaySize: CGSize(width: 40, height: 40), layers: [], isLongScreenshot: false, sourceAction: "截图", now: now.addingTimeInterval(-30))
        let r2 = store.save(baseImage: img, renderedImage: img, displaySize: CGSize(width: 40, height: 40), layers: [], isLongScreenshot: false, sourceAction: "截图", now: now.addingTimeInterval(-20))
        let r3 = store.save(baseImage: img, renderedImage: img, displaySize: CGSize(width: 40, height: 40), layers: [], isLongScreenshot: false, sourceAction: "截图", now: now.addingTimeInterval(-10))

        XCTAssertNotNil(r1)
        XCTAssertNotNil(r2)
        XCTAssertNotNil(r3)
        XCTAssertEqual(store.records.count, 2)
        XCTAssertEqual(store.records.first?.id, r3?.id)

        // 验证无重编码直接读取磁盘 PNG 数据
        let copiedBytes = store.renderedPNGData(for: r3!)
        XCTAssertNotNil(copiedBytes)
        XCTAssertFalse(copiedBytes!.isEmpty)
    }

    func testQuickLaunchToolCategoriesCoverAllNonAliasTools() {
        let groupedIDs = Set(QuickLaunchBindings.toolCategories.flatMap(\.ids))
        for tool in QuickLaunchBindings.tools where !QuickLaunchBindings.hiddenAliasIDs.contains(tool.0) {
            XCTAssertTrue(groupedIDs.contains(tool.0), "Missing tool in categories: \(tool.0)")
        }
        XCTAssertEqual(QuickLaunchBindings.toolCategories.count, 3)
    }

    func testNotchSafeInsetAndPomodoroActiveState() {
        XCTAssertGreaterThanOrEqual(NotchShelfAnimationLayout.topSafeInset(for: nil), 36)

        let island = DynamicIslandStateStore.shared
        island.selectPreset(25)
        XCTAssertFalse(island.isPomodoroActive)
        island.togglePomodoro()
        XCTAssertTrue(island.isPomodoroActive)
        island.tickOneSecond()
        island.togglePomodoro() // 暂停但仍有剩余未归零，保持胶囊可见
        XCTAssertTrue(island.isPomodoroActive)
        island.resetPomodoro()
        XCTAssertFalse(island.isPomodoroActive)
    }
}
