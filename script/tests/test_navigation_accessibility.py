"""Opt-in native AX regression for the actual shared navigation view.

Run with --live in an unlocked macOS graphical session with AX permission.
Only the temporary test process is inspected and pressed; OneBoard settings
and the system pasteboard are untouched.
"""
import argparse
import os
import pathlib
import subprocess
import tempfile

from swift_test_host import link_host

ROOT = pathlib.Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true")
    args = parser.parse_args()
    if not args.live:
        parser.error("Native window interactions require explicit --live")
    with tempfile.TemporaryDirectory(prefix="oneboard-navigation-ax-", dir=ROOT / ".build-work") as directory:
        directory = pathlib.Path(directory)
        source = directory / "fixture.swift"
        source.write_text('''import SwiftUI
import AppKit
import OneBoardDesignSystem
final class Selection: ObservableObject { @Published var selected = false }
struct ProbeView: View {
    @ObservedObject var selection: Selection
    var body: some View {
        VStack {
            WorkspaceNavigationItem(title: "JWT", icon: "checkmark.shield", selected: selection.selected) { selection.selected = true }
            WorkspaceNavigationItem(title: "JSON", icon: "curlybraces", selected: !selection.selected) { selection.selected = false }
        }.padding(20).frame(width: 360, height: 160)
    }
}
let application = NSApplication.shared
application.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 200, y: 250, width: 360, height: 160),
                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
window.title = "OneBoard navigation AX regression"
window.contentView = NSHostingView(rootView: ProbeView(selection: Selection()))
window.makeKeyAndOrderFront(nil)
application.activate(ignoringOtherApps: true)
print(ProcessInfo.processInfo.processIdentifier)
fflush(stdout)
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { application.terminate(nil) }
application.run()
''')
        fixture = link_host(directory, source, "NavigationFixture")
        driver = directory / "driver"
        subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", str(ROOT / "script/tests/navigation_accessibility.swift"),
                        "-o", str(driver)], check=True)
        env = dict(os.environ, HOME=str(directory), CFFIXED_USER_HOME=str(directory), TMPDIR=str(directory) + "/")
        process = subprocess.Popen([str(fixture)], stdout=subprocess.PIPE, text=True, env=env, cwd=directory)
        try:
            pid = process.stdout.readline().strip()
            if pid != str(process.pid):
                raise RuntimeError("Fixture process identity mismatch")
            subprocess.run([str(driver), pid, str(fixture)], check=True, timeout=10)
        finally:
            if process.poll() is None:
                process.terminate()
            process.wait(timeout=5)


if __name__ == "__main__":
    main()
