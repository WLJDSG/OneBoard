import AppKit
import XCTest
@testable import OneBoardKit

final class MouseScrollTests: XCTestCase {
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
