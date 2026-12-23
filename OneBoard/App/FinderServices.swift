import AppKit
#if !FINDER_PLUGIN
import OneBoardCore
#endif

struct FinderMenuConnection: Codable {
    let enabledIDs: [String]
    let finderSync: Bool
}

/// AppKit has a single Services provider for the process. Keep the existing todo service routable.
@MainActor
final class FinderServices: NSObject {
    private let commands = FinderMenuCommands()
    #if FINDER_PLUGIN
    static var activeIDs: [String] { FinderPluginSession.enabledIDs }
    static var extensionEnabled: Bool { FinderPluginSession.extensionEnabled }
    static func requestAccessibility() { PluginHostBridge.promptAccessibilityPermission() }
    #else
    static var activeIDs: [String] {
        let plugins = FeaturePluginRegistry.shared
        return plugins.registeredPluginIDs.filter { plugins.isActive($0) }
    }
    static var extensionEnabled: Bool { SystemCapabilityViewModel.shared.finderExtensionEnabled }
    static func requestAccessibility() { PermissionManager.shared.requestAccessibilityAccess() }
    private var showing = false

    func install() {
        if NSApp.servicesProvider as? FinderServices !== self {
            NSApp.servicesProvider = self
        }
    }

    static func todoServicePayload(text: String, sourceAppBundleId: String?) throws -> String {
        var fields = ["text": text]
        if let sourceAppBundleId {
            fields["sourceAppBundleId"] = sourceAppBundleId
            fields["sourceApp"] = sourceAppBundleId // Legacy todo plugins.
        }
        return String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
    }

    @objc func addTextToTodo(_ board: NSPasteboard, userData: String?, error: UnsafeMutablePointer<NSString?>) {
        guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.todo),
              let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let payload = try? Self.todoServicePayload(text: text,
                  sourceAppBundleId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier),
              InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.todo,
                  action: "addTodo", payloadJSON: payload) != nil else {
            error.pointee = L10n.tr("请启用待办插件并选中文字") as NSString
            return
        }
    }

    static func selectedFiles(_ board: NSPasteboard) -> [URL] {
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !files.isEmpty { return files }
        let paths = board.propertyList(forType: .init("NSFilenamesPboardType")) as? [String] ?? []
        return paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0, isDirectory: false) }
    }

    #endif

    func actionsMenu(_ context: FinderMenuContext, settings: FinderContextMenuSettings, grouped: Bool = true, trash: Bool = false) -> NSMenu? {
        let ids = Self.activeIDs
        guard ids.contains("com.oneboard.plugin.finder-enhancements") else { return nil }
        let original = FinderMenuBuilder.make(context: context, settings: settings,
            enabledPluginIDs: ids,
            commands: commands, target: self, action: #selector(performServiceAction(_:)), allowGrouping: grouped)
        guard !trash, settings.masterEnabled, !context.selectedItemURLs.isEmpty else { return original }
        let menu = original ?? NSMenu()
        #if FINDER_PLUGIN
        let selector = NSSelectorFromString("oneBoardAppendFinderFeatures:urls:")
        if let provider = NSApp.servicesProvider as? NSObject, provider.responds(to: selector) {
            _ = provider.perform(selector, with: menu, with: context.selectedItemURLs as NSArray)
        }
        #else
        appendFinderFeatures(menu, urls: context.selectedItemURLs)
        #endif
        return menu.items.isEmpty ? nil : menu
    }

    #if !FINDER_PLUGIN
    // The external menu bundle and the host share only AppKit objects. Keep the
    // selection on the menu item, never in defaults, the pasteboard or a URL handler.
    private struct FileRequest {
        let tool: QuickLaunchBindings.PluginTool
        let files: [URL]
        let version: String
        let runtimeID: UUID
    }

    static func validSelection(_ files: [URL]) -> Bool {
        (1...512).contains(files.count) && files.allSatisfy {
            $0.isFileURL && ($0.host == nil || $0.host == "" || $0.host == "localhost") &&
                $0.path.hasPrefix("/") && !$0.path.utf8.contains(0) && !FinderAX.inTrash($0)
        }
    }

    @objc(oneBoardAppendFinderFeatures:urls:)
    func appendFinderFeatures(_ menu: NSMenu, urls: [URL]) {
        appendFinderFeatures(menu, files: urls, store: .shared, tools: QuickLaunchBindings.catalog.finder)
    }

    func appendFinderFeatures(_ menu: NSMenu, files: [URL], store: InstalledPluginStore,
                              tools: [QuickLaunchBindings.PluginTool]) {
        guard !tools.isEmpty, Self.validSelection(files) else { return }
        let group = NSMenu()
        for tool in tools where tool.finderSelection && tool.available(in: store) {
            guard let version = store.installedPlugins.first(where: { $0.id == tool.plugin })?.manifest.version,
                  let runtimeID = store.featureRuntimeID(tool.plugin), !store.pendingRestartPluginIDs.contains(tool.plugin) else { continue }
            let item = group.addItem(withTitle: tool.title + " · " + tool.plugin,
                                     action: #selector(runFinderFeature(_:)), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
            item.representedObject = FileRequest(tool: tool, files: files, version: version, runtimeID: runtimeID)
        }
        guard !group.items.isEmpty else { return }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let parent = menu.addItem(withTitle: L10n.tr("插件操作"), action: nil, keyEquivalent: "")
        parent.image = NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)
        parent.submenu = group
    }

    @objc private func runFinderFeature(_ item: NSMenuItem) {
        guard Self.activeIDs.contains(OneBoardPluginID.finderEnhancements),
              FinderContextMenuSettings.load().masterEnabled else { return }
        Task { @MainActor in await performFinderFeature(item, store: .shared) }
    }

    func performFinderFeature(_ item: NSMenuItem, store: InstalledPluginStore) async {
        guard let request = item.representedObject as? FileRequest else { return }
        item.representedObject = nil
        guard let manifest = store.activeFeatureManifests().first(where: { $0.id == request.tool.plugin }),
              store.featureRuntimeID(manifest.id) == request.runtimeID,
              manifest.version == request.version, !store.pendingRestartPluginIDs.contains(manifest.id),
              let current = QuickLaunchBindings.resolveFeatures([manifest]).first(where: { $0.id == request.tool.id }),
              current.finderSelection, current.destination == request.tool.destination, current.available(in: store),
              Self.validSelection(request.files),
              let data = try? JSONEncoder().encode(["paths": request.files.map(\.path)]) else { return }
        let payload = String(decoding: data, as: UTF8.self)
        switch current.destination {
        case .action(let action):
            _ = store.performAction(forPluginID: manifest.id, action: action, payloadJSON: payload)
        case .command(let command):
            do {
                _ = try await store.invokeCommandAsync(pluginID: manifest.id, commandID: command, input: payload)
            } catch {
                AppLogger.shared.error("[FinderFeatures] Selected file command failed for \(manifest.id)")
            }
        case .settings: return
        }
    }

    @objc func oneBoardFileActions(_ board: NSPasteboard, userData: String?, error: UnsafeMutablePointer<NSString?>) {
        let files = Self.selectedFiles(board)
        guard !showing, !files.isEmpty, files.count <= 512 else {
            error.pointee = L10n.tr("请在访达中选择 1 至 512 项") as NSString
            return
        }
        let context = FinderMenuContext(targetedURL: nil, selectedItemURLs: files)
        guard let menu = actionsMenu(context, settings: .load(), grouped: false) else {
            error.pointee = L10n.tr("请在「文件与访达」中启用右键菜单项") as NSString
            return
        }
        // Let Finder finish dispatching the service before tracking the native pop-up menu.
        showing = true
        let location = NSEvent.mouseLocation
        DispatchQueue.main.async { [self] in
            defer { showing = false }
            NotificationCenter.default.post(name: .oneBoardWillActivateAuxiliaryWindow, object: nil)
            NSApp.activate(ignoringOtherApps: true)
            menu.popUp(positioning: nil, at: location, in: nil)
            NotificationCenter.default.post(
                name: .oneBoardDidCloseAuxiliaryWindow,
                object: nil,
                userInfo: ["restoreFocus": true]
            )
        }
    }

    #endif

    @objc private func performServiceAction(_ item: NSMenuItem) {
        guard let action = commands.action(for: item.tag) else { return }
        switch action {
        case .copyPaths(let files, let format):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(format.format(urls: files), forType: .string)
        case .process(let request):
            guard let defaults = UserDefaults(suiteName: FinderContextMenuSettings.appGroupID),
                  let url = request.issue(in: defaults) else { NSSound.beep(); return }
            NSApp.delegate?.application?(NSApp, open: [url])
        case .hostCommand(let url):
            NSApp.delegate?.application?(NSApp, open: [url])
        }
    }
}

#if !FINDER_PLUGIN
/// The host keeps AppKit's single Services provider. Transfer event handling only
/// after checking the signed runtime's protocol, before it installs its event tap.
@MainActor
final class FinderMenuRuntime: ObservableObject {
    static let shared = FinderMenuRuntime()
    @Published private(set) var external = false
    private let id = OneBoardPluginID.finderEnhancements
    private weak var provider: FinderServices?

    func refresh(_ services: FinderServices? = nil) {
        if let services { provider = services }
        guard let provider else { return }
        let store = InstalledPluginStore.shared
        let ids = FinderServices.activeIDs
        let enabled = ids.contains(id) && !store.isSafeMode
        let candidate = enabled && store.performAction(forPluginID: id, action: "finder.protocol") == "1"

        let next = Self.route(enabled: enabled, candidate: candidate, wasExternal: external,
            stopLocal: { FinderMenuController.shared.stop() },
            disconnect: { _ = store.performAction(forPluginID: self.id, action: "finder.disconnect") },
            connect: {
                let features = FinderMenuConnection(enabledIDs: ids, finderSync: FinderServices.extensionEnabled)
                guard let payload = try? JSONEncoder().encode(features) else { return false }
                return store.performAction(forPluginID: self.id, action: "finder.connect.v1",
                                           payloadJSON: String(decoding: payload, as: UTF8.self)) == "ok"
            }, startLocal: { FinderMenuController.shared.configure(provider) })
        if next != external {
            external = next
            AppLogger.app.notice("[FinderMenu] external menu provider active=\(next, privacy: .public)")
        }
    }

    static func route(enabled: Bool, candidate: Bool, wasExternal: Bool,
                      stopLocal: () -> Void, disconnect: () -> Void,
                      connect: () -> Bool, startLocal: () -> Void) -> Bool {
        guard enabled else {
            if wasExternal { disconnect() }
            stopLocal()
            return false
        }
        if candidate {
            if !wasExternal { stopLocal() }
            if connect() { return true }
        }
        if wasExternal || candidate { disconnect() }
        startLocal()
        return false
    }

    func stop() {
        provider = nil
        if external { InstalledPluginStore.shared.performAction(forPluginID: id, action: "finder.disconnect") }
        FinderMenuController.shared.stop()
        external = false
    }
}
#endif
