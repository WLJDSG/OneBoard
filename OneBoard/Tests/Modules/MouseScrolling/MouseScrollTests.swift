import AppKit
import XCTest
@testable import OneBoardKit
@testable import OneBoardMouseScrolling

final class MouseScrollTests: XCTestCase {
    func testWebPaneLandmarksAreIndependentScrollTargets() {
        for subrole in ["AXLandmarkMain", "AXLandmarkNavigation", "AXLandmarkComplementary", "AXApplicationLog"] {
            XCTAssertTrue(MouseScrollService.isScrollRegion(role: "AXGroup", subrole: subrole))
        }
        XCTAssertTrue(MouseScrollService.isScrollRegion(role: "AXScrollArea", subrole: nil))
        XCTAssertFalse(MouseScrollService.isScrollRegion(role: "AXGroup", subrole: nil))
        XCTAssertFalse(MouseScrollService.isScrollRegion(role: "AXWebArea", subrole: nil),
            "不能把整个网页中互相独立的滚动区合并为同一个目标")
    }

    @MainActor func testPhysicalWheelPointerJitterDoesNotSuspendDelivery() {
        let origin = CGPoint(x: 641.93359375, y: 798.52734375)
        XCTAssertFalse(MouseScrollService.needsRegionValidation(origin: origin,
            cursor: CGPoint(x: 642.90234375, y: 795.53125), checked: .zero))
        XCTAssertTrue(MouseScrollService.needsRegionValidation(origin: origin,
            cursor: CGPoint(x: 757.9140625, y: 806.8828125), checked: .zero))
    }
    func testDefaultsPersistenceAndParameterBounds() {
        let name = "OneBoard.MouseScrollTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(MouseScrollConfiguration.load(from: defaults).enabled)
        var config = MouseScrollConfiguration()
        config.enabled = true
        config.reverse = true
        config.minimumStep = -10
        config.speed = 100
        config.duration = .infinity
        config.save(to: defaults)
        let saved = MouseScrollConfiguration.load(from: defaults)
        XCTAssertTrue(saved.enabled)
        XCTAssertEqual(saved.minimumStep, 1)
        XCTAssertEqual(saved.speed, 5)
        XCTAssertEqual(saved.duration, 0.35)
        XCTAssertEqual(saved.distance(2), -10)
        XCTAssertEqual(saved.distance(0), 0)
    }

    func testAnimationConservesDistanceAcrossFrameRatesAndFinishes() {
        for rate in [30.0, 60, 120] {
            var animation = MouseScrollAnimation()
            animation.add(83, at: 0, duration: 0.35)
            var sum: Int32 = 0
            for index in 0...Int(rate) { sum += animation.advance(to: Double(index) / rate) }
            XCTAssertEqual(sum, 83)
            XCTAssertEqual(animation.remaining, 0)
        }
    }

    func testSubpixelTailDoesNotRestartAfterAVisiblePause() {
        for duration in [0.4, 0.7] {
            for rate in [60.0, 120] {
                for distance in [-30.0, 30.0, 83.0] {
                    var animation = MouseScrollAnimation()
                    animation.add(distance, at: 0, duration: duration)
                    var total: Int32 = 0
                    var previousMotion = 0.0
                    for frame in 1...Int(rate * (duration + 0.2)) {
                        let time = Double(frame) / rate
                        let pixels = animation.advance(to: time)
                        guard pixels != 0 else { continue }
                        XCTAssertLessThanOrEqual(time - previousMotion, duration / 4 + 1 / rate,
                            "不能看似停止后，到截止时间才补发最后一像素")
                        previousMotion = time
                        total += pixels
                    }
                    XCTAssertEqual(total, Int32(distance))
                    XCTAssertEqual(animation.remaining, 0)
                }
            }
        }
    }

    @MainActor
    func testMovingWithinTargetDoesNotDiscardScrollTail() {
        XCTAssertTrue(MouseScrollService.continuesInTarget(origin: .zero, cursor: CGPoint(x: 12, y: 6), previousWindow: 10, currentWindow: 10))
        XCTAssertFalse(MouseScrollService.continuesInTarget(origin: .zero, cursor: CGPoint(x: 1, y: 0), previousWindow: 10, currentWindow: 11))
    }

    @MainActor
    func testDispatchedFramesPreserveDistanceDirectionAndTarget() throws {
        let original = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 3, wheel2: 0, wheel3: 0))
        original.setIntegerValueField(.eventTargetUnixProcessID, value: 123)
        for reverse in [false, true] {
            var config = MouseScrollConfiguration()
            config.minimumStep = 15
            config.speed = 2
            config.reverse = reverse
            for rate in [60.0, 120] {
                var animation = MouseScrollAnimation()
                animation.add(config.distance(15), at: 0, duration: 0.35)
                var total = 0.0
                for frame in 1...Int(rate) {
                    let delta = animation.advance(to: Double(frame) / rate)
                    let event = try XCTUnwrap(MouseScrollService.smoothEvent(from: original, x: 0, y: delta))
                    let native = try XCTUnwrap(NSEvent(cgEvent: event))
                    XCTAssertTrue(native.hasPreciseScrollingDeltas)
                    XCTAssertEqual(event.getIntegerValueField(.eventTargetUnixProcessID), 123)
                    XCTAssertFalse(MouseScrollService.isDiscreteWheel(event))
                    total += native.scrollingDeltaY
                }
                XCTAssertEqual(total, reverse ? -30 : 30)
            }
        }
    }

    @MainActor
    func testSmoothWheelDoesNotHoldElasticDragAtPageBoundary() throws {
        let original = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: -3, wheel2: 0, wheel3: 0))
        for delta: Int32 in [-30, -5, -1] {
            let event = try XCTUnwrap(MouseScrollService.smoothEvent(from: original, x: 0, y: delta))
            let native = try XCTUnwrap(NSEvent(cgEvent: event))
            XCTAssertTrue(native.phase.isEmpty, "滚轮缓动不得模拟持续按住的触控板手势")
            XCTAssertTrue(native.momentumPhase.isEmpty)
            XCTAssertTrue(native.hasPreciseScrollingDeltas)
            XCTAssertEqual(native.scrollingDeltaY, CGFloat(delta))
        }
    }

    func testRepeatedTicksAccumulateAndReversalCancelsOldTail() {
        var animation = MouseScrollAnimation()
        animation.add(100, at: 0, duration: 1)
        let first = animation.advance(to: 0.1)
        animation.add(50, at: 0.1, duration: 1)
        XCTAssertEqual(first + animation.advance(to: 1.2), 150)
        animation.add(100, at: 2, duration: 1)
        _ = animation.advance(to: 2.1)
        animation.add(-30, at: 2.1, duration: 1)
        XCTAssertEqual(animation.advance(to: 3.2), -30)
    }

    @MainActor
    func testTrackpadAndGeneratedEventsAreNeverReprocessed() throws {
        let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 3, wheel2: -2, wheel3: 0))
        XCTAssertTrue(MouseScrollService.isDiscreteWheel(wheel))
        for field: CGEventField in [.scrollWheelEventIsContinuous, .scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase] {
            let event = try XCTUnwrap(wheel.copy())
            event.setIntegerValueField(field, value: 1)
            XCTAssertFalse(MouseScrollService.isDiscreteWheel(event))
        }
        wheel.setIntegerValueField(.eventSourceUserData, value: MouseScrollService.eventMarker)
        XCTAssertFalse(MouseScrollService.isDiscreteWheel(wheel))
    }

    @MainActor
    func testReverseUpdatesAllRepresentationsWithoutChangingModifiers() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 3, wheel2: -2, wheel3: 0))
        event.flags = .maskShift
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: 30)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 2.5)
        let original = event.copy()!
        MouseScrollService.reverse(event)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis1), -3)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis2), 2)
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1), -original.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), -original.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))
        XCTAssertEqual(event.flags, .maskShift)
    }
}


extension MouseScrollTests {
    func testWheelInputBeforeEveryDisplayFrameDoesNotStarveAnimation() {
        var animation = MouseScrollAnimation()
        var emitted = 0
        for index in 1...120 {
            let frame = Double(index) / 120
            animation.add(25, at: frame - 0.0001, duration: 0.35)
            emitted += Int(animation.advance(to: frame))
        }
        XCTAssertGreaterThan(emitted, 2000, "连续滚轮输入不能不断重置起点，导致滚动期间停住、松手后冲出")
        XCTAssertEqual(emitted + Int(animation.advance(to: 2)), 3000)
    }

    @MainActor
    func testSmoothFramesHaveFreshIncreasingTimestamps() throws {
        let original = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0))
        original.timestamp = 1
        let first = try XCTUnwrap(MouseScrollService.smoothEvent(from: original, x: 0, y: 4))
        let second = try XCTUnwrap(MouseScrollService.smoothEvent(from: original, x: 0, y: 4))
        XCTAssertGreaterThan(first.timestamp, original.timestamp)
        XCTAssertGreaterThan(second.timestamp, first.timestamp, "每帧沿用旧输入时间会使接收应用合并或误判滚动节奏")
    }
}


extension MouseScrollTests {
    @MainActor
    func testSmoothFrameUsesCurrentPointerInsteadOfWheelOrigin() throws {
        let original = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0))
        let cursor = try XCTUnwrap(CGEvent(source: nil)).location
        original.location = CGPoint(x: cursor.x + 100, y: cursor.y + 100)
        let frame = try XCTUnwrap(MouseScrollService.smoothEvent(from: original, x: 0, y: 4))
        XCTAssertLessThan(hypot(frame.location.x - cursor.x, frame.location.y - cursor.y), 4,
                          "缓动帧不能携带旧滚轮坐标，将正在移动的指针拉回")
        XCTAssertEqual(original.location, CGPoint(x: cursor.x + 100, y: cursor.y + 100))
    }
}


extension MouseScrollTests {
    @MainActor
    func testTemporarilyUndeliverableFramesRetainBothAxesUntilDelivery() {
        let service = MouseScrollService()
        service.addImpulse(x: -40, y: 83, at: 0)
        for time in [0.1, 0.3, 1.0] {
            service.advanceFrame(at: time) { _, _ in .retry }
        }
        var x: Int32 = 0
        var y: Int32 = 0
        service.advanceFrame(at: 10) { dx, dy in x += dx; y += dy; return .sent }
        XCTAssertEqual(x, -40)
        XCTAssertEqual(y, 83, "指针检查暂缓发送时，不能扣掉尚未送达的滚动距离")
        service.advanceFrame(at: 20) { _, _ in XCTFail("不得重复发送"); return .sent }
    }
}


extension MouseScrollTests {
    @MainActor
    func testTargetValidationPauseDoesNotReleaseAnEntireTailInOneFrame() {
        let service = MouseScrollService()
        service.addImpulse(x: 0, y: 83, at: 0)
        service.advanceFrame(at: 3) { _, _ in .retry }
        var delivered: Int32 = 0
        service.advanceFrame(at: 3.01) { _, y in delivered += y; return .sent }
        XCTAssertLessThan(delivered, 83, "目标查询恢复后不能突然冲出全部积压距离")
        service.advanceFrame(at: 10) { _, y in delivered += y; return .sent }
        XCTAssertEqual(delivered, 83)
    }
}


extension MouseScrollTests {
    func testContinuousResponseIsPromptAndConsistentAcrossRefreshRates() {
        var first = MouseScrollAnimation()
        first.add(60, at: 0, duration: 0.5)
        XCTAssertEqual(first.advance(to: 0), 0, "输入时不再一次跳过 80% 位移")
        let next = first.advance(to: 1.0 / 60)
        XCTAssertGreaterThan(next, 0, "首帧必须响应")
        XCTAssertLessThan(next, 30, "起步保持平滑，不能先大幅跳动")
        var distances: [Int32] = []
        for rate in [30.0, 60, 120] {
            var animation = MouseScrollAnimation()
            animation.add(60, at: 0, duration: 0.5)
            var distance: Int32 = 0
            for frame in 1...Int(rate / 10) { distance += animation.advance(to: Double(frame) / rate) }
            distances.append(distance)
        }
        XCTAssertLessThanOrEqual(distances.max()! - distances.min()!, 1,
                                 "同一时间的响应不应随显示器刷新率变化")
    }
}
