import CryptoKit
import Foundation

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

/// 插件市场索引条目。
public struct OneBoardMarketplaceItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    public let author: String
    public let summary: String
    public let category: OneBoardPluginCategory
    public let kind: OneBoardPluginKind
    public let icon: String
    public let sizeLabel: String
    public let verified: Bool
    public let permissions: [OneBoardPluginPermission]
    public let bundledScript: String?
    public let downloadURL: String?
    public let sha256: String?
    public let signature: String?
    public let sourceID: String?
    public let sourceName: String?

    public init(
        id: String,
        name: String,
        version: String,
        author: String,
        summary: String,
        category: OneBoardPluginCategory,
        kind: OneBoardPluginKind = .js,
        icon: String = "puzzlepiece.extension.fill",
        sizeLabel: String = "12 KB",
        verified: Bool = true,
        permissions: [OneBoardPluginPermission] = [],
        bundledScript: String? = nil,
        downloadURL: String? = nil,
        sha256: String? = nil,
        signature: String? = nil,
        sourceID: String? = nil,
        sourceName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.summary = summary
        self.category = category
        self.kind = kind
        self.icon = icon
        self.sizeLabel = sizeLabel
        self.verified = verified
        self.permissions = permissions
        self.bundledScript = bundledScript
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.signature = signature
        self.sourceID = sourceID
        self.sourceName = sourceName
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

    public init(schemaVersion: Int = 1, revoked: [String] = [], plugins: [OneBoardMarketplaceItem] = []) {
        self.schemaVersion = schemaVersion
        self.revoked = revoked
        self.plugins = plugins
    }
}
