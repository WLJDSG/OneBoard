import AppKit
import Foundation
import SwiftUI

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func findHorizontalScrollView(in view: NSView) -> NSScrollView? {
    if let sv = view as? NSScrollView,
       let doc = sv.documentView,
       doc.bounds.width > sv.contentView.bounds.width + 1 {
        return sv
    }
    for sub in view.subviews {
        if let found = findHorizontalScrollView(in: sub) { return found }
    }
    return nil
}

@MainActor
@main
struct NotchShelfWheelScrollTests {
    static func main() {
        // 1. HorizontalWheelScrollMath unit assertions
        let sameDir = HorizontalWheelScrollMath.nextTargetX(
            currentX: 20, currentTargetX: 100, hasActiveAnimation: true, deltaX: 50, maxX: 300
        )
        expect(sameDir == 150, "same-direction delta should accumulate from currentTargetX (got \(sameDir))")

        let reversed = HorizontalWheelScrollMath.nextTargetX(
            currentX: 20, currentTargetX: 100, hasActiveAnimation: true, deltaX: -50, maxX: 300
        )
        expect(reversed == 0, "reversed delta should start from currentX and clamp at 0 (got \(reversed))")

        let clampedMax = HorizontalWheelScrollMath.nextTargetX(
            currentX: 280, currentTargetX: 280, hasActiveAnimation: false, deltaX: 100, maxX: 300
        )
        expect(clampedMax == 300, "delta exceeding maxX should clamp at maxX (got \(clampedMax))")

        var x: CGFloat = 0
        var finished = false
        for _ in 0..<60 {
            let res = HorizontalWheelScrollMath.step(currentX: x, targetX: 100, dt: 1.0 / 60.0)
            x = res.x
            finished = res.finished
            if finished { break }
        }
        expect(finished && x == 100, "step should converge to targetX (x=\(x), finished=\(finished))")

        // 2. Real AppKit + SwiftUI NotchShelfView test
        _ = NSApplication.shared
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardNotchWheelTest-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let tempDB = tempRoot.appendingPathComponent("staging.sqlite")
        let repo = FileStagingRepository(database: PluginSQLiteDatabase(databaseURL: tempDB, queueLabel: "com.oneboard.plugin.file-staging.test"))
        let vm = FileStagingViewModel(repository: repo, thumbnailQueue: FileThumbnailQueue(), observeInteractions: false)
        var fixtures: [StagedFile] = []
        for idx in 1...5 {
            let folder = tempRoot.appendingPathComponent("Folder-\(idx)-VeryLongName", isDirectory: true)
            try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            fixtures.append(StagedFile(
                id: Int64(idx),
                fileName: folder.lastPathComponent,
                fileURL: folder.path,
                fileSize: 0
            ))
        }
        vm.stagedFiles = fixtures

        let size = NotchShelfAnimationLayout.expandedSize
        let hostingView = FileShelfHostingView(rootView: NotchShelfView(viewModel: vm, animatesPresentation: false))
        hostingView.sizingOptions = []
        let panel = NSPanel(
            contentRect: NSRect(x: -4000, y: -4000, width: size.width, height: size.height),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hostingView
        panel.orderFrontRegardless()
        defer { panel.close() }

        panel.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        panel.layoutIfNeeded()

        guard let scrollView = findHorizontalScrollView(in: hostingView) else {
            fputs("FAIL: Could not find overflowing horizontal NSScrollView inside NotchShelfView\n", stderr)
            exit(1)
        }
        let docWidth = scrollView.documentView?.bounds.width ?? 0
        let clipWidth = scrollView.contentView.bounds.width
        expect(docWidth > clipWidth + 10, "expected overflowing content (doc=\(docWidth), clip=\(clipWidth))")

        let monitor = HorizontalWheelScrollSupport.installMonitor(for: panel)
        defer { monitor.invalidate() }

        let centerInWindow = scrollView.convert(
            CGPoint(x: scrollView.bounds.midX, y: scrollView.bounds.midY),
            to: nil
        )

        // 2a. Precise vertical wheel down inside strip -> scrolls right
        let consumedPrecise = monitor.handleScroll(
            deltaX: 0,
            deltaY: -40,
            hasPreciseDeltas: true,
            locationInWindow: centerInWindow
        )
        expect(consumedPrecise, "precise vertical scroll inside strip should be consumed")
        let afterPrecise = scrollView.contentView.bounds.origin.x
        expect(afterPrecise > 30 && afterPrecise < 50, "expected origin.x ~40 after precise scroll (got \(afterPrecise))")

        // 2b. Discrete vertical wheel down inside strip -> scrolls right further
        let consumedDiscrete = monitor.handleScroll(
            deltaX: 0,
            deltaY: -2,
            hasPreciseDeltas: false,
            locationInWindow: centerInWindow
        )
        expect(consumedDiscrete, "discrete vertical scroll inside strip should be consumed")
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        let afterDiscrete = scrollView.contentView.bounds.origin.x
        expect(afterDiscrete > afterPrecise + 10, "expected origin.x to advance after discrete scroll (before=\(afterPrecise), after=\(afterDiscrete))")

        // 2c. Vertical wheel up -> scrolls back left
        let consumedUp = monitor.handleScroll(
            deltaX: 0,
            deltaY: 4,
            hasPreciseDeltas: false,
            locationInWindow: centerInWindow
        )
        expect(consumedUp, "discrete vertical scroll up inside strip should be consumed")
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        let afterUp = scrollView.contentView.bounds.origin.x
        expect(afterUp < afterDiscrete - 10, "expected origin.x to decrease after scroll up (before=\(afterDiscrete), after=\(afterUp))")

        // 2d. Vertical wheel outside strip (left Pomodoro card) -> not consumed, origin unchanged
        let beforeOutside = scrollView.contentView.bounds.origin.x
        let consumedOutside = monitor.handleScroll(
            deltaX: 0,
            deltaY: -40,
            hasPreciseDeltas: true,
            locationInWindow: CGPoint(x: 100, y: 100)
        )
        expect(!consumedOutside, "vertical scroll outside strip should NOT be consumed")
        expect(scrollView.contentView.bounds.origin.x == beforeOutside, "origin.x should not change when scrolling outside strip")

        // 2e. Horizontal scroll inside strip -> passes through (not consumed)
        let consumedHorizontal = monitor.handleScroll(
            deltaX: -20,
            deltaY: 0,
            hasPreciseDeltas: true,
            locationInWindow: centerInWindow
        )
        expect(!consumedHorizontal, "horizontal scroll should pass through untouched")

        print("PASS: NotchShelfWheelScrollTests (docWidth=\(docWidth), clipWidth=\(clipWidth), afterPrecise=\(afterPrecise), afterDiscrete=\(afterDiscrete), afterUp=\(afterUp))")
    }
}
