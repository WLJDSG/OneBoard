#!/usr/bin/env python3
"""Compare the production preview path with real, independently capturable offscreen windows."""
from pathlib import Path
import argparse
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser()
parser.add_argument('--baseline-directory', type=Path)
args = parser.parse_args()
folder = args.baseline_directory or root / 'OneBoard/Modules/MenuBarOrganizer'
source = (root / 'OneBoard/Modules/MenuBarOrganizer/ThawWindowCapture.swift').read_text()
source += '\n' + '\n'.join((folder / name).read_text() for name in [
    'MenuBarOrganizerModels.swift', 'OrganizerItemCatalog.swift', 'OrganizerImageCapture.swift'])
source += r'''
enum L10n { static func tr(_ text: String) -> String { text } }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    defer { app.terminate(nil) }
    guard CGPreflightScreenCaptureAccess() else { print("ENVIRONMENT: screen capture permission missing"); return }
    let screens = NSScreen.screens.map { screen -> CGRect in
        CGDisplayBounds(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID)
    }
    let items = OrganizerItemCatalog.items(excluding: []).filter { item in
        !item.isProtected && !screens.contains(where: { $0.contains(item.frame) })
    }
    var expected: [OrganizedMenuItem] = []
    for item in items {
        guard ThawWindowCapture.getWindowBounds(for: item.id) == item.frame,
              let pixels = ThawWindowCapture.captureWindowsImage(windowIDs: [item.id], screenBounds: item.frame),
              OrganizerImageCapture.previewImage(pixels, size: item.frame.size) != nil else { continue }
        expected.append(item)
    }
    guard !expected.isEmpty else { print("ENVIRONMENT: no capturable hidden icons; verdict unavailable"); return }
    do {
        let images = try await OrganizerImageCapture.images(for: expected)
        var failures = 0
        for item in expected {
            let geometry = OrganizerItemCatalog.currentFrame(item.id) == item.frame
            let image = images[item.id]
            print("HIDDEN", item.id, item.title, "geometry", geometry, "image", image?.size as Any)
            if !geometry || image == nil { failures += 1 }
        }
        print(failures == 0 ? "HIDDEN CAPTURE PASS" : "HIDDEN CAPTURE FAIL", expected.count, "items", failures, "failures")
    } catch { print("HIDDEN CAPTURE FAIL", error) }
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix='oneboard-hidden-capture-') as directory:
    script = Path(directory) / 'main.swift'
    script.write_text(source)
    result = subprocess.run(['swift', str(script)], text=True, capture_output=True, timeout=90)
    print(result.stdout, end='')
    print(result.stderr, end='')
    raise SystemExit(0 if result.returncode == 0 and 'HIDDEN CAPTURE PASS' in result.stdout else 1)
