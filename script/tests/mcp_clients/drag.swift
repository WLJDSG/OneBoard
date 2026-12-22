// Only linked into the T11 client. Use the AppKit drag pasteboard, never the general clipboard.
import AppKit

private final class DragFixture: NSView, NSDraggingSource {
    var file: URL!
    var started = false
    var ended: NSDragOperation?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard !started, event.window === window else { return }
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(bounds, contents: NSImage(systemSymbolName: "doc", accessibilityDescription: ""))
        started = true
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false
    }
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        ended = operation
    }
}

func dragFixture(onto destination: AX, file: URL, staging: Bool = false) {
    guard pid(destination) == pidApp, let screen = NSScreen.screens.first,
          file.resolvingSymlinksInPath() == dir.appendingPathComponent("home-test/tmp/临时样本.txt"),
          current.isActive, NSEvent.pressedMouseButtons == 0 else { fail("drag prerequisites") }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let targetFrame = frame(destination)
    let drop: CGPoint
    let validZone: () -> Bool
    if staging {
        // Never use a fixed coordinate next to the AirDrop target.
        let elements = nodes(destination, 16)
        guard let zone = elements.first(where: { label($0).contains("拖入暂存") }),
              let share = elements.first(where: { label($0).contains("隔空投送") }),
              pid(zone) == pidApp, pid(share) == pidApp, center(zone).x + 80 < center(share).x
        else { fail("missing distinct staging zone") }
        drop = center(zone)
        validZone = { center(zone) == drop && center(share).x > drop.x + 80 }
    } else {
        drop = CGPoint(x: targetFrame.minX + 138, y: targetFrame.minY + 103)
        validZone = { true }
    }
    let start = CGPoint(x: targetFrame.minX - 80, y: drop.y)
    let panelFrame = NSRect(x: start.x - 35, y: screen.frame.maxY - start.y - 25, width: 70, height: 50)
    guard NSScreen.screens.contains(where: { $0.visibleFrame.contains(panelFrame) }) else {
        fail("no room for drag")
    }
    let panel = NSPanel(contentRect: panelFrame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    let view = DragFixture(frame: CGRect(origin: .zero, size: panelFrame.size))
    view.file = file
    panel.contentView = view
    panel.level = .floating
    panel.isReleasedWhenClosed = false
    panel.backgroundColor = .controlAccentColor
    panel.orderFrontRegardless()
    defer { panel.close() }

    func post(_ type: CGEventType, _ point: CGPoint) {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                                  mouseButton: .left) else { fail("drag input") }
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cghidEventTap)
    }
    func isTarget() -> Bool {
        guard let hit = hit(drop), pid(hit) == pidApp,
              let w = child(hit, "AXWindow"), CFEqual(w, destination) else { return false }
        return current.isActive && frame(w) == targetFrame && validZone()
    }
    func stopLoop() {
        app.stop(nil)
        if let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                        timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
            app.postEvent(wake, atStart: true)
        }
    }
    var held = false
    var completed = false
    func abort() {
        if held { post(.leftMouseUp, start) }
        held = false
        stopLoop()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        guard isTarget(), let hit = hit(start), pid(hit) == getpid(), NSEvent.pressedMouseButtons == 0
        else { abort(); return }
        post(.mouseMoved, start)
        post(.leftMouseDown, start)
        held = true
        for step in 1...22 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 + 0.03 * Double(step)) {
                guard held else { return }
                guard view.started, isTarget() else { abort(); return }
                let x = start.x + (drop.x - start.x) * Double(step) / 22
                post(.leftMouseDragged, CGPoint(x: x, y: drop.y))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            guard held, view.started, isTarget() else { abort(); return }
            post(.leftMouseUp, drop)
            held = false
            completed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { stopLoop() }
        }
    }
    app.run()
    guard view.started else { fail("drag source unavailable") }
    guard completed else { fail("drag destination changed") }
    guard let result = view.ended, result.contains(.copy) else { fail("file drop rejected") }
}
