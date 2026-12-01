import XCTest
@testable import OneBoardKit

final class LaunchpadPagingPhysicsTests: XCTestCase {
    func testRubberBandDampingAtEdgesOnly() {
        let width: CGFloat = 1440
        XCTAssertEqual(
            LaunchpadPagingPhysics.rubberBand(rawOffset: -180, pageWidth: width, isAtLeadingEdge: true, isAtTrailingEdge: false),
            -180,
            accuracy: 0.001
        )

        let leadingPull = LaunchpadPagingPhysics.rubberBand(rawOffset: 300, pageWidth: width, isAtLeadingEdge: true, isAtTrailingEdge: false)
        XCTAssertGreaterThan(leadingPull, 0)
        XCTAssertLessThan(leadingPull, 300)

        let trailingPull = LaunchpadPagingPhysics.rubberBand(rawOffset: -300, pageWidth: width, isAtLeadingEdge: false, isAtTrailingEdge: true)
        XCTAssertLessThan(trailingPull, 0)
        XCTAssertGreaterThan(trailingPull, -300)
    }

    func testVelocitySamplingPrunesStaleSamples() {
        var physics = LaunchpadPagingPhysics()
        physics.recordScroll(deltaX: -500, timestamp: 1.00)
        physics.recordScroll(deltaX: -40, timestamp: 1.15)
        physics.recordScroll(deltaX: -60, timestamp: 1.19)

        let velocity = physics.currentVelocity(at: 1.20)
        XCTAssertEqual(velocity, -2000, accuracy: 1.0)
    }

    func testResolveSettleFastFlickAndThresholds() {
        let width: CGFloat = 1440

        // Fast flick left with small offset -> next page
        let flickNext = LaunchpadPagingPhysics.resolveSettle(
            currentPage: 0,
            pageCount: 3,
            offsetX: -40,
            velocityX: -1200,
            pageWidth: width
        )
        XCTAssertEqual(flickNext.targetPage, 1)
        XCTAssertGreaterThan(flickNext.initialVelocity, 0)

        // Slow drag past 28% width -> next page
        let dragNext = LaunchpadPagingPhysics.resolveSettle(
            currentPage: 0,
            pageCount: 3,
            offsetX: -450,
            velocityX: 0,
            pageWidth: width
        )
        XCTAssertEqual(dragNext.targetPage, 1)

        // Slow drag below 28% width -> snap back
        let snapBack = LaunchpadPagingPhysics.resolveSettle(
            currentPage: 1,
            pageCount: 3,
            offsetX: -120,
            velocityX: -50,
            pageWidth: width
        )
        XCTAssertEqual(snapBack.targetPage, 1)

        // Respects page bounds
        let clampFirst = LaunchpadPagingPhysics.resolveSettle(
            currentPage: 0,
            pageCount: 3,
            offsetX: 300,
            velocityX: 1500,
            pageWidth: width
        )
        XCTAssertEqual(clampFirst.targetPage, 0)

        let clampLast = LaunchpadPagingPhysics.resolveSettle(
            currentPage: 2,
            pageCount: 3,
            offsetX: -300,
            velocityX: -1500,
            pageWidth: width
        )
        XCTAssertEqual(clampLast.targetPage, 2)
    }
}
