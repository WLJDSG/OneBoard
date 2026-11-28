import AppKit

@MainActor
private final class ActivationRequests {
    enum Request {
        case key
        case responder(NSResponder?)
    }
    var values: [Request] = []
    var keyCount: Int { values.reduce(0) { count, request in
        if case .key = request { return count + 1 }
        return count
    } }
    var description: String { values.map { request in
        switch request {
        case .key: return "makeKey"
        case .responder(let target): return "makeFirstResponder(\(target.map { String(describing: type(of: $0)) } ?? "nil"))"
        }
    }.joined(separator: " -> ") }
}

// These real native hosts attach the production view hierarchy. Their key and
// responder methods record requests only: neither invokes AppKit activation.
@MainActor
private final class RecordingWindow: NSWindow {
    let requests = ActivationRequests()
    override func makeKey() { requests.values.append(.key) }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        requests.values.append(.responder(responder))
        return true
    }
}

@MainActor
private final class RecordingPanel: NSPanel {
    let requests = ActivationRequests()
    override func makeKey() { requests.values.append(.key) }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        requests.values.append(.responder(responder))
        return true
    }
}

private struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}

@main
struct FolderActivationChecks {
    @MainActor static func main() async {
        do { try await run() }
        catch {
            fputs("FAIL: \(error)\n", stderr)
            exit(1)
        }
    }

    @MainActor private static func run() async throws {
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
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("oneboard-folder-activation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for relative in ["enter-me/nested", "sibling"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(relative), withIntermediateDirectories: true)
        }
        var failures: [String] = []
        for host in ["NSWindow", "NSPanel"] {
            for pending in [false, true] {
                let rectangle = NSRect(x: -12000, y: -12000, width: 900, height: 560)
                let window: NSWindow
                let requests: ActivationRequests
                if host == "NSWindow" {
                    let native = RecordingWindow(contentRect: rectangle, styleMask: [.borderless], backing: .buffered, defer: true)
                    window = native; requests = native.requests
                } else {
                    let native = RecordingPanel(contentRect: rectangle, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
                    window = native; requests = native.requests
                }
                window.isReleasedWhenClosed = false
                do { try await runCase(window: window, requests: requests, root: root, appearingWhileLoading: pending) }
                catch { failures.append("\(host) \(pending ? "loading" : "loaded"): \(error)") }
                requests.values.removeAll()
                window.contentView = nil
                window.close()
            }
        }
        guard failures.isEmpty else { throw CheckFailure(description: failures.joined(separator: "\n")) }
        print("PASS: unshown NSWindow/NSPanel activation-request regression; no real activation, desktop events or persistent preference writes")
        print("LIMIT: controlled native hosts do not establish Finder remote-preview host activation")
    }

    @MainActor private static func runCase(window: NSWindow, requests: ActivationRequests, root: URL,
                                          appearingWhileLoading: Bool) async throws {
        let controller = FolderPreviewViewController()
        let surface = controller.view
        window.contentView = surface
        surface.frame = NSRect(x: 0, y: 0, width: 900, height: 560)
        defer { controller.viewDidDisappear() }
        func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
            guard condition() else { throw CheckFailure(description: message) }
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        guard let table = descendants(surface).compactMap({ $0 as? NSTableView }).first else {
            throw CheckFailure(description: "production table missing")
        }
        try check(surface.acceptsFirstResponder && surface.needsPanelToBecomeKey,
            "production surface must accept content focus in a panel host")
        func rows() -> [String] {
            (0..<table.numberOfRows).map { row in
                let column = table.tableColumns.first { $0.identifier.rawValue == "name" }
                return (controller.tableView(table, viewFor: column, row: row) as? NSTableCellView)?.textField?.stringValue ?? ""
            }
        }
        func settle(_ expected: [String]) async throws {
            for _ in 0..<100 {
                if rows() == expected { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw CheckFailure(description: "directory render did not settle: \(rows()), expected \(expected)")
        }
        func command(_ key: UInt16, _ character: String) throws {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: key)!
            try check(surface.performKeyEquivalent(with: event), "production surface rejected navigation command")
        }
        try await controller.preparePreviewOfFile(at: root)
        if !appearingWhileLoading { try await settle(["enter-me", "sibling"]) }
        requests.values.removeAll()
        controller.viewDidAppear()
        let appearanceRequests = requests.description
        try check(requests.values.count == 2 && requests.keyCount == 1,
            "appearance must request key once, then content responder; actual: \(appearanceRequests)")
        guard case .key = requests.values[0],
              case .responder(let responder) = requests.values[1], responder === surface else {
            throw CheckFailure(description: "appearance activation order/target is wrong: \(appearanceRequests)")
        }
        try check(!window.isVisible && !window.isKeyWindow,
            "recording host unexpectedly became visible or key")
        try await settle(["enter-me", "sibling"])
        try check(requests.keyCount == 1, "asynchronous initial render requested key again: \(requests.description)")

        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try command(125, "\u{F701}")
        try await settle(["nested"])
        try command(126, "\u{F700}")
        try await settle(["enter-me", "sibling"])
        try command(15, "r")
        try await settle(["enter-me", "sibling"])
        try check(requests.keyCount == 1,
            "internal navigation/reload render requested key again: \(requests.description)")

        // Start an actual asynchronous read, then disappear before yielding the
        // main actor to its completion. The production session cancels the read.
        try await controller.preparePreviewOfFile(at: root)
        controller.viewDidDisappear()
        let keyCountAtClose = requests.keyCount
        try await Task.sleep(for: .milliseconds(200))
        try check(requests.keyCount == keyCountAtClose,
            "a canceled read requested activation after disappearance")
        window.contentView = nil
        controller.viewDidAppear()
        try check(requests.keyCount == keyCountAtClose,
            "appearance without an attached host requested activation")
        try check(!window.isVisible && !window.isKeyWindow, "recording host changed desktop window state")
        print("PASS: \(window is NSPanel ? "NSPanel" : "NSWindow") \(appearingWhileLoading ? "loading" : "loaded") appearance: \(appearanceRequests); initial/navigation/reload renders do not request key; canceled read and detached appearance do not activate")
    }
}
