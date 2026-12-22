import AppKit
import Foundation

final class FinderProbe: FixtureHost {
    static let ax = false
    @MainActor var allowed = true
    @MainActor @objc func isPluginEnabled(_ pluginID: String) -> Bool {
        allowed && pluginID == "com.oneboard.plugin.finder-enhancements"
    }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["finder": exercise]
    private static func wait(_ session: FolderPreviewSession) async throws {
        for _ in 0..<300 where session.loading { try await Task.sleep(nanoseconds: 10_000_000) }
        if session.loading || session.error != nil { throw Failure("FOLDER_PREVIEW") }
    }
    private static func exercise(_ c: Checks) async throws {
        let fm = FileManager.default
        let id = "com.oneboard.plugin.finder-enhancements"
        let host = FinderProbe()
        let entry = FinderPluginEntry()
        entry.configure(host: host)
        defer { entry.deactivate(); PluginHostBridge.context = nil }
        let service = FinderServices()
        let top = c.home.appendingPathComponent("Folder", isDirectory: true)
        let child = top.appendingPathComponent("templates", isDirectory: true)
        try fm.createDirectory(at: child, withIntermediateDirectories: true)
        let link = top.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: c.home)
        let scene = FinderMenuContext(targetedURL: top, location: .background)
        var policy = FinderMenuPolicy()
        let defaults = UserDefaults.standard
        policy.enabled = true
        let keys = ["打开", "显示简介", "快速查看"]
        policy.move(keys[2], to: keys[0], scene: .file, keys: keys)
        policy.set(keys[1], in: .file, shown: false)
        policy.setNested(keys[0], in: .file, nested: true)
        policy.save(defaults)
        let restored = FinderMenuPolicy.load(defaults)
        try c.require(restored.enabled && !restored.shows(keys[1], in: .file) &&
                      restored.shows(keys[1], in: .folder) && restored.nested(keys[0], in: .file), "finder_policy")
        try c.require(restored.sorted(keys, scene: .file, id: { $0 }) == [keys[2], keys[0], keys[1]] &&
                      FinderMenuPolicy.category("Get Info") == "显示简介" &&
                      FinderMenuPolicy.category("Rename") == "重新命名", "finder_order")
        var settings = FinderContextMenuSettings()
        settings.reorder([.copyPath, .newFile], visible: [.newFile, .copyPath])
        settings.nestedActions = [.copyPath]
        settings.save(to: defaults)
        try c.require(FinderContextMenuSettings.load(from: defaults) == settings, "finder_settings")
        let features = FinderMenuConnection(enabledIDs: [id, "com.oneboard.plugin.file-processing"], finderSync: true)
        let payload = String(decoding: try JSONEncoder().encode(features), as: UTF8.self)
        func call(_ action: String, _ input: String? = nil) -> String? {
            entry.performAction("finder." + action, payloadJSON: input)
        }
        try c.require(call("protocol") == nil && call("connect.v1", payload) == nil, "finder_inactive")
        entry.activate()
        try c.require(call("protocol") == "1" && call("connect", payload) == nil && call("connect.v1", "{}") == nil &&
                      FinderServices.activeIDs.isEmpty, "finder_legacy")
        host.allowed = false
        try c.require(call("connect.v1", payload) == nil && FinderServices.activeIDs.isEmpty, "finder_revoked")
        host.allowed = true
        try c.require(call("connect.v1", payload) == "ok" && call("connect.v1", payload) == "ok" &&
                      FinderServices.activeIDs == features.enabledIDs && FinderServices.extensionEnabled, "finder_handoff")
        try c.require(FinderMenuController.shared.fixtureIdle, "finder_ax_refused")
        let newFolder = FinderMenuController.shortcut("cmdNewFolderAtMouseLocation:", background: true)
        try c.require(newFolder?.key == 45 && newFolder?.flags == [.maskCommand, .maskShift] &&
                      FinderMenuController.sameFolderTarget(original: nil, current: nil, title: "iCloud云盘", currentTitle: "iCloud云盘") &&
                      !FinderMenuController.sameFolderTarget(original: nil, current: nil, title: "iCloud云盘", currentTitle: "Downloads"),
                      "finder_new_folder")
        let menu = service.actionsMenu(scene, settings: settings, grouped: false)
        try c.require((menu?.items.count ?? 0) >= 2 && scene.forMenu(trash: true).directoryURL == nil, "finder_menu")
        try c.require(call("disconnect") == "ok" && FinderServices.activeIDs.isEmpty &&
                      service.actionsMenu(scene, settings: settings) == nil && !FinderServices.extensionEnabled, "finder_disconnect")
        try c.require(call("connect.v1", payload) == "ok" && !FinderServices.activeIDs.isEmpty, "finder_reconnect")
        entry.deactivate()
        try c.require(call("protocol") == nil && service.actionsMenu(scene, settings: settings) == nil, "finder_stopped")
        let command = FinderProcessingRequest(operation: .zip, urls: [child])
        guard let token = command.issue(in: defaults) else { throw Failure("FINDER_REQUEST") }
        let unrelated = URL(string: "oneboard://finder-processing/" + UUID().uuidString)!
        try c.require(FinderProcessingRequest.consume(unrelated, in: defaults) == nil &&
                      FinderProcessingRequest.consume(token, in: defaults) == command &&
                      FinderProcessingRequest.consume(token, in: defaults) == nil, "one_shot")
        let invalid = FinderProcessingRequest(operation: .pack, urls: [URL(fileURLWithPath: "/")])
        try c.require(FinderProcessingRequest.consume(invalid.issue(in: defaults)!, in: defaults) == nil, "invalid_target")
        let access = FolderAccessStore(defaults: defaults)
        try access.save(child, for: .desktop)
        try c.require(access.hasRecord(.desktop) && access.savedURL(.desktop)?.path == child.path, "portable_bookmark")
        access.remove(.desktop)
        try c.require(access.savedURL(.desktop) == nil && fm.fileExists(atPath: child.path), "forget_folder")
        let request = FinderFileCreationRequest(directoryURL: top, kind: .txt, selectedChild: "templates")
        let parsed = FinderFileCreationRequest(commandURL: request.commandURL!)
        try c.require(try parsed?.creationDirectory().path == child.path, "template_target")
        let noChild = FinderFileCreationRequest(directoryURL: top, kind: .txt, selectedChild: "link")
        try c.require(try noChild.creationDirectory().path == top.path && FinderFileKind(rawValue: "../file") == nil,
                      "no_link")
        let all = try await Task.detached(priority: .utility) {
            try FinderFileKind.allCases.map { try FinderFileCreator.create(kind: $0, in: child) }
        }.value
        for file in all {
            let bytes = try Data(contentsOf: file)
            try c.require(file.deletingLastPathComponent().path == child.path &&
                          (!["xlsx", "docx"].contains(file.pathExtension) || bytes.starts(with: [0x50, 0x4b, 3, 4])),
                          "template_file")
        }
        let copy = try FinderFileCreator.create(kind: .txt, in: child)
        try c.require(!all.contains(copy) && fm.fileExists(atPath: all[0].path), "template_collision")
        let blocked = c.home.appendingPathComponent("blocked", isDirectory: true)
        try c.require(fm.fileExists(atPath: blocked.path), "template_dir")
        try c.require((try? FinderFileCreator.create(kind: .txt, in: blocked)) == nil, "template_denied")
        try Data([1]).write(to: top.appendingPathComponent(".hidden"))
        let preferences = FolderPreviewPreferences(defaults: defaults)
        let session = FolderPreviewSession(preferences: preferences)
        session.prepare(top)
        try await wait(session)
        guard let directory = session.entries.first(where: { $0.url.path == child.path }),
              let alias = session.entries.first(where: { $0.url.path == link.path }) else { throw Failure("PREVIEW_LIST") }
        try c.require(!session.contains(c.home) && !session.enter(alias) && session.entries.count == 2, "preview_boundary")
        session.remember(selected: child, scrollY: 14)
        try c.require(session.enter(directory), "preview_enter")
        try await wait(session)
        try c.require(session.entries.count == all.count + 1, "preview_count")
        preferences.showHidden = true
        session.back()
        try await wait(session)
        try c.require(session.current?.scrollY == 14 && session.entries.contains { $0.name == ".hidden" }, "preview_back")
        let limited = FolderSizeCalculator.calculateDirectorySize(at: child, maxItems: 1)
        try c.require(limited.isPartial && limited.itemCount == 1 &&
                      !FolderContentsLoader.isLocallyAvailable(ubiquitous: true, status: .notDownloaded), "preview_limit")
        session.reload()
        session.close()
        try await Task.sleep(nanoseconds: 20_000_000)
        try c.require(session.root == nil && session.entries.isEmpty && !session.loading, "preview_cancel")
    }
}

