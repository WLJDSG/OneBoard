import Foundation
import CoreGraphics

/// Token-authenticated, narrow bridge to the hosting OneBoard process for Launchpad and File Staging.
/// In standalone mode (no token in environment), all calls safely no-op.
enum RemoteHostBridge {
    static let openLaunchpadNotification = Notification.Name("com.oneboard.remote.hostAction.openLaunchpad")
    static let stageFileNotification = Notification.Name("com.oneboard.remote.hostAction.stageFile")
    static let tokenEnvKey = "ONEBOARD_REMOTE_BRIDGE_TOKEN"

    private static var token: String? {
        let value = ProcessInfo.processInfo.environment[tokenEnvKey]
        guard let value, value.count == 64 else { return nil }
        return value
    }

    static func isSafeStagingPath(_ path: String, inDownloadsDir downloadsDir: URL) -> Bool {
        let target = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let allowedRoot = downloadsDir
            .appendingPathComponent("OneBoard Remote", isDirectory: true)
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let prefix = allowedRoot.path.hasSuffix("/") ? allowedRoot.path : allowedRoot.path + "/"
        return target.path.hasPrefix(prefix) && target.path.count > prefix.count
    }

    struct Binding {
        let item: RemoteBoardKey
        let code: UInt16
        let flags: CGEventFlags
        let search: Bool
        let launchpad: Bool
        let localApp: String?
    }

    // Read the shortcuts actually registered by the host. Keep paths local. Only app icon pixels may be shared.
    static func registeredKeys(in override: UserDefaults? = nil) -> [Binding] {
        struct Entry: Decodable { let title: String; let kind: String; let target: String }
        struct Registration: Decodable { let carbonKeyCode: UInt16; let carbonModifiers: Int }
        guard override != nil || token != nil, let defaults = override ?? UserDefaults(suiteName: "com.oneboard.mac"),
              let data = defaults.data(forKey: "quickLaunch.bindings"),
              let items = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [] }
        let ids = Array("1234567890QWERTYUIOPASDFGHJKLZXCVBNM").map(String.init) + ["Space"] + (1...12).map { "F" + String($0) }
        return ids.compactMap { key -> Binding? in
            guard let entry = items[key] else { return nil }
            let search = entry.kind == "tool" && entry.target == "commandPalette"
            let launchpad = entry.kind == "tool" && entry.target == "launchpad"
            let raw = defaults.string(forKey: "KeyboardShortcuts_quickLaunch." + key) ?? ""
            let registered = try? JSONDecoder().decode(Registration.self, from: Data(raw.utf8))
            let spotlight = search && key == "Space" && defaults.bool(forKey: "launcher.replaceSpotlight")
            guard let code = registered?.carbonKeyCode ?? (spotlight ? 49 : nil), code <= 126 else { return nil }
            let flags: CGEventFlags
            let prefix: String
            switch registered?.carbonModifiers ?? 0 {
            case 2048: flags = .maskAlternate; prefix = "⌥"
            case 6144: flags = [.maskControl, .maskAlternate]; prefix = "⌃⌥"
            case 2560: flags = [.maskAlternate, .maskShift]; prefix = "⌥⇧"
            case 2304: flags = [.maskCommand, .maskAlternate]; prefix = "⌘⌥"
            case 0 where spotlight: flags = .maskCommand; prefix = "⌘"
            default: return nil
            }
            let clean = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let safe = clean.isEmpty || clean.contains("/") || clean.contains(":") ? key : clean
            let title = String(decoding: safe.utf8.prefix(24), as: UTF8.self)
            let item = RemoteBoardKey(id: key, title: title, legend: prefix + key,
                                      icon: RemoteBoardKey.iconID(entry.kind == "tool" ? entry.target : entry.kind))
            return Binding(item: item, code: code, flags: flags, search: search, launchpad: launchpad,
                           localApp: entry.kind == "app" ? entry.target : nil)
        }
    }

    static func openLaunchpad(search: Bool = false) {
        guard let token else { return }
        let info: [AnyHashable: Any] = [
            "token": token,
            "pid": Int(getpid()), "search": search
        ]
        DistributedNotificationCenter.default().postNotificationName(
            openLaunchpadNotification,
            object: nil,
            userInfo: info,
            deliverImmediately: true
        )
    }

    static func stageFile(at url: URL) {
        guard let token else { return }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        guard isSafeStagingPath(url.path, inDownloadsDir: downloads) else { return }
        let info: [AnyHashable: Any] = [
            "token": token,
            "pid": Int(getpid()),
            "path": url.path
        ]
        DistributedNotificationCenter.default().postNotificationName(
            stageFileNotification,
            object: nil,
            userInfo: info,
            deliverImmediately: true
        )
    }
}
