#!/usr/bin/env python3
"""Exercise the production confirmation window without changing display spacing."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parent.parent
file = root / 'OneBoard/Modules/MenuBarOrganizer/Engine/Thaw/Settings/Models/DisplaySettingsManager+Live.swift'
source = file.read_text().split('@MainActor\nfinal class SpacingRelaunchConfirmation:', 1)[1]
source = '''import Cocoa
@MainActor enum EmbeddedHost { static let runtime: Bool? = true }
@MainActor final class SpacingRelaunchConfirmation:''' + source
source += '''
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
var calls = [(Bool, Bool)]()
let confirmation = SpacingRelaunchConfirmation { calls.append(($0, $1)) }
confirmation.show()
@MainActor func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
let alertWindow = app.windows.first { $0.isVisible }!
precondition(app.modalWindow == nil, "Confirmation must not enter an app-modal loop")
let views = descendants(alertWindow.contentView!)
precondition(views.compactMap { ($0 as? NSTextField)?.stringValue }.joined().contains("OneBoard"))
DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
    Task { @MainActor in
        // Screenshot setup awaits asynchronous capture before making a new window key.
        try? await Task.sleep(for: .milliseconds(20))
        let capture = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 200, height: 100), styleMask: .titled, backing: .buffered, defer: false)
        capture.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(100))
        precondition(capture.isKeyWindow, "A capture window must remain interactive")
        capture.orderOut(nil)
        let cancel = views.compactMap { $0 as? NSButton }.first { $0.action == Selector(("cancelChange")) }!
        cancel.performClick(nil)
        precondition(calls.count == 1 && !calls[0].0 && !calls[0].1)
        cancel.performClick(nil)
        precondition(calls.count == 1, "Completion must fire once")
        let second = SpacingRelaunchConfirmation { calls.append(($0, $1)) }
        second.show()
        let buttons = descendants(app.windows.first { $0.isVisible }!.contentView!).compactMap { $0 as? NSButton }
        buttons.first { $0.action == Selector(("applyChange")) }!.performClick(nil)
        precondition(calls.count == 2 && calls[1].0)
        print("CONFIRMATION PASS: OneBoard branding, nonmodal capture window, cancel/apply, single completion")
        app.terminate(nil)
    }
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix='oneboard-confirmation-') as folder:
    path = Path(folder)
    (path / 'main.swift').write_text(source)
    subprocess.run(['swiftc', '-swift-version', '6', str(path / 'main.swift'), '-o', str(path / 'check')], check=True)
    subprocess.run([str(path / 'check')], check=True, timeout=20)
