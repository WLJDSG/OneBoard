import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class OrganizerPreviewStoreTests: XCTestCase {
    func testTransparentStatusCanvasCentersGlyphWithoutScalingAwayItsDetail() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 192,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(x: 8, y: 4, width: 16, height: 24))
        let pixels = try XCTUnwrap(context.makeImage())
        let image = try XCTUnwrap(OrganizerImageCapture.previewImage(pixels, size: CGSize(width: 24, height: 24)))
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size.width, 9)
        XCTAssertEqual(image.size.height, 13)
        let rendered = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(rendered.width, 18)
        XCTAssertEqual(rendered.height, 26)
    }

    private func item(pid: Int32 = 12, width: CGFloat = 24) -> OrganizedMenuItem {
        OrganizedMenuItem(id: 1, pid: pid, bundleID: "fixture", title: "status", applicationName: "Fixture",
            frame: CGRect(x: -100, y: 0, width: width, height: 24))
    }
    func testChangingOwnerOrWidthCannotReuseOldPixels() async throws {
        let store = OrganizerPreviewStore()
        let image = NSImage(size: CGSize(width: 24, height: 24))
        _ = try await store.refresh([item()], capture: { _ in [1: image] })
        XCTAssertTrue(store.image(for: item()) === image)
        XCTAssertNil(store.image(for: item(pid: 99)))
        XCTAssertNil(store.image(for: item(width: 48)))
        store.reconcile([])
        XCTAssertNil(store.image(for: item()))
    }
    func testDragInvalidatesCaptureThatFinishesLater() async throws {
        let store = OrganizerPreviewStore()
        let result = try await store.refresh([item()]) { _ in
            store.cancelPublication()
            return [1: NSImage(size: CGSize(width: 24, height: 24))]
        }
        XCTAssertTrue(result.isEmpty)
        XCTAssertNil(store.image(for: item()))
    }
    func testFailedCaptureRetainsLastValidImage() async throws {
        let store = OrganizerPreviewStore()
        let image = NSImage(size: CGSize(width: 24, height: 24))
        _ = try await store.refresh([item()], capture: { _ in [1: image] })
        _ = try await store.refresh([item()], capture: { _ in [:] })
        XCTAssertTrue(store.image(for: item()) === image)
    }
}
