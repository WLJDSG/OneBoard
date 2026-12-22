// Compiled into the standalone T11 driver. Uses the same fixed-target AX guard as the other cases.
import AppKit

private func waitForButton(_ name: String) -> AX {
    for _ in 0..<30 {
        let bars = windows().filter { size($0) == CGSize(width: 420, height: 104) }
        if bars.count == 1, let b = nodes(bars[0], 15).first(where: {
            role($0) == "AXButton" && str($0, "AXHelp") == name && flag($0, "AXEnabled")
        }) {
            guard let target = hit(center(b)), pid(target) == pidApp, pid(b) == pidApp else {
                fail("recording control owner")
            }
            return b
        }
        nap(0.1)
    }
    fail("recording control unavailable")
}

private func pressButton(_ name: String) {
    guard current.isActive, action(waitForButton(name)) else { fail("recording control") }
    nap(0.33)
}

private func sourceRect() -> CGRect {
    guard NSScreen.screens.count == 1,
          let screen = NSScreen.screens.first, screen.frame.origin == .zero,
          
          let num = try? String(contentsOf: dir.appendingPathComponent("source-window"), encoding: .utf8),
          let sourceID = CGWindowID(num)
    else { fail("recording source") }
    let region = CGRect(x: floor(screen.frame.midX) - 250, y: floor(screen.frame.midY) - 190,
                        width: 500, height: 300)
    // A foreground change or another window over the sample must abort before recording.
    guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
        as? [[String: Any]] else { fail("recording window list") }
    for w in windows {
        guard let id = w[kCGWindowNumber as String] as? UInt32,
              let owner = w[kCGWindowOwnerPID as String] as? Int32,
              let fields = w[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: fields)
        else { fail("recording window geometry") }
        if id == sourceID && owner == pidApp && rect == screen.frame && rect.contains(region) { return region }
        if owner != pidApp && rect.intersects(region) {
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.floatValue ?? -1
            let system = NSRunningApplication(processIdentifier: owner)?.bundleURL?.path
                .hasPrefix("/System/Library/") ?? false
            let kind = rect.contains(region) ? "full" : (rect.width < 80 && rect.height < 80 ? "small" : "partial")
            fail("recording source covered \(system) \(layer) \(alpha) \(kind)")
        }
    }
    fail("recording source unavailable")
}

private func dragRegion() {
    let region = sourceRect()
    let start = region.origin
    let end = CGPoint(x: region.maxX, y: region.maxY)
    guard let screen = NSScreen.screens.first, windows().contains(where: { size($0) == screen.frame.size }),
          NSEvent.pressedMouseButtons == 0 else { fail("recording selector") }
    func send(_ type: CGEventType, at point: CGPoint) {
        guard let target = hit(point), pid(target) == pidApp, current.isActive,
              let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: .left)
        else {
            // If focus changed during the drag, release only in our isolated application.
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: start,
                    mouseButton: .left)?.postToPid(pidApp)
            fail("recording selector changed")
        }
        event.post(tap: .cghidEventTap)
        nap(0.02)
    }
    send(.mouseMoved, at: start)
    nap(0.2)
    send(.leftMouseDown, at: start)
    for n in 1...25 {
        send(.leftMouseDragged, at: CGPoint(x: start.x + CGFloat(20 * n), y: start.y + CGFloat(12 * n)))
    }
    // Let the selector consume the final drag even when AppKit coalesces mouse events.
    nap(0.12)
    send(.leftMouseDragged, at: end)
    nap(0.12)
    send(.leftMouseUp, at: end)
    nap(0.5)
}

func recordInteraction(_ step: String) {
    if !current.isActive { activateIsolatedHost() }
    guard current.isActive else { fail("recording fixture not active") }
    switch step {
    case "select":
        dragRegion()
        let point = center(waitForButton("系统音频"))
        guard let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                  mouseCursorPosition: point, mouseButton: .left)
        else { fail("recording control") }
        event.post(tap: .cghidEventTap)
        nap(0.18)
        // A new plugin process starts with system audio on, microphone and key overlay off.
        pressButton("系统音频")
        let region = sourceRect()
        let bars = windows().filter { size($0) == CGSize(width: 420, height: 104) }
        guard bars.count == 1, abs(frame(bars[0]).midX - region.midX) <= 1,
              abs(frame(bars[0]).minY - region.maxY - 8) <= 1 else { fail("selection position") }
        guard windows().contains(where: { window in
            nodes(window, 15).contains { element in
                ["AXValue", "AXTitle", "AXDescription"].contains { str(element, $0) == "500 × 300" }
            }
        }) else { fail("selection dimensions") }
        pressButton("开始录制")
        _ = waitForButton("暂停录制")
    case "pause":
        _ = sourceRect()
        pressButton("暂停录制")
        _ = waitForButton("继续录制")
    case "resume":
        _ = sourceRect()
        pressButton("继续录制")
        _ = waitForButton("暂停录制")
    default: fail("unknown recording step")
    }
    print("PASS recording " + step)
}
