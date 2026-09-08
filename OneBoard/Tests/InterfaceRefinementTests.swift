import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit

final class InterfaceRefinementTests: XCTestCase {
    func testQuotaWindowLabelsUseHoursAndDays() {
        XCTAssertEqual(QuotaWindowDuration.label(minutes: 300), "5 小时")
        XCTAssertEqual(QuotaWindowDuration.label(minutes: 10080), "7 天")
        XCTAssertEqual(QuotaWindowDuration.label(minutes: 43200), "30 天")
        XCTAssertEqual(QuotaWindowDuration.label(minutes: 1440), "24 小时")
        XCTAssertEqual(QuotaWindowDuration.label(minutes: 30), "0.5 小时")
    }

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

    func testDeadlineSelectionPreservesTimeAcrossMonthAndLeapDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let original = calendar.date(from: DateComponents(year: 2024, month: 1, day: 31, hour: 18, minute: 45))!
        let leapDay = calendar.date(from: DateComponents(year: 2024, month: 2, day: 29))!
        let result = TodoDueDateSelection.select(leapDay, preservingTimeOf: original, calendar: calendar)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: result)
        XCTAssertEqual(parts, DateComponents(year: 2024, month: 2, day: 29, hour: 18, minute: 45))
    }

    @MainActor
    func testTodoAutoRetractsAfterLeavingWhileInputWasFocused() async {
        let manager = TodoSlidePanelWindowManager.shared
        let key = Constants.UserDefaultsKeys.todoAutoRetractDelay
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key); manager.hide() }
        UserDefaults.standard.set(0.05, forKey: key)
        manager.show()
        manager.setPinned(false)
        manager.focusForEditing()
        manager.suppressRetract(for: 0.1)
        manager.scheduleRetract(pointerLocation: NSPoint(x: -10000, y: -10000))
        try? await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertFalse(manager.isVisible)
    }

    @MainActor
    func testRenderRefinedInterfacesWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["ONEBOARD_REFINEMENT_RENDER"] else { throw XCTSkip("按需渲染日期选择与翻译") }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for dark in [false, true] {
            try render(TodoDueDateEditor(date: .constant(Date()), allowsClear: true, onClear: {}, onCancel: {}, onSave: {}),
                       size: CGSize(width: 300, height: 490), dark: dark, path: directory + "/date-\(dark).png")
            for state in ["result", "empty", "error"] {
                let model = TranslationPanelViewModel(sourceText: state == "empty" ? "" : "Small details make everyday tools easier to use.", translationServiceType: .google)
                model.targetLanguage = .simplifiedChinese
                if state == "result" { model.translatedText = "细节上的改进，让日常工具用起来更顺手。" }
                if state == "error" { model.errorMessage = "暂时无法连接翻译服务，请检查网络后重试。" }
                try render(TranslationPanelView(viewModel: model, onTranslate: {}, onSelectService: { _ in }, onClose: {}),
                           size: CGSize(width: 560, height: 660), dark: dark, path: directory + "/translation-\(state)-\(dark).png")
            }
        }
    }

    @MainActor
    private func render<V: View>(_ view: V, size: CGSize, dark: Bool, path: String) throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
