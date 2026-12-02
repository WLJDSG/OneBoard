import Foundation

/// GitHub Releases API 返回的资产条目。
public struct GitHubAssetDTO: Decodable, Sendable {
    public let name: String
    public let size: Int64
    public let browserDownloadURL: URL
    public let contentType: String?

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadURL = "browser_download_url"
        case contentType = "content_type"
    }
}

/// GitHub Releases API 返回的发布条目。
public struct GitHubReleaseDTO: Decodable, Sendable {
    public let tagName: String
    public let name: String?
    public let body: String?
    public let publishedAt: Date?
    public let htmlURL: URL
    public let draft: Bool
    public let prerelease: Bool
    public let assets: [GitHubAssetDTO]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case publishedAt = "published_at"
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }
}

/// 可下载的更新资产信息。
public struct UpdateAsset: Equatable, Sendable {
    public let name: String
    public let size: Int64
    public let downloadURL: URL

    public init(name: String, size: Int64, downloadURL: URL) {
        self.name = name
        self.size = size
        self.downloadURL = downloadURL
    }
}

/// 标准化后的可展示/可安装版本信息。
public struct UpdateRelease: Equatable, Identifiable, Sendable {
    public var id: String { tagName }
    public let tagName: String
    public let version: AppVersion
    public let title: String
    public let notes: String
    public let publishedAt: Date?
    public let releasePageURL: URL
    public let dmgAsset: UpdateAsset?
    public let sha256Asset: UpdateAsset?

    public init(
        tagName: String,
        version: AppVersion,
        title: String,
        notes: String,
        publishedAt: Date?,
        releasePageURL: URL,
        dmgAsset: UpdateAsset?,
        sha256Asset: UpdateAsset?
    ) {
        self.tagName = tagName
        self.version = version
        self.title = title
        self.notes = notes
        self.publishedAt = publishedAt
        self.releasePageURL = releasePageURL
        self.dmgAsset = dmgAsset
        self.sha256Asset = sha256Asset
    }
}

/// 应用更新状态机。
public enum AppUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(AppVersion)
    case updateAvailable(latest: UpdateRelease, incremental: [UpdateRelease])
    case downloading(version: AppVersion, progress: Double, downloadedBytes: Int64, totalBytes: Int64)
    case verifying(AppVersion)
    case installing(AppVersion)
    case failed(String)

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        case .idle, .upToDate, .updateAvailable, .failed:
            return false
        }
    }
}
