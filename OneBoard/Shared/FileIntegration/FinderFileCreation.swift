import AppKit
import Foundation

struct FinderFileKind: RawRepresentable, Hashable, CaseIterable {
    let rawValue: String
    init?(rawValue: String) {
        guard rawValue.count <= 32,
              rawValue.range(of: "\\A[A-Za-z0-9]+(?:[._-][A-Za-z0-9]+)*\\z", options: .regularExpression) != nil else { return nil }
        self.rawValue = rawValue.lowercased()
    }
    static let txt = Self(rawValue: "txt")!
    static let docx = Self(rawValue: "docx")!
    static let xlsx = Self(rawValue: "xlsx")!
    static let allCases = ["txt", "md", "rtf", "xml", "json", "csv", "html", "yaml", "sql", "js", "ts", "py", "swift", "docx", "xlsx"].compactMap(Self.init(rawValue:))
    var title: String {
        let names = ["txt": "文本文档", "md": "Markdown", "rtf": "富文本", "xml": "XML", "json": "JSON", "csv": "CSV 表格", "html": "HTML", "docx": "Word 文档", "xlsx": "Excel 表格"]
        return "\(names[rawValue] ?? rawValue.uppercased()) (.\(rawValue))"
    }
}

enum FinderTerminalApp: String, CaseIterable, Equatable, Identifiable {
    case terminal
    case iterm2
    case warp
    case ghostty

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .terminal: return "Terminal"
        case .iterm2: return "iTerm2"
        case .warp: return "Warp"
        case .ghostty: return "Ghostty"
        }
    }

    var bundleIdentifier: String {
        switch self {
        case .terminal: return "com.apple.Terminal"
        case .iterm2: return "com.googlecode.iterm2"
        case .warp: return "dev.warp.Warp-Stable"
        case .ghostty: return "com.mitchellh.ghostty"
        }
    }

    var fallbackApplicationURL: URL {
        switch self {
        case .terminal:
            return URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app", isDirectory: true)
        case .iterm2:
            return URL(fileURLWithPath: "/Applications/iTerm.app", isDirectory: true)
        case .warp:
            return URL(fileURLWithPath: "/Applications/Warp.app", isDirectory: true)
        case .ghostty:
            return URL(fileURLWithPath: "/Applications/Ghostty.app", isDirectory: true)
        }
    }
}

enum FinderCopyPathFormat: String, CaseIterable, Equatable, Identifiable {
    case raw
    case shellEscaped

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .raw: return "原始路径"
        case .shellEscaped: return "Shell 转义"
        }
    }

    func format(urls: [URL]) -> String {
        urls.map { format(path: $0.path) }.joined(separator: "\n")
    }

    func format(path: String) -> String {
        switch self {
        case .raw:
            return path
        case .shellEscaped:
            let safeCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/_.-:+@")
            if !path.isEmpty && path.unicodeScalars.allSatisfy({ safeCharacters.contains($0) }) {
                return path
            }
            return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
    }
}

enum FinderOCRMode: String, CaseIterable, Equatable, Identifiable {
    case recognize
    case translate

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .recognize: return "识别文字"
        case .translate: return "识图并翻译"
        }
    }

    var menuTitle: String {
        switch self {
        case .recognize: return "OCR 识别文字"
        case .translate: return "OCR 识别并翻译"
        }
    }
}

enum FinderActionKind: String, CaseIterable, Identifiable {
    case terminal, copyPath, newFile, ocr, pack, extract, archivePreview, knowledgeBase
    var id: Self { self }

    var enabledKey: WritableKeyPath<FinderContextMenuSettings, Bool> {
        switch self {
        case .terminal: \.terminalEnabled
        case .copyPath: \.copyPathEnabled
        case .newFile: \.newFileEnabled
        case .ocr: \.ocrEnabled
        case .pack: \.packEnabled
        case .extract: \.extractEnabled
        case .archivePreview: \.archivePreviewEnabled
        case .knowledgeBase: \.knowledgeBaseEnabled
        }
    }

    static func normalized(_ stored: [String]) -> [Self] {
        var seen = Set<Self>()
        return (stored.compactMap(Self.init(rawValue:)) + allCases).filter { seen.insert($0).inserted }
    }
}

struct FinderContextMenuSettings: Equatable {
    static let appGroupID = "group.com.oneboard.mac"
    static let defaultFileTypes = ["txt", "docx", "xlsx"]

    enum Keys {
        static let actionOrder = "finder_menu_action_order_v1"
        static let masterEnabled = "finder_menu_master_enabled"
        static let newFileEnabled = "finder_menu_new_file_enabled"
        static let terminalEnabled = "finder_menu_terminal_enabled"
        static let preferredTerminal = "finder_menu_preferred_terminal"
        static let copyPathEnabled = "finder_menu_copy_path_enabled"
        static let copyPathFormat = "finder_menu_copy_path_format"
        static let ocrEnabled = "finder_menu_ocr_enabled"
        static let ocrMode = "finder_menu_ocr_mode"
        static let knowledgeBaseEnabled = "finder_menu_kb_enabled"
        static let knowledgeBaseAutoIndex = "finder_menu_kb_auto_index"
        static let grouped = "finder_menu_grouped"
        static let nestedActions = "finder_menu_nested_actions_v1"
        static let packEnabled = "finder_menu_pack_enabled"
        static let extractEnabled = "finder_menu_extract_enabled"
        static let archivePreviewEnabled = "finder_menu_archive_preview_enabled"
        static let enabledFileTypes = "enabled_file_types"
    }

    var actionOrder = FinderActionKind.allCases
    var masterEnabled: Bool = true
    var newFileEnabled: Bool = true
    var terminalEnabled: Bool = true
    var preferredTerminal: FinderTerminalApp = .terminal
    var copyPathEnabled: Bool = true
    var copyPathFormat: FinderCopyPathFormat = .raw
    var ocrEnabled: Bool = true
    var ocrMode: FinderOCRMode = .recognize
    var knowledgeBaseEnabled: Bool = true
    var knowledgeBaseAutoIndex: Bool = true
    var nestedActions: Set<FinderActionKind> = []

    mutating func reorder(_ ordered: [FinderActionKind], visible: [FinderActionKind]) {
        let keys = Set(visible)
        guard ordered.count == keys.count, Set(ordered) == keys else { return }
        var iterator = ordered.makeIterator()
        actionOrder = actionOrder.map { keys.contains($0) ? iterator.next() ?? $0 : $0 }
    }
    var packEnabled: Bool = true
    var extractEnabled: Bool = true
    var archivePreviewEnabled: Bool = true
    var enabledFileTypes: [String] = FinderContextMenuSettings.defaultFileTypes

    func actionCounts(ocr: Bool, knowledgeBase: Bool, fileProcessing: Bool) -> (enabled: Int, total: Int) {
        var visible = [newFileEnabled, terminalEnabled, copyPathEnabled]
        if ocr { visible.append(ocrEnabled) }
        if knowledgeBase { visible.append(knowledgeBaseEnabled) }
        if fileProcessing { visible += [packEnabled, extractEnabled, archivePreviewEnabled] }
        return (masterEnabled ? visible.filter { $0 }.count : 0, visible.count)
    }

    func allowsArchiveAction(_ operation: ArchiveSelection.Operation) -> Bool {
        guard masterEnabled else { return false }
        switch operation {
        case .zip, .pack: return packEnabled
        case .extract: return extractEnabled
        case .preview: return archivePreviewEnabled
        }
    }

    static func load(from defaults: UserDefaults? = UserDefaults(suiteName: appGroupID)) -> FinderContextMenuSettings {
        guard let defaults else { return FinderContextMenuSettings() }
        func bool(_ key: String, default fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        return FinderContextMenuSettings(
            actionOrder: FinderActionKind.normalized(defaults.stringArray(forKey: Keys.actionOrder) ?? []),
            masterEnabled: bool(Keys.masterEnabled, default: true),
            newFileEnabled: bool(Keys.newFileEnabled, default: true),
            terminalEnabled: bool(Keys.terminalEnabled, default: true),
            preferredTerminal: defaults.string(forKey: Keys.preferredTerminal).flatMap(FinderTerminalApp.init(rawValue:)) ?? .terminal,
            copyPathEnabled: bool(Keys.copyPathEnabled, default: true),
            copyPathFormat: defaults.string(forKey: Keys.copyPathFormat).flatMap(FinderCopyPathFormat.init(rawValue:)) ?? .raw,
            ocrEnabled: bool(Keys.ocrEnabled, default: true),
            ocrMode: defaults.string(forKey: Keys.ocrMode).flatMap(FinderOCRMode.init(rawValue:)) ?? .recognize,
            knowledgeBaseEnabled: bool(Keys.knowledgeBaseEnabled, default: true),
            knowledgeBaseAutoIndex: bool(Keys.knowledgeBaseAutoIndex, default: true),
            nestedActions: defaults.stringArray(forKey: Keys.nestedActions).map {
                Set($0.compactMap(FinderActionKind.init(rawValue:)))
            } ?? (bool(Keys.grouped, default: false) ? Set(FinderActionKind.allCases) : []),
            packEnabled: bool(Keys.packEnabled, default: true),
            extractEnabled: bool(Keys.extractEnabled, default: true),
            archivePreviewEnabled: bool(Keys.archivePreviewEnabled, default: true),
            enabledFileTypes: defaults.stringArray(forKey: Keys.enabledFileTypes) ?? defaultFileTypes
        )
    }

    func save(to defaults: UserDefaults? = UserDefaults(suiteName: appGroupID)) {
        guard let defaults else { return }
        defaults.set(actionOrder.map(\.rawValue), forKey: Keys.actionOrder)
        defaults.set(masterEnabled, forKey: Keys.masterEnabled)
        defaults.set(newFileEnabled, forKey: Keys.newFileEnabled)
        defaults.set(terminalEnabled, forKey: Keys.terminalEnabled)
        defaults.set(preferredTerminal.rawValue, forKey: Keys.preferredTerminal)
        defaults.set(copyPathEnabled, forKey: Keys.copyPathEnabled)
        defaults.set(copyPathFormat.rawValue, forKey: Keys.copyPathFormat)
        defaults.set(ocrEnabled, forKey: Keys.ocrEnabled)
        defaults.set(ocrMode.rawValue, forKey: Keys.ocrMode)
        defaults.set(knowledgeBaseEnabled, forKey: Keys.knowledgeBaseEnabled)
        defaults.set(knowledgeBaseAutoIndex, forKey: Keys.knowledgeBaseAutoIndex)
        defaults.set(nestedActions.map(\.rawValue).sorted(), forKey: Keys.nestedActions)
        defaults.set(packEnabled, forKey: Keys.packEnabled)
        defaults.set(extractEnabled, forKey: Keys.extractEnabled)
        defaults.set(archivePreviewEnabled, forKey: Keys.archivePreviewEnabled)
        defaults.set(enabledFileTypes, forKey: Keys.enabledFileTypes)
    }
}

/// 在构造菜单时捕获 Finder 上下文，区分选中项、侧边栏和空白处。
struct FinderMenuContext {
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "bmp", "gif"
    ]

    let directoryURL: URL?
    let selectedItemURLs: [URL]

    enum Location { case items, background, sidebar, toolbar }

    init(targetedURL: URL?, selectedItemURLs: [URL]? = nil, location: Location = .items) {
        let target = targetedURL.flatMap { $0.isFileURL ? $0.standardizedFileURL : nil }
        var items = (selectedItemURLs ?? []).filter(\.isFileURL).map(\.standardizedFileURL)
        switch location {
        case .background: items = []
        case .sidebar:
            items = target.map { [URL(fileURLWithPath: $0.path, isDirectory: true)] } ?? []
        case .items, .toolbar: break
        }
        self.selectedItemURLs = items
        // Finder sometimes omits the containing directory for a selected cloud folder.
        // Use the URL's directory hint, without probing the sandbox or downloading the item.
        if items.count == 1, let first = items.first, first.hasDirectoryPath {
            directoryURL = first
        } else if let target, !items.contains(where: { $0.path == target.path }) {
            directoryURL = URL(fileURLWithPath: target.path, isDirectory: true)
        } else {
            directoryURL = items.first?.deletingLastPathComponent()
        }
    }

    var copyTargetURLs: [URL] {
        if !selectedItemURLs.isEmpty {
            return selectedItemURLs
        }
        if let directoryURL {
            return [directoryURL]
        }
        return []
    }

    var selectedImageURLs: [URL] {
        selectedItemURLs.filter(Self.isImageFile)
    }

    static func isImageFile(_ url: URL) -> Bool {
        !url.hasDirectoryPath && imageExtensions.contains(url.pathExtension.lowercased())
    }

    static func hostApplication(for extensionURL: URL) -> URL? {
        let candidate = extensionURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return candidate.pathExtension == "app" ? candidate : nil
    }
}

enum FinderMenuAction: Equatable {
    case hostCommand(URL)
    case process(FinderProcessingRequest)
    case copyPaths([URL], FinderCopyPathFormat)
}

/// Finder 代理菜单只依赖整数 tag；不依赖跨进程丢失的 representedObject。
final class FinderMenuCommands {
    private let lock = NSLock()
    private var nextTag = 1
    private var actions: [Int: FinderMenuAction] = [:]

    func insert(_ command: URL?) -> Int {
        insert(action: command.map(FinderMenuAction.hostCommand))
    }

    func insert(action: FinderMenuAction?) -> Int {
        lock.lock(); defer { lock.unlock() }
        let tag = nextTag; nextTag += 1
        if let action { actions[tag] = action }
        actions = actions.filter { $0.key > tag - 512 }
        return tag
    }

    func command(for tag: Int) -> URL? {
        guard case let .hostCommand(url)? = action(for: tag) else { return nil }
        return url
    }

    func action(for tag: Int) -> FinderMenuAction? {
        lock.lock(); defer { lock.unlock() }
        return actions[tag]
    }
}

struct FinderFileCreationRequest: Equatable {
    static let scheme = "oneboard"
    static let host = "new-file"

    let directoryURL: URL
    let kind: FinderFileKind
    let selectedChild: String?

    var commandURL: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        components.queryItems = [
            URLQueryItem(name: "directory", value: directoryURL.path),
            URLQueryItem(name: "type", value: kind.rawValue)
        ]
        if let selectedChild {
            components.queryItems?.append(URLQueryItem(name: "child", value: selectedChild))
        }
        return components.url
    }

    init(directoryURL: URL, kind: FinderFileKind, selectedChild: String? = nil) {
        self.directoryURL = directoryURL.standardizedFileURL
        self.kind = kind
        if let child = selectedChild, !child.isEmpty, child != ".", child != "..",
           !child.contains("/"), !child.contains("\0") {
            self.selectedChild = child
        } else { self.selectedChild = nil }
    }

    /// Resolve ambiguous folder hints in the host, after the user selects a template.
    func creationDirectory() throws -> URL {
        guard let selectedChild else { return directoryURL }
        let child = directoryURL.appendingPathComponent(selectedChild, isDirectory: false)
        let info = try child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
        if info.isDirectory == true && info.isPackage != true && info.isSymbolicLink != true {
            return URL(fileURLWithPath: child.path, isDirectory: true)
        }
        return directoryURL
    }

    init?(commandURL: URL) {
        guard commandURL.scheme == Self.scheme,
              commandURL.host == Self.host,
              let components = URLComponents(url: commandURL, resolvingAgainstBaseURL: false),
              let directoryPath = components.queryItems?.first(where: { $0.name == "directory" })?.value,
              directoryPath.hasPrefix("/"),
              let type = components.queryItems?.first(where: { $0.name == "type" })?.value,
              let kind = FinderFileKind(rawValue: type) else {
            return nil
        }
        self.init(
            directoryURL: URL(fileURLWithPath: directoryPath, isDirectory: true),
            kind: kind,
            selectedChild: components.queryItems?.first(where: { $0.name == "child" })?.value
        )
    }

    static func managedDirectories(homeURL: URL, desktopURL: URL? = nil) -> Set<URL> {
        var candidates = [
            URL(fileURLWithPath: "/", isDirectory: true),
            homeURL,
            homeURL.appendingPathComponent("Desktop", isDirectory: true),
            homeURL.appendingPathComponent("Documents", isDirectory: true),
            homeURL.appendingPathComponent("Library/CloudStorage", isDirectory: true),
            homeURL.appendingPathComponent("Library/Mobile Documents", isDirectory: true),
            homeURL.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Documents", isDirectory: true),
            homeURL.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true),
            homeURL.appendingPathComponent(
                "Library/Mobile Documents/com~apple~CloudDocs/Desktop",
                isDirectory: true
            )
        ]
        if let desktopURL {
            candidates.append(desktopURL)
        }

        return Set(candidates.flatMap { url in
            [url.standardizedFileURL, url.resolvingSymlinksInPath().standardizedFileURL]
        })
    }
}

struct FinderTerminalRequest: Equatable {
    static let scheme = "oneboard"
    static let host = "open-terminal"

    let directoryURL: URL
    let terminal: FinderTerminalApp

    var commandURL: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        components.queryItems = [
            URLQueryItem(name: "directory", value: directoryURL.path),
            URLQueryItem(name: "terminal", value: terminal.rawValue)
        ]
        return components.url
    }

    init(directoryURL: URL, terminal: FinderTerminalApp = .terminal) {
        self.directoryURL = URL(fileURLWithPath: directoryURL.standardizedFileURL.path, isDirectory: true)
        self.terminal = terminal
    }

    init?(commandURL: URL) {
        guard commandURL.scheme == Self.scheme,
              commandURL.host == Self.host,
              let components = URLComponents(url: commandURL, resolvingAgainstBaseURL: false),
              let path = components.queryItems?.first(where: { $0.name == "directory" })?.value,
              path.hasPrefix("/") else { return nil }
        let terminalRaw = components.queryItems?.first(where: { $0.name == "terminal" })?.value
        let terminal = terminalRaw.flatMap(FinderTerminalApp.init(rawValue:)) ?? .terminal
        self.init(directoryURL: URL(fileURLWithPath: path, isDirectory: true), terminal: terminal)
    }
}

struct FinderOCRRequest: Equatable {
    static let scheme = "oneboard"
    static let host = "finder-ocr"

    let fileURL: URL
    let mode: FinderOCRMode

    var commandURL: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        components.queryItems = [
            URLQueryItem(name: "path", value: fileURL.path),
            URLQueryItem(name: "mode", value: mode.rawValue)
        ]
        return components.url
    }

    init(fileURL: URL, mode: FinderOCRMode = .recognize) {
        self.fileURL = fileURL.standardizedFileURL
        self.mode = mode
    }

    init?(commandURL: URL) {
        guard commandURL.scheme == Self.scheme,
              commandURL.host == Self.host,
              let components = URLComponents(url: commandURL, resolvingAgainstBaseURL: false),
              let path = components.queryItems?.first(where: { $0.name == "path" })?.value,
              path.hasPrefix("/") else { return nil }
        let modeRaw = components.queryItems?.first(where: { $0.name == "mode" })?.value
        let mode = modeRaw.flatMap(FinderOCRMode.init(rawValue:)) ?? .recognize
        self.init(fileURL: URL(fileURLWithPath: path), mode: mode)
    }
}

struct FinderKnowledgeBaseRequest: Equatable {
    static let scheme = "oneboard"
    static let host = "finder-kb"

    let urls: [URL]
    let autoIndex: Bool

    var commandURL: URL? {
        guard !urls.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        var items = urls.map { URLQueryItem(name: "path", value: $0.path) }
        items.append(URLQueryItem(name: "autoIndex", value: autoIndex ? "1" : "0"))
        components.queryItems = items
        return components.url
    }

    init(urls: [URL], autoIndex: Bool = true) {
        self.urls = urls.map(\.standardizedFileURL)
        self.autoIndex = autoIndex
    }

    init?(commandURL: URL) {
        guard commandURL.scheme == Self.scheme,
              commandURL.host == Self.host,
              let components = URLComponents(url: commandURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let paths = (components.queryItems ?? [])
            .filter { $0.name == "path" }
            .compactMap(\.value)
            .filter { $0.hasPrefix("/") }
        guard !paths.isEmpty else { return nil }
        let autoIndexValue = components.queryItems?.first(where: { $0.name == "autoIndex" })?.value
        let autoIndex = autoIndexValue != "0"
        self.init(urls: paths.map { URL(fileURLWithPath: $0) }, autoIndex: autoIndex)
    }
}

@MainActor
enum FinderTerminalOpener {
    static func resolveApplicationURL(
        for terminal: FinderTerminalApp,
        workspace: NSWorkspace = .shared,
        fileManager: FileManager = .default
    ) -> URL {
        if let appURL = workspace.urlForApplication(withBundleIdentifier: terminal.bundleIdentifier) {
            return appURL
        }
        if fileManager.fileExists(atPath: terminal.fallbackApplicationURL.path) {
            return terminal.fallbackApplicationURL
        }
        return FinderTerminalApp.terminal.fallbackApplicationURL
    }

    static func open(
        directoryURL: URL,
        terminal: FinderTerminalApp = .terminal,
        workspace: NSWorkspace = .shared
    ) {
        let terminalURL = resolveApplicationURL(for: terminal, workspace: workspace)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        workspace.open([directoryURL], withApplicationAt: terminalURL, configuration: configuration) { _, error in
            if let error { print("[FinderTerminal] 打开失败: \(error.localizedDescription)") }
        }
    }
}

enum FinderFileCreator {
    static func create(kind: FinderFileKind, in directoryURL: URL) throws -> URL {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw CocoaError(.fileNoSuchFile)
        }

        let destinationURL = uniqueDestination(kind: kind, in: directoryURL, fileManager: fileManager)
        switch kind.rawValue {
        case "docx":
            try createOfficeArchive(files: docxTemplateFiles, at: destinationURL, fileManager: fileManager)
        case "xlsx":
            try createOfficeArchive(files: xlsxTemplateFiles, at: destinationURL, fileManager: fileManager)
        default:
            let bodies = ["rtf": "{\\rtf1\\ansi\\deff0\n}\n", "json": "{}\n", "xml": "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<root/>\n", "html": "<!doctype html>\n<html><head><meta charset=\"utf-8\"><title></title></head><body></body></html>\n"]
            try Data((bodies[kind.rawValue] ?? "").utf8).write(to: destinationURL, options: [.withoutOverwriting])
        }
        return destinationURL
    }

    private static func uniqueDestination(
        kind: FinderFileKind,
        in directoryURL: URL,
        fileManager: FileManager
    ) -> URL {
        var counter = 0
        while true {
            let suffix = counter == 0 ? "" : " \(counter)"
            let candidate = directoryURL.appendingPathComponent("未命名\(suffix).\(kind.rawValue)")
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            counter += 1
        }
    }

    private static func createOfficeArchive(
        files: [String: String],
        at destinationURL: URL,
        fileManager: FileManager
    ) throws {
        let temporaryRoot = fileManager.temporaryDirectory
            .appendingPathComponent("oneboard-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temporaryRoot) }

        for (path, body) in files {
            let fileURL = temporaryRoot.appendingPathComponent(path)
            try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(body.utf8).write(to: fileURL)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = temporaryRoot
        process.arguments = ["-qr", destinationURL.path] + files.keys.sorted()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "com.oneboard.mac.file-creation",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "无法生成 \(destinationURL.pathExtension) 文件"]
            )
        }
    }

    private static let docxTemplateFiles: [String: String] = [
        "[Content_Types].xml": """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
        """,
        "_rels/.rels": """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """,
        "word/document.xml": """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p/><w:sectPr><w:pgSz w:w="12240" w:h="15840"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr></w:body></w:document>
        """
    ]

    private static let xlsxTemplateFiles: [String: String] = [
        "[Content_Types].xml": """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>
        """,
        "_rels/.rels": """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>
        """,
        "xl/_rels/workbook.xml.rels": """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>
        """,
        "xl/workbook.xml": """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>
        """,
        "xl/worksheets/sheet1.xml": """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData/></worksheet>
        """
    ]
}

/// Only the short-lived ticket crosses LaunchServices. Never act on paths supplied by a URL.
struct FinderProcessingRequest: Codable, Equatable {
    let operation: ArchiveSelection.Operation
    let paths: [String]
    private let created: Date
    private static let key = "finder.processing.pending"
    private let token: UUID

    init(operation: ArchiveSelection.Operation, urls: [URL]) {
        self.operation = operation
        paths = urls.map(\.path)
        created = Date()
        token = UUID()
    }

    func issue(in defaults: UserDefaults) -> URL? {
        guard let data = try? JSONEncoder().encode(self), data.count < 512 * 1024 else { return nil }
        defaults.set(data, forKey: Self.key)
        return URL(string: "oneboard://finder-processing/\(token.uuidString)")
    }

    static func consume(_ url: URL, in defaults: UserDefaults) -> Self? {
        guard url.scheme == "oneboard", url.host == "finder-processing",
              let data = defaults.data(forKey: key),
              let request = try? JSONDecoder().decode(Self.self, from: data),
              request.token == UUID(uuidString: url.lastPathComponent) else { return nil }
        defaults.removeObject(forKey: key)
        guard (0...60).contains(-request.created.timeIntervalSinceNow),
              (1...512).contains(request.paths.count),
              request.paths.allSatisfy({ $0.hasPrefix("/") && $0 != "/" }) else { return nil }
        return request
    }
}
