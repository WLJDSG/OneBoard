#!/usr/bin/env python3
"""Measure UI responsiveness while the production preview path captures real window images."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parent.parent
folder = root / 'OneBoard/Modules/MenuBarOrganizer'
source = '\n'.join((folder / name).read_text() for name in ['MenuBarOrganizerModels.swift', 'ThawWindowCapture.swift', 'OrganizerItemCatalog.swift', 'OrganizerImageCapture.swift', 'MenuBarOrganizerSystem.swift'])
source += r'''
enum L10n { static func tr(_ value: String) -> String { value } }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: CGRect(x: 500, y: 500, width: 80, height: 30), styleMask: .borderless, backing: .buffered, defer: false)
window.isReleasedWhenClosed = false
window.contentView = NSTextField(labelWithString: "A B C D")
window.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
    Task { @MainActor in
        defer { window.orderOut(nil); app.terminate(nil) }
        guard CGPreflightScreenCaptureAccess(), let frame = OrganizerItemCatalog.currentFrame(CGWindowID(window.windowNumber)) else {
            print("ENVIRONMENT: capture unavailable"); return
        }
        let item = OrganizedMenuItem(id: CGWindowID(window.windowNumber), pid: getpid(), bundleID: "fixture", title: "Capture", applicationName: "Fixture", frame: frame)
        var last = Date()
        var longest: TimeInterval = 0
        let heartbeat = Timer(timeInterval: 0.005, repeats: true) { _ in
            let now = Date(); longest = max(longest, now.timeIntervalSince(last)); last = now
        }
        RunLoop.main.add(heartbeat, forMode: .common)
        defer { heartbeat.invalidate() }
        do {
            // 同一真实图像重复采集，放大逐项同步捕获造成的主线程停顿。
            let start = Date()
            let images = try await OrganizerImageCapture.images(for: Array(repeating: item, count: 30))
            longest = max(longest, Date().timeIntervalSince(last))
            print("CAPTURE total_ms", Int(Date().timeIntervalSince(start) * 1000), "main_gap_ms", Int(longest * 1000), "images", images.count)
            guard longest < 0.05 && images[item.id] != nil else { print("CAPTURE FAILED"); return }
            for screen in NSScreen.screens {
                let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID
                let display = CGDisplayBounds(id)
                let barFrame = CGRect(x: display.minX, y: display.minY, width: 30, height: 30)
                guard let bar = try await OrganizerImageCapture.menuBarBackground(near: barFrame, items: []),
                      let pixels = bar.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    print("CAPTURE FAILED: missing menu bar"); return
                }
                let expected = Int(bar.frame.width * screen.backingScaleFactor)
                print("MENU BAR PIXELS", id, pixels.width, "expected", expected)
                guard pixels.width == expected else { print("CAPTURE FAILED: low resolution preview"); return }
            }
            print("CAPTURE COMPLETE")
        } catch { print("ERROR", error) }
    }
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix='oneboard-capture-') as directory:
    script = Path(directory) / 'main.swift'
    script.write_text(source)
    result = subprocess.run(['swift', str(script)], text=True, capture_output=True, timeout=60)
    print(result.stdout, end='')
    print(result.stderr, end='')
    raise SystemExit(0 if result.returncode == 0 and 'CAPTURE COMPLETE' in result.stdout else 1)
