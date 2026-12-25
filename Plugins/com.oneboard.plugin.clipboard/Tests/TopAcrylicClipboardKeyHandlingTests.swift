import AppKit
import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func makeKeyEvent(
    keyCode: UInt16,
    windowNumber: Int,
    modifierFlags: NSEvent.ModifierFlags = [],
    characters: String = "\r"
) -> NSEvent {
    guard let event = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifierFlags,
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: windowNumber,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode
    ) else {
        fputs("FAIL: Could not construct NSEvent for keyCode \(keyCode)\n", stderr)
        exit(1)
    }
    return event
}

@MainActor
@main
struct TopAcrylicClipboardKeyHandlingTests {
    static func main() {
        // 1. Pure resolveKeyAction unit assertions
        for keyCode: UInt16 in [36, 76, 53, 123, 124, 49] {
            let action = TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: keyCode,
                isEditingSearch: true,
                isSearchEmpty: false,
                hasMarkedText: true,
                isQuickLookVisible: false,
                filteredCount: 3,
                selectedIndex: 1
            )
            expect(action == .passThrough, "hasMarkedText=true must pass through keyCode \(keyCode), got \(action)")
        }

        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 36, isEditingSearch: true, isSearchEmpty: false, hasMarkedText: false,
                isQuickLookVisible: false, filteredCount: 3, selectedIndex: 1
            ) == .pasteSelected(1),
            "Return with no marked text and items should pasteSelected(1) while editing"
        )
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 76, isEditingSearch: false, isSearchEmpty: true, hasMarkedText: false,
                isQuickLookVisible: false, filteredCount: 3, selectedIndex: 2
            ) == .pasteSelected(2),
            "Numpad Enter with no marked text and items should pasteSelected(2)"
        )
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 36, isEditingSearch: true, isSearchEmpty: false, hasMarkedText: false,
                isQuickLookVisible: false, filteredCount: 0, selectedIndex: 0
            ) == .passThrough,
            "Return with empty filtered list should passThrough"
        )
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 53, isEditingSearch: true, isSearchEmpty: false, hasMarkedText: false,
                isQuickLookVisible: true, filteredCount: 3, selectedIndex: 0
            ) == .closeQuickLook,
            "Esc with QuickLook visible and no marked text should closeQuickLook"
        )
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 53, isEditingSearch: true, isSearchEmpty: false, hasMarkedText: false,
                isQuickLookVisible: false, filteredCount: 3, selectedIndex: 0
            ) == .closePanel,
            "Esc without QuickLook and no marked text should closePanel"
        )

        // Unmodified Left/Right switch cards even while editing non-empty search text
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 123, isEditingSearch: true, isSearchEmpty: false, hasMarkedText: false,
                isQuickLookVisible: false, filteredCount: 3, selectedIndex: 1
            ) == .selectIndex(0),
            "Unmodified Left arrow should selectIndex(0) even while editing search"
        )
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 124, isEditingSearch: true, isSearchEmpty: false, hasMarkedText: false,
                isQuickLookVisible: false, filteredCount: 3, selectedIndex: 1
            ) == .selectIndex(2),
            "Unmodified Right arrow should selectIndex(2) even while editing search"
        )
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 123, isEditingSearch: false, isSearchEmpty: true, hasMarkedText: false,
                isQuickLookVisible: false, filteredCount: 0, selectedIndex: 0
            ) == .consumeNoOp,
            "Left arrow with empty list should consumeNoOp"
        )

        // Modified Left/Right stay inside search box for caret/selection movement
        for modifier: NSEvent.ModifierFlags in [.option, .command, .shift] {
            for keyCode: UInt16 in [123, 124] {
                let action = TopAcrylicClipboardWindowManager.resolveKeyAction(
                    keyCode: keyCode, modifierFlags: modifier, isEditingSearch: true, isSearchEmpty: false,
                    hasMarkedText: false, isQuickLookVisible: false, filteredCount: 3, selectedIndex: 1
                )
                expect(action == .passThrough, "Modified arrow (keyCode=\(keyCode), mod=\(modifier.rawValue)) must passThrough, got \(action)")
            }
        }

        // Space behavior depends on search text / QuickLook state
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 49, isEditingSearch: true, isSearchEmpty: true, hasMarkedText: false,
                isQuickLookVisible: false, filteredCount: 3, selectedIndex: 1
            ) == .toggleQuickLook(1),
            "Space with empty search should toggleQuickLook(1)"
        )
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 49, isEditingSearch: true, isSearchEmpty: false, hasMarkedText: false,
                isQuickLookVisible: false, filteredCount: 3, selectedIndex: 1
            ) == .passThrough,
            "Space with non-empty search text should passThrough"
        )
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 49, isEditingSearch: true, isSearchEmpty: false, hasMarkedText: false,
                isQuickLookVisible: true, filteredCount: 3, selectedIndex: 1
            ) == .toggleQuickLook(1),
            "Space with QuickLook visible should toggleQuickLook even when search is non-empty"
        )
        expect(
            TopAcrylicClipboardWindowManager.resolveKeyAction(
                keyCode: 16, modifierFlags: .command, isEditingSearch: true, isSearchEmpty: false,
                hasMarkedText: false, isQuickLookVisible: false, filteredCount: 3, selectedIndex: 2
            ) == .toggleQuickLook(2),
            "Cmd+Y should toggleQuickLook(2) even while searching"
        )

        // 2. Real AppKit NSPanel + TopClipboardSearchField / NSTextView test
        _ = NSApplication.shared
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardClipboardKeyTest-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let tempDB = tempRoot.appendingPathComponent("clipboard.sqlite")
        let repo = ClipboardRepository(
            database: PluginSQLiteDatabase(databaseURL: tempDB, queueLabel: "com.oneboard.plugin.clipboard.test")
        )

        var pastedEntries: [ClipboardEntry] = []
        let vm = ClipboardListViewModel(
            repository: repo,
            pasteCoordinatorFactory: { _, _ in
                ClipboardPasteCoordinator(
                    pasteboardWriter: { entry in pastedEntries.append(entry) },
                    targetAppProvider: { nil },
                    closeClipboardWindow: {},
                    localPasteActionProvider: { nil },
                    pasteAction: { _ in }
                )
            }
        )
        let fixtures: [ClipboardEntry] = [
            ClipboardEntry(id: 1, contentType: "text", plainText: "first entry", data: Data("first entry".utf8), isPinned: false, createdAt: Date(), ocrStatus: 0),
            ClipboardEntry(id: 2, contentType: "text", plainText: "second entry", data: Data("second entry".utf8), isPinned: false, createdAt: Date(), ocrStatus: 0),
            ClipboardEntry(id: 3, contentType: "text", plainText: "third entry", data: Data("third entry".utf8), isPinned: false, createdAt: Date(), ocrStatus: 0)
        ]
        vm.entries = fixtures

        let manager = TopAcrylicClipboardWindowManager(viewModel: vm)
        var closeCount = 0
        manager.onCloseCallback = { closeCount += 1 }

        let panel = TopClipboardDockPanel(
            contentRect: NSRect(x: -4000, y: -4000, width: 400, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 120))
        let searchField = TopClipboardSearchField(frame: NSRect(x: 20, y: 40, width: 240, height: 24))
        searchField.delegate = searchField
        searchField.onTextChange = { vm.searchText = $0 }
        container.addSubview(searchField)
        panel.contentView = container
        manager.panel = panel
        manager.state.searchField = searchField
        panel.orderFrontRegardless()
        defer { panel.close() }

        // Auto-focus search field without mouse click
        manager.focusSearchField()
        guard let editor = panel.firstResponder as? NSTextView, editor === searchField.currentEditor() else {
            fputs("FAIL: expected TopClipboardSearchField field editor as firstResponder after focusSearchField()\n", stderr)
            exit(1)
        }

        // Simulate active Chinese IME composition
        editor.setMarkedText(
            "local",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        expect(TopAcrylicClipboardWindowManager.hasMarkedText(in: panel), "hasMarkedText should be true during IME composition")

        for (keyCode, chars) in [(UInt16(36), "\r"), (UInt16(76), "\r"), (UInt16(53), "\u{1B}"), (UInt16(123), ""), (UInt16(124), ""), (UInt16(49), " ")] {
            let ev = makeKeyEvent(keyCode: keyCode, windowNumber: panel.windowNumber, characters: chars)
            let result = manager.handleLocalKeyDown(ev)
            expect(result != nil, "keyCode \(keyCode) must pass through during IME composition")
            expect(closeCount == 0, "panel must not close during IME composition (keyCode \(keyCode))")
            expect(panel.isVisible, "panel must remain visible during IME composition")
            expect(manager.state.selectedIndex == 0, "selectedIndex must not change during IME composition (keyCode \(keyCode))")
            expect(pastedEntries.isEmpty, "must not paste entry during IME composition")
        }

        // Commit raw English text and confirm marked text is cleared
        editor.insertText("local", replacementRange: NSRange(location: NSNotFound, length: 0))
        expect(editor.string == "local", "committed text should be 'local', got '\(editor.string)'")
        expect(!TopAcrylicClipboardWindowManager.hasMarkedText(in: panel), "hasMarkedText should be false after commit")

        // Unmodified Right/Left switch cards while keeping focus in search field editor
        let right1 = makeKeyEvent(keyCode: 124, windowNumber: panel.windowNumber, characters: "")
        expect(manager.handleLocalKeyDown(right1) == nil, "Unmodified Right should be consumed")
        expect(manager.state.selectedIndex == 1, "selectedIndex should move 0 -> 1")
        let right2 = makeKeyEvent(keyCode: 124, windowNumber: panel.windowNumber, characters: "")
        expect(manager.handleLocalKeyDown(right2) == nil, "Unmodified Right should be consumed")
        expect(manager.state.selectedIndex == 2, "selectedIndex should move 1 -> 2")
        let left1 = makeKeyEvent(keyCode: 123, windowNumber: panel.windowNumber, characters: "")
        expect(manager.handleLocalKeyDown(left1) == nil, "Unmodified Left should be consumed")
        expect(manager.state.selectedIndex == 1, "selectedIndex should move 2 -> 1")
        expect(panel.firstResponder === editor, "search field editor should stay focused after arrow navigation")

        // Modified Left passes through to search box without switching cards
        let optLeft = makeKeyEvent(keyCode: 123, windowNumber: panel.windowNumber, modifierFlags: .option, characters: "")
        expect(manager.handleLocalKeyDown(optLeft) != nil, "Option+Left should pass through to search box")
        expect(manager.state.selectedIndex == 1, "Option+Left must not change selectedIndex")

        // Space while search text is non-empty passes through to type spaces
        let spaceEvent = makeKeyEvent(keyCode: 49, windowNumber: panel.windowNumber, characters: " ")
        expect(manager.handleLocalKeyDown(spaceEvent) != nil, "Space with non-empty search text should pass through")

        // Return pastes the card selected by arrow keys (fixture id=2) and closes
        let commitReturn = makeKeyEvent(keyCode: 36, windowNumber: panel.windowNumber, characters: "\r")
        expect(manager.handleLocalKeyDown(commitReturn) == nil, "Return after IME commit should be consumed")
        expect(closeCount == 1, "panel should close once on Return after IME commit (got \(closeCount))")
        expect(!panel.isVisible, "panel should be hidden after Return")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        expect(pastedEntries.count == 1 && pastedEntries[0].id == 2, "expected fixture id=2 to be pasted, got \(pastedEntries.map(\.id))")

        // Re-show and verify Esc closes when there is no marked text
        manager.onCloseCallback = { closeCount += 1 }
        closeCount = 0
        panel.orderFrontRegardless()
        let escEvent = makeKeyEvent(keyCode: 53, windowNumber: panel.windowNumber, characters: "\u{1B}")
        expect(manager.handleLocalKeyDown(escEvent) == nil, "Esc with no marked text should be consumed")
        expect(closeCount == 1, "Esc with no marked text should close panel once (got \(closeCount))")
        expect(!panel.isVisible, "panel should be hidden after Esc")

        print("PASS: TopAcrylicClipboardKeyHandlingTests (unit + AppKit auto-focus, arrows, and IME markedText)")
    }
}
