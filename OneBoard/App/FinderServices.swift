import AppKit
import OneBoardCore

/// AppKit has a single Services provider for the process. Keep the existing todo service routable.
@MainActor
final class FinderServices: NSObject {
    private let commands = FinderMenuCommands()
    private var showing = false

    func install() {
        if NSApp.servicesProvider as? FinderServices !== self {
            NSApp.servicesProvider = self
        }
    }

    @objc func addTextToTodo(_ board: NSPasteboard, userData: String?, error: UnsafeMutablePointer<NSString?>) {
        guard FeaturePluginRegistry.shared.isActive(OneBoardPluginID.todo),
              let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let data = try? JSONEncoder().encode(["text": text,
                  "sourceApp": NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""]),
              InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.todo,
                  action: "addTodo", payloadJSON: String(decoding: data, as: UTF8.self)) != nil else {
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

    func actionsMenu(_ context: FinderMenuContext, settings: FinderContextMenuSettings, grouped: Bool = true) -> NSMenu? {
        let plugins = FeaturePluginRegistry.shared
        guard plugins.isActive(OneBoardPluginID.finderEnhancements) else { return nil }
        return FinderMenuBuilder.make(context: context, settings: settings,
            enabledPluginIDs: plugins.registeredPluginIDs.filter { plugins.isActive($0) },
            commands: commands, target: self, action: #selector(performServiceAction(_:)), allowGrouping: grouped)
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
            NSApp.activate(ignoringOtherApps: true)
            menu.popUp(positioning: nil, at: location, in: nil)
        }
    }

    @objc private func performServiceAction(_ item: NSMenuItem) {
        guard let action = commands.action(for: item.tag) else { return }
        switch action {
        case .copyPaths(let files, let format):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(format.format(urls: files), forType: .string)
        case .process(let request):
            guard let defaults = UserDefaults(suiteName: FinderContextMenuSettings.appGroupID),
                  let url = request.issue(in: defaults) else { NSSound.beep(); return }
            AppDelegate.shared?.application(NSApp, open: [url])
        case .hostCommand(let url):
            AppDelegate.shared?.application(NSApp, open: [url])
        }
    }
}
