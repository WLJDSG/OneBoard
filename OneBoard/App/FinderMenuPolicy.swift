import AppKit
import CryptoKit
#if !FINDER_PLUGIN
import OneBoardCore
#endif

extension FinderMenuContext {
    // The aggregate Trash has no writable directory, even when Finder exposes a URL.
    func forMenu(trash: Bool) -> Self {
        trash && selectedItemURLs.isEmpty ? Self(targetedURL: nil, location: .background) : self
    }
}

enum FinderScene: String, CaseIterable {
    case background, file, folder, archive

    init(_ context: FinderMenuContext) {
        let items = context.selectedItemURLs
        if items.isEmpty { self = .background }
        else if items.allSatisfy(\.hasDirectoryPath) { self = .folder }
        else if items.allSatisfy(ArchiveSelection.isArchive) { self = .archive }
        else { self = .file }
    }

    var title: String {
        switch self {
        case .background: return L10n.tr("空白处")
        case .file: return L10n.tr("文件")
        case .folder: return L10n.tr("文件夹")
        case .archive: return L10n.tr("压缩包")
        }
    }

    var defaults: [String] {
        if self == .background {
            return ["新建文件夹", "粘贴项目", "显示简介", "显示", "使用群组", "排序方式", "整理", "整理方式", "查看显示选项", "从 iPhone 或 iPad 导入"]
        }
        let opening = self == .folder ? ["在新标签页中打开", "在新窗口中打开"] : ["打开", "打开方式"]
        let paste = self == .folder ? ["粘贴项目", "精确粘贴项目"] : []
        let importing = self == .folder ? ["从 iPhone 或 iPad 导入"] : []
        let common = ["移到废纸篓", "显示简介", "重新命名", "压缩", "制作副本", "精确复制",
                      "制作替身", "快速查看", "剪切", "拷贝", "共享", "标签"]
        return opening + paste + common.filter { self != .archive || $0 != "压缩" } + importing + ["快速操作", "服务"]
    }
}

/// Store stable categories or opaque identifiers. Finder menu titles may contain filenames.
struct FinderMenuPolicy: Equatable {
    static let enabledKey = "finder_custom_menu_enabled"
    static let hiddenKey = "finder_custom_menu_hidden_v1"
    static let visibilityKey = "finder_custom_menu_show_hidden_toggle"
    private static let orderKey = "finder_custom_menu_order_v1"
    private static let groupKey = "finder_custom_menu_group_extensions"
    var groupExtensions = true
    var order: [String: [String]] = [:]
    var enabled = false

    private static let placementKey = "finder_menu_nested_commands_v1"
    private var placements: [String: Set<String>] = [:]

    func nested(_ id: String, in scene: FinderScene) -> Bool {
        (placements[scene.rawValue] ?? Self.more).contains(Self.alternateKeys[id] ?? id)
    }

    mutating func setNested(_ id: String, in scene: FinderScene, nested: Bool) {
        let key = Self.alternateKeys[id] ?? id
        var group = placements[scene.rawValue] ?? Self.more
        if nested { group.insert(key) } else { group.remove(key) }
        placements[scene.rawValue] = group == Self.more ? nil : group
    }

    func hasCustomPlacement(in scene: FinderScene) -> Bool { placements[scene.rawValue] != nil }

    mutating func reset(_ scene: FinderScene, extensions: Bool) {
        let matches: (String) -> Bool = { $0.hasPrefix("extension.") == extensions }
        hidden[scene.rawValue] = hidden[scene.rawValue]?.filter { !matches($0) }
        order[scene.rawValue]?.removeAll(where: matches)
        if order[scene.rawValue]?.isEmpty == true { order[scene.rawValue] = nil }
        if !extensions { placements[scene.rawValue] = nil }
    }

    static let more: Set<String> = ["制作替身", "标签", "从 iPhone 或 iPad 导入", "快速操作", "服务"]
    static let alternateKeys = ["在新窗口中打开": "在新标签页中打开", "精确粘贴项目": "粘贴项目", "精确复制": "制作副本"]

    func sorted<T>(_ items: [T], scene: FinderScene, id: (T) -> String) -> [T] {
        guard let keys = order[scene.rawValue], !keys.isEmpty else { return items }
        return items.sorted { (keys.firstIndex(of: id($0)) ?? keys.count) < (keys.firstIndex(of: id($1)) ?? keys.count) }
    }

    mutating func move(_ source: String, to target: String, scene: FinderScene, keys: [String]) {
        let source = Self.alternateKeys[source] ?? source
        let target = Self.alternateKeys[target] ?? target
        let external = source.hasPrefix("extension.")
        var next = keys.filter { $0.hasPrefix("extension.") == external && Self.alternateKeys[$0] == nil }
        guard source != target, let from = next.firstIndex(of: source), let to = next.firstIndex(of: target) else { return }
        if !external { setNested(source, in: scene, nested: nested(target, in: scene)) }
        next.insert(next.remove(at: from), at: to)
        let others = (order[scene.rawValue] ?? []).filter { $0.hasPrefix("extension.") != external }
        order[scene.rawValue] = Array((next + others).prefix(256))
    }
    static let visibilityID = "finder.showHidden"
    static let selectionID = "finder.selectionVisibility"
    static func visibilityIDs(in scene: FinderScene) -> [String] {
        scene == .background ? [visibilityID] : [selectionID, visibilityID]
    }
    var visibilityCommand: Bool {
        get { FinderScene.allCases.contains { scene in Self.visibilityIDs(in: scene).contains { shows($0, in: scene) } } }
        set {
            for scene in FinderScene.allCases {
                for id in Self.visibilityIDs(in: scene) { set(id, in: scene, shown: newValue) }
            }
        }
    }
    var hidden: [String: Set<String>] = [:]

    static let excludedInTrash: Set<String> = ["移到废纸篓", "新建文件夹", "粘贴项目", "精确粘贴项目"]
    static let excludedForEjectableVolume: Set<String> = ["移到废纸篓", "剪切"]
    private static func trashKey(_ scene: FinderScene) -> String {
        scene == .background ? "trash.background" : "trash.item"
    }

    // Until edited, Trash follows the existing Finder preferences for that type.
    func forTrash(_ scene: FinderScene) -> Self {
        var copy = self
        let key = Self.trashKey(scene)
        if let value = hidden[key] { copy.hidden[scene.rawValue] = value }
        if let value = placements[key] { copy.placements[scene.rawValue] = value }
        if let value = order[key] { copy.order[scene.rawValue] = value }
        return copy
    }

    mutating func updateTrash(_ scene: FinderScene, from edited: Self) {
        let key = Self.trashKey(scene)
        hidden[key] = edited.hidden[scene.rawValue] ?? []
        placements[key] = edited.placements[scene.rawValue] ?? Self.more
        order[key] = edited.order[scene.rawValue] ?? []
    }

    static func load(_ defaults: UserDefaults = .standard) -> Self {
        var result = Self()
        result.groupExtensions = defaults.object(forKey: groupKey) as? Bool ?? true
        if let saved = defaults.dictionary(forKey: orderKey) as? [String: [String]] {
            for scene in FinderScene.allCases {
                if let keys = saved[scene.rawValue] { result.order[scene.rawValue] = Array(keys.prefix(256)) }
            }
        }
        if let saved = defaults.dictionary(forKey: placementKey) as? [String: [String]] {
            for scene in FinderScene.allCases {
                if let list = saved[scene.rawValue] { result.placements[scene.rawValue] = Set(list.prefix(128)) }
            }
        }
        result.enabled = defaults.bool(forKey: enabledKey)
        if let flags = defaults.dictionary(forKey: hiddenKey) as? [String: [String]] {
            for scene in FinderScene.allCases {
                result.hidden[scene.rawValue] = Set((flags[scene.rawValue] ?? []).prefix(256))
            }
        }
        for key in ["trash.background", "trash.item"] {
            if let values = defaults.dictionary(forKey: hiddenKey)?[key] as? [String] { result.hidden[key] = Set(values.prefix(256)) }
            if let values = defaults.dictionary(forKey: placementKey)?[key] as? [String] { result.placements[key] = Set(values.prefix(128)) }
            if let values = defaults.dictionary(forKey: orderKey)?[key] as? [String] { result.order[key] = Array(values.prefix(256)) }
        }
        if defaults.object(forKey: visibilityKey) as? Bool == false {
            result.visibilityCommand = false
        }
        return result
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(placements.mapValues { $0.sorted() }, forKey: Self.placementKey)
        defaults.set(order, forKey: Self.orderKey)
        defaults.set(groupExtensions, forKey: Self.groupKey)
        defaults.set(enabled, forKey: Self.enabledKey)
        defaults.set(visibilityCommand, forKey: Self.visibilityKey)
        defaults.set(hidden.mapValues { $0.sorted() }, forKey: Self.hiddenKey)
    }

    func shows(_ id: String, in scene: FinderScene) -> Bool {
        if scene == .archive && id == "压缩" { return false }
        return hidden[scene.rawValue]?.contains(id) != true
    }

    mutating func set(_ id: String, in scene: FinderScene, shown: Bool) {
        if shown { hidden[scene.rawValue]?.remove(id) }
        else { hidden[scene.rawValue, default: []].insert(id) }
    }

    // Finder presents alternate labels when Option is pressed. File names vary on every click.
    private static let categories: [(String, [String])] = [
        ("新建文件夹", ["New Folder"]), ("粘贴项目", ["Paste Item", "Paste", "粘贴"]),
        ("显示简介", ["显示检查器", "显示信息", "Get Info", "Show Inspector", "获取信息", "简介"]),
        ("显示", ["View"]), ("使用群组", ["Use Groups"]), ("排序方式", ["Sort By"]),
        ("整理", ["Clean Up"]), ("整理方式", ["Clean Up By"]),
        ("查看显示选项", ["Show View Options"]), ("从 iPhone 或 iPad 导入", ["从iPhone或iPad导入", "Import from iPhone or iPad"]),
        ("在新窗口中打开", ["在新窗口打开", "Open in New Window"]), ("在新标签页中打开", ["Open in New Tab"]),
        ("精确粘贴项目", ["Paste Item Exactly", "Paste Exactly"]), ("精确复制", ["Duplicate Exactly"]),
        ("打开", ["Open"]), ("移到废纸篓", ["Move to Trash", "Move to Bin"]),
        ("重新命名", ["重命名", "Rename"]), ("压缩", ["Compress"]), ("制作副本", ["复制", "Duplicate"]),
        ("制作替身", ["Make Alias"]), ("快速查看", ["快速查看", "幻灯片放映", "Quick Look", "Slideshow"]),
        ("剪切", ["Cut"]), ("拷贝", ["Copy", "将路径名拷贝到剪贴板"]), ("标签", ["Tags", "标记", "标签"]),
        ("服务", ["Services"]), ("共享", ["Share"]), ("快速操作", ["Quick Actions"]),
        ("打开方式", ["Open With"]), ("现在下载", ["Download Now"]), ("移除下载项", ["移除下载", "Remove Download"]),
        ("保留下载", ["Keep Downloaded"]), ("分组方式", ["Group By"]), ("推出", ["Eject"])
    ]

    static func category(_ title: String) -> String? {
        let name = title.trimmingCharacters(in: CharacterSet(charactersIn: ".… "))
        if name.hasPrefix("将“") && name.hasSuffix("拷贝为路径名称") { return "拷贝" }
        for (key, alternatives) in categories {
            for label in [key] + alternatives {
                if name == label { return key }
                guard ["压缩","快速查看","重新命名","拷贝","制作替身","粘贴项目","推出"].contains(key),
                      name.hasPrefix(label) else { continue }
                let suffix = name.dropFirst(label.count).drop(while: { $0.isWhitespace })
                if let first = suffix.first, first.isNumber || "“「\"".contains(first) { return key }
            }
        }
        return nil
    }

    static func identity(title: String, identifier: String) -> String {
        if identifier != "executePlugInCommand:", let key = category(title) { return key }
        let value = identifier.isEmpty || identifier == "executePlugInCommand:" ? title : identifier
        return "item." + SHA256.hash(data: Data(value.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

struct FinderMenuChoice: Identifiable, Equatable, Codable {
    let id: String
    let label: String
    var submenu = false
    var service = false
    var displayTitle: String {
        if isExtension { return label }
        return Self.localizedTitle(label)
    }

    static func localizedTitle(_ key: String) -> String {
        // Keep Finder selectors and saved visibility/order keyed by the original category.
        switch key {
        case "重新命名": L10n.tr("重命名")
        case "粘贴项目": L10n.tr("粘贴")
        case "精确粘贴项目": L10n.tr("精确粘贴")
        default: L10n.tr(key)
        }
    }

    var isExtension: Bool { id.hasPrefix("extension.") }
}

/// Template previews are temporary. The extension registry stores only bounded, reusable
/// command labels and identifiers. AX objects and the selection never leave the controller.
@MainActor
final class FinderMenuCatalog: ObservableObject {
    static let shared = FinderMenuCatalog()
    @Published private(set) var samples: [FinderScene: [FinderMenuChoice]] = [:]
    @Published private(set) var extensions: [FinderScene: [FinderMenuChoice]] = [:]
    private let defaults: UserDefaults
    private static let registryKey = "finder_extension_commands_v1."
    private static let refreshKey = "finder_extension_refresh_v1"
    private var needsRefresh = Set<FinderScene>()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        needsRefresh = Set((defaults.stringArray(forKey: Self.refreshKey) ?? []).compactMap(FinderScene.init(rawValue:)))
        for scene in FinderScene.allCases {
            guard let data = defaults.data(forKey: Self.registryKey + scene.rawValue),
                  data.count <= 65536, let saved = try? JSONDecoder().decode([FinderMenuChoice].self, from: data),
                  saved.count <= 48, Set(saved.map(\.id)).count == saved.count,
                  saved.allSatisfy({ $0.isExtension && $0.label.utf8.count <= 256 }) else { continue }
            extensions[scene] = saved
        }
    }

    // PluginKit returns registrations, never menu titles. Keep only a stable
    // digest so changes in order cannot trigger needless refreshes.
    nonisolated static func registrationDigest(_ output: String) -> Data? {
        guard output.utf8.count <= 262144 else { return nil }
        let rows = output.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        guard rows.count <= 1024, rows.allSatisfy({ $0.contains("(") && $0.hasSuffix(")") }) else { return nil }
        return Data(SHA256.hash(data: Data(Set(rows).sorted().joined(separator: "\n").utf8)))
    }

    func updateRegistrations(_ digest: Data?) -> Bool {
        let key = "finder_sync_registration_digest_v1"
        guard let digest, defaults.data(forKey: key) != digest else { return false }
        defaults.set(digest, forKey: key)
        invalidateExtensions()
        return true
    }

    func invalidateExtensions() {
        guard needsRefresh.count != FinderScene.allCases.count else { return }
        needsRefresh = Set(FinderScene.allCases)
        defaults.set(needsRefresh.map(\.rawValue), forKey: Self.refreshKey)
    }

    func needsDiscovery(_ scene: FinderScene) -> Bool {
        extensions[scene] == nil || needsRefresh.contains(scene)
    }

    func recordServices(_ services: [FinderMenuChoice], context: FinderMenuContext) {
        let scene = FinderScene(context)
        guard scene != .background else { return }
        let existing = extensions[scene] ?? []
        let plugins = existing.filter { !$0.service }
        let names = Set(plugins.map(\.label))
        let filtered = services.filter { $0.service && !names.contains($0.label) }
        if extensions[scene] == nil, needsRefresh.insert(scene).inserted {
            defaults.set(needsRefresh.map(\.rawValue), forKey: Self.refreshKey)
        }
        recordExtensions(filtered, context: context, preserving: plugins)
    }

    func recordExtensions(_ items: [FinderMenuChoice], context: FinderMenuContext, preserving plugins: [FinderMenuChoice]? = nil) {
        let scene = FinderScene(context)
        let urls = context.selectedItemURLs + [context.directoryURL].compactMap { $0 }
        let names = Set(urls.flatMap { [$0.lastPathComponent, $0.deletingPathExtension().lastPathComponent] }
            .filter { !$0.isEmpty })
        var ids = Set<String>()
        let commands = (plugins ?? []) + Array(items.filter { item in
            let title = item.label
            guard item.isExtension, !title.isEmpty, title.utf8.count <= 256,
                  title.rangeOfCharacter(from: .controlCharacters) == nil,
                  !title.contains("/"), !title.contains("file:"), !title.contains("“"), !title.contains("「"),
                  !names.contains(where: { title.localizedCaseInsensitiveContains($0) }) else { return false }
            return ids.insert(item.id).inserted
        }.prefix(max(0, 48 - (plugins?.count ?? 0))))
        if plugins == nil, needsRefresh.remove(scene) != nil {
            defaults.set(needsRefresh.map(\.rawValue), forKey: Self.refreshKey)
        }
        guard commands != extensions[scene], let data = try? JSONEncoder().encode(commands) else { return }
        defaults.set(data, forKey: Self.registryKey + scene.rawValue)
        extensions[scene] = commands
    }

    private var expiry: Timer?
    func record(_ items: [FinderMenuChoice], scene: FinderScene) {
        var ids = Set<String>()
        let sample = items.prefix(128).filter { ids.insert($0.id).inserted }
        if samples[scene] != sample { samples[scene] = sample }
        expiry?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.samples.removeAll() }
        }
        timer.tolerance = 10
        expiry = timer
    }
    func clear() {
        expiry?.invalidate()
        expiry = nil
        samples.removeAll()
    }
}
