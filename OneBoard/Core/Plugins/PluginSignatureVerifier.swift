import CryptoKit
import Foundation
import Security

/// macOS 原生 `.bundle` 与辅助二进制代码签名校验器（Team ID 同源校验）。
public enum OneBoardNativeCodeSignatureVerifier {
    /// 获取当前宿主进程的 Apple Developer Team ID（开发期 ad-hoc 签名时返回 nil）。
    public static func currentHostTeamID() -> String? {
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess, let selfCode else {
            return nil
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        return teamIdentifier(of: staticCode)
    }

    public static func teamIdentifier(of staticCode: SecStaticCode) -> String? {
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String,
              !teamID.isEmpty
        else {
            return nil
        }
        return teamID
    }

    /// 校验原生插件 `.bundle` 或可执行文件的 macOS 代码签名及 Team ID。
    public static func verifyCodeSignature(at url: URL, expectedTeamID: String? = nil) throws {
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let staticCode else {
            throw OneBoardPluginValidationError.codeSignatureInvalid("SecStaticCodeCreateWithPath status=\(createStatus)")
        }
        let checkStatus = SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil)
        guard checkStatus == errSecSuccess else {
            throw OneBoardPluginValidationError.codeSignatureInvalid("SecStaticCodeCheckValidity status=\(checkStatus)")
        }
        let requiredTeamID = expectedTeamID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetTeamID = (requiredTeamID?.isEmpty == false) ? requiredTeamID : currentHostTeamID()
        if let targetTeamID, !targetTeamID.isEmpty {
            guard let actualTeamID = teamIdentifier(of: staticCode), actualTeamID == targetTeamID else {
                throw OneBoardPluginValidationError.codeSignatureInvalid("Team ID mismatch (expected \(targetTeamID))")
            }
        }
    }

    /// In-process plugins must match the signed host. Manifest and catalog can narrow that
    /// requirement but cannot substitute a different signing team. Ad-hoc development hosts
    /// can still test ordinary UI, without qualifying for signed automation.
    static func verifyInProcess(at url: URL, manifestTeam: String?, catalogTeam: String? = nil) throws {
        let teams = Set([currentHostTeamID(), catalogTeam, manifestTeam].compactMap { value -> String? in
            guard let team = value?.trimmingCharacters(in: .whitespacesAndNewlines), !team.isEmpty else { return nil }
            return team
        })
        guard teams.count <= 1 else {
            throw OneBoardPluginValidationError.codeSignatureInvalid("Conflicting in-process signing teams")
        }
        try verifyCodeSignature(at: url, expectedTeamID: teams.first)
    }
}

/// 插件供应链验签与吊销校验器（SHA-256 + Ed25519 + revoked 黑名单）。
public enum OneBoardPluginSignatureVerifier {
    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func verifySHA256(data: Data, expectedHex: String) -> Bool {
        sha256Hex(of: data).caseInsensitiveCompare(expectedHex.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    public static func verifyEd25519(
        payload: Data,
        signatureBase64: String,
        publicKeyBase64: String
    ) -> Bool {
        guard let sigData = Data(base64Encoded: signatureBase64),
              let keyData = Data(base64Encoded: publicKeyBase64),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        else {
            return false
        }
        return publicKey.isValidSignature(sigData, for: payload)
    }

    public static func verifyPackage(
        pluginID: String,
        payload: Data,
        expectedSHA256: String?,
        signatureBase64: String?,
        publicKeyBase64: String?,
        revokedPluginIDs: Set<String>
    ) throws {
        if revokedPluginIDs.contains(pluginID) {
            throw OneBoardPluginValidationError.revokedPlugin(pluginID)
        }
        if let expectedSHA256, !expectedSHA256.isEmpty {
            guard verifySHA256(data: payload, expectedHex: expectedSHA256) else {
                throw OneBoardPluginValidationError.checksumMismatch
            }
        }
        if let publicKeyBase64, !publicKeyBase64.isEmpty {
            guard let signatureBase64, !signatureBase64.isEmpty,
                  verifyEd25519(payload: payload, signatureBase64: signatureBase64, publicKeyBase64: publicKeyBase64)
            else {
                throw OneBoardPluginValidationError.invalidSignature
            }
        }
    }
}

/// 插件市场索引条目（支持 v2 架构分包下载地址、系统权限与强依赖声明）。
public struct OneBoardMarketplaceItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    public let pluginApiVersion: Int?
    public let author: String
    public let summary: String
    public let highlights: [String]?
    public let usageSteps: [String]?
    public let previewImages: [String]?
    public let previewVideoURL: String?
    public let category: OneBoardPluginCategory
    public let categoryName: String?
    public let kind: OneBoardPluginKind
    public let icon: String
    public let sizeLabel: String
    public let verified: Bool
    public let permissions: [OneBoardPluginPermission]
    public let requiredPluginIDs: [String]?
    public let systemPermissions: [OneBoardPluginSystemPermissionRequirement]?
    public let providedCapabilities: [OneBoardPluginCapabilityID]?
    public let optionalCapabilities: [OneBoardPluginCapabilityID]?
    public let commands: [OneBoardPluginCommandManifest]?
    public let features: [OneBoardPluginFeatureManifest]?
    public let settingsPages: [OneBoardPluginSettingsPageManifest]?
    public let bundledScript: String?
    public let downloadURL: String?
    public let arm64DownloadURL: String?
    public let x86_64DownloadURL: String?
    public let sha256: String?
    public let arm64Sha256: String?
    public let x86_64Sha256: String?
    public let signature: String?
    public let expectedTeamID: String?
    public let sourceID: String?
    public let sourceName: String?

    /// 按当前 CPU 架构解析优先下载地址。
    public var resolvedDownloadURL: String? {
        #if arch(arm64)
        return arm64DownloadURL ?? downloadURL
        #elseif arch(x86_64)
        return x86_64DownloadURL ?? downloadURL
        #else
        return downloadURL
        #endif
    }

    /// 按当前 CPU 架构解析对应的 SHA-256 摘要。
    public var resolvedSHA256: String? {
        #if arch(arm64)
        return arm64Sha256 ?? sha256
        #elseif arch(x86_64)
        return x86_64Sha256 ?? sha256
        #else
        return sha256
        #endif
    }

    public init(
        id: String,
        name: String,
        version: String,
        pluginApiVersion: Int? = nil,
        author: String,
        summary: String,
        highlights: [String]? = nil,
        usageSteps: [String]? = nil,
        previewImages: [String]? = nil,
        previewVideoURL: String? = nil,
        category: OneBoardPluginCategory,
        categoryName: String? = nil,
        kind: OneBoardPluginKind = .js,
        icon: String = "puzzlepiece.extension.fill",
        sizeLabel: String = "12 KB",
        verified: Bool = true,
        permissions: [OneBoardPluginPermission] = [],
        requiredPluginIDs: [String]? = nil,
        systemPermissions: [OneBoardPluginSystemPermissionRequirement]? = nil,
        providedCapabilities: [OneBoardPluginCapabilityID]? = nil,
        optionalCapabilities: [OneBoardPluginCapabilityID]? = nil,
        commands: [OneBoardPluginCommandManifest]? = nil,
        features: [OneBoardPluginFeatureManifest]? = nil,
        settingsPages: [OneBoardPluginSettingsPageManifest]? = nil,
        bundledScript: String? = nil,
        downloadURL: String? = nil,
        arm64DownloadURL: String? = nil,
        x86_64DownloadURL: String? = nil,
        sha256: String? = nil,
        arm64Sha256: String? = nil,
        x86_64Sha256: String? = nil,
        signature: String? = nil,
        expectedTeamID: String? = nil,
        sourceID: String? = nil,
        sourceName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.pluginApiVersion = pluginApiVersion
        self.author = author
        self.summary = summary
        self.highlights = highlights
        self.usageSteps = usageSteps
        self.previewImages = previewImages
        self.previewVideoURL = previewVideoURL
        self.category = category
        self.categoryName = categoryName
        self.kind = kind
        self.icon = icon
        self.sizeLabel = sizeLabel
        self.verified = verified
        self.permissions = permissions
        self.requiredPluginIDs = requiredPluginIDs
        self.systemPermissions = systemPermissions
        self.providedCapabilities = providedCapabilities
        self.optionalCapabilities = optionalCapabilities
        self.commands = commands
        self.features = features
        self.settingsPages = settingsPages
        self.bundledScript = bundledScript
        self.downloadURL = downloadURL
        self.arm64DownloadURL = arm64DownloadURL
        self.x86_64DownloadURL = x86_64DownloadURL
        self.sha256 = sha256
        self.arm64Sha256 = arm64Sha256
        self.x86_64Sha256 = x86_64Sha256
        self.signature = signature
        self.expectedTeamID = expectedTeamID
        self.sourceID = sourceID
        self.sourceName = sourceName
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, version, pluginApiVersion, author, summary, highlights, usageSteps, previewImages, previewVideoURL, category, categoryName
        case kind, icon, sizeLabel, verified, permissions, requiredPluginIDs
        case systemPermissions, providedCapabilities, optionalCapabilities, commands, features, settingsPages, bundledScript
        case downloadURL, arm64DownloadURL, x86_64DownloadURL
        case sha256, arm64Sha256, x86_64Sha256, signature, expectedTeamID, sourceID, sourceName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.version = try c.decode(String.self, forKey: .version)
        self.pluginApiVersion = try c.decodeIfPresent(Int.self, forKey: .pluginApiVersion)
        self.author = try c.decode(String.self, forKey: .author)
        self.summary = try c.decode(String.self, forKey: .summary)
        self.highlights = try c.decodeIfPresent([String].self, forKey: .highlights)
        self.usageSteps = try c.decodeIfPresent([String].self, forKey: .usageSteps)
        self.previewImages = try c.decodeIfPresent([String].self, forKey: .previewImages)
        self.previewVideoURL = try c.decodeIfPresent(String.self, forKey: .previewVideoURL)
        let explicitCategoryName = try c.decodeIfPresent(String.self, forKey: .categoryName)
        if let rawCategory = try c.decodeIfPresent(String.self, forKey: .category) {
            if let known = OneBoardPluginCategory(rawValue: rawCategory) {
                self.category = known
                self.categoryName = explicitCategoryName
            } else if rawCategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "productivity" {
                self.category = .dailyTools
                self.categoryName = explicitCategoryName
            } else {
                self.category = .developer
                self.categoryName = explicitCategoryName ?? rawCategory
            }
        } else {
            self.category = .developer
            self.categoryName = explicitCategoryName
        }
        self.kind = try c.decodeIfPresent(OneBoardPluginKind.self, forKey: .kind) ?? .js
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "puzzlepiece.extension.fill"
        self.sizeLabel = try c.decodeIfPresent(String.self, forKey: .sizeLabel) ?? "12 KB"
        self.verified = try c.decodeIfPresent(Bool.self, forKey: .verified) ?? false
        self.permissions = (try c.decodeIfPresent(OneBoardLossyCodableArray<OneBoardPluginPermission>.self, forKey: .permissions))?.elements ?? []
        self.requiredPluginIDs = try c.decodeIfPresent([String].self, forKey: .requiredPluginIDs)
        self.systemPermissions = (try c.decodeIfPresent(OneBoardLossyCodableArray<OneBoardPluginSystemPermissionRequirement>.self, forKey: .systemPermissions))?.elements
        self.providedCapabilities = (try c.decodeIfPresent(OneBoardLossyCodableArray<OneBoardPluginCapabilityID>.self, forKey: .providedCapabilities))?.elements
        self.optionalCapabilities = (try c.decodeIfPresent(OneBoardLossyCodableArray<OneBoardPluginCapabilityID>.self, forKey: .optionalCapabilities))?.elements
        self.commands = try? c.decode(OneBoardLossyCodableArray<OneBoardPluginCommandManifest>.self, forKey: .commands).elements
        self.features = try? c.decode(OneBoardLossyCodableArray<OneBoardPluginFeatureManifest>.self, forKey: .features).elements
        self.settingsPages = try? c.decode(OneBoardLossyCodableArray<OneBoardPluginSettingsPageManifest>.self, forKey: .settingsPages).elements
        self.bundledScript = try c.decodeIfPresent(String.self, forKey: .bundledScript)
        self.downloadURL = try c.decodeIfPresent(String.self, forKey: .downloadURL)
        self.arm64DownloadURL = try c.decodeIfPresent(String.self, forKey: .arm64DownloadURL)
        self.x86_64DownloadURL = try c.decodeIfPresent(String.self, forKey: .x86_64DownloadURL)
        self.sha256 = try c.decodeIfPresent(String.self, forKey: .sha256)
        self.arm64Sha256 = try c.decodeIfPresent(String.self, forKey: .arm64Sha256)
        self.x86_64Sha256 = try c.decodeIfPresent(String.self, forKey: .x86_64Sha256)
        self.signature = try c.decodeIfPresent(String.self, forKey: .signature)
        self.expectedTeamID = try c.decodeIfPresent(String.self, forKey: .expectedTeamID)
        self.sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID)
        self.sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName)
    }
}

/// 插件市场源配置（内置官方市场 + 用户添加的三方插件市场索引）。
public struct OneBoardMarketplaceSource: Codable, Identifiable, Hashable, Sendable {
    public static let officialID = "oneboard.official"

    public let id: String
    public var name: String
    public var urlString: String
    public let isOfficial: Bool
    public var isEnabled: Bool
    public var lastUpdatedAt: Date?
    public var lastError: String?
    public var pluginCount: Int

    public init(
        id: String = UUID().uuidString,
        name: String,
        urlString: String,
        isOfficial: Bool = false,
        isEnabled: Bool = true,
        lastUpdatedAt: Date? = nil,
        lastError: String? = nil,
        pluginCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.urlString = urlString
        self.isOfficial = isOfficial
        self.isEnabled = isEnabled
        self.lastUpdatedAt = lastUpdatedAt
        self.lastError = lastError
        self.pluginCount = pluginCount
    }
}

/// 插件市场索引文件结构（支持 revoked 远端吊销列表）。
public struct OneBoardMarketplaceCatalog: Codable, Sendable {
    public let schemaVersion: Int
    public let revoked: [String]
    public let plugins: [OneBoardMarketplaceItem]

    /// Old clients continue to read the standalone URLs in plugins.
    public let fileComponents: [OneBoardMarketplaceItem]?
    public let scheduleComponents: [OneBoardMarketplaceItem]?

    public init(schemaVersion: Int = 2, revoked: [String] = [], plugins: [OneBoardMarketplaceItem] = [],
                fileComponents: [OneBoardMarketplaceItem]? = nil, scheduleComponents: [OneBoardMarketplaceItem]? = nil) {
        self.scheduleComponents = scheduleComponents
        self.fileComponents = fileComponents
        self.schemaVersion = schemaVersion
        self.revoked = revoked
        self.plugins = plugins
    }
}
