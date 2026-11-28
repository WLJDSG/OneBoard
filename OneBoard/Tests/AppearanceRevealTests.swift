import AppKit
import XCTest
import QuartzCore
@testable import OneBoardKit

final class AppearanceRevealTests: XCTestCase {
    @MainActor
    func testOldAppearanceCoversContentBeforeChangeAndIsRemovedAfterReveal() async throws {
        _ = NSApplication.shared
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("系统减少动态效果时不创建动画遮层") }
        let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 320, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let originalCount = content.subviews.count
        var changed = false
        let click = CGPoint(x: 60, y: 80)
        let origin = window.convertToScreen(content.convert(CGRect(origin: click, size: .zero), to: nil)).origin
        AppearanceReveal.perform(in: window, origin: origin) {
            XCTAssertEqual(content.subviews.count, originalCount, "不能改动 SwiftUI 管理的子视图")
            changed = true
        }
        XCTAssertTrue(changed)
        XCTAssertEqual(content.subviews.count, originalCount)
        let curtain = try XCTUnwrap(window.childWindows?.first)
        XCTAssertTrue(curtain.ignoresMouseEvents)
        let cover = try XCTUnwrap(curtain.contentView)
        let mask = try XCTUnwrap(cover.layer?.mask as? CAShapeLayer)
        XCTAssertEqual(mask.frame, cover.bounds, "遮罩必须覆盖整张旧画面")
        XCTAssertEqual(mask.fillRule, .evenOdd)
        let initial = try XCTUnwrap(mask.path)
        XCTAssertFalse(initial.contains(click, using: .evenOdd), "初始圆孔必须位于点击点")
        XCTAssertTrue(initial.contains(CGPoint(x: 250, y: 180), using: .evenOdd), "圆外仍覆盖旧外观")
        for _ in 0..<100 {
            if mask.animation(forKey: "appearanceReveal") != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let animation = try XCTUnwrap(mask.animation(forKey: "appearanceReveal") as? CABasicAnimation)
        XCTAssertEqual(animation.keyPath, "path")
        let end = try XCTUnwrap(mask.path)
        XCTAssertFalse(end.contains(CGPoint(x: 1, y: 1), using: .evenOdd), "圆形扩散结束后必须揭开左下角")
        XCTAssertFalse(end.contains(CGPoint(x: 319, y: 239), using: .evenOdd), "圆形扩散结束后必须揭开右上角")
        XCTAssertNil(cover.layer?.animation(forKey: "opacity"), "不得通过整页淡出模拟圆形扩散")
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertEqual(content.subviews.count, originalCount)
        XCTAssertTrue(window.childWindows?.isEmpty ?? true, "动画结束后不得残留遮挡控件的窗口")
    }

    @MainActor
    func testRevealStartsOnNextMainQueueTurnAndLatestClickOwnsOverlay() async throws {
        _ = NSApplication.shared
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            throw XCTSkip("系统减少动态效果时不创建动画遮层")
        }
        let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 320, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        var changes = 0
        AppearanceReveal.perform(in: window) { changes += 1 }
        let first = try XCTUnwrap(window.childWindows?.first)
        AppearanceReveal.perform(in: window) { changes += 1 }
        let latest = try XCTUnwrap(window.childWindows?.first)
        XCTAssertEqual(changes, 2, "连续点击必须立即应用最新选择")
        XCTAssertFalse(first === latest)
        XCTAssertNil(first.parent)
        XCTAssertFalse(first.isVisible)
        XCTAssertEqual(window.childWindows?.count, 1)

        // 排在 perform 的主队列刷新之后；旧实现此时仍在等 50ms 计时器。
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                let mask = latest.contentView?.layer?.mask
                XCTAssertNotNil(mask?.animation(forKey: "appearanceReveal"),
                                "首个主队列刷新必须启动扩散，不能再等待固定计时器")
                XCTAssertTrue(latest.parent === window, "旧任务不得移除新遮层")
                continuation.resume()
            }
        }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(window.childWindows?.isEmpty ?? true)
    }

}
