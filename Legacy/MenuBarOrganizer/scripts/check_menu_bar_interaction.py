#!/usr/bin/env python3
"""Exercise production activation/rehide using temporary items, never real application icons."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
sources = root / 'OneBoard/Modules/MenuBarOrganizer'
source = '\n'.join((sources / name).read_text() for name in [
    'MenuBarOrganizerModels.swift', 'ThawWindowCapture.swift', 'OrganizerItemCatalog.swift', 'OrganizerImageCapture.swift', 'MenuBarOrganizerSystem.swift', 'OrganizerInteractionSession.swift', 'OrganizerPreviewStore.swift', 'MenuBarOrganizer.swift', 'OrganizerDragBar.swift', 'OrganizerCollectionEffect.swift'
])
source = source.replace("CGDisplayHideCursor(", "CursorProbe.hide(").replace("CGDisplayShowCursor(", "CursorProbe.show(")
source += r'''
@MainActor enum CursorProbe {
    static var hides = 0
    static var shows = 0
    static func hide(_ display: CGDirectDisplayID) -> CGError { hides += 1; return CGDisplayHideCursor(display) }
    static func show(_ display: CGDirectDisplayID) -> CGError { shows += 1; return CGDisplayShowCursor(display) }
}

enum L10n { static func tr(_ value: String) -> String { value } }
struct OrganizerBarView: View {
    let model: MenuBarOrganizer
    var body: some View { EmptyView() }
}
@MainActor final class SettingsWindowManager {
    static let shared = SettingsWindowManager()
    enum Tab { case menuBarOrganizer }
    func show(selectedTab: Tab) {}
}
extension MenuBarOrganizer {
    func prepareFixture(divider: NSStatusItem, anchor: NSStatusItem, fixture: OrganizedMenuItem) {
        toggleItem = anchor
        dividerItem = divider
        items = [fixture]
        preferences.enabled = true
        preferences.hiddenKeys = [fixture.stableKey!]
        hasArranged = true
    }
    func closeFixtureMenu() { finishInteraction() }
    func verifyPanelResize(anchor: NSStatusItem, fixtures: [OrganizedMenuItem]) async throws {
        // 独立脚本里的状态项按钮有时尚未绑定窗口，使用临时窗口承载测试锚点。
        let anchorWindow = NSWindow(contentRect: CGRect(x: 600, y: 800, width: 30, height: 30), styleMask: .borderless, backing: .buffered, defer: false)
        anchorWindow.isReleasedWhenClosed = false
        guard let button = anchor.button else { throw NSError(domain: "anchor missing", code: 6) }
        anchorWindow.contentView = button
        anchorWindow.orderFrontRegardless()
        defer { anchorWindow.orderOut(nil) }
        toggleItem = anchor
        items = fixtures
        preferences.enabled = true
        preferences.hiddenKeys = Set(fixtures.compactMap(\.stableKey))
        showPanel()
        guard let panel else { throw NSError(domain: "panel missing", code: 4) }
        let host = panel.contentView
        let before = panel.frame
        preferences.hiddenKeys.remove(fixtures[0].stableKey!)
        saveAppearance()
        try await Task.sleep(for: .milliseconds(350))
        guard panel.contentView === host, abs(before.width - panel.frame.width - fixtures[0].displayWidth - 4) < 1 else {
            throw NSError(domain: "panel did not resize in place", code: 5)
        }
        print("PANEL resize and HostingView preservation PASS")
    }
}
extension MenuBarOrganizerSystem {
    static func verifyNativeRelease(item: OrganizedMenuItem, boundary: CGWindowID, anchor: CGWindowID) async throws {
        try await move(item, beside: boundary, hidden: false)
        let target = OrganizerItemCatalog.currentFrame(anchor)!
        var accepted = false
        let bridge = OrganizerNativeDrop(target: target, boundary: boundary, item: item) { _ in accepted = true }
        guard let bridge else { throw OperationError.permission }
        defer { bridge.stop() }
        try await withHiddenPointer {
            let down = event(.leftMouseDown, item: item, point: CGPoint(x: 20000, y: 20000), command: true)!
            let up = event(.leftMouseUp, item: item, point: CGPoint(x: target.midX, y: target.midY), command: false)!
            defer { if !accepted { up.post(tap: .cgSessionEventTap) } }
            try await postAndReceive(down, relayPID: item.pid)
            try await Task.sleep(for: .milliseconds(50))
            up.setIntegerValueField(.eventSourceUserData, value: 0)
            up.post(tap: .cgSessionEventTap)
            try await Task.sleep(for: .milliseconds(500))
        }
        guard accepted, let actual = OrganizerItemCatalog.currentFrame(item.id), let edge = OrganizerItemCatalog.currentFrame(boundary), actual.maxX <= edge.minX + 1 else {
            throw NSError(domain: "native release did not hide fixture", code: 8)
        }
        print("NATIVE release redirected and position verified PASS")
    }
}
@MainActor final class Receiver: NSObject, NSMenuDelegate {
    var leftmostClicks = 0
    var menusOpened = 0
    func menuWillOpen(_ menu: NSMenu) { menusOpened += 1 }
    var clicks = 0
    var leftClicks = 0
    var rightClicks = 0
    @objc func clicked() {
        clicks += 1
        let snapshot = OrganizerItemCatalog.windows()
        if let itemID = OrganizerItemCatalog.statusWindowID(fixture),
           let edgeID = OrganizerItemCatalog.statusWindowID(divider),
           let actual = OrganizerItemCatalog.currentFrame(itemID, in: snapshot),
           let edge = OrganizerItemCatalog.currentFrame(edgeID, in: snapshot),
           actual.minX >= edge.maxX - 1,
           !OrganizerItemCatalog.items(excluding: [itemID, edgeID], in: snapshot).contains(where: {
               abs($0.frame.midY - actual.midY) < 2 && $0.frame.midX > edge.midX && $0.frame.midX < actual.midX
           }) { leftmostClicks += 1 }
        if NSApp.currentEvent?.type == .rightMouseUp { rightClicks += 1 } else { leftClicks += 1 }
        let menu = NSMenu(title: "OneBoard Test Menu")
        menu.addItem(withTitle: "Temporary test item", action: nil, keyEquivalent: "")
        menu.delegate = self
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { menu.cancelTracking() }
        if let button = fixture.button { menu.popUp(positioning: nil, at: .zero, in: button) }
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
    UserDefaults.standard.set(suffix == "Anchor" ? 0 : suffix == "Fixture" ? 1 : 2,
                              forKey: "NSStatusItem Preferred Position " + fixturePrefix + suffix)
    item.autosaveName = fixturePrefix + suffix
}
let receiver = MainActor.assumeIsolated { Receiver() }
divider.button?.title = "|"
fixture.button?.title = "T"
anchor.button?.title = "A"
fixture.button?.target = receiver
fixture.button?.action = #selector(Receiver.clicked)
fixture.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
    Task { @MainActor in
        let name = "OneBoardInteractionFixture." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        let model = MenuBarOrganizer(defaults: defaults)
        defer {
            model.stop()
            defaults.removePersistentDomain(forName: name)
            divider.length = 18
            for item in [fixture, divider, anchor] { NSStatusBar.system.removeStatusItem(item) }
            for suffix in ["Divider", "Fixture", "Anchor"] {
                UserDefaults.standard.removeObject(forKey: "NSStatusItem Preferred Position " + fixturePrefix + suffix)
            }
            app.terminate(nil)
        }
        do {
            if ProcessInfo.processInfo.environment["ONEBOARD_PANEL_RESIZE_ONLY"] == "1" {
                let icons = (1...5).map { OrganizedMenuItem(id: UInt32($0), pid: getpid(), bundleID: "fixture", title: "Icon\($0)", applicationName: "Fixture", frame: CGRect(x: 0, y: 0, width: 30, height: 30)) }
                try await model.verifyPanelResize(anchor: anchor, fixtures: icons)
                print("INTERACTION COMPLETE")
                return
            }
            for _ in 0..<20 {
                if OrganizerItemCatalog.statusWindowID(divider) != nil,
                   OrganizerItemCatalog.statusWindowID(fixture) != nil,
                   OrganizerItemCatalog.statusWindowID(anchor) != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard let boundaryID = OrganizerItemCatalog.statusWindowID(divider),
                  let fixtureID = OrganizerItemCatalog.statusWindowID(fixture),
                  let anchorID = OrganizerItemCatalog.statusWindowID(anchor),
                  let dividerInfo = OrganizerItemCatalog.items(excluding: []).first(where: { $0.id == boundaryID }),
                  let frame = OrganizerItemCatalog.currentFrame(fixtureID) else { print("FIXTURE capture permission", CGPreflightScreenCaptureAccess(), "named", OrganizerItemCatalog.windows().compactMap { $0[kCGWindowName as String] as? String }.filter { $0.contains("OneBoard") || $0.contains("Fixture") || $0.contains("status") }); print("FIXTURE windows", divider.button?.window?.windowNumber as Any, fixture.button?.window?.windowNumber as Any, anchor.button?.window?.windowNumber as Any); throw NSError(domain: "fixture missing", code: 1) }
            guard let owner = OrganizerItemCatalog.items(excluding: []).first(where: { $0.id == fixtureID }) else { throw NSError(domain: "fixture owner missing", code: 7) }
            let item = OrganizedMenuItem(id: fixtureID, pid: owner.pid, bundleID: "fixture.app", title: "Fixture", applicationName: "Fixture", frame: frame, applicationPID: getpid())
            try await MenuBarOrganizerSystem.move(dividerInfo, beside: anchorID, hidden: true, force: true)
            try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: true)
            model.prepareFixture(divider: divider, anchor: anchor, fixture: item)
            divider.length = 10_000
            try await Task.sleep(for: .milliseconds(250))
            if ProcessInfo.processInfo.environment["ONEBOARD_NATIVE_DROP_ONLY"] == "1" {
                try await MenuBarOrganizerSystem.verifyNativeRelease(item: item, boundary: boundaryID, anchor: anchorID)
                print("INTERACTION COMPLETE")
                return
            }
            var expandedSamples = 0
            let monitor = Timer(timeInterval: 0.005, repeats: true) { _ in
                if divider.length < 1000 { expandedSamples += 1 }
            }
            RunLoop.main.add(monitor, forMode: .common)
            defer { monitor.invalidate() }
            CursorProbe.hides = 0
            CursorProbe.shows = 0
            do {
                try await MenuBarOrganizerSystem.withHiddenPointer {
                    try await MenuBarOrganizerSystem.withHiddenPointer { throw CancellationError() }
                }
            } catch is CancellationError { }
            guard CursorProbe.hides == 1, CursorProbe.shows == 1, !MenuBarOrganizerSystem.isSynthesizingPointer else {
                print("INTERACTION FAIL: cancelled pointer scope was not balanced")
                return
            }
            print("INTERACTION cancelled pointer scope PASS")
            // 模拟临时图标仍可见但被用户移到其他常驻项右侧；点击必须重新定位到最左端。
            try await MenuBarOrganizerSystem.move(item, beside: anchorID, hidden: false, force: true)
            CursorProbe.hides = 0
            CursorProbe.shows = 0
            for right in [false, true, false, true] {
                model.activate(item, right: right)
                while model.busy { try await Task.sleep(for: .milliseconds(10)) }
                guard model.message.isEmpty else { throw NSError(domain: model.message, code: 2) }
                model.closeFixtureMenu()
                while model.busy { try await Task.sleep(for: .milliseconds(10)) }
                guard model.message.isEmpty else { throw NSError(domain: model.message, code: 3) }
            }
            print("INTERACTION expanded samples:", expandedSamples)
            print("INTERACTION delivered clicks:", receiver.clicks, "left:", receiver.leftClicks, "right:", receiver.rightClicks, "menus opened:", receiver.menusOpened)
            print("INTERACTION cursor cycles:", CursorProbe.hides, CursorProbe.shows)
            guard CursorProbe.hides == 8, CursorProbe.shows == 8 else {
                print("INTERACTION FAIL: cursor restored between move and click or between retries")
                return
            }
            guard receiver.leftmostClicks == 4, expandedSamples == 0, receiver.clicks == 4, receiver.leftClicks == 2, receiver.rightClicks == 2, receiver.menusOpened == 4 else {
                print("INTERACTION FAIL: click delivery or collapsed bar assertion failed")
                return
            }
            print("INTERACTION COMPLETE")
        } catch { print("INTERACTION FAIL:", error) }
    }
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix='oneboard-interaction-') as directory:
    script = Path(directory) / 'main.swift'
    script.write_text(source)
    result = subprocess.run(['swift', str(script)], text=True, capture_output=True, timeout=70)
    print(result.stdout, end='')
    print(result.stderr, end='')
    raise SystemExit(0 if result.returncode == 0 and 'INTERACTION COMPLETE' in result.stdout else 1)
