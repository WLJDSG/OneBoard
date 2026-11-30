import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class Batch7FeatureTests: XCTestCase {
    func testPinyinInitialsSearchMatchesWeChatAndScreenshot() {
        XCTAssertTrue(QuickLaunchBindings.matchesSearchQuery("微信", query: "wx"))
        XCTAssertTrue(QuickLaunchBindings.matchesSearchQuery("微信", query: "WX"))
        XCTAssertTrue(QuickLaunchBindings.matchesSearchQuery("截图历史", query: "jtls"))
        XCTAssertTrue(QuickLaunchBindings.matchesSearchQuery("录屏", query: "lp"))
        XCTAssertFalse(QuickLaunchBindings.matchesSearchQuery("日历", query: "wx"))
    }

    func testTopClipboardLinkAndFileFilters() {
        let textEntry = ClipboardEntry(id: 1, contentType: "text", plainText: "hello world", data: Data())
        let linkEntry = ClipboardEntry(id: 2, contentType: "text", plainText: "https://apple.com", data: Data())
        let fileEntry = ClipboardEntry(id: 3, contentType: "fileURL", plainText: "/tmp/a.txt", data: Data())
        let favEntry = ClipboardEntry(id: 4, contentType: "text", plainText: "pinned", data: Data(), isPinned: true)
        let all = [textEntry, linkEntry, fileEntry, favEntry]

        XCTAssertEqual(TopAcrylicClipboardView.filteredEntries(from: all, filter: .link).map(\.id), [2])
        XCTAssertEqual(TopAcrylicClipboardView.filteredEntries(from: all, filter: .file).map(\.id), [3])
        XCTAssertEqual(TopAcrylicClipboardView.filteredEntries(from: all, filter: .favorites).map(\.id), [4])
        XCTAssertEqual(TopAcrylicClipboardView.filteredEntries(from: all, filter: .text).map(\.id), [1, 4])
    }

    func testScreenshotHistoryStoreCachesThumbnailSynchronously() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardBatch7Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = ScreenshotHistoryStore(rootDirectory: tempRoot, observeDistributedChanges: false)
        let img = NSImage(size: NSSize(width: 24, height: 24))
        img.lockFocus()
        NSColor.systemGreen.setFill()
        NSRect(x: 0, y: 0, width: 24, height: 24).fill()
        img.unlockFocus()

        let record = store.save(
            baseImage: img,
            renderedImage: img,
            displaySize: CGSize(width: 24, height: 24),
            layers: [],
            isLongScreenshot: false,
            sourceAction: "截图"
        )!

        store.prewarmThumbnails()
        let first = store.renderedImage(for: record)
        let second = store.renderedImage(for: record)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
    }

    func testOptionHoldBindingsPanelStaysOpenWhileEditingBinding() {
        let panel = OptionHoldBindingsPanel.shared
        panel.isEditingBinding = true
        // 验证即使未按住 Option，编辑态标记为 true 时也不会触发意外清理
        panel.update(modifiers: [], now: ProcessInfo.processInfo.systemUptime)
        XCTAssertTrue(panel.isEditingBinding)
        panel.isEditingBinding = false
    }
}
