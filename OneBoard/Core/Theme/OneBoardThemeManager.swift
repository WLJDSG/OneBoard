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

    public let themesDirectoryURL: URL
    private let userDefaults: UserDefaults
    private let updatesSharedSnapshot: Bool
    private var themeDirectoriesByID: [String: URL] = [:]
    private var themeFilesByID: [String: URL] = [:]
    private var externalPluginThemesByPluginID: [String: (theme: OneBoardThemeDefinition, directoryURL: URL)] = [:]
    private var draftStagingDirectoryURL: URL?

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
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-theme-draft-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        // 若原主题为目录型主题包，将现有 assets/ 和 icons/ 拷贝到草稿暂存区，避免修改原文件
        if let sourceDir = themeDirectoriesByID[base.id] {
            for sub in ["assets", "icons"] {
                let src = sourceDir.appendingPathComponent(sub, isDirectory: true)
                let dst = stagingDir.appendingPathComponent(sub, isDirectory: true)
                if FileManager.default.fileExists(atPath: src.path) {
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

    public func resolveAssetURL(relativePath: String, themeID: String? = nil) -> URL? {
        let clean = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.hasPrefix("/"), !clean.contains("..") else { return nil }
        if draftTheme != nil, (themeID == nil || themeID == draftTheme?.id), let staging = draftStagingDirectoryURL {
            let candidate = staging.appendingPathComponent(clean)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let targetThemeID = themeID ?? effectiveTheme.id
        if let dir = themeDirectoriesByID[targetThemeID] {
            let candidate = dir.appendingPathComponent(clean)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    public func loadAssetImage(relativePath: String, themeID: String? = nil) -> NSImage? {
        guard let url = resolveAssetURL(relativePath: relativePath, themeID: themeID) else { return nil }
        return NSImage(contentsOf: url)
    }

    // MARK: - 扫描、导出与一键导入

    public func reloadCustomThemes() {
        reloadCustomThemes(notify: true)
    }

    /// 注册第三方 `kind: "theme"` 插件提供的主题包（激活时自动接入，停用时自动注销）。
    public func registerExternalThemePlugin(pluginID: String, directoryURL: URL, themeEntry: String) {
        let entryURL = directoryURL.appendingPathComponent(themeEntry)
        guard FileManager.default.fileExists(atPath: entryURL.path),
              let data = try? Data(contentsOf: entryURL),
              var theme = try? JSONDecoder().decode(OneBoardThemeDefinition.self, from: data) else {
            return
        }
        let trimmedID = theme.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, !isBuiltinTheme(trimmedID) else { return }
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
                guard fm.fileExists(atPath: candidateURL.path),
                      let data = try? Data(contentsOf: candidateURL),
                      var theme = try? decoder.decode(OneBoardThemeDefinition.self, from: data) else {
                    continue
                }
                let trimmedID = theme.id.trimmingCharacters(in: .whitespacesAndNewlines)
                let trimmedName = theme.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedID.isEmpty, !trimmedName.isEmpty, !builtinIDs.contains(trimmedID) else {
                    continue
                }
                theme.isBuiltin = false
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
                dirsMap[t.id] = entry.directoryURL
                filesMap[t.id] = entry.directoryURL.appendingPathComponent("theme.json")
                loadedCustom.append(t)
            }
        }

        self.themeDirectoriesByID = dirsMap
        self.themeFilesByID = filesMap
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
            let tempRoot = FileManager.default.temporaryDirectory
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
                    if FileManager.default.fileExists(atPath: src.path) {
                        try? FileManager.default.copyItem(at: src, to: dst)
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
            let unzipDir = fm.temporaryDirectory
                .appendingPathComponent("oneboard-theme-import-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: unzipDir) }

            try Self.runDitto(arguments: ["-x", "-k", sourceURL.path, unzipDir.path])
            guard let themeJSONURL = Self.locateThemeJSON(in: unzipDir) else {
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
        if let dirURL = themeDirectoriesByID[id] {
            try? FileManager.default.removeItem(at: dirURL)
        } else if let fileURL = themeFilesByID[id] {
            try? FileManager.default.removeItem(at: fileURL)
        }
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
        guard !trimmedID.isEmpty else { throw OneBoardThemeError.invalidThemeID }
        guard !trimmedName.isEmpty else { throw OneBoardThemeError.emptyThemeName }
        theme.id = isBuiltinTheme(trimmedID) ? "\(trimmedID).custom" : trimmedID
        theme.name = trimmedName
        theme.isBuiltin = false
        return theme
    }

    @discardableResult
    private func persistThemeBundle(_ theme: OneBoardThemeDefinition, stagingDir: URL?) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: themesDirectoryURL, withIntermediateDirectories: true)
        let safeDirName = Self.slugify(theme.id)
        let destDir = themesDirectoryURL.appendingPathComponent(safeDirName, isDirectory: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        // 拷贝暂存资产目录
        if let stagingDir {
            for sub in ["assets", "icons"] {
                let src = stagingDir.appendingPathComponent(sub, isDirectory: true)
                let dst = destDir.appendingPathComponent(sub, isDirectory: true)
                if fm.fileExists(atPath: src.path), src.standardizedFileURL != dst.standardizedFileURL {
                    if fm.fileExists(atPath: dst.path) {
                        try? fm.removeItem(at: dst)
                    }
                    try? fm.copyItem(at: src, to: dst)
                }
            }
        }

        // 若存在旧的单文件 <id>.json，移除避免重复
        let legacyFile = themesDirectoryURL.appendingPathComponent("\(safeDirName).json")
        if fm.fileExists(atPath: legacyFile.path) {
            try? fm.removeItem(at: legacyFile)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try encoder.encode(theme)
        try encoded.write(to: destDir.appendingPathComponent("theme.json"), options: .atomic)
        let css = OneBoardCSSCompiler.serialize(theme)
        try Data(css.utf8).write(to: destDir.appendingPathComponent("style.css"), options: .atomic)
        return destDir
    }

    private func ensureDraftStagingDirectory() throws -> URL {
        if let existing = draftStagingDirectoryURL {
            return existing
        }
        let dir = FileManager.default.temporaryDirectory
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

    private static func slugify(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let scalars = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let cleaned = String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cleaned.isEmpty ? "theme" : cleaned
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
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = arguments
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errMsg = String(data: errData, encoding: .utf8) ?? "exit \(proc.terminationStatus)"
            throw OneBoardThemeError.archiveFailed(errMsg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        #endif
    }
}
