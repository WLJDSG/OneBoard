import AppKit
import Foundation
import OneBoardCore
import SwiftUI

public extension Notification.Name {
    static let oneBoardThemeDidChange = Notification.Name("OneBoardThemeDidChange")
    static let oneBoardLiveThemeCanvasToggle = Notification.Name("OneBoardLiveThemeCanvasToggle")
}

/// 主题验证与文件操作错误。
public enum OneBoardThemeError: LocalizedError, Sendable {
    case invalidThemeID
    case emptyThemeName
    case cannotDeleteBuiltinTheme
    case fileWriteFailed(String)
    case archiveFailed(String)
    case invalidThemePackage
    case invalidStylesheet
    case unsupportedSchema
    case pluginOwned

    public var errorDescription: String? {
        switch self {
        case .invalidThemeID:
            return L10n.tr("主题缺少有效 ID，请检查 theme.json。")
        case .emptyThemeName:
            return L10n.tr("主题名称不能为空。")
        case .cannotDeleteBuiltinTheme:
            return L10n.tr("官方内置主题不可删除。")
        case .fileWriteFailed(let detail):
            return L10n.format("主题文件写入失败：%@", detail)
        case .archiveFailed(let detail):
            return L10n.format("主题包处理失败：%@", detail)
        case .invalidThemePackage:
            return L10n.tr("主题包缺少有效 theme.json。")
        case .invalidStylesheet:
            return L10n.tr("主题样式有误，请检查 CSS 文件。")
        case .unsupportedSchema:
            return L10n.tr("当前版本不支持此主题格式。")
        case .pluginOwned:
            return L10n.tr("请在插件管理中停用此主题。")
        }
    }
}

/// 供非隔离计算属性（SettingsPalette / InterfaceMetrics）安全读取的线程安全快照。
public struct OneBoardThemeSnapshot: Sendable {
    public let theme: OneBoardThemeDefinition
    public let style: OneBoardThemeStyleTokens
    public let layout: OneBoardLayoutTokens

    public init(
        theme: OneBoardThemeDefinition,
        style: OneBoardThemeStyleTokens,
        layout: OneBoardLayoutTokens = OneBoardLayoutTokens()
    ) {
        self.theme = theme
        self.style = style
        self.layout = layout
    }
}

private final class OneBoardThemeSnapshotBox: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot = OneBoardThemeSnapshot(
        theme: OneBoardThemePresets.defaultNeutral,
        style: OneBoardThemePresets.defaultNeutral.style,
        layout: OneBoardThemePresets.defaultNeutral.layout
    )

    func get() -> OneBoardThemeSnapshot {
        lock.withLock { snapshot }
    }

    func set(_ newValue: OneBoardThemeSnapshot) {
        lock.withLock { snapshot = newValue }
    }
}

/// 主题与样式管理器：负责加载内置与本地主题包、草稿实时预览、资产管理与 `.obtheme.zip` 一键导出/导入。
@MainActor
public final class OneBoardThemeManager: ObservableObject {
    public static let shared = OneBoardThemeManager()

    private nonisolated static let sharedSnapshotBox = OneBoardThemeSnapshotBox()

    public nonisolated static func currentSnapshot() -> OneBoardThemeSnapshot {
        sharedSnapshotBox.get()
    }

    public static let activeThemeIDDefaultsKey = "theme.activeThemeID"
    public static let styleOverridesDefaultsKey = "theme.styleOverrides.v1"

    @Published public private(set) var availableThemes: [OneBoardThemeDefinition] = OneBoardThemePresets.all
    @Published public var activeThemeID: String {
        didSet {
            guard oldValue != activeThemeID else { return }
            userDefaults.set(activeThemeID, forKey: Self.activeThemeIDDefaultsKey)
            syncSnapshotAndNotify()
        }
    }
    @Published public var styleOverrides: OneBoardThemeStyleOverrides {
        didSet {
            guard oldValue != styleOverrides else { return }
            persistStyleOverrides()
            syncSnapshotAndNotify()
        }
    }
    @Published public private(set) var draftTheme: OneBoardThemeDefinition?
    @Published public private(set) var revision: Int = 0
    /// 当前是否处于实时主题画布「选择」模式（供插件桥接主动查询初始状态，避免晚挂载漏收通知）。
    @Published public var isLiveCanvasSelecting: Bool = false

    public let themesDirectoryURL: URL
    private let userDefaults: UserDefaults
    private let updatesSharedSnapshot: Bool
    private var themeDirectoriesByID: [String: URL] = [:]
    private var themeFilesByID: [String: URL] = [:]
    private var pluginOwnedThemeIDs: Set<String> = []
    var stagingDirectory: URL = FileManager.default.temporaryDirectory
    private var externalPluginThemesByPluginID: [String: (theme: OneBoardThemeDefinition, directoryURL: URL)] = [:]
    private var draftStagingDirectoryURL: URL?
    private let imageCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 32
        return cache
    }()

    public convenience init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let themesDir = appSupport.appendingPathComponent("OneBoard/Themes", isDirectory: true)
        self.init(userDefaults: .standard, themesDirectoryURL: themesDir, updatesSharedSnapshot: true)
    }

    public init(
        userDefaults: UserDefaults,
        themesDirectoryURL: URL,
        updatesSharedSnapshot: Bool = false
    ) {
        self.userDefaults = userDefaults
        self.themesDirectoryURL = themesDirectoryURL
        self.updatesSharedSnapshot = updatesSharedSnapshot

        let savedID = userDefaults.string(forKey: Self.activeThemeIDDefaultsKey) ?? OneBoardThemePresets.defaultID
        self.activeThemeID = savedID

        if let data = userDefaults.data(forKey: Self.styleOverridesDefaultsKey),
           let decoded = try? JSONDecoder().decode(OneBoardThemeStyleOverrides.self, from: data) {
            self.styleOverrides = decoded
        } else {
            self.styleOverrides = OneBoardThemeStyleOverrides()
        }

        reloadCustomThemes(notify: false)
        if !availableThemes.contains(where: { $0.id == activeThemeID }) {
            self.activeThemeID = OneBoardThemePresets.defaultID
            userDefaults.set(OneBoardThemePresets.defaultID, forKey: Self.activeThemeIDDefaultsKey)
        }
        syncSnapshot(postNotification: false)
    }

    public var activeTheme: OneBoardThemeDefinition {
        availableThemes.first(where: { $0.id == activeThemeID }) ?? OneBoardThemePresets.defaultNeutral
    }

    /// 当前生效主题（编辑草稿时优先返回草稿以实现全应用实时预览）。
    public var effectiveTheme: OneBoardThemeDefinition {
        if let draftTheme {
            return draftTheme
        }
        var merged = activeTheme
        merged.style = styleOverrides.applying(to: merged.style)
        merged.layout = styleOverrides.applying(to: merged.layout)
        return merged
    }

    public var resolvedStyle: OneBoardThemeStyleTokens {
        effectiveTheme.style
    }

    public var resolvedLayout: OneBoardLayoutTokens {
        effectiveTheme.layout
    }

    public func isBuiltinTheme(_ id: String) -> Bool {
        OneBoardThemePresets.all.contains(where: { $0.id == id })
    }

    public func selectTheme(id: String, resetOverrides: Bool = true) {
        guard availableThemes.contains(where: { $0.id == id }) else { return }
        if resetOverrides {
            styleOverrides = OneBoardThemeStyleOverrides()
        }
        activeThemeID = id
    }

    public func resetStyleOverrides() {
        styleOverrides = OneBoardThemeStyleOverrides()
    }

    // MARK: - 实时草稿编辑

    public func beginEditingDraft(basedOn theme: OneBoardThemeDefinition? = nil) {
        let base = theme ?? effectiveTheme
        let stagingDir = stagingDirectory
            .appendingPathComponent("oneboard-theme-draft-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        // 若原主题为目录型主题包，将现有 assets/ 和 icons/ 拷贝到草稿暂存区，避免修改原文件
        if let sourceDir = themeDirectoriesByID[base.id] {
            for sub in ["assets", "icons"] {
                let src = sourceDir.appendingPathComponent(sub, isDirectory: true)
                let dst = stagingDir.appendingPathComponent(sub, isDirectory: true)
                if Self.containedFile(sub, in: sourceDir) != nil {
                    try? FileManager.default.copyItem(at: src, to: dst)
                }
            }
        }
        cleanupDraftStagingDirectory()
        draftStagingDirectoryURL = stagingDir
        draftTheme = base
        syncSnapshotAndNotify()
    }

    public func updateDraft(_ updated: OneBoardThemeDefinition) {
        guard draftTheme != nil else { return }
        draftTheme = updated
        syncSnapshotAndNotify()
    }

    public func cancelDraft() {
        guard draftTheme != nil else { return }
        draftTheme = nil
        cleanupDraftStagingDirectory()
        imageCache.removeAllObjects()
        syncSnapshotAndNotify()
    }

    @discardableResult
    public func saveDraft(name: String? = nil, createCopy: Bool = false) throws -> OneBoardThemeDefinition {
        guard var theme = draftTheme else {
            return effectiveTheme
        }
        let trimmedName = (name ?? theme.name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw OneBoardThemeError.emptyThemeName }
        theme.name = trimmedName
        theme.schemaVersion = OneBoardThemeDefinition.currentSchemaVersion
        theme.isBuiltin = false

        if createCopy || isBuiltinTheme(theme.id) || theme.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let slug = Self.slugify(trimmedName)
            theme.id = "custom.\(slug).\(String(UUID().uuidString.prefix(6)).lowercased())"
        }

        let savedDir = try persistThemeBundle(theme, stagingDir: draftStagingDirectoryURL)
        _ = savedDir
        draftTheme = nil
        cleanupDraftStagingDirectory()
        imageCache.removeAllObjects()
        styleOverrides = OneBoardThemeStyleOverrides()
        reloadCustomThemes(notify: false)
        activeThemeID = theme.id
        syncSnapshotAndNotify()
        return theme
    }

    // MARK: - 资产暂存与读取

    public func stageDraftWallpaper(from sourceURL: URL) throws -> String {
        let stagingDir = try ensureDraftStagingDirectory()
        let assetsDir = stagingDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let fileName = "wallpaper-\(UUID().uuidString.prefix(8)).\(ext)"
        let dest = assetsDir.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return "assets/\(fileName)"
    }

    public func stageDraftDarkWallpaper(from sourceURL: URL) throws -> String {
        let stagingDir = try ensureDraftStagingDirectory()
        let assetsDir = stagingDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let fileName = "wallpaper-dark-\(UUID().uuidString.prefix(8)).\(ext)"
        let dest = assetsDir.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return "assets/\(fileName)"
    }

    public func stageDraftStickerImage(from sourceURL: URL) throws -> String {
        let stagingDir = try ensureDraftStagingDirectory()
        let assetsDir = stagingDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let fileName = "sticker-\(UUID().uuidString.prefix(8)).\(ext)"
        let dest = assetsDir.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return "assets/\(fileName)"
    }

    /// 4 级级联解析覆写：L2 同类组件 (`roleOverrides`) < L3 页面/插件 (`pageOverrides`) < 复用样式类 (`styleClasses`) < L4 单元素 (`elementOverrides`)。
    public func resolvedOverride(
        elementID: String? = nil,
        role: String? = nil,
        pageID: String? = nil,
        isDark: Bool? = nil
    ) -> OneBoardElementStyleOverride? {
        let theme = effectiveTheme
        var merged = OneBoardElementStyleOverride()
        var hasAny = false

        if let role, !role.isEmpty {
            if role == "primaryButton" || role == "secondaryButton",
               let baseBtn = theme.roleOverrides["button"], !baseBtn.isEmpty {
                merged = baseBtn.merged(over: merged)
                hasAny = true
            }
            if let roleOv = theme.roleOverrides[role], !roleOv.isEmpty {
                merged = roleOv.merged(over: merged)
                hasAny = true
            }
        }

        if let pageID, !pageID.isEmpty, let role, !role.isEmpty,
           let pageMap = theme.pageOverrides[pageID] {
            if let pageAll = pageMap["*"], !pageAll.isEmpty {
                merged = pageAll.merged(over: merged)
                hasAny = true
            }
            if let pageRole = pageMap[role], !pageRole.isEmpty {
                merged = pageRole.merged(over: merged)
                hasAny = true
            }
        }

        if let elementID, !elementID.isEmpty,
           let classID = theme.elementClassBindings[elementID],
           let styleClass = theme.styleClasses[classID],
           !styleClass.override.isEmpty {
            merged = styleClass.override.merged(over: merged)
            hasAny = true
        }

        if let elementID, !elementID.isEmpty,
           let elemOv = theme.elementOverrides[elementID], !elemOv.isEmpty {
            merged = elemOv.merged(over: merged)
            hasAny = true
        }

        guard hasAny && !merged.isEmpty else { return nil }
        let resolvedDark = isDark ?? (NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        return merged.resolved(forDark: resolvedDark)
    }

    public func elementOverride(for elementID: String?) -> OneBoardElementStyleOverride? {
        resolvedOverride(elementID: elementID)
    }

    public func stageDraftMascotImage(from sourceURL: URL) throws -> String {
        let stagingDir = try ensureDraftStagingDirectory()
        let assetsDir = stagingDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let fileName = "mascot-\(UUID().uuidString.prefix(8)).\(ext)"
        let dest = assetsDir.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return "assets/\(fileName)"
    }

    public func stageDraftIconImage(from sourceURL: URL, targetID: String) throws -> String {
        let stagingDir = try ensureDraftStagingDirectory()
        let iconsDir = stagingDir.appendingPathComponent("icons", isDirectory: true)
        try FileManager.default.createDirectory(at: iconsDir, withIntermediateDirectories: true)
        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let safeTarget = Self.slugify(targetID)
        let fileName = "\(safeTarget)-\(UUID().uuidString.prefix(6)).\(ext)"
        let dest = iconsDir.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return "icons/\(fileName)"
    }

    public func customIcon(for targetID: String) -> OneBoardCustomIconSpec? {
        effectiveTheme.customIcons[targetID]
    }

    public func renderCustomIconImage(for targetID: String, size: CGFloat = 18) -> NSImage? {
        guard let custom = customIcon(for: targetID) else { return nil }
        let clamped = max(12, min(128, size))
        switch custom.kind {
        case .sfSymbol:
            var cfg = NSImage.SymbolConfiguration(pointSize: clamped * 0.80, weight: .medium)
            let hasColor = custom.colorHex.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
            if hasColor, let hex = custom.colorHex {
                let tint = OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .labelColor)
                cfg = cfg.applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
            }
            if let img = NSImage(systemSymbolName: custom.value, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                img.isTemplate = !hasColor
                return img
            }
            return nil
        case .emoji:
            let emoji = custom.value
            let image = NSImage(size: NSSize(width: clamped, height: clamped), flipped: false) { rect in
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: clamped * 0.78)]
                let attr = NSAttributedString(string: emoji, attributes: attrs)
                let s = attr.size()
                attr.draw(at: NSPoint(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2))
                return true
            }
            image.isTemplate = false
            return image
        case .image:
            guard let loaded = loadAssetImage(relativePath: custom.value, themeID: effectiveTheme.id) else {
                return nil
            }
            let resized = NSImage(size: NSSize(width: clamped, height: clamped), flipped: false) { rect in
                loaded.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
                return true
            }
            resized.isTemplate = false
            return resized
        }
    }

    public func themeAssetDirectoryURL(for themeID: String? = nil) -> URL? {
        if draftTheme != nil, (themeID == nil || themeID == draftTheme?.id), let staging = draftStagingDirectoryURL {
            return staging
        }
        let targetThemeID = themeID ?? effectiveTheme.id
        return themeDirectoriesByID[targetThemeID]
    }

    public func resolveAssetURL(relativePath: String, themeID: String? = nil) -> URL? {
        let clean = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if draftTheme != nil, (themeID == nil || themeID == draftTheme?.id), let staging = draftStagingDirectoryURL,
           let asset = Self.containedFile(clean, in: staging) {
            return asset
        }
        let targetThemeID = themeID ?? effectiveTheme.id
        return themeDirectoriesByID[targetThemeID].flatMap { Self.containedFile(clean, in: $0) }
    }

    public func loadAssetImage(relativePath: String, themeID: String? = nil) -> NSImage? {
        guard let url = resolveAssetURL(relativePath: relativePath, themeID: themeID) else { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let cacheKey = "\(url.path)|\(mtime)|\(size)" as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        imageCache.setObject(image, forKey: cacheKey)
        return image
    }

    // MARK: - 扫描、导出与一键导入

    public func reloadCustomThemes() {
        reloadCustomThemes(notify: true)
    }

    /// 注册第三方 `kind: "theme"` 插件提供的主题包（激活时自动接入，停用时自动注销）。
    public func registerExternalThemePlugin(pluginID: String, directoryURL: URL, themeEntry: String) {
        guard let entryURL = Self.containedFile(themeEntry, in: directoryURL),
              let data = try? Data(contentsOf: entryURL),
              var theme = try? JSONDecoder().decode(OneBoardThemeDefinition.self, from: data) else {
            return
        }
        let trimmedID = theme.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isBuiltinTheme(trimmedID), let valid = try? normalizeImportedMetadata(theme) else { return }
        theme = valid
        theme.isBuiltin = false
        externalPluginThemesByPluginID[pluginID] = (theme, directoryURL)
        reloadCustomThemes(notify: true)
    }

    public func unregisterExternalThemePlugin(pluginID: String) {
        guard externalPluginThemesByPluginID.removeValue(forKey: pluginID) != nil else { return }
        reloadCustomThemes(notify: true)
    }

    private func reloadCustomThemes(notify: Bool) {
        var loadedCustom: [OneBoardThemeDefinition] = []
        var dirsMap: [String: URL] = [:]
        var filesMap: [String: URL] = [:]
        var pluginOwned: Set<String> = []
        let fm = FileManager.default
        let builtinIDs = Set(OneBoardThemePresets.all.map(\.id))

        if fm.fileExists(atPath: themesDirectoryURL.path),
           let items = try? fm.contentsOfDirectory(
               at: themesDirectoryURL,
               includingPropertiesForKeys: [.isDirectoryKey],
               options: [.skipsHiddenFiles]
           ) {
            let decoder = JSONDecoder()
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let candidateURL: URL
                if isDir {
                    candidateURL = item.appendingPathComponent("theme.json")
                } else if item.pathExtension.lowercased() == "json" {
                    candidateURL = item
                } else {
                    continue
                }
                let relative = isDir ? item.lastPathComponent + "/theme.json" : item.lastPathComponent
                guard Self.containedFile(relative, in: themesDirectoryURL) != nil,
                      let data = try? Data(contentsOf: candidateURL),
                      var theme = try? decoder.decode(OneBoardThemeDefinition.self, from: data) else {
                    continue
                }
                let trimmedID = theme.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !builtinIDs.contains(trimmedID), let valid = try? normalizeImportedMetadata(theme) else {
                    continue
                }
                theme = valid
                if filesMap[trimmedID] == nil {
                    filesMap[trimmedID] = candidateURL
                    if isDir {
                        dirsMap[trimmedID] = item
                    }
                    loadedCustom.append(theme)
                }
            }
        }

        for (pluginID, entry) in externalPluginThemesByPluginID.sorted(by: { $0.key < $1.key }) {
            _ = pluginID
            let t = entry.theme
            if filesMap[t.id] == nil {
                pluginOwned.insert(t.id)
                dirsMap[t.id] = entry.directoryURL
                filesMap[t.id] = entry.directoryURL.appendingPathComponent("theme.json")
                loadedCustom.append(t)
            }
        }

        self.themeDirectoriesByID = dirsMap
        self.themeFilesByID = filesMap
        pluginOwnedThemeIDs = pluginOwned
        self.availableThemes = OneBoardThemePresets.all + loadedCustom
        if !availableThemes.contains(where: { $0.id == activeThemeID }) {
            activeThemeID = OneBoardThemePresets.defaultID
        }
        if notify {
            syncSnapshotAndNotify()
        }
    }

    /// 导出主题：支持 `.obtheme.zip` / `.zip`（完整主题包含壁纸与图标）、`.css` 与 `.json`。
    public func exportThemePackage(themeID: String? = nil, to destinationURL: URL) throws {
        var exported: OneBoardThemeDefinition
        if let themeID, let found = availableThemes.first(where: { $0.id == themeID }) {
            exported = found
        } else {
            exported = effectiveTheme
        }
        exported.isBuiltin = false

        let lowerName = destinationURL.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".css") {
            let css = OneBoardCSSCompiler.serialize(exported)
            do {
                try Data(css.utf8).write(to: destinationURL, options: .atomic)
            } catch {
                throw OneBoardThemeError.fileWriteFailed(error.localizedDescription)
            }
            return
        }

        if lowerName.hasSuffix(".zip") {
            let tempRoot = stagingDirectory
                .appendingPathComponent("oneboard-theme-export-\(UUID().uuidString)", isDirectory: true)
            let packageDir = tempRoot.appendingPathComponent(Self.slugify(exported.id), isDirectory: true)
            try FileManager.default.createDirectory(at: packageDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempRoot) }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(exported).write(to: packageDir.appendingPathComponent("theme.json"), options: .atomic)
            let css = OneBoardCSSCompiler.serialize(exported)
            try Data(css.utf8).write(to: packageDir.appendingPathComponent("style.css"), options: .atomic)

            let sourceAssetDir: URL? = (draftTheme != nil && themeID == nil)
                ? draftStagingDirectoryURL
                : themeDirectoriesByID[exported.id]
            if let sourceAssetDir {
                for sub in ["assets", "icons"] {
                    let src = sourceAssetDir.appendingPathComponent(sub, isDirectory: true)
                    let dst = packageDir.appendingPathComponent(sub, isDirectory: true)
                    if Self.containedFile(sub, in: sourceAssetDir) != nil {
                        try FileManager.default.copyItem(at: src, to: dst)
                    }
                }
            }

            try Self.runDitto(arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", packageDir.path, destinationURL.path])
            return
        }

        // 默认导出纯 theme.json
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(exported)
        do {
            try data.write(to: destinationURL, options: .atomic)
        } catch {
            throw OneBoardThemeError.fileWriteFailed(error.localizedDescription)
        }
    }

    public func exportCurrentTheme(to destinationURL: URL) throws {
        try exportThemePackage(themeID: nil, to: destinationURL)
    }

    /// 一键导入主题并立即应用：自动识别 `.obtheme.zip` / `.zip`、`.css` 与 `.json`。
    @discardableResult
    public func importTheme(from sourceURL: URL) throws -> OneBoardThemeDefinition {
        let lowerName = sourceURL.lastPathComponent.lowercased()
        let fm = FileManager.default

        if lowerName.hasSuffix(".zip") {
            let unzipDir = stagingDirectory
                .appendingPathComponent("oneboard-theme-import-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: unzipDir) }

            try Self.runDitto(arguments: ["-x", "-k", sourceURL.path, unzipDir.path])
            guard Self.isRegularTree(unzipDir), let themeJSONURL = Self.locateThemeJSON(in: unzipDir) else {
                throw OneBoardThemeError.invalidThemePackage
            }
            let packageRoot = themeJSONURL.deletingLastPathComponent()
            let data = try Data(contentsOf: themeJSONURL)
            var theme = try JSONDecoder().decode(OneBoardThemeDefinition.self, from: data)
            theme = try normalizeImportedMetadata(theme)

            _ = try persistThemeBundle(theme, stagingDir: packageRoot)
            draftTheme = nil
            cleanupDraftStagingDirectory()
            styleOverrides = OneBoardThemeStyleOverrides()
            reloadCustomThemes(notify: false)
            activeThemeID = theme.id
            syncSnapshotAndNotify()
            return theme
        }

        if lowerName.hasSuffix(".css") {
            let cssText = try String(contentsOf: sourceURL, encoding: .utf8)
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            var base = OneBoardThemePresets.defaultNeutral
            base.id = "custom.css.\(Self.slugify(baseName)).\(String(UUID().uuidString.prefix(6)).lowercased())"
            base.name = baseName.isEmpty ? L10n.tr("导入的 CSS 主题") : baseName
            base.isBuiltin = false
            let parsed = OneBoardCSSCompiler.parse(cssText, onto: base)
            guard parsed.diagnostics.isEmpty, cssText.contains("{"), cssText.contains("}") else {
                throw OneBoardThemeError.invalidStylesheet
            }
            var theme = parsed.theme
            theme.schemaVersion = OneBoardThemeDefinition.currentSchemaVersion
            _ = try persistThemeBundle(theme, stagingDir: nil)
            draftTheme = nil
            cleanupDraftStagingDirectory()
            styleOverrides = OneBoardThemeStyleOverrides()
            reloadCustomThemes(notify: false)
            activeThemeID = theme.id
            syncSnapshotAndNotify()
            return theme
        }

        let data = try Data(contentsOf: sourceURL)
        var theme = try JSONDecoder().decode(OneBoardThemeDefinition.self, from: data)
        theme = try normalizeImportedMetadata(theme)
        _ = try persistThemeBundle(theme, stagingDir: nil)
        draftTheme = nil
        cleanupDraftStagingDirectory()
        styleOverrides = OneBoardThemeStyleOverrides()
        reloadCustomThemes(notify: false)
        activeThemeID = theme.id
        syncSnapshotAndNotify()
        return theme
    }

    public func deleteCustomTheme(id: String) throws {
        guard !isBuiltinTheme(id) else {
            throw OneBoardThemeError.cannotDeleteBuiltinTheme
        }
        guard !pluginOwnedThemeIDs.contains(id) else { throw OneBoardThemeError.pluginOwned }
        guard let local = themeDirectoriesByID[id] ?? themeFilesByID[id],
              let owned = Self.containedFile(local.lastPathComponent, in: themesDirectoryURL),
              owned.standardizedFileURL.path == local.standardizedFileURL.path else {
            throw OneBoardThemeError.invalidThemeID
        }
        try FileManager.default.removeItem(at: owned)
        if activeThemeID == id {
            activeThemeID = OneBoardThemePresets.defaultID
        }
        reloadCustomThemes(notify: true)
    }

    public func openThemesDirectory() {
        try? FileManager.default.createDirectory(at: themesDirectoryURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(themesDirectoryURL)
    }

    public func serializedEffectiveThemeJSON() -> String? {
        let effective = effectiveTheme
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(effective) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - 内部工具

    private func normalizeImportedMetadata(_ raw: OneBoardThemeDefinition) throws -> OneBoardThemeDefinition {
        var theme = raw
        let trimmedID = theme.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = theme.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...OneBoardThemeDefinition.currentSchemaVersion).contains(raw.schemaVersion) else {
            throw OneBoardThemeError.unsupportedSchema
        }
        guard Self.validRelativePath(trimmedID), !trimmedID.contains("/"), !trimmedID.hasPrefix(".") else {
            throw OneBoardThemeError.invalidThemeID
        }
        guard !trimmedName.isEmpty else { throw OneBoardThemeError.emptyThemeName }
        let resources = [
            raw.background.wallpaperRelativePath,
            raw.background.darkWallpaperRelativePath,
            raw.background.mascotRelativePath,
        ].compactMap { $0 }
            + raw.customIcons.values.filter { $0.kind == .image }.map(\.value)
            + raw.stickers.filter { $0.kind == .image }.map(\.value)
        guard resources.allSatisfy(Self.validRelativePath) else { throw OneBoardThemeError.invalidThemePackage }
        theme.id = isBuiltinTheme(trimmedID) ? "\(trimmedID).custom" : trimmedID
        theme.name = trimmedName
        theme.isBuiltin = false
        return theme
    }

    @discardableResult
    private func persistThemeBundle(_ theme: OneBoardThemeDefinition, stagingDir: URL?) throws -> URL {
        _ = try normalizeImportedMetadata(theme)
        let fm = FileManager.default
        try fm.createDirectory(at: themesDirectoryURL, withIntermediateDirectories: true)
        let safeDirName = Self.slugify(theme.id)
        let destDir = themesDirectoryURL.appendingPathComponent(safeDirName, isDirectory: true)
        let staged = themesDirectoryURL.appendingPathComponent(".save-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staged) }
        let replacing = fm.fileExists(atPath: destDir.path)
        if replacing {
            guard !pluginOwnedThemeIDs.contains(theme.id),
                  themeDirectoriesByID[theme.id]?.standardizedFileURL.path == destDir.standardizedFileURL.path,
                  Self.containedFile(safeDirName, in: themesDirectoryURL) != nil, Self.isRegularTree(destDir)
            else { throw OneBoardThemeError.invalidThemeID }
            try fm.copyItem(at: destDir, to: staged)
        } else {
            try fm.createDirectory(at: staged, withIntermediateDirectories: false)
        }

        // 文件和资源全部就绪后才替换同一主题。保留旧包中本次未编辑的资源。
        if let stagingDir {
            for sub in ["assets", "icons"] {
                let src = stagingDir.appendingPathComponent(sub, isDirectory: true)
                let dst = staged.appendingPathComponent(sub, isDirectory: true)
                guard fm.fileExists(atPath: src.path) else { continue }
                guard Self.containedFile(sub, in: stagingDir) != nil, Self.isRegularTree(src) else {
                    throw OneBoardThemeError.invalidThemePackage
                }
                if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                try fm.copyItem(at: src, to: dst)
            }
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try encoder.encode(theme)
        try encoded.write(to: staged.appendingPathComponent("theme.json"), options: .atomic)
        let css = OneBoardCSSCompiler.serialize(theme)
        try Data(css.utf8).write(to: staged.appendingPathComponent("style.css"), options: .atomic)
        if replacing {
            _ = try fm.replaceItemAt(destDir, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: destDir)
        }
        let legacyFile = themesDirectoryURL.appendingPathComponent("\(safeDirName).json")
        if !pluginOwnedThemeIDs.contains(theme.id), themeFilesByID[theme.id]?.path == legacyFile.path {
            try? fm.removeItem(at: legacyFile)
        }
        return destDir
    }

    private func ensureDraftStagingDirectory() throws -> URL {
        if let existing = draftStagingDirectoryURL {
            return existing
        }
        let dir = stagingDirectory
            .appendingPathComponent("oneboard-theme-draft-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        draftStagingDirectoryURL = dir
        return dir
    }

    private func cleanupDraftStagingDirectory() {
        if let dir = draftStagingDirectoryURL {
            try? FileManager.default.removeItem(at: dir)
            draftStagingDirectoryURL = nil
        }
    }

    private func persistStyleOverrides() {
        if styleOverrides.isEmpty {
            userDefaults.removeObject(forKey: Self.styleOverridesDefaultsKey)
        } else if let data = try? JSONEncoder().encode(styleOverrides) {
            userDefaults.set(data, forKey: Self.styleOverridesDefaultsKey)
        }
    }

    private func syncSnapshotAndNotify() {
        syncSnapshot(postNotification: true)
    }

    private func syncSnapshot(postNotification: Bool) {
        let effective = effectiveTheme
        let snap = OneBoardThemeSnapshot(theme: effective, style: effective.style, layout: effective.layout)
        if updatesSharedSnapshot {
            Self.sharedSnapshotBox.set(snap)
        }
        revision &+= 1
        if postNotification {
            NotificationCenter.default.post(name: .oneBoardThemeDidChange, object: nil)
        }
    }

    private static func validRelativePath(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.contains("\0")
            && !path.split(separator: "/").contains("..")
    }

    private static func containedFile(_ path: String, in base: URL) -> URL? {
        guard validRelativePath(path) else { return nil }
        let root = base.resolvingSymlinksInPath().standardizedFileURL
        let target = root.appendingPathComponent(path).standardizedFileURL
        guard target.path.hasPrefix(root.path + "/"), FileManager.default.fileExists(atPath: target.path),
              target.resolvingSymlinksInPath().path == target.path else { return nil }
        return base.appendingPathComponent(path)
    }

    private static func isRegularTree(_ directory: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
        guard let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys)) else {
            return false
        }
        for case let file as URL in entries {
            guard let values = try? file.resourceValues(forKeys: keys), values.isSymbolicLink != true,
                  values.isRegularFile == true || values.isDirectory == true else { return false }
        }
        return true
    }

    private static func slugify(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let scalars = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let cleaned = String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "theme" : cleaned
    }

    private static func locateThemeJSON(in root: URL) -> URL? {
        let direct = root.appendingPathComponent("theme.json")
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        for case let fileURL as URL in enumerator where fileURL.lastPathComponent == "theme.json" {
            return fileURL
        }
        return nil
    }

    private static func runDitto(arguments: [String]) throws {
        let result = ProcessRunner.run(executablePath: "/usr/bin/ditto", arguments: arguments, timeout: 30)
        if result.timedOut || result.exitCode != 0 {
            throw OneBoardThemeError.archiveFailed(result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
