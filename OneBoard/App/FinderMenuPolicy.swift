import AppKit
import CryptoKit
import OneBoardCore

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
                      "制作替身", "快速查看", "拷贝", "共享", "标签"]
        return opening + paste + common + importing + ["快速操作", "服务"]
    }
}

/// Store stable categories or opaque identifiers. Finder menu titles may contain filenames.
struct FinderMenuPolicy: Equatable {
    static let enabledKey = "finder_custom_menu_enabled"
    static let hiddenKey = "finder_custom_menu_hidden_v1"
    static let visibilityKey = "finder_custom_menu_show_hidden_toggle"
    var enabled = false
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

    static func load(_ defaults: UserDefaults = .standard) -> Self {
        var result = Self()
        result.enabled = defaults.bool(forKey: enabledKey)
        if let flags = defaults.dictionary(forKey: hiddenKey) as? [String: [String]] {
            for scene in FinderScene.allCases {
                result.hidden[scene.rawValue] = Set((flags[scene.rawValue] ?? []).prefix(256))
            }
        }
        if defaults.object(forKey: visibilityKey) as? Bool == false {
            result.visibilityCommand = false
        }
        return result
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: Self.enabledKey)
        defaults.set(visibilityCommand, forKey: Self.visibilityKey)
        defaults.set(hidden.mapValues { $0.sorted() }, forKey: Self.hiddenKey)
    }

    func shows(_ id: String, in scene: FinderScene) -> Bool {
        hidden[scene.rawValue]?.contains(id) != true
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
        ("重新命名", ["Rename"]), ("压缩", ["Compress"]), ("制作副本", ["复制", "Duplicate"]),
        ("制作替身", ["Make Alias"]), ("快速查看", ["快速查看", "幻灯片放映", "Quick Look", "Slideshow"]),
        ("拷贝", ["Copy", "将路径名拷贝到剪贴板"]), ("标签", ["Tags", "标记", "标签"]),
        ("服务", ["Services"]), ("共享", ["Share"]), ("快速操作", ["Quick Actions"]),
        ("打开方式", ["Open With"]), ("现在下载", ["Download Now"]), ("移除下载项", ["移除下载", "Remove Download"]),
        ("保留下载", ["Keep Downloaded"]), ("分组方式", ["Group By"])
    ]

    static func category(_ title: String) -> String? {
        let name = title.trimmingCharacters(in: CharacterSet(charactersIn: ".… "))
        if name.hasPrefix("将“") && name.hasSuffix("拷贝为路径名称") { return "拷贝" }
        for (key, alternatives) in categories {
            for label in [key] + alternatives {
                if name == label { return key }
                guard ["压缩","快速查看","重新命名","拷贝","制作替身","粘贴项目"].contains(key),
                      name.hasPrefix(label) else { continue }
                let suffix = name.dropFirst(label.count).drop(while: { $0.isWhitespace })
                if let first = suffix.first, first.isNumber || "“「\"".contains(first) { return key }
            }
        }
        return nil
    }

    static func identity(title: String, identifier: String) -> String {
        if let key = category(title) { return key }
        let value = identifier.isEmpty || identifier == "executePlugInCommand:" ? title : identifier
        return "item." + SHA256.hash(data: Data(value.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

struct FinderMenuChoice: Identifiable, Equatable {
    let id: String
    let label: String
    var submenu = false
}

/// One bounded snapshot per scene for the editor, never persisted. Purge when disabled.
@MainActor
final class FinderMenuCatalog: ObservableObject {
    static let shared = FinderMenuCatalog()
    @Published private(set) var samples: [FinderScene: [FinderMenuChoice]] = [:]
    private var expiry: Timer?
    func record(_ items: [FinderMenuChoice], scene: FinderScene) {
        var ids = Set<String>()
        let sample = items.prefix(128).filter { ids.insert($0.id).inserted }
        if samples[scene] != sample { samples[scene] = sample }
        expiry?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear() }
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
