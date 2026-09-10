import XCTest
@testable import OneBoardKit

final class OrganizerInteractionSessionTests: XCTestCase {
    @MainActor
    func testPartiallyMovedItemCannotBecomePermanentAfterFailureOrCancellation() async {
        for cancelled in [false, true] {
            let hidden = OrganizedMenuItem(id: 1, pid: 100, bundleID: "fixture", title: "Bluetooth",
                applicationName: "Fixture", frame: CGRect(x: -40, y: 0, width: 24, height: 24))
            let visible = OrganizedMenuItem(id: 1, pid: 100, bundleID: "fixture", title: "Bluetooth",
                applicationName: "Fixture", frame: CGRect(x: 600, y: 0, width: 24, height: 24))
            let defaults = UserDefaults(suiteName: "TemporaryMove." + UUID().uuidString)!
            let model = MenuBarOrganizer(defaults: defaults, initialItems: [hidden])
            defer { model.stop() }
            model.preferences.enabled = true
            model.preferences.hiddenKeys = [hidden.stableKey!]
            var clickCount = 0
            do {
                try await model.performTemporaryInteraction(item: hidden, returnNeighbor: nil, windows: [], frontmostPID: nil,
                    prepare: {
                        if cancelled { throw CancellationError() }
                        throw MenuBarOrganizerSystem.OperationError.failed
                    }, click: { clickCount += 1 })
                XCTFail("Expected the post-move check to fail")
            } catch { }
            XCTAssertEqual(clickCount, 0)
            XCTAssertEqual(model.activeItem?.id, hidden.id, "归位记录必须在可能移动图标前建立")
            let edge = CGRect(x: -9500, y: 0, width: 10000, height: 24)
            model.recordObservedLayout([visible], boundary: edge)
            model.recordObservedLayout([visible], boundary: edge)
            XCTAssertTrue(model.preferences.hiddenKeys.contains(hidden.stableKey!), "临时移出不能被保存为常驻")
        }
    }

    private func session(windows: [OrganizerInteractionSession.Window] = []) -> OrganizerInteractionSession {
        var item = OrganizedMenuItem(id: 1, pid: 100, bundleID: "fixture", title: "status", applicationName: "Fixture", frame: .zero)
        item.applicationPID = 200
        return OrganizerInteractionSession(item: item, returnNeighbor: 2, windows: windows, frontmostPID: 300, now: 0)
    }
    private func window(_ id: UInt32 = 10, pid: Int32 = 200, layer: Int = 101) -> OrganizerInteractionSession.Window {
        .init(id: id, pid: pid, layer: layer, frame: CGRect(x: 100, y: 30, width: 200, height: 100))
    }
    func testMoveDurationDoesNotConsumeClickResponseWindow() {
        var state = session()
        state.beginClick(now: 3)
        XCTAssertEqual(state.observe(windows: [], frontmostPID: 300, now: 3.1), .waiting)
        XCTAssertEqual(state.observe(windows: [window()], frontmostPID: 300, now: 3.2), .menuOpen)
    }
    func testNormalApplicationWindowDoesNotHoldTemporaryItemForever() {
        var state = session()
        XCTAssertEqual(state.observe(windows: [window(layer: 0)], frontmostPID: 200, now: 0.1), .finished)
    }
    func testMenuHoldsUntilItClosesEvenAfterSettleDeadline() {
        var state = session()
        XCTAssertEqual(state.observe(windows: [window()], frontmostPID: 300, now: 0.1), .menuOpen)
        XCTAssertEqual(state.observe(windows: [window()], frontmostPID: 300, now: 8), .menuOpen)
        XCTAssertEqual(state.observe(windows: [], frontmostPID: 300, now: 9), .finished)
    }
    func testExistingFloatingWindowAndUnrelatedHostMenuAreNotTheClickedMenu() {
        var state = session(windows: [window()])
        XCTAssertEqual(state.observe(windows: [window(), window(11, pid: 100)], frontmostPID: 300, now: 0.1), .waiting)
        XCTAssertEqual(state.observe(windows: [window(), window(11, pid: 100)], frontmostPID: 300, now: 1.1), .finished)
    }
    func testExistingAppActivationAndInvisibleToggleCanReturnWithoutAnotherClick() {
        var state = session()
        XCTAssertEqual(state.observe(windows: [], frontmostPID: 200, now: 0.1), .finished)
        state = session()
        XCTAssertEqual(state.observe(windows: [], frontmostPID: 300, now: 0.1), .waiting)
        XCTAssertEqual(state.observe(windows: [], frontmostPID: 300, now: 1.1), .finished)
    }
    func testOtherStatusItemsMovingAreNotAnOpenMenu() {
        var state = session()
        XCTAssertEqual(state.observe(windows: [window(layer: 25)], frontmostPID: 300, now: 0.1), .waiting)
        XCTAssertEqual(state.observe(windows: [window(layer: 25)], frontmostPID: 300, now: 1.1), .finished)
    }
}
