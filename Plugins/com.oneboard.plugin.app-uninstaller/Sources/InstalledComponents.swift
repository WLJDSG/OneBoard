import Foundation

/// 已安装组件保护与主应用卸载共用同一套包结构遍历。
struct InstalledComponents {
    // 空路径表示多个宿主共用，或存在独立安装的程序。
    private var owners: [String: String] = [:]
    private var inspectingHost = false

    private mutating func record(_ id: String, host: String = "") {
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty, key.utf8.count < 256 else { return }
        if let previous = owners[key], previous != host { owners[key] = "" }
        else { owners[key] = host }
    }

    private init() { inspectingHost = true }

    static func embeddedIDs(in url: URL, id: String, info: [String: Any]? = nil, files: FileManager) -> [String] {
        var index = InstalledComponents()
        let metadata = info ?? plist(url.appendingPathComponent("Contents/Info.plist"))
        if let helpers = metadata?["SMPrivilegedExecutables"] as? [String: Any] {
            for helper in helpers.keys { index.record(helper) }
        }
        index.visit(url, depth: 0, owner: id.lowercased(), host: url.path, files: files)
        return index.owners.keys.filter {
            $0 != id.lowercased() && !PluginApplicationPolicy.protectedID($0)
                && !AppLeftoverScanner.SharedContainers.isProtected($0)
                && $0.split(separator: ".").count >= 2 && !$0.contains("..")
        }.sorted()
    }

    var canCache: Bool { owners.count <= 8192 }
    private static let packages: Set<String> = [
        "app", "appex", "xpc", "plugin", "bundle", "framework", "systemextension", "dext", "kext",
        "qlgenerator", "mdimporter", "prefpane", "service", "component", "vst", "vst3", "inputplugin"
    ]
    private static let folders: Set<String> = [
        "contents", "macos", "plugins", "plug-ins", "helpers", "frameworks", "sharedframeworks",
        "resources", "library", "loginitems", "launchservices", "xpcservices", "systemextensions",
        "extensions", "quicklook", "spotlight", "services", "versions", "launchagents", "launchdaemons"
    ]

    init(home: URL, files: FileManager = .default) {
        var roots = [home.appendingPathComponent("Applications")]
        var libraries = [home.appendingPathComponent("Library")]
        if home.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL {
            roots.append(URL(fileURLWithPath: "/Applications"))
            libraries.append(URL(fileURLWithPath: "/Library"))
        }
        let locations = ["Input Methods", "PreferencePanes", "QuickLook", "Spotlight", "Internet Plug-Ins",
                         "Audio/Plug-Ins", "Services", "Contextual Menu Items", "SystemExtensions", "Extensions"]
        for library in libraries {
            roots += locations.map { library.appendingPathComponent($0) }
            // 孤立的启动项本身也可能是残留，只有程序仍存在时才保护其服务标识。
            for directory in ["LaunchAgents", "LaunchDaemons"] {
                let root = library.appendingPathComponent(directory)
                for url in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                    guard url.pathExtension == "plist", let info = Self.plist(url), let label = info["Label"] as? String,
                          let executable = info["Program"] as? String ?? (info["ProgramArguments"] as? [String])?.first,
                          executable.hasPrefix("/"), !executable.contains("/.Trash/"),
                          !["/usr/bin/", "/bin/", "/sbin/", "/usr/sbin/"].contains(where: executable.hasPrefix),
                          files.isExecutableFile(atPath: executable) else { continue }
                    let host = executable.range(of: ".app/").map { String(executable[..<$0.upperBound].dropLast()) }
                    record(label, host: host.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } ?? "")
                }
            }
            let helpers = library.appendingPathComponent("PrivilegedHelperTools")
            for name in (try? files.contentsOfDirectory(atPath: helpers.path)) ?? [] where name.contains(".") {
                record(name)
            }
        }
        for root in roots {
            visit(root, depth: 0, owner: nil, files: files)
        }
    }

    private static func plist(_ url: URL) -> [String: Any]? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize, size <= 2_097_152,
              let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    // 只进入包结构和组件目录，不遍历应用文档或资源树。每次发现、清理分别读取最新状态。
    private mutating func visit(_ dir: URL, depth: Int, owner: String?, host: String? = nil, files: FileManager) {
        guard depth < 14, !Task.isCancelled,
              let entries = try? files.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                          options: [.skipsHiddenFiles]) else { return }
        let parent = dir.lastPathComponent.lowercased()
        for url in entries {
            if Task.isCancelled { return }
            let name = url.lastPathComponent.lowercased()
            let package = Self.packages.contains(url.pathExtension.lowercased())
            let structural = Self.folders.contains(name) || parent == "versions" || parent == "plugins" || parent == "plug-ins"
            let selector = name.hasSuffix("installerselector")
            let agent = (parent == "launchagents" || parent == "launchdaemons") && url.pathExtension == "plist"
            guard package || structural || selector || agent || (owner == nil && depth < 3) else { continue }
            guard let flags = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  flags.isSymbolicLink == false else { continue }
            if flags.isDirectory != true {
                if agent, let label = Self.plist(url)?["Label"] as? String { record(label, host: host ?? "") }
                // 输入法可能只保留安装器选择程序。必须同时匹配宿主命名空间与安装器名。
                if selector, let owner, files.isExecutableFile(atPath: url.path) {
                    let domain = owner.split(separator: ".").prefix(2)
                    if domain.count == 2 { record(domain.joined(separator: ".") + "." + name.dropLast("selector".count), host: host ?? "") }
                }
                continue
            }
            let root = host ?? (package ? url.resolvingSymlinksInPath().path : nil)
            var next = owner
            if package {
                let info = Self.plist(url.appendingPathComponent("Contents/Info.plist"))
                    ?? Self.plist(url.appendingPathComponent("Info.plist"))
                    ?? Self.plist(url.appendingPathComponent("Resources/Info.plist"))
                if let id = info?["CFBundleIdentifier"] as? String, !id.isEmpty {
                    next = id.lowercased()
                    // 框架本身可能是通用运行库，只收集其内部的辅助程序。
                    if !inspectingHost || url.pathExtension.lowercased() != "framework" {
                        record(id, host: root ?? "")
                    }
                }
                if let helpers = info?["SMPrivilegedExecutables"] as? [String: Any] {
                    for helper in helpers.keys { record(helper, host: root ?? "") }
                }
            }
            visit(url, depth: depth + 1, owner: next, host: root, files: files)
        }
    }

    func contains(_ id: String) -> Bool {
        owners[id.lowercased()] != nil
    }

    func protects(_ url: URL, excluding host: URL? = nil) -> Bool {
        func protected(_ id: String) -> Bool {
            guard let path = owners[id.lowercased()] else { return false }
            return path.isEmpty || (path != host?.path && path != host?.resolvingSymlinksInPath().path)
        }
        if AppLeftoverScanner.isIntegration(url), let owner = AppLeftoverScanner.integrationOwner(url) {
            return protected(owner)
        }
        var name = url.lastPathComponent.lowercased()
        while !name.isEmpty {
            if protected(name) { return true }
            guard let dot = name.lastIndex(of: ".") else { break }
            name.removeSubrange(dot...)
        }
        return false
    }
}
