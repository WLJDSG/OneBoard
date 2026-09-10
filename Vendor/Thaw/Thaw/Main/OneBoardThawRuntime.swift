// OneBoard integration for Thaw 2.0.1. GPL-3.0.
// The menu-bar managers, capture cache, IceBar and interaction algorithms are upstream Thaw.
import AppKit
import AXSwift6
import SwiftUI

@MainActor
enum EmbeddedHost {
    static var items: [String: NSStatusItem] = [:]
    static weak var primaryTarget: NSObject?
    static var primaryAction: Selector?
    static var primaryImage: NSImage?
    static var factory: NSObject?
    static weak var runtime: OneBoardThawRuntime?
}

@objc(OneBoardThawRuntime)
@MainActor
final class OneBoardThawRuntime: NSObject {
    private var state: AppState?
    private var task: Task<Void, Never>?
    private var settingsWindow: NSWindow?
    private var ready = false

    @objc func start(_ configuration: NSDictionary) {
        guard state == nil,
              let main = configuration["main"] as? NSStatusItem,
              let factory = configuration["factory"] as? NSObject else { return }
        EmbeddedHost.items = [ControlItem.Identifier.visible.rawValue: main]
        EmbeddedHost.factory = factory
        main.isVisible = true
        EmbeddedHost.primaryImage = main.button?.image
        EmbeddedHost.primaryTarget = main.button?.target as? NSObject
        EmbeddedHost.primaryAction = main.button?.action
        EmbeddedHost.runtime = self
        // Keep the established standalone bar default on first adoption.
        Defaults.store.register(defaults: ["ShowIceIcon": true])
        if Defaults.data(forKey: .globalDisplayConfiguration) == nil,
           let data = try? JSONEncoder().encode(DisplayIceBarConfiguration.defaultConfiguration.withUseIceBar(true)) {
            Defaults.set(data, forKey: .globalDisplayConfiguration)
        }
        UIElement.defaultMessagingTimeout = 1
        Bridging.setConnectionProperty(true, forKey: "SetsCursorInBackground")
        let appState = AppState()
        state = appState
        task = Task { [weak self] in
            await appState.embeddedStart()
            guard !Task.isCancelled else { return }
            self?.ready = true
        }
    }

    @objc func toggle() {
        guard ready else { return }
        state?.menuBarManager.section(withName: .hidden)?.toggle()
    }

    @objc func status() -> NSString {
        ready ? "ready" : "starting"
    }

    @objc func isInteracting() -> NSNumber {
        NSNumber(value: state?.isDraggingMenuBarItem == true)
    }

    @objc func settingsView() -> NSView {
        guard let state else { return NSTextField(labelWithString: "菜单栏管理尚未启动") }
        return NSHostingView(rootView: TabView {
            MenuBarLayoutSettingsPane(itemManager: state.itemManager, advancedSettings: state.settings.advanced)
                .tabItem { Text("图标布局") }
            GeneralSettingsPane(settings: state.settings.general, advancedSettings: state.settings.advanced)
                .tabItem { Text("交互") }
            DisplaySettingsPane(displaySettings: state.settings.displaySettings)
                .tabItem { Text("展开栏") }
        }.environment(state).frame(minWidth: 600, minHeight: 450))
    }

    @objc func openSettings() {
        if let settingsWindow { settingsWindow.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 850, height: 650),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "OneBoard · Thaw 菜单栏设置"
        window.contentView = settingsView()
        window.center()
        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func shutdown() {
        ready = false
        task?.cancel()
        task = nil
        settingsWindow?.close()
        settingsWindow = nil
        state?.embeddedStop()
        state = nil
        if let main = EmbeddedHost.items[ControlItem.Identifier.visible.rawValue] {
            main.button?.target = EmbeddedHost.primaryTarget
            main.button?.action = EmbeddedHost.primaryAction
            main.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            main.button?.image = EmbeddedHost.primaryImage
            main.length = NSStatusItem.squareLength
            main.isVisible = true
        }
        for key in [ControlItem.Identifier.hidden.rawValue, ControlItem.Identifier.alwaysHidden.rawValue] {
            EmbeddedHost.items[key]?.length = 0
            let positionKey = "NSStatusItem Preferred Position " + key
            let position = Defaults.store.object(forKey: positionKey)
            EmbeddedHost.items[key]?.isVisible = false
            Defaults.store.set(position, forKey: positionKey)
        }
        EmbeddedHost.items = [:]
        EmbeddedHost.factory = nil
    }
}
