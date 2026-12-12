import Foundation

/// 当前宿主微内核支持的插件 API 主版本。
public let OneBoardPluginAPIVersion = 2

/// 插件运行轨道类型。
public enum OneBoardPluginKind: String, Codable, Hashable, Sendable {
    case builtin
    case nativeBundle
    case js
    case helper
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

    public enum RiskLevel: String, Sendable {
        case low
        case medium
        case high
    }

    public var riskLevel: RiskLevel {
        switch self {
        case .notifications, .launcherCommands:
            return .low
        case .clipboardRead, .clipboardWrite, .network, .filesystemSelected:
            return .medium
        case .shell:
            return .high
        }
    }

    public var localizedTitle: String {
        switch self {
        case .clipboardRead: return L10n.tr("读取剪贴板")
        case .clipboardWrite: return L10n.tr("写入剪贴板")
        case .network: return L10n.tr("访问网络")
        case .filesystemSelected: return L10n.tr("读写已选文件")
        case .shell: return L10n.tr("执行本机命令")
        case .notifications: return L10n.tr("发送系统通知")
        case .launcherCommands: return L10n.tr("注册启动器命令")
        }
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
    public let category: OneBoardPluginCategory?
    public let icon: String?
    public let permissions: [OneBoardPluginPermission]
    public let requiredPluginIDs: [String]?
    public let systemPermissions: [OneBoardPluginSystemPermissionRequirement]?
    public let providedCapabilities: [OneBoardPluginCapabilityID]?
    public let optionalCapabilities: [OneBoardPluginCapabilityID]?
    public let commands: [OneBoardPluginCommandManifest]?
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
        category: OneBoardPluginCategory? = .developer,
        icon: String? = nil,
        permissions: [OneBoardPluginPermission] = [],
        requiredPluginIDs: [String]? = nil,
        systemPermissions: [OneBoardPluginSystemPermissionRequirement]? = nil,
        providedCapabilities: [OneBoardPluginCapabilityID]? = nil,
        optionalCapabilities: [OneBoardPluginCapabilityID]? = nil,
        commands: [OneBoardPluginCommandManifest]? = nil,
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
        self.category = category
        self.icon = icon
        self.permissions = permissions
        self.requiredPluginIDs = requiredPluginIDs
        self.systemPermissions = systemPermissions
        self.providedCapabilities = providedCapabilities
        self.optionalCapabilities = optionalCapabilities
        self.commands = commands
        self.dataSubdirectories = dataSubdirectories
        self.expectedTeamID = expectedTeamID
        self.sha256 = sha256
        self.signature = signature
    }
}

/// 插件清单与安全校验错误。
public enum OneBoardPluginValidationError: LocalizedError, Equatable, Sendable {
    case invalidPluginID(String)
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
