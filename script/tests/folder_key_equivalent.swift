import AppKit

// Simulate the host's fallback only after AppKit has offered the real content
// hierarchy the command equivalent. No events are posted to the desktop.
@MainActor
private final class HostKeyEquivalentWindow: NSWindow {
    var previewConsumed = 0
    var hostFallback: [UInt16] = []

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) {
            previewConsumed += 1
            return true
        }
        hostFallback.append(event.keyCode)
        return true
    }
}

private struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}

@main
struct FolderKeyEquivalentChecks {
    @MainActor static func main() async {
        do { try await run() }
        catch {
            fputs("FAIL: \(error)\n", stderr)
            exit(1)
        }
    }

    @MainActor private static func run() async throws {
        // The controller reads .standard preferences. An in-memory argument
        // domain isolates those reads without changing any persistent domain.
        let defaults = UserDefaults.standard
        let previousArguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain([
            "folderPreview.viewMode": "list",
            "folderPreview.showHidden": false,
            "folderPreview.sort": "name",
            "folderPreview.ascending": true,
        ], forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previousArguments, forName: UserDefaults.argumentDomain) }

        _ = NSApplication.shared
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("oneboard-key-equivalent-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let roots = ["A", "B"].map { base.appendingPathComponent($0) }
        for root in roots {
            for relative in ["enter-me/nested", "sibling"] {
                try FileManager.default.createDirectory(at: root.appendingPathComponent(relative), withIntermediateDirectories: true)
            }
        }

        let controller = FolderPreviewViewController()
        let surface = controller.view
        let window = HostKeyEquivalentWindow(contentRect: NSRect(x: -12000, y: -12000, width: 900, height: 560),
            styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = surface
        surface.frame = NSRect(x: 0, y: 0, width: 900, height: 560)
        defer {
            controller.viewDidDisappear()
            window.contentView = nil
            window.close()
        }

        func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
            guard condition() else { throw CheckFailure(description: message) }
        }
        let preferences = FolderPreviewPreferences(defaults: defaults)
        try check(preferences.mode == .list && !preferences.showHidden && preferences.sort == .name && preferences.ascending,
            "in-memory test preferences must override the controller's standard-domain reads")
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        guard let table = descendants(surface).compactMap({ $0 as? NSTableView }).first,
              let back = descendants(surface).compactMap({ $0 as? NSButton })
                .first(where: { $0.action == NSSelectorFromString("goBack") }) else {
            throw CheckFailure(description: "native folder table/back button missing")
        }
        func trail() -> [String] {
            descendants(surface).compactMap { view in
                guard let path = view.toolTip, path.hasPrefix(base.path + "/"),
                      view is NSTextField || view is NSButton else { return nil }
                return URL(fileURLWithPath: path).lastPathComponent
            }
        }
        func rows() -> [String] {
            (0..<table.numberOfRows).map { row in
                let column = table.tableColumns.first { $0.identifier.rawValue == "name" }
                return (controller.tableView(table, viewFor: column, row: row) as? NSTableCellView)?.textField?.stringValue ?? ""
            }
        }
        func settle(_ expectedTrail: [String], _ expectedRows: [String]) async throws {
            for _ in 0..<100 {
                if trail() == expectedTrail, rows() == expectedRows { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw CheckFailure(description: "navigation did not settle: trail=\(trail()), rows=\(rows()), expected=\(expectedTrail)/\(expectedRows)")
        }
        func focusDescendant() throws {
            try check(table.isDescendant(of: surface), "table must be a real descendant of the preview surface")
            try check(window.makeFirstResponder(table) && window.firstResponder === table,
                "command preprocessing must start with descendant table focus")
            try check(!window.isVisible, "the AppKit regression window must remain unshown")
        }
        func event(_ key: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key)!
        }
        func dispatch(_ key: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags) throws {
            try focusDescendant()
            try check(window.performKeyEquivalent(with: event(key, characters, modifiers)), "host command pipeline did not handle event")
        }

        for root in roots {
            try await controller.preparePreviewOfFile(at: root)
            try await settle([root.lastPathComponent], ["enter-me", "sibling"])
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            try check(table.selectedRow == 0 && !back.isEnabled, "initial root selection/back state is wrong")

            let consumedBefore = window.previewConsumed
            let fallbackBefore = window.hostFallback.count
            try dispatch(125, "\u{F701}", .command)
            if window.hostFallback.count != fallbackBefore {
                throw CheckFailure(description: "CmdDown escaped preview command preprocessing to host fallback; focused=NSTableView, trail=\(trail()), backEnabled=\(back.isEnabled)")
            }
            try await settle([root.lastPathComponent, "enter-me"], ["nested"])
            try check(window.previewConsumed == consumedBefore + 1 && back.isEnabled && table.selectedRow == 0,
                "one CmdDown must be consumed once and enter exactly one folder in the same session")

            try dispatch(126, "\u{F700}", .command)
            try await settle([root.lastPathComponent], ["enter-me", "sibling"])
            try check(window.previewConsumed == consumedBefore + 2 && window.hostFallback.count == fallbackBefore,
                "CmdUp must be consumed once by the preview")
            try check(table.selectedRow == 0 && !back.isEnabled,
                "CmdUp must restore the root selection and disable Back")

            try dispatch(15, "r", .command)
            try await settle([root.lastPathComponent], ["enter-me", "sibling"])
            try check(window.previewConsumed == consumedBefore + 3 && window.hostFallback.count == fallbackBefore && table.selectedRow == 0,
                "CmdR must be consumed once and preserve selection")
            print("PASS: \(root.lastPathComponent) descendant-focused CmdDown/CmdUp/CmdR preprocessing, one-level history and selection restoration")
        }

        let passthrough: [(UInt16, String, NSEvent.ModifierFlags)] = [
            (35, "p", .command), (49, " ", []), (53, "\u{1B}", []),
            (125, "\u{F701}", [.command, .shift]),
            (125, "\u{F701}", [.command, .option]),
            (125, "\u{F701}", [.command, .control]),
            (126, "\u{F700}", [.command, .shift]),
            (15, "r", [.command, .option]),
        ]
        for (key, characters, modifiers) in passthrough {
            let consumedBefore = window.previewConsumed
            let fallbackBefore = window.hostFallback.count
            try dispatch(key, characters, modifiers)
            try check(window.previewConsumed == consumedBefore && window.hostFallback.count == fallbackBefore + 1,
                "unrelated key \(key)/\(modifiers.rawValue) must pass through to the host")
            try check(trail() == ["B"] && rows() == ["enter-me", "sibling"] && table.selectedRow == 0 && !back.isEnabled,
                "passthrough event changed the preview session")
        }
        try check(!window.isVisible, "test unexpectedly displayed a native window")
        print("PASS: unknown Command, Space, Escape and extra-modifier combinations pass through without navigation")
        print("PASS: offscreen native command-equivalent regression; no desktop events or persistent preference writes")
    }
}
