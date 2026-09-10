#!/usr/bin/env python3
"""在独立 AppKit 入口测试生产菜单栏事件代码；只移动两个临时测试图标。"""
from pathlib import Path
import subprocess
import os
import tempfile

root = Path(__file__).resolve().parent.parent
sources = root / "OneBoard/Modules/MenuBarOrganizer"
# 使用实际生产源码，避免测试复制一份不同的事件实现。
source = "\n".join((sources / name).read_text() for name in [
    "MenuBarOrganizerModels.swift", "OrganizerItemCatalog.swift", "OrganizerImageCapture.swift", "MenuBarOrganizerSystem.swift"
])
if os.environ.get("ONEBOARD_MENU_BASELINE") == "1":
    source = (sources / "MenuBarOrganizerModels.swift").read_text() + "\n" + subprocess.check_output(
        ["git", "show", "HEAD:OneBoard/Modules/MenuBarOrganizer/MenuBarOrganizerSystem.swift"], cwd=root, text=True)

source += r'''
enum L10n { static func tr(_ value: String) -> String { value } }
@MainActor final class Receiver: NSObject {
    var left = 0
    var right = 0
    @objc func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { right += 1 } else { left += 1 }
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let divider = NSStatusBar.system.statusItem(withLength: 18)
let fixture = NSStatusBar.system.statusItem(withLength: 24)
let anchor = NSStatusBar.system.statusItem(withLength: 24)
// 与正式入口一样按唯一名称定位 macOS 托管状态项。
let fixturePrefix = "OneBoard.Test." + UUID().uuidString
for (item, suffix) in [(divider, "Divider"), (fixture, "Fixture"), (anchor, "Anchor")] {
    item.autosaveName = fixturePrefix + suffix
}
anchor.button?.title = "A"
let receiver = MainActor.assumeIsolated { Receiver() }
divider.button?.title = "│"
fixture.button?.title = "T"
fixture.button?.target = receiver
fixture.button?.action = #selector(Receiver.clicked)
fixture.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
    Task { @MainActor in
        defer {
            divider.length = 18
            NSStatusBar.system.removeStatusItem(fixture)
            NSStatusBar.system.removeStatusItem(divider)
            NSStatusBar.system.removeStatusItem(anchor)
            app.terminate(nil)
        }
        guard let boundaryID = OrganizerItemCatalog.statusWindowID(divider),
              let fixtureID = OrganizerItemCatalog.statusWindowID(fixture), boundaryID != fixtureID,
              let item = OrganizerItemCatalog.items(excluding: []).first(where: { $0.id == fixtureID }) else {
            print("SMOKE FAIL: fixture windows unavailable")
            return
        }
        do {
            if ProcessInfo.processInfo.environment["ONEBOARD_MENU_CLICK_ONLY"] == "1" {
                guard let visibleAnchor = OrganizerItemCatalog.items(excluding: [item.id]).last(where: { $0.frame.minX > 0 && abs($0.frame.height - item.frame.height) < 1 }) else { return }
                try await MenuBarOrganizerSystem.move(item, beside: visibleAnchor.id, hidden: true, force: true)
                print("SMOKE fixture", OrganizerItemCatalog.currentFrame(item.id) as Any)
                let cursor = CGEvent(source: nil)!.location
                try await MenuBarOrganizerSystem.click(item, right: false)
                try await Task.sleep(for: .milliseconds(300))
                try await MenuBarOrganizerSystem.click(item, right: true)
                try await Task.sleep(for: .milliseconds(300))
                let after = CGEvent(source: nil)!.location
                guard receiver.left == 1, receiver.right == 1,
                      hypot(cursor.x - after.x, cursor.y - after.y) < 1 else {
                    print("SMOKE FAIL: clicks/cursor", receiver.left, receiver.right, cursor, after)
                    return
                }
                print("SMOKE clicks and cursor restoration PASS")
                print("SMOKE COMPLETE")
                return
            }
            guard let anchorID = OrganizerItemCatalog.statusWindowID(anchor),
                  let dividerInfo = OrganizerItemCatalog.items(excluding: []).first(where: { $0.id == boundaryID }) else {
                print("SMOKE FAIL: anchor unavailable")
                return
            }
            try await MenuBarOrganizerSystem.move(dividerInfo, beside: anchorID, hidden: true, force: true)
            print("SMOKE entry boundary PASS")
            try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: false)
            print("SMOKE visible PASS")
            try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: true)
            print("SMOKE hidden PASS")
            let current = OrganizerItemCatalog.items(excluding: []).first(where: { $0.id == fixtureID })!
            let cachedPreviews = try await OrganizerImageCapture.images(for: [current])
            // 短暂折叠分隔项，检查屏外目标能否恢复。退出路径始终还原。
            divider.length = 10_000
            try await Task.sleep(nanoseconds: 200_000_000)
            guard let anchorFrame = OrganizerItemCatalog.currentFrame(anchorID), anchorFrame.minX >= 0 else {
                print("SMOKE FAIL: main entry was hidden")
                return
            }
            print("SMOKE main entry remains visible PASS")
            guard cachedPreviews[item.id] != nil else {
                print("SMOKE FAIL: hidden icon preview unavailable")
                return
            }
            print("SMOKE hidden preview PASS")
            try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: false)
            divider.length = 18
            print("SMOKE collapsed recovery PASS")
            try await Task.sleep(nanoseconds: 200_000_000)
            try await MenuBarOrganizerSystem.click(item, right: false)
            try await Task.sleep(nanoseconds: 200_000_000)
            try await MenuBarOrganizerSystem.click(item, right: true)
            try await Task.sleep(nanoseconds: 200_000_000)
            guard receiver.left == 1, receiver.right == 1 else {
                print("SMOKE FAIL: clicks", receiver.left, receiver.right)
                return
            }
            print("SMOKE left and right click PASS")
            print("SMOKE COMPLETE")
        } catch { print("SMOKE FAIL:", error) }
    }
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix="oneboard-menu-smoke-") as directory:
    script = Path(directory) / "main.swift"
    script.write_text(source)
    result = subprocess.run(["swift", str(script)], text=True, capture_output=True, timeout=40)
    print(result.stdout, end="")
    print(result.stderr, end="")
    raise SystemExit(0 if result.returncode == 0 and "SMOKE COMPLETE" in result.stdout else 1)
