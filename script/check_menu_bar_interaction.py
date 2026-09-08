#!/usr/bin/env python3
"""Exercise production activation/rehide using temporary items, never real application icons."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
sources = root / 'OneBoard/Modules/MenuBarOrganizer'
source = '\n'.join((sources / name).read_text() for name in [
    'MenuBarOrganizerModels.swift', 'MenuBarOrganizerSystem.swift', 'MenuBarOrganizer.swift', 'OrganizerDragBar.swift'
])
source += r'''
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
    func prepareFixture(divider: NSStatusItem, fixture: OrganizedMenuItem) {
        dividerItem = divider
        items = [fixture]
        preferences.enabled = true
        preferences.hiddenKeys = [fixture.stableKey!]
        hasArranged = true
    }
    func closeFixtureMenu() { finishInteraction() }
}
@MainActor final class Receiver: NSObject {
    var clicks = 0
    @objc func clicked() { clicks += 1 }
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
            app.terminate(nil)
        }
        do {
            guard let boundaryID = MenuBarOrganizerSystem.statusWindowID(divider),
                  let fixtureID = MenuBarOrganizerSystem.statusWindowID(fixture),
                  let anchorID = MenuBarOrganizerSystem.statusWindowID(anchor),
                  let dividerInfo = MenuBarOrganizerSystem.items(excluding: []).first(where: { $0.id == boundaryID }),
                  let frame = MenuBarOrganizerSystem.currentFrame(fixtureID) else { throw NSError(domain: "fixture missing", code: 1) }
            let item = OrganizedMenuItem(id: fixtureID, pid: getpid(), bundleID: "fixture.app", title: "Fixture", applicationName: "Fixture", frame: frame)
            try await MenuBarOrganizerSystem.move(dividerInfo, beside: anchorID, hidden: true, force: true)
            try await MenuBarOrganizerSystem.move(item, beside: boundaryID, hidden: true)
            model.prepareFixture(divider: divider, fixture: item)
            divider.length = 10_000
            try await Task.sleep(for: .milliseconds(250))
            var expandedSamples = 0
            let monitor = Timer(timeInterval: 0.005, repeats: true) { _ in
                if divider.length < 1000 { expandedSamples += 1 }
            }
            RunLoop.main.add(monitor, forMode: .common)
            defer { monitor.invalidate() }
            for _ in 0..<3 {
                model.activate(item, right: false)
                while model.busy { try await Task.sleep(for: .milliseconds(10)) }
                guard model.message.isEmpty else { throw NSError(domain: model.message, code: 2) }
                model.closeFixtureMenu()
                while model.busy { try await Task.sleep(for: .milliseconds(10)) }
                guard model.message.isEmpty else { throw NSError(domain: model.message, code: 3) }
            }
            print("INTERACTION expanded samples:", expandedSamples)
            print("INTERACTION delivered clicks:", receiver.clicks)
            guard expandedSamples == 0, receiver.clicks == 3 else {
                print("INTERACTION FAIL: whole bar expanded during target menu lifecycle")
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
