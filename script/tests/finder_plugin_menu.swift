import AppKit
import OneBoardCore

@testable import OneBoardKit

@MainActor final class TestView: NSView, NSMenuDelegate {
  var maxItem = -1
  func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
    if let item { maxItem = max(maxItem, menu.index(of: item)) }
  }
  var menuUnderTest: NSMenu?
  var opened = false
  override func rightMouseDown(with event: NSEvent) {
    guard let menu = menuUnderTest else { return }
    opened = true
    menu.delegate = self
    let scroll = Timer(timeInterval: 0.2, repeats: false) { _ in
      MainActor.assumeIsolated {
        for _ in 0..<78 {
          let key = String(UnicodeScalar(NSDownArrowFunctionKey)!)
          NSApp.postEvent(
            NSEvent.keyEvent(
              with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
              characters: key,
              charactersIgnoringModifiers: key, isARepeat: false, keyCode: 125)!, atStart: false)
        }
      }
    }
    RunLoop.main.add(scroll, forMode: .eventTracking)
    let timer = Timer(timeInterval: 1.7, repeats: false) { _ in
      MainActor.assumeIsolated {
        NSApp.postEvent(
          NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
            characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!, atStart: true)
      }
    }
    RunLoop.main.add(timer, forMode: .eventTracking)
    NSMenu.popUpContextMenu(menu, with: event, for: self)
    scroll.invalidate()
    timer.invalidate()
    menu.delegate = nil
    print("last highlighted menu index", maxItem)
  }
}

@main struct FinderFixture {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
        try await check()
        exit(0)
      } catch {
        print("fixture failed", error)
        exit(5)
      }
    }
    app.run()
  }

  @MainActor static func check() async throws {
    let root = URL(fileURLWithPath: NSHomeDirectory())
    precondition(root.lastPathComponent.hasPrefix("finder-fixture-"))
    let defaults = UserDefaults(suiteName: "dev.fixture." + root.lastPathComponent)!
    let registry = FeaturePluginRegistry(
      eventBus: DomainEventBus(), userDefaults: defaults, storageKey: "disabled")
    let store = InstalledPluginStore(
      pluginsRootURL: root.appendingPathComponent("installed"), registry: registry,
      userDefaults: defaults)
    let js = "dev.fixture.javascript"
    let native = "dev.fixture.native"
    store.bootstrapOnly(pluginIDs: [js, native])
    let service = FinderServices()
    let files = ["A 测试.txt", "B #2.txt"].map { root.appendingPathComponent($0) }
    for file in files { try Data().write(to: file) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    precondition(board.writeObjects(files as [NSURL]))
    let selected = FinderServices.selectedFiles(board)
    precondition(selected.map(\.path) == files.map(\.path))
    func menu() -> NSMenu {
      let catalog = QuickLaunchBindings.Catalog(
        QuickLaunchBindings.resolveFeatures(store.activeFeatureManifests()))
      let menu = NSMenu()
      service.appendFinderFeatures(menu, files: selected, store: store, tools: catalog.finder)
      return menu.items.first?.submenu ?? NSMenu()
    }
    func received(_ plugin: String) throws -> [String] {
      let value =
        plugin == js
        ? try store.invokeCommand(pluginID: js, commandID: "read")
        : store.performAction(forPluginID: native, action: "read", payloadJSON: nil) ?? "null"
      return try JSONDecoder().decode([String].self, from: Data(value.utf8))
    }
    let full = menu()
    print("registered", store.installedPlugins.count, full.items.count)
    fflush(stdout)
    guard full.items.count == 120 else {
      print("active", store.canRunFeature(js), store.canRunFeature(native))
      exit(3)
    }
    let view = TestView(frame: NSRect(x: 0, y: 0, width: 380, height: 145))
    let window = NSWindow(
      contentRect: view.bounds, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "OneBoard · 访达双选回归"
    window.contentView = view
    view.addSubview(NSTextField(labelWithString: "A 测试.txt  +  B #2.txt"))
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    try await Task.sleep(for: .milliseconds(300))
    view.menuUnderTest = full
    let event = NSEvent.mouseEvent(
      with: .rightMouseDown, location: .init(x: 90, y: 72), modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0, clickCount: 1, pressure: 1)!
    window.sendEvent(event)
    precondition(view.opened && view.maxItem >= 70)
    window.orderOut(nil)
    for plugin in [native, js] {
      func item() -> NSMenuItem { menu().items.last(where: { $0.title.hasSuffix(plugin) })! }
      let target = item()
      await service.performFinderFeature(target, store: store)
      let actual = try received(plugin)
      precondition(actual == files.map(\.path))
      let stale = item()
      let old = item()
      precondition(registry.setEnabled(false, for: plugin))
      precondition(menu().items.count == 60)
      await service.performFinderFeature(stale, store: store)
      precondition(registry.setEnabled(true, for: plugin))
      await service.performFinderFeature(old, store: store)
      let empty = try received(plugin)
      precondition(empty.isEmpty)
      if plugin == js {
        let staleAfterReload = item()
        _ = try store.reloadPlugin(id: plugin)
        await service.performFinderFeature(staleAfterReload, store: store)
        let stillEmpty = try received(plugin)
        precondition(stillEmpty.isEmpty)
      }
      await service.performFinderFeature(item(), store: store)
      let refreshed = try received(plugin)
      precondition(refreshed == files.map(\.path))
      print("PASS", plugin, "multi-select, disable, stale requests, restart")
    }
    print("PASS: private pasteboard, right mouse event, 120 items, both plugin runtimes")
  }
}
