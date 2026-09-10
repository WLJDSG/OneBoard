#!/usr/bin/env python3
"""Exercise production pointer sessions with real macOS events; requires an AX-enabled desktop."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
folder = root / 'OneBoard/Modules/MenuBarOrganizer'
source = '\n'.join((folder / name).read_text() for name in ['MenuBarOrganizerModels.swift', 'ThawWindowCapture.swift', 'OrganizerItemCatalog.swift', 'OrganizerImageCapture.swift', 'MenuBarOrganizerSystem.swift'])
source = source.replace('CGWindowListCopyWindowInfo(', 'PointerProbe.windows(')
source = source.replace('CGDisplayHideCursor(', 'PointerProbe.hide(')
# 在真实 mouseUp 回执边界注入取消，复现异步恢复前取消导致重复松开的竞态。
source = source.replace('receipt.complete(nil)', 'if type == .leftMouseUp { PointerProbe.onRelease?() }; receipt.complete(nil)')
source += r'''
@MainActor enum PointerProbe {
    static var onRelease: (() -> Void)?
    static var hides = 0
    static var windowQueries = 0
    static func windows(_ options: CGWindowListOption, _ id: CGWindowID) -> CFArray? {
        windowQueries += 1
        return CGWindowListCopyWindowInfo(options, id)
    }
    static func hide(_ display: CGDirectDisplayID) -> CGError {
        hides += 1
        return CGDisplayHideCursor(display)
    }
}
@MainActor final class PointerFixture: NSView {
    var releases = 0
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { releases += 1 }
}
enum L10n { static func tr(_ value: String) -> String { value } }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    var failures = 0
    func check(_ passed: Bool, _ label: String) {
        print(passed ? "PASS" : "FAIL", label)
        if !passed { failures += 1 }
    }
    guard AXIsProcessTrusted() else { print("ENVIRONMENT: Accessibility unavailable"); exit(2) }
    let original = CGEvent(source: nil)!.location
    defer { CGWarpMouseCursorPosition(original); app.terminate(nil) }
    do {
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var stoleFocus = false
        try await MenuBarOrganizerSystem.withHiddenPointer {
            stoleFocus = NSWorkspace.shared.frontmostApplication?.processIdentifier != foreground
        }
        check(!stoleFocus, "background operation preserves foreground application")

        let displayBounds = NSScreen.screens.compactMap { screen -> CGRect? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            return CGDisplayBounds(id)
        }.first(where: { $0.contains(original) }) ?? CGDisplayBounds(CGMainDisplayID())
        let target = CGPoint(x: max(displayBounds.minX + 2, min(displayBounds.maxX - 2, original.x + (original.x > displayBounds.midX ? -40 : 40))),
                             y: max(displayBounds.minY + 2, min(displayBounds.maxY - 2, original.y + (original.y > displayBounds.midY ? -20 : 20))))
        var inputArrived = false
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { _ in inputArrived = true }
        do {
            try await MenuBarOrganizerSystem.withHiddenPointer {
                let event = CGEvent(mouseEventSource: CGEventSource(stateID: .privateState), mouseType: .mouseMoved,
                                    mouseCursorPosition: target, mouseButton: .left)!
                event.post(tap: .cgSessionEventTap)
                try await Task.sleep(for: .milliseconds(150))
            }
        } catch is CancellationError {}
        if let monitor { NSEvent.removeMonitor(monitor) }
        let actual = CGEvent(source: nil)!.location
        print("POINTER target",target,"actual",actual,"delivered",inputArrived)
        check(inputArrived && hypot(actual.x - target.x, actual.y - target.y) < 2,
              "new pointer movement is delivered and never warped to stale origin")
        CGWarpMouseCursorPosition(original)

        var active = 0
        var maximum = 0
        let first = Task { @MainActor in
            try await MenuBarOrganizerSystem.withHiddenPointer {
                active += 1; maximum = max(maximum, active)
                defer { active -= 1 }
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        let second = Task { @MainActor in
            try await MenuBarOrganizerSystem.withHiddenPointer {
                active += 1; maximum = max(maximum, active)
                defer { active -= 1 }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await first.value
        try await second.value
        check(maximum == 1, "unrelated async operations never share a cursor session")
        check(!MenuBarOrganizerSystem.isSynthesizingPointer, "session ownership released")

        try await MenuBarOrganizerSystem.withHiddenPointer {
            try await MenuBarOrganizerSystem.withHiddenPointer {
                check(MenuBarOrganizerSystem.isSynthesizingPointer, "nested move and click retain session")
            }
            check(MenuBarOrganizerSystem.isSynthesizingPointer, "nested cleanup preserves outer session")
        }
        let left = NSWindow(contentRect: CGRect(x: 400, y: 500, width: 24, height: 24), styleMask: .borderless, backing: .buffered, defer: false)
        let right = NSWindow(contentRect: CGRect(x: 600, y: 500, width: 24, height: 24), styleMask: .borderless, backing: .buffered, defer: false)
        let fixture = PointerFixture()
        right.contentView = fixture
        for window in [left, right] { window.isReleasedWhenClosed = false; window.orderFrontRegardless() }
        defer { left.orderOut(nil); right.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(100))
        let frame = OrganizerItemCatalog.currentFrame(CGWindowID(right.windowNumber))!
        let item = OrganizedMenuItem(id: CGWindowID(right.windowNumber), pid: getpid(), bundleID: "fixture", title: "No-op", applicationName: "Fixture", frame: frame)
        PointerProbe.windowQueries = 0
        _ = OrganizerItemCatalog.items(excluding: [])
        print("ITEM enumeration queries", PointerProbe.windowQueries)
        let snapshot = OrganizerItemCatalog.windows()
        PointerProbe.windowQueries = 0
        _ = OrganizerItemCatalog.items(excluding: [], in: snapshot)
        check(PointerProbe.windowQueries == 0, "snapshot refresh does not enumerate desktop again")
        let hides = PointerProbe.hides
        let started = Date()
        try await MenuBarOrganizerSystem.move(item, beside: CGWindowID(left.windowNumber), hidden: false)
        let elapsed = Date().timeIntervalSince(started)
        check(PointerProbe.hides == hides && elapsed < 0.05, "already-positioned item skips cursor control and idle delay")
        print("NO-OP milliseconds", Int(elapsed * 1000))

        let click = Task { @MainActor in try await MenuBarOrganizerSystem.click(item, right: false) }
        PointerProbe.onRelease = { click.cancel() }
        do { try await click.value } catch is CancellationError {}
        PointerProbe.onRelease = nil
        try await Task.sleep(for: .milliseconds(150))
        check(fixture.releases == 1, "cancellation after mouseUp receipt never releases twice")
        print("CANCEL release count", fixture.releases)

        let cancelled = Task { @MainActor in
            try await MenuBarOrganizerSystem.withHiddenPointer { try await Task.sleep(for: .seconds(2)) }
        }
        try await Task.sleep(for: .milliseconds(20))
        cancelled.cancel()
        do { try await cancelled.value; check(false, "cancelled session throws") }
        catch is CancellationError { check(true, "cancelled session throws") }
        check(!MenuBarOrganizerSystem.isSynthesizingPointer, "cancelled session releases cursor and ownership")
        print(failures == 0 ? "POINTER COMPLETE" : "POINTER FAILED: \(failures)")
    } catch { print("ERROR", error) }
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix='oneboard-pointer-') as directory:
    script = Path(directory) / 'main.swift'
    script.write_text(source)
    result = subprocess.run(['swift', str(script)], text=True, capture_output=True, timeout=60)
    print(result.stdout, end='')
    print(result.stderr, end='')
    raise SystemExit(0 if result.returncode == 0 and 'POINTER COMPLETE' in result.stdout else 1)
