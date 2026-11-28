"""Opt-in native AX regression for the actual shared navigation view.

Run with --live in an unlocked macOS graphical session with AX permission.
Only the temporary test process is inspected and pressed; OneBoard settings
and the system pasteboard are untouched.
"""
import argparse
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]


def navigation_source():
    source = (ROOT / "OneBoard/Core/Theme/SettingsDesign.swift").read_text()
    start = source.index("struct WorkspaceNavigationItem: View {")
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        depth += (source[index] == "{") - (source[index] == "}")
        if depth == 0:
            return source[start:index + 1]
    raise ValueError("Unterminated navigation view")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true")
    args = parser.parse_args()
    if not args.live:
        parser.error("Native window interactions require explicit --live")
    with tempfile.TemporaryDirectory(prefix="oneboard-navigation-ax-") as directory:
        directory = pathlib.Path(directory)
        source = directory / "fixture.swift"
        source.write_text('''import SwiftUI
import AppKit
enum SettingsPalette { static let accent = Color.blue }
enum L10n { static func tr(_ value: String) -> String { value } }
enum InterfaceMotion { static let feedback = Animation.linear(duration: 0.1) }
''' + navigation_source() + '''
struct ProbeView: View {
    @State private var jwtSelected = false
    var body: some View {
        VStack {
            WorkspaceNavigationItem(title: "JWT", icon: "checkmark.shield", selected: jwtSelected) { jwtSelected = true }
            WorkspaceNavigationItem(title: "JSON", icon: "curlybraces", selected: !jwtSelected) { jwtSelected = false }
        }.padding(20).frame(width: 360, height: 160)
    }
}
let application = NSApplication.shared
application.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 200, y: 250, width: 360, height: 160),
                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
window.title = "OneBoard navigation AX regression"
window.contentView = NSHostingView(rootView: ProbeView())
window.makeKeyAndOrderFront(nil)
application.activate(ignoringOtherApps: true)
print(ProcessInfo.processInfo.processIdentifier)
fflush(stdout)
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { application.terminate(nil) }
application.run()
''')
        fixture = directory / "fixture"
        driver = directory / "driver"
        subprocess.run(["xcrun", "swiftc", str(source), "-o", str(fixture)], check=True)
        subprocess.run(["xcrun", "swiftc", str(ROOT / "script/tests/navigation_accessibility.swift"),
                        "-o", str(driver)], check=True)
        process = subprocess.Popen([str(fixture)], stdout=subprocess.PIPE, text=True)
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
