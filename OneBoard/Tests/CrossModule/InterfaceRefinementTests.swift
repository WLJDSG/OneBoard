import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit

final class InterfaceRefinementTests: XCTestCase {
    @MainActor
    func testCalendarStaysOpenDuringDateEditingThenResumesAutoClose() {
        let card = HoverCardController(title: "Calendar test", size: CGSize(width: 100, height: 100)) { AnyView(Text("Calendar")) }
        card.reveal()
        defer { card.hide() }
        let outside = CGPoint(x: -10000, y: -10000)
        let now = Date()
        card.setEditing(true)
        card.updatePointer(outside, now: now)
        card.updatePointer(outside, now: now.addingTimeInterval(1))
        XCTAssertEqual(card.panel?.isVisible, true)
        card.setEditing(false)
        card.updatePointer(outside, now: now.addingTimeInterval(2))
        card.updatePointer(outside, now: now.addingTimeInterval(3))
        XCTAssertEqual(card.panel?.isVisible, false)
    }

    @MainActor
    func testAppearanceSupportsSystemAndExplicitOverrides() {
        _ = NSApplication.shared
        let previous = NSApp.appearance
        defer { NSApp.appearance = previous }
        let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for choice in [AppAppearance.dark, .light] {
            NSApp.appearance = choice.appearance
            XCTAssertEqual(window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]), choice.appearance?.name)
        }
        XCTAssertNil(AppAppearance.system.appearance)
        XCTAssertEqual(AppAppearance.light.appearance?.name, .aqua)
        XCTAssertEqual(AppAppearance.dark.appearance?.name, .darkAqua)
    }
}
