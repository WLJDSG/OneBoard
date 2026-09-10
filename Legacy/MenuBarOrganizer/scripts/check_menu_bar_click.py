#!/usr/bin/env python3
"""Verify real NSMenu opening and single delivery for non-hosted application windows."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
source = '\n'.join((root / 'OneBoard/Modules/MenuBarOrganizer' / name).read_text()
                   for name in ['MenuBarOrganizerModels.swift', 'ThawWindowCapture.swift', 'OrganizerItemCatalog.swift', 'OrganizerImageCapture.swift', 'MenuBarOrganizerSystem.swift'])
source += r'''
enum L10n { static func tr(_ value: String) -> String { value } }
@MainActor final class Fixture: NSView, NSMenuDelegate {
    var opened = 0
    var ups = 0
    var downs = 0
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { downs += 1 }
    override func rightMouseDown(with event: NSEvent) { downs += 1 }
    override func mouseUp(with event: NSEvent) { showMenu() }
    override func rightMouseUp(with event: NSEvent) { showMenu() }
    func showMenu() {
        ups += 1
        let menu = NSMenu(title: "Fixture Menu")
        menu.addItem(withTitle: "Test item", action: nil, keyEquivalent: "")
        menu.delegate = self
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { menu.cancelTracking() }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: 0), in: self)
    }
    func menuWillOpen(_ menu: NSMenu) { opened += 1; print("MENU OPEN", opened) }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: CGRect(x: 600, y: 600, width: 40, height: 24), styleMask: .borderless, backing: .buffered, defer: false)
window.isReleasedWhenClosed = false
window.level = .statusBar
window.backgroundColor = .blue
let fixture = MainActor.assumeIsolated { Fixture() }
window.contentView = fixture
window.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
    Task { @MainActor in
        defer { window.orderOut(nil); app.terminate(nil) }
        do {
            let id = CGWindowID(window.windowNumber)
            guard let frame = OrganizerItemCatalog.currentFrame(id) else { print("MISSING WINDOW"); return }
            let item = OrganizedMenuItem(id: id, pid: getpid(), bundleID: "fixture", title: "Menu", applicationName: "Fixture", frame: frame)
            for right in [false, true] {
                // 菜单打开后的输入可以取消光标会话；以实际收到的 down/up 与菜单次数判定。
                do { try await MenuBarOrganizerSystem.click(item, right: right) }
                catch is CancellationError { print("CLICK SESSION INTERRUPTED", right ? "right" : "left") }
                try await Task.sleep(for: .milliseconds(500))
            }
            guard fixture.opened == 2, fixture.ups == 2, fixture.downs == 2 else {
                print("CLICK FAIL", fixture.opened, fixture.ups, fixture.downs)
                return
            }
            print("CLICK COMPLETE: left and right menus opened exactly once")
        } catch { print("ERROR", error) }
    }
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix='oneboard-menu-click-') as directory:
    script = Path(directory) / 'main.swift'
    script.write_text(source)
    result = subprocess.run(['swift', str(script)], text=True, capture_output=True, timeout=60)
    print(result.stdout, end='')
    print(result.stderr, end='')
    raise SystemExit(0 if result.returncode == 0 and 'CLICK COMPLETE' in result.stdout else 1)
