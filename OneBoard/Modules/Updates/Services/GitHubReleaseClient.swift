import Foundation

public protocol GitHubReleaseClientProtocol: Sendable {
    func fetchReleases(bypassCache: Bool) async throws -> [UpdateRelease]
}

public enum GitHubReleaseError: LocalizedError, Sendable {
    case invalidResponse
    case rateLimited
    case repositoryUnavailable
    case httpError(Int)
    case networkFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return L10n.tr("GitHub 返回的更新数据格式无效。")
        case .rateLimited:
            return L10n.tr("GitHub API 请求过于频繁，请稍后再试。")
        case .repositoryUnavailable:
            return L10n.tr("暂无可用发布版本，请稍后再试。")
        case .httpError(let code):
            return L10n.format("检查更新失败（HTTP %@）。", String(code))
        case .networkFailure(let detail):
            return L10n.format("无法连接 GitHub：%@", detail)
        }
    }
}

/// 优先从静态 releases.json 清单拉取 OneBoard 版本与更新日志，失败时回退到 GitHub Releases API。
public actor GitHubReleaseClient: GitHubReleaseClientProtocol {
    public static let defaultRepository = "WLJDSG/OneBoard-Releases"
    public static let defaultManifestEndpoint = URL(string: "https://github.com/\(defaultRepository)/releases/latest/download/releases.json")!
    public static let defaultEndpoint = URL(string: "https://api.github.com/repos/\(defaultRepository)/releases?per_page=30")!

    private let session: URLSession
    private let endpoint: URL
    private let fallbackEndpoint: URL?
    private let userAgent: String

    private var cachedETags: [URL: String] = [:]
    private var cachedReleases: [URL: [UpdateRelease]] = [:]

    public init(
        session: URLSession = .shared,
        endpoint: URL = GitHubReleaseClient.defaultManifestEndpoint,
        fallbackEndpoint: URL? = GitHubReleaseClient.defaultEndpoint,
        userAgent: String = "OneBoard/\(AppVersion.current.rawString)"
    ) {
        self.session = session
        self.endpoint = endpoint
        self.fallbackEndpoint = fallbackEndpoint
        self.userAgent = userAgent
    }

    public func fetchReleases(bypassCache: Bool) async throws -> [UpdateRelease] {
        do {
            return try await fetchReleases(from: endpoint, bypassCache: bypassCache)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let fallbackEndpoint, fallbackEndpoint != endpoint {
                return try await fetchReleases(from: fallbackEndpoint, bypassCache: bypassCache)
            }
            throw error
        }
    }

    private func fetchReleases(from url: URL, bypassCache: Bool) async throws -> [UpdateRelease] {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.cachePolicy = bypassCache ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
        let accept = url.host == "api.github.com" ? "application/vnd.github+json" : "application/json"
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if !bypassCache, let cachedETag = cachedETags[url] {
            request.setValue(cachedETag, forHTTPHeaderField: "If-None-Match")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw GitHubReleaseError.networkFailure(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw GitHubReleaseError.invalidResponse
        }

        if http.statusCode == 304, let cached = cachedReleases[url] {
            return cached
        }

        switch http.statusCode {
        case 200:
            break
        case 403, 429:
            throw GitHubReleaseError.rateLimited
        case 404:
            throw GitHubReleaseError.repositoryUnavailable
        default:
            throw GitHubReleaseError.httpError(http.statusCode)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let dtos: [GitHubReleaseDTO]
        do {
            dtos = try decoder.decode([GitHubReleaseDTO].self, from: data)
        } catch {
            throw GitHubReleaseError.invalidResponse
        }

        let releases = Self.normalize(dtos: dtos)
        if let etag = http.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
            cachedETags[url] = etag
        }
        cachedReleases[url] = releases
        return releases
    }

    /// 过滤草稿/预发布版本，解析版本号并按版本从新到旧排序。
    public static func normalize(dtos: [GitHubReleaseDTO]) -> [UpdateRelease] {
        dtos.compactMap { dto -> UpdateRelease? in
            guard !dto.draft, !dto.prerelease else { return nil }
            guard let version = AppVersion(parsing: dto.tagName) else { return nil }

            let dmgAsset = dto.assets.first { $0.name.lowercased().hasSuffix(".dmg") }
                .map { UpdateAsset(name: $0.name, size: $0.size, downloadURL: $0.browserDownloadURL) }
            let sha256Asset = dto.assets.first { $0.name.lowercased().hasSuffix(".sha256") }
                .map { UpdateAsset(name: $0.name, size: $0.size, downloadURL: $0.browserDownloadURL) }

            let cleanTitle = (dto.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = cleanTitle.isEmpty ? version.displayString : cleanTitle
            let notes = (dto.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            return UpdateRelease(
                tagName: dto.tagName,
                version: version,
                title: title,
                notes: notes,
                publishedAt: dto.publishedAt,
                releasePageURL: dto.htmlURL,
                dmgAsset: dmgAsset,
                sha256Asset: sha256Asset
            )
        }
        .sorted { $0.version > $1.version }
    }

    /// 计算当前版本之后的所有增量版本与最新版本。
    public static func evaluate(
        currentVersion: AppVersion,
        releases: [UpdateRelease]
    ) -> (latest: UpdateRelease?, incremental: [UpdateRelease]) {
        let sorted = releases.sorted { $0.version > $1.version }
        let incremental = sorted.filter { $0.version > currentVersion }
        return (incremental.first, incremental)
    }
}
