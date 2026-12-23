import Foundation

/// 当前宿主微内核支持的插件 API 主版本。
public let OneBoardPluginAPIVersion = 2

/// 插件运行轨道类型。
public enum OneBoardPluginKind: String, Codable, Hashable, Sendable {
    case builtin
    case nativeBundle
    case js
    case helper
    case theme
}

/// 插件声明权限枚举：用于安装前权限确认与运行时最小权限拦截。
public enum OneBoardPluginPermission: String, Codable, CaseIterable, Hashable, Sendable {
    case clipboardRead = "clipboard.read"
    case clipboardWrite = "clipboard.write"
    case network = "network"
    case filesystemSelected = "filesystem.selected"
    case shell = "shell"
    case notifications = "notifications"
    case launcherCommands = "launcher.commands"
    case accessibility = "accessibility"
    case pasteboard = "pasteboard"
    case screenRecording = "screenRecording"
    case fullDiskAccess = "fullDiskAccess"
    case automation = "automation"
    case localNetwork = "localNetwork"

    public enum RiskLevel: String, Sendable {
        case low
        case medium
        case high
    }

    public var riskLevel: RiskLevel {
        switch self {
        case .notifications, .launcherCommands:
            return .low
        case .clipboardRead, .clipboardWrite, .pasteboard, .network, .filesystemSelected, .automation, .localNetwork:
            return .medium
        case .shell, .accessibility, .screenRecording, .fullDiskAccess:
            return .high
        }
    }

    public var localizedTitle: String {
        switch self {
        case .clipboardRead: return L10n.tr("读取剪贴板")
        case .clipboardWrite: return L10n.tr("写入剪贴板")
        case .pasteboard: return L10n.tr("访问剪贴板")
        case .network: return L10n.tr("访问网络")
        case .filesystemSelected: return L10n.tr("读写已选文件")
        case .shell: return L10n.tr("执行本机命令")
        case .notifications: return L10n.tr("发送系统通知")
        case .launcherCommands: return L10n.tr("注册启动器命令")
        case .accessibility: return L10n.tr("辅助功能")
        case .screenRecording: return L10n.tr("屏幕录制")
        case .fullDiskAccess: return L10n.tr("完全磁盘访问")
        case .automation: return L10n.tr("自动化控制")
        case .localNetwork: return L10n.tr("本地网络")
        }
    }
}

/// 前向兼容数组解码器：跳过未知的权限、能力或分类枚举项，避免新版本字段导致整份清单或市场索引解码失败。
struct OneBoardLossyCodableArray<Element: Decodable>: Decodable {
    private struct AnyDecodable: Decodable {}

    let elements: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var decoded: [Element] = []
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                decoded.append(element)
            } else {
                _ = try? container.decode(AnyDecodable.self)
            }
        }
        self.elements = decoded
    }
}

/// 插件声明的启动器/快捷命令项。
public struct OneBoardPluginCommandManifest: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let keyword: String?
    public let icon: String?

    public init(id: String, title: String, keyword: String? = nil, icon: String? = nil) {
        self.id = id
        self.title = title
        self.keyword = keyword
        self.icon = icon
    }
}

/// 声明式设置表单控件类型（供 JS 插件自动生成原生设置页）。
public enum OneBoardPluginSettingsFieldKind: String, Codable, Hashable, Sendable {
    case section
    case toggle
    case text
    case number
    case select
    case button
}

/// 声明式下拉选项。
public struct OneBoardPluginSettingsFieldOption: Codable, Hashable, Sendable {
    public let value: String
    public let label: String

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

/// 声明式设置表单字段定义。
public struct OneBoardPluginSettingsFieldManifest: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: OneBoardPluginSettingsFieldKind
    public let title: String
    public let description: String?
    public let defaultValue: String?
    public let placeholder: String?
    public let minValue: Double?
    public let maxValue: Double?
    public let step: Double?
    public let options: [OneBoardPluginSettingsFieldOption]?

    public init(
        id: String,
        kind: OneBoardPluginSettingsFieldKind,
        title: String,
        description: String? = nil,
        defaultValue: String? = nil,
        placeholder: String? = nil,
        minValue: Double? = nil,
        maxValue: Double? = nil,
        step: Double? = nil,
        options: [OneBoardPluginSettingsFieldOption]? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.description = description
        self.defaultValue = defaultValue
        self.placeholder = placeholder
        self.minValue = minValue
        self.maxValue = maxValue
        self.step = step
        self.options = options
    }
}

/// 插件声明的设置页入口：原生 `.bundle` 使用 `slot`，JS 插件使用 `fields`。
public struct OneBoardPluginSettingsPageManifest: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let icon: String?
    public let iconColor: String?
    public let group: String?
    public let slot: String?
    public let fields: [OneBoardPluginSettingsFieldManifest]?

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        icon: String? = nil,
        iconColor: String? = nil,
        group: String? = nil,
        slot: String? = nil,
        fields: [OneBoardPluginSettingsFieldManifest]? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.iconColor = iconColor
        self.group = group
        self.slot = slot
        self.fields = fields
    }
}

/// Declarative, local UI entry. The containing manifest owns the destination.
public struct OneBoardPluginFeatureManifest: Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let icon: String?
    public let detail: String?
    public let action: String?
    public let command: String?
    public let settingsPage: String?
    public let menu: Bool?
    public let shortcut: Bool?
    public let finderSelection: Bool?

    public init(id: String, title: String, icon: String? = nil, detail: String? = nil,
                action: String? = nil, command: String? = nil, settingsPage: String? = nil,
                menu: Bool = false, shortcut: Bool = false, finderSelection: Bool = false) {
        self.id = id
        self.title = title
        self.icon = icon
        self.detail = detail
        self.action = action
        self.command = command
        self.settingsPage = settingsPage
        self.menu = menu
        self.shortcut = shortcut
        self.finderSelection = finderSelection
    }
}

/// 只声明申请接入的动作。签名提供方、参数和权限以宿主的共享契约为准。
public struct PluginAutomationManifest: Codable, Hashable, Sendable {
    public let contractVersion: Int
    public let actions: [String]

    public init(contractVersion: Int, actions: [String]) {
        self.contractVersion = contractVersion
        self.actions = actions
    }
}

/// 插件清单（manifest.json）结构定义（兼容 v1 与 v2 微内核规范）。
public struct OneBoardPluginManifest: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    public let pluginApiVersion: Int?
    public let minHostVersion: String?
    public let kind: OneBoardPluginKind
    public let entry: String
    public let helperEntry: String?
    public let author: String?
    public let summary: String?
    public let highlights: [String]?
    public let usageSteps: [String]?
    public let previewImages: [String]?
    public let previewVideoURL: String?
    public let category: OneBoardPluginCategory?
    public let icon: String?
    public let permissions: [OneBoardPluginPermission]
    public let requiredPluginIDs: [String]?
    public let systemPermissions: [OneBoardPluginSystemPermissionRequirement]?
    public let providedCapabilities: [OneBoardPluginCapabilityID]?
    public let optionalCapabilities: [OneBoardPluginCapabilityID]?
    public let commands: [OneBoardPluginCommandManifest]?
    public let automation: PluginAutomationManifest?
    public let features: [OneBoardPluginFeatureManifest]?
    public let settingsPages: [OneBoardPluginSettingsPageManifest]?
    public let themeEntry: String?
    public let dataSubdirectories: [String]?
    public let expectedTeamID: String?
    public let sha256: String?
    public let signature: String?

    public init(
        id: String,
        name: String,
        version: String,
        pluginApiVersion: Int? = nil,
        minHostVersion: String? = nil,
        kind: OneBoardPluginKind = .js,
        entry: String = "main.js",
        helperEntry: String? = nil,
        author: String? = nil,
        summary: String? = nil,
        highlights: [String]? = nil,
        usageSteps: [String]? = nil,
        previewImages: [String]? = nil,
        previewVideoURL: String? = nil,
        category: OneBoardPluginCategory? = .developer,
        icon: String? = nil,
        permissions: [OneBoardPluginPermission] = [],
        requiredPluginIDs: [String]? = nil,
        systemPermissions: [OneBoardPluginSystemPermissionRequirement]? = nil,
        providedCapabilities: [OneBoardPluginCapabilityID]? = nil,
        optionalCapabilities: [OneBoardPluginCapabilityID]? = nil,
        commands: [OneBoardPluginCommandManifest]? = nil,
        automation: PluginAutomationManifest? = nil,
        features: [OneBoardPluginFeatureManifest]? = nil,
        settingsPages: [OneBoardPluginSettingsPageManifest]? = nil,
        themeEntry: String? = nil,
        dataSubdirectories: [String]? = nil,
        expectedTeamID: String? = nil,
        sha256: String? = nil,
        signature: String? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.pluginApiVersion = pluginApiVersion
        self.minHostVersion = minHostVersion
        self.kind = kind
        self.entry = entry
        self.helperEntry = helperEntry
        self.author = author
        self.summary = summary
        self.highlights = highlights
        self.usageSteps = usageSteps
        self.previewImages = previewImages
        self.previewVideoURL = previewVideoURL
        self.category = category
        self.icon = icon
        self.permissions = permissions
        self.requiredPluginIDs = requiredPluginIDs
        self.systemPermissions = systemPermissions
        self.providedCapabilities = providedCapabilities
        self.optionalCapabilities = optionalCapabilities
        self.commands = commands
        self.automation = automation
        self.features = features
        self.settingsPages = settingsPages
        self.themeEntry = themeEntry
        self.dataSubdirectories = dataSubdirectories
        self.expectedTeamID = expectedTeamID
        self.sha256 = sha256
        self.signature = signature
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, version, pluginApiVersion, minHostVersion, kind, entry, helperEntry
        case author, summary, highlights, usageSteps, previewImages, previewVideoURL, category, icon, permissions, requiredPluginIDs
        case systemPermissions, providedCapabilities, optionalCapabilities, commands, features, settingsPages, themeEntry
        case dataSubdirectories, expectedTeamID, sha256, signature, automation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.version = try c.decode(String.self, forKey: .version)
        self.pluginApiVersion = try c.decodeIfPresent(Int.self, forKey: .pluginApiVersion)
        self.minHostVersion = try c.decodeIfPresent(String.self, forKey: .minHostVersion)
        self.kind = try c.decodeIfPresent(OneBoardPluginKind.self, forKey: .kind) ?? .js
        self.entry = try c.decode(String.self, forKey: .entry)
        self.helperEntry = try c.decodeIfPresent(String.self, forKey: .helperEntry)
        self.author = try c.decodeIfPresent(String.self, forKey: .author)
        self.summary = try c.decodeIfPresent(String.self, forKey: .summary)
        self.highlights = try c.decodeIfPresent([String].self, forKey: .highlights)
        self.usageSteps = try c.decodeIfPresent([String].self, forKey: .usageSteps)
        self.previewImages = try c.decodeIfPresent([String].self, forKey: .previewImages)
        self.previewVideoURL = try c.decodeIfPresent(String.self, forKey: .previewVideoURL)
        if let rawCategory = try c.decodeIfPresent(String.self, forKey: .category) {
            if let known = OneBoardPluginCategory(rawValue: rawCategory) {
                self.category = known
            } else if rawCategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "productivity" {
                self.category = .dailyTools
            } else {
                self.category = .developer
            }
        } else {
            self.category = nil
        }
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon)
        self.permissions = (try c.decodeIfPresent(OneBoardLossyCodableArray<OneBoardPluginPermission>.self, forKey: .permissions))?.elements ?? []
        self.requiredPluginIDs = try c.decodeIfPresent([String].self, forKey: .requiredPluginIDs)
        self.systemPermissions = (try c.decodeIfPresent(OneBoardLossyCodableArray<OneBoardPluginSystemPermissionRequirement>.self, forKey: .systemPermissions))?.elements
        self.providedCapabilities = (try c.decodeIfPresent(OneBoardLossyCodableArray<OneBoardPluginCapabilityID>.self, forKey: .providedCapabilities))?.elements
        self.optionalCapabilities = (try c.decodeIfPresent(OneBoardLossyCodableArray<OneBoardPluginCapabilityID>.self, forKey: .optionalCapabilities))?.elements
        self.commands = try c.decodeIfPresent([OneBoardPluginCommandManifest].self, forKey: .commands)
        // 未知或损坏的可选声明不能阻断原有菜单和设置，也不能授予调用权。
        self.automation = try? c.decode(PluginAutomationManifest.self, forKey: .automation)
        self.features = try? c.decode(OneBoardLossyCodableArray<OneBoardPluginFeatureManifest>.self, forKey: .features).elements
        self.settingsPages = try c.decodeIfPresent([OneBoardPluginSettingsPageManifest].self, forKey: .settingsPages)
        self.themeEntry = try c.decodeIfPresent(String.self, forKey: .themeEntry)
        self.dataSubdirectories = try c.decodeIfPresent([String].self, forKey: .dataSubdirectories)
        self.expectedTeamID = try c.decodeIfPresent(String.self, forKey: .expectedTeamID)
        self.sha256 = try c.decodeIfPresent(String.self, forKey: .sha256)
        self.signature = try c.decodeIfPresent(String.self, forKey: .signature)
    }
}

/// 插件清单与安全校验错误。
public enum OneBoardPluginValidationError: LocalizedError, Equatable, Sendable {
    case invalidPluginID(String)
    case intelligenceRestartRequired
    case sourceConflict(String)
    case emptyField(String)
    case unsafeEntryPath(String)
    case missingEntryFile(String)
    case unsupportedHostVersion(required: String, current: String)
    case unsupportedPluginAPI(required: Int, current: Int)
    case revokedPlugin(String)
    case checksumMismatch
    case invalidSignature
    case codeSignatureInvalid(String)
    case archiveExtractionFailed(String)
    case nativeBundleLoadFailed(String)
    case permissionDenied(OneBoardPluginPermission)
    case scriptError(String)
    case executionTimedOut(TimeInterval)
    case commandNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .intelligenceRestartRequired: return L10n.tr("请重启 OneBoard，再管理本地知识库和屏幕记忆。")
        case .sourceConflict(let id): return L10n.format("插件 %@ 的标识或来源冲突，已取消安装。", id)
        case .invalidPluginID(let id): return "Invalid plugin ID: \(id)"
        case .emptyField(let name): return "Required manifest field is empty: \(name)"
        case .unsafeEntryPath(let path): return "Unsafe plugin entry path: \(path)"
        case .missingEntryFile(let path): return "Plugin entry file not found: \(path)"
        case .unsupportedHostVersion(let req, let cur): return "Plugin requires OneBoard >= \(req) (current: \(cur))"
        case .unsupportedPluginAPI(let req, let cur): return "Plugin requires API v\(req) (host supports up to v\(cur))"
        case .revokedPlugin(let id): return "Plugin has been revoked: \(id)"
        case .checksumMismatch: return "Plugin SHA-256 checksum mismatch"
        case .invalidSignature: return "Plugin Ed25519 signature verification failed"
        case .codeSignatureInvalid(let msg): return "Native plugin code signature invalid: \(msg)"
        case .archiveExtractionFailed(let msg): return "Plugin archive extraction failed: \(msg)"
        case .nativeBundleLoadFailed(let msg): return "Failed to load native plugin bundle: \(msg)"
        case .permissionDenied(let perm): return "Plugin permission denied: \(perm.rawValue)"
        case .scriptError(let msg): return "JS runtime error: \(msg)"
        case .executionTimedOut(let sec): return "Plugin execution timed out after \(String(format: "%.1f", sec))s"
        case .commandNotFound(let cmd): return "Plugin command not found: \(cmd)"
        }
    }
}

/// 清单校验器：校验 Reverse-DNS ID、必填字段、API 版本、最低宿主版本（SemVer）与相对入口路径安全性（阻断目录穿越）。
public enum OneBoardPluginManifestValidator {
    private static let idPattern = #"^[a-z0-9]+(\.[a-z0-9-]+){2,}$"#

    public static func compareSemVer(_ lhs: String, _ rhs: String) -> ComparisonResult {
        func parse(_ version: String) -> [Int] {
            let core = version.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parse(lhs)
        let b = parse(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }
        return .orderedSame
    }

    public static func validateRelativePath(_ path: String) throws {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw OneBoardPluginValidationError.emptyField("entry")
        }
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") || trimmed.contains("\\") {
            throw OneBoardPluginValidationError.unsafeEntryPath(trimmed)
        }
        let components = trimmed.split(separator: "/")
        if components.contains("..") || components.contains(".") {
            throw OneBoardPluginValidationError.unsafeEntryPath(trimmed)
        }
    }

    public static func validate(
        _ manifest: OneBoardPluginManifest,
        currentHostVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    ) throws {
        let id = manifest.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.range(of: idPattern, options: .regularExpression) != nil else {
            throw OneBoardPluginValidationError.invalidPluginID(manifest.id)
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OneBoardPluginValidationError.emptyField("name")
        }
        guard !manifest.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OneBoardPluginValidationError.emptyField("version")
        }
        if let apiVersion = manifest.pluginApiVersion, apiVersion > OneBoardPluginAPIVersion {
            throw OneBoardPluginValidationError.unsupportedPluginAPI(required: apiVersion, current: OneBoardPluginAPIVersion)
        }
        if let required = manifest.minHostVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
           !required.isEmpty,
           let current = currentHostVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
           !current.isEmpty,
           compareSemVer(current, required) == .orderedAscending {
            throw OneBoardPluginValidationError.unsupportedHostVersion(required: required, current: current)
        }
        try validateRelativePath(manifest.entry)
        if let helperEntry = manifest.helperEntry, !helperEntry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try validateRelativePath(helperEntry)
        }
        if let dataDirs = manifest.dataSubdirectories {
            for dir in dataDirs {
                try validateRelativePath(dir)
            }
        }
    }

    public static func loadAndValidate(
        from directoryURL: URL,
        currentHostVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    ) throws -> OneBoardPluginManifest {
        let manifestURL = directoryURL.appendingPathComponent("manifest.json")
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(OneBoardPluginManifest.self, from: data)
        try validate(manifest, currentHostVersion: currentHostVersion)
        let entryURL = directoryURL.appendingPathComponent(manifest.entry).standardizedFileURL
        let basePath = directoryURL.standardizedFileURL.path
        guard entryURL.path.hasPrefix(basePath + "/"), FileManager.default.fileExists(atPath: entryURL.path) else {
            throw OneBoardPluginValidationError.missingEntryFile(manifest.entry)
        }
        return manifest
    }
}
