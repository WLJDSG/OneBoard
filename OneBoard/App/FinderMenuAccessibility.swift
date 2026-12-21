import AppKit
import OneBoardCore
import ApplicationServices

/// Limit accessibility reads to the Finder menu, hit item and selection. Never traverse the file tree.
struct FinderAX {
    let ref: AXUIElement

    init(_ ref: AXUIElement) { self.ref = ref }
    func value(_ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ref, key as CFString, &value) == .success else { return nil }
        return value
    }
    func element(_ key: String) -> FinderAX? {
        guard let raw = value(key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return FinderAX(raw as! AXUIElement)
    }
    func list(_ key: String = "AXChildren", limit: Int = 128) -> [FinderAX] {
        var raw: CFArray?
        guard AXUIElementCopyAttributeValues(ref, key as CFString, 0, limit, &raw) == .success,
              let children = raw as? [AXUIElement] else { return [] }
        return children.map(FinderAX.init)
    }
    func string(_ key: String) -> String { value(key) as? String ?? "" }
    var role: String { string("AXRole") }
    var parent: FinderAX? { element("AXParent") }
    func file(_ key: String) -> URL? {
        let raw = value(key)
        if key == "AXDocument", let path = raw as? String, path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        guard let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:)), url.isFileURL else { return nil }
        return url
    }
    func perform(_ action: String) -> Bool {
        AXUIElementPerformAction(ref, action as CFString) == .success
    }
    func hit(_ pt: CGPoint) -> FinderAX? {
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(ref, Float(pt.x), Float(pt.y), &element) == .success,
              let element else { return nil }
        return FinderAX(element)
    }
    var center: CGPoint? {
        guard let rawPosition = value("AXPosition"), CFGetTypeID(rawPosition) == AXValueGetTypeID(),
              let rawSize = value("AXSize"), CFGetTypeID(rawSize) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPosition as! AXValue, .cgPoint, &origin),
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        let rect = CGRect(origin: origin, size: size)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    func ancestors(limit: Int = 10) -> [FinderAX] {
        var nodes = [self]
        while nodes.count < limit, let parent = nodes.last?.parent {
            nodes.append(parent)
            if parent.role == "AXWindow" || parent.role == "AXApplication" { break }
        }
        return nodes
    }
    func menu() -> FinderAX? {
        if role == "AXMenu" { return self }
        if role == "AXMenuItem" { return parent }
        return nil
    }
    func matches(_ other: FinderAX) -> Bool { CFEqual(ref, other.ref) }

    struct Descriptor {
        var title: String
        var identifier: String
        var enabled: Bool
        var checked: Bool
        var submenu: FinderAX?
        var role: String
        var separator: Bool { title.isEmpty && submenu == nil && !enabled }
    }
    func describe() -> Descriptor? {
        let keys = ["AXTitle","AXIdentifier","AXEnabled","AXMenuItemMarkChar","AXChildren","AXRole","AXDescription"]
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(ref, keys as CFArray, [], &raw) == .success,
              let attrs = raw as? [Any], attrs.count == keys.count else { return nil }
        let text = attrs[0] as? String ?? ""
        let child = (attrs[4] as? [AXUIElement])?.first.map(FinderAX.init)
        return Descriptor(title: text.isEmpty ? (attrs[6] as? String ?? "") : text,
                          identifier: attrs[1] as? String ?? "", enabled: attrs[2] as? Bool ?? true,
                          checked: !(attrs[3] as? String ?? "").isEmpty,
                          submenu: child?.role == "AXMenu" ? child : nil, role: attrs[5] as? String ?? "")
    }

    var selected: [FinderAX] {
        let children = list("AXSelectedChildren", limit: 513)
        return children.isEmpty ? list("AXSelectedRows", limit: 513) : children
    }

    // Reuse the selected AX objects, including iCloud items that expose no filesystem URL.
    func stillSelects(_ original: [FinderAX]) -> Bool {
        guard !original.isEmpty else { return false }
        let current = selected
        return current.count == original.count && zip(current, original).allSatisfy { $0.matches($1) }
    }

    // Finder exposes selector IDs on contextual commands, but often only titles
    // on the File/Edit menu. Never resolve a destructive or third-party command by title.
    static func barTitleMatches(_ source: Descriptor, candidate: Descriptor) -> Bool {
        guard source.enabled, candidate.enabled, candidate.submenu == nil,
              candidate.identifier.isEmpty || candidate.identifier == source.identifier else { return false }
        switch source.identifier {
        case "cmdOpenInNewTab:", "cmdOpen:", "cmdShowStaticInfo:", "cmdShowInspector:",
             "cmdRename:", "cmdDuplicate:", "cmdDuplicateExactly:", "cmdMakeAlias:",
             "cmdQuickLook:", "cmdSlideshow:", "copy:", "cmdCopyAsPathname:", "cmdShare:":
            return !source.title.isEmpty && source.title == candidate.title
        case "cmdArchive:":
            return FinderMenuPolicy.category(source.title) == "压缩" &&
                   (candidate.title == "压缩" || candidate.title == "Compress")
        default: return false
        }
    }

    // Read only the Finder application's Services submenu. AX child queries
    // populate it without AXPress, AXShowMenu or synthetic input.
    func selectedServices() -> [FinderNativeEntry]? {
        guard let bar = element("AXMenuBar"),
              let group = bar.list(limit: 3).first(where: { ["Finder", "访达", "訪達"].contains($0.string("AXTitle")) }),
              let menu = group.list(limit: 1).first,
              let services = menu.list(limit: 32).first(where: {
                  ["Services", "服务", "服務"].contains($0.string("AXTitle"))
              })?.list(limit: 1).first,
              let entries = FinderNativeEntry.entries(services),
              entries.contains(where: { $0.descriptor.identifier == "_configureServicesMenu:" }) else { return nil }
        return entries
    }

    func pressBarCommand(_ source: Descriptor, stillValid: () -> Bool) -> Bool {
        guard source.enabled, source.submenu == nil, let bar = element("AXMenuBar") else { return false }
        let edit = source.identifier == "copy:" || source.identifier == "cmdCopyAsPathname:"
        let titles = edit ? ["Edit", "编辑", "編輯"] : ["File", "文件", "檔案"]
        let groups = bar.list(limit: 20)
        guard let group = groups.first(where: { titles.contains($0.string("AXTitle")) }) else { return false }

        func findCommand(_ menu: FinderAX) -> FinderAX? {
            let entries = menu.list(limit: 128)
            let candidates = entries.filter { item in
                guard let candidate = item.describe(), candidate.enabled, candidate.submenu == nil else { return false }
                if !source.identifier.isEmpty && source.identifier == candidate.identifier { return true }
                return Self.barTitleMatches(source, candidate: candidate)
            }
            return candidates.count == 1 ? candidates.first : nil
        }

        // Never open a lazily generated menu bar group. Finder can leave it
        // tracking after focus has returned to the content view.
        guard let menu = group.list(limit: 1).first, let match = findCommand(menu), stillValid() else { return false }
        return match.perform("AXPress")
    }

    /// Only explicit file URLs are valid. A display name can hide an extension or be localized.
    func selection(background: Bool, owner: FinderAX? = nil, inspectIcons: Bool = false) -> FinderMenuContext? {
        let focused = element("AXFocusedUIElement")
        let window = owner?.element("AXWindow") ?? element("AXFocusedWindow")
        let root = window?.file("AXDocument") ?? window?.file("AXURL")
            ?? window?.element("AXProxy")?.file("AXURL")
        if background {
            // Finder can omit the trailing slash on a window or container URL.
            let container = owner.flatMap { node in
                ["AXList", "AXOutline", "AXTable", "AXScrollArea"].contains(node.role) ? node.file("AXURL") : nil
            }
            if let directory = root ?? container {
                return FinderMenuContext(targetedURL: directory, location: .background)
            }
            guard inspectIcons, let owner, let window, owner.string("AXSubrole") == "AXCollectionList",
                  (owner.element("AXWindow") ?? owner.ancestors().last)?.matches(window) == true, !window.isTrashWindow else { return nil }
            return owner.iconBackground(in: window)
        }
        var nodes = (owner.map { [$0] } ?? []) + (focused?.ancestors() ?? [])
        if let window {
            for area in window.list(limit: 24) where area.role == "AXScrollArea" {
                nodes += area.list(limit: 6) + [area]
            }
        }
        for node in nodes where ["AXList", "AXOutline", "AXTable", "AXGrid", "AXBrowser", "AXScrollArea", "AXGroup", "AXCollection"].contains(node.role) {
            var rows = node.list("AXSelectedChildren", limit: 513)
            if rows.isEmpty { rows = node.list("AXSelectedRows", limit: 513) }
            guard !rows.isEmpty, rows.count <= 512 else { continue }
            var urls: [URL] = []
            for row in rows {
                guard let file = row.file("AXURL") ?? row.list(limit: 6).compactMap({ $0.file("AXURL") }).first else { return nil }
                urls.append(file)
            }
            return FinderMenuContext(targetedURL: root, selectedItemURLs: urls)
        }
        return nil
    }
}

struct FinderNativeEntry {
    let descriptor: FinderAX.Descriptor
    let element: FinderAX
    // Child elements often become invalid immediately after Finder closes its popup.
    var children: [FinderNativeEntry] = []
    var choice: FinderMenuChoice {
        let title = descriptor.title
        return FinderMenuChoice(id: FinderMenuPolicy.identity(title: title, identifier: descriptor.identifier),
                                label: FinderMenuPolicy.category(title) ?? title, submenu: descriptor.submenu != nil || !children.isEmpty)
    }
    static func entries(_ menu: FinderAX) -> [Self]? {
        let nodes = menu.list(limit: 129)
        guard !nodes.isEmpty && nodes.count <= 128 else { return nil }
        var entries: [Self] = []
        for node in nodes {
            guard let info = node.describe() else { return nil }
            entries.append(Self(descriptor: info, element: node))
        }
        return entries
    }
    /// Read only the visible menu hierarchy, including Finder's custom tag controls.
    func childEntries() -> [Self] {
        if let submenu = descriptor.submenu { return Self.entries(submenu) ?? [] }
        guard descriptor.identifier == "cmdSetLabel:" else { return [] }
        return element.list(limit: 12).flatMap { child -> [FinderAX] in
            child.role == "AXButton" ? [child] : child.list(limit: 32)
        }.compactMap { control in
            guard let info = control.describe(), ["AXRadioButton", "AXButton"].contains(info.role),
                  !info.title.isEmpty else { return nil }
            return Self(descriptor: info, element: control)
        }
    }

    static func capture(_ entries: [Self], budget: inout Int, depth: Int = 0) -> [Self] {
        guard depth < 3 else { return entries }
        return entries.map { entry in
            guard budget > 0, !entry.isService else { return entry }
            let children = entry.childEntries()
            guard !children.isEmpty, children.count <= budget else { return entry }
            budget -= children.count
            var result = entry
            result.children = capture(children, budget: &budget, depth: depth + 1)
            return result
        }
    }

    // Repeated commands (e.g. Import from iPhone/iPad) are only unambiguous when
    // the group headers and their order are identical to the displayed snapshot.
    func resolved(in entries: [Self], original: [Self]) -> Self? {
        let candidates = entries.filter { matches($0) }
        if candidates.count == 1 && original.filter({ matches($0) }).count == 1 { return candidates[0] }
        guard !candidates.isEmpty, original.count == entries.count,
              zip(original, entries).allSatisfy({ $0.matches($1) }),
              let index = original.firstIndex(where: { $0.element.matches(element) }) else { return nil }
        return entries[index]
    }

    var isBackgroundMarker: Bool {
        choice.id == "新建文件夹" || choice.id == "查看显示选项" || descriptor.identifier == "cmdNewFolder:"
    }
    var isSelectionMarker: Bool {
        ["打开","在新窗口中打开","在新标签页中打开","移到废纸篓","重新命名","制作替身","压缩","快速查看","拷贝"].contains(choice.id)
    }
    var isService: Bool {
        descriptor.title == "OneBoard 文件操作…" || descriptor.title == "OneBoard File Actions…"
    }
    func matches(_ other: Self) -> Bool {
        descriptor.title == other.descriptor.title && descriptor.identifier == other.descriptor.identifier
    }
}

extension FinderAX {
    struct ContentTarget {
        let context: FinderMenuContext
        let window: FinderAX
        let owner: FinderAX
        let rows: [FinderAX]
    }

    static func inTrash(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let parts = url.standardizedFileURL.pathComponents
        if parts.starts(with: FileManager.default.homeDirectoryForCurrentUser.pathComponents + [".Trash"]) { return true }
        let volumeTrash = [".Trashes", String(getuid())]
        return parts.starts(with: ["/"] + volumeTrash) ||
            (parts.starts(with: ["/", "Volumes"]) && parts.dropFirst(3).starts(with: volumeTrash))
    }

    // Finder's aggregate Trash often has no AXDocument. A title alone could be
    // an ordinary folder, so also require the Empty button in the content header.
    var isTrashWindow: Bool {
        if let url = file("AXDocument") ?? file("AXURL") { return Self.inTrash(url) }
        guard ["废纸篓", "廢紙簍", "垃圾桶", "Trash", "Bin"].contains(string("AXTitle")) else { return false }
        let groups = list(limit: 16).filter { $0.role == "AXSplitGroup" }
        let content = groups.flatMap { $0.list(limit: 8) }.filter { $0.role == "AXSplitGroup" }
        return (groups + content).contains { group in
            group.list(limit: 12).contains {
                $0.role == "AXButton" && ["清倒", "清空", "Empty", "Empty Trash", "Empty Bin"].contains($0.string("AXTitle"))
            }
        }
    }

    struct ContentHit {
        let window: FinderAX
        let owner: FinderAX
        let row: FinderAX?
    }

    /// Only verified content lists in the focused document window. Never derive paths from labels.
    func contentHit(_ hit: FinderAX) -> ContentHit? {
        let chain = hit.ancestors()
        guard let window = chain.last, window.role == "AXWindow",
              element("AXFocusedWindow")?.matches(window) == true,
              let owner = chain.first(where: { $0.string("AXSubrole") == "AXCollectionList" ||
                  ["AXTable", "AXOutline"].contains($0.role) }),
              !chain.contains(where: { ["AXToolbar", "AXMenu", "AXButton", "AXScrollBar"].contains($0.role) }),
              owner.string("AXSubrole") != "AXSourceList" else { return nil }
        if hit.role == "AXTextField", hit.value("AXFocused") as? Bool != false { return nil }
        let icons = owner.role == "AXList"
        // Finder's sidebar also uses AXOutline and AXOutlineRow. The document list
        // is under a second split group, even when its name column is the only column.
        guard icons || chain.filter({ $0.role == "AXSplitGroup" }).count >= 2 else { return nil }
        let row = chain.first { node in
            icons ? node.role == "AXGroup" && node.parent?.string("AXSubrole") == "AXSectionList" : node.role == "AXRow"
        }
        guard row != nil || hit.matches(owner) || hit.string("AXSubrole") == "AXSectionList" else { return nil }
        return ContentHit(window: window, owner: owner, row: row)
    }

    // Icon views may omit AXDocument and AXProxy. Only use direct child URLs
    // from this collection, never a sidebar selection or a path built from the title.
    private func iconBackground(in window: FinderAX) -> FinderMenuContext? {
        let title = window.string("AXTitle")
        guard !title.isEmpty else { return nil }
        var urls: [URL] = []
        for section in list(limit: 4) where section.string("AXSubrole") == "AXSectionList" {
            for icon in section.list(limit: 4) where icon.role == "AXGroup" {
                guard let url = icon.fileURL else { return nil }
                urls.append(url)
            }
        }
        guard window.string("AXTitle") == title else { return nil }
        return Self.iconBackground(title: title, children: urls)
    }

    static func iconBackground(title: String, children: [URL]) -> FinderMenuContext? {
        guard let first = children.first, first.isFileURL else { return nil }
        let directory = first.standardizedFileURL.deletingLastPathComponent()
        guard !title.isEmpty, directory.lastPathComponent == title, !FinderAX.inTrash(directory),
              children.allSatisfy({ $0.isFileURL && $0.standardizedFileURL.deletingLastPathComponent().path == directory.path })
        else { return nil }
        return FinderMenuContext(targetedURL: directory, location: .background)
    }

    // Resolve files and change selection only after a completed click.
    func contentTarget(_ hit: ContentHit) -> ContentTarget? {
        let window = hit.window, owner = hit.owner
        guard element("AXFocusedWindow")?.matches(window) == true else { return nil }
        let directory = selection(background: true, owner: owner, inspectIcons: hit.row == nil)
        let key = owner.role == "AXList" ? "AXSelectedChildren" : "AXSelectedRows"
        guard let row = hit.row else {
            return ContentTarget(context: directory ?? FinderMenuContext(targetedURL: nil, location: .background), window: window, owner: owner, rows: [])
        }
        guard row.fileURL != nil else { return nil }
        var rows = owner.selected
        if !rows.contains(where: { $0.matches(row) }) {
            guard AXUIElementSetAttributeValue(owner.ref, key as CFString, [row.ref] as CFArray) == .success else { return nil }
            rows = owner.selected
            guard rows.count == 1, rows[0].matches(row) else { return nil }
        }
        guard rows.count <= 512 else { return nil }
        let urls = rows.compactMap(\.fileURL)
        guard urls.count == rows.count, Set(urls).count == urls.count else { return nil }
        let context = FinderMenuContext(targetedURL: directory?.directoryURL, selectedItemURLs: urls)
        return ContentTarget(context: context, window: window, owner: owner, rows: rows)
    }

    var fileURL: URL? {
        if let url = file("AXURL") { return url }
        for child in list(limit: 8) {
            if let url = child.file("AXURL") { return url }
            if child.role == "AXCell", let url = child.list(limit: 6).compactMap({ $0.file("AXURL") }).first { return url }
        }
        return nil
    }
}

extension FinderNativeEntry {
    // Only static selectors are synthesized. Lazy Finder services are opened in Finder on demand.
    static func templates(_ scene: FinderScene, owner: FinderAX) -> [Self] {
        let selectors = [
            "新建文件夹": "cmdNewFolderAtMouseLocation:", "粘贴项目": "paste:", "精确粘贴项目": "cmdPasteExactly:",
            "显示简介": "cmdShowStaticInfo:", "使用群组": "cmdUseGroupsOrStacks:", "查看显示选项": "cmdToggleViewOptions:",
            "在新标签页中打开": "cmdOpenInNewTab:", "在新窗口中打开": "cmdOpenInNewWindow:",
            "打开": "cmdOpen:", "打开方式": "cmdOpenWith:", "移到废纸篓": "cmdMoveToTrash:",
            "重新命名": "cmdRename:", "压缩": "cmdArchive:", "制作副本": "cmdDuplicate:",
            "精确复制": "cmdDuplicateExactly:", "制作替身": "cmdMakeAlias:", "快速查看": "cmdQuickLook:",
            "拷贝": "copy:", "共享": "cmdShare:", "标签": "cmdSetLabel:",
            "从 iPhone 或 iPad 导入": "NSMenuItemImportFromDeviceIdentifier"
        ]
        let sortKeys = ["名称", "种类", "上次打开日期", "添加日期", "修改日期", "创建日期", "大小", "标签"]
        let children = ["显示": ["图标视图", "列表视图", "分栏视图", "画廊视图"],
                        "排序方式": ["无", "吸附到网格"] + sortKeys, "整理方式": sortKeys]
        return scene.defaults.map { key in
            let options = (children[key] ?? []).map { title in
                Self(descriptor: .init(title: title, identifier: "", enabled: true, checked: false,
                                       submenu: nil, role: "FinderTemplateOption"), element: owner)
            }
            return Self(descriptor: .init(title: key, identifier: selectors[key] ?? "", enabled: true,
                                          checked: false, submenu: nil, role: "FinderTemplate"), element: owner, children: options)
        }
    }

    func resolveCommand(in entries: [Self], original: [Self]) -> Self? {
        if descriptor.role == "FinderTemplateOption" {
            let titles = [descriptor.title, L10n.english[descriptor.title] ?? descriptor.title]
            let candidates = entries.filter {
                titles.contains($0.descriptor.title) && $0.descriptor.identifier != "executePlugInCommand:"
            }
            return candidates.count == 1 ? candidates.first : nil
        }
        if descriptor.role == "FinderExtensionTemplate" {
            guard ["executePlugInCommand:", "_processRequest:"].contains(descriptor.identifier) else { return nil }
            let candidates = entries.filter { $0.matches(self) }
            return candidates.count == 1 ? candidates.first : nil
        }
        guard descriptor.role == "FinderTemplate" else { return resolved(in: entries, original: original) }
        let matches = entries.filter { candidate in
            guard candidate.descriptor.identifier != "executePlugInCommand:" else { return false }
            if !descriptor.identifier.isEmpty { return descriptor.identifier == candidate.descriptor.identifier }
            return candidate.choice.id == choice.id && (candidate.descriptor.submenu != nil || choice.id == "整理")
        }
        return matches.count == 1 ? matches.first : nil
    }
}

extension FinderNativeEntry {
    // AppKit displays the adjacent alternate in the same row, including while tracking.
    var alternate: Self? {
        let title: String
        let identifier: String
        switch descriptor.identifier {
        case "cmdOpenInNewTab:": (title, identifier) = ("在新窗口中打开", "cmdOpenInNewWindow:")
        case "paste:": (title, identifier) = ("精确粘贴项目", "cmdPasteExactly:")
        case "cmdDuplicate:": (title, identifier) = ("精确复制", "cmdDuplicateExactly:")
        case "cmdShowStaticInfo:": (title, identifier) = ("显示检查器", "cmdShowInspector:")
        case "cmdArchive:": (title, identifier) = ("压缩", "cmdArchiveWithOptions:")
        case "cmdQuickLook:": (title, identifier) = ("幻灯片放映", "cmdSlideshow:")
        case "copy:": (title, identifier) = ("拷贝为路径名称", "cmdCopyAsPathname:")
        default: return nil
        }
        var info = descriptor
        info.title = title
        info.identifier = identifier
        return Self(descriptor: info, element: element)
    }

    var modifiers: NSEvent.ModifierFlags {
        switch descriptor.identifier {
        case "cmdPasteExactly:", "cmdDuplicateExactly:": return [.option, .shift]
        case "cmdOpenInNewWindow:", "cmdShowInspector:", "cmdArchiveWithOptions:",
             "cmdSlideshow:", "cmdCopyAsPathname:": return [.option]
        default: return []
        }
    }

    var eventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        return flags
    }
}
