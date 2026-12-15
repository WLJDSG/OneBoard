import Foundation

struct PublicIPInfo: Decodable, Equatable {
    struct Connection: Decodable, Equatable { let asn: Int?; let org: String?; let isp: String? }
    struct Zone: Decodable, Equatable { let id: String? }
    let ip: String
    let country: String?
    let region: String?
    let city: String?
    let connection: Connection?
    let timezone: Zone?
    var location: String { [country, region, city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
}

enum PublicIPService {
    static func decode(_ data: Data, status: Int) throws -> PublicIPInfo {
        guard (200..<300).contains(status) else { throw TextToolError(message: "公网查询失败：HTTP \(status)") }
        struct State: Decodable { let success: Bool?; let message: String? }
        let state = try JSONDecoder().decode(State.self, from: data)
        guard state.success == true else { throw TextToolError(message: state.message ?? "公网查询未返回有效结果") }
        let info = try JSONDecoder().decode(PublicIPInfo.self, from: data)
        guard !info.ip.isEmpty else { throw TextToolError(message: "公网查询缺少 IP 地址") }
        return info
    }

    private static func decodeIPInfo(_ data: Data, status: Int) throws -> PublicIPInfo {
        guard (200..<300).contains(status) else { throw TextToolError(message: "公网查询失败：HTTP \(status)") }
        struct Payload: Decodable {
            let ip: String
            let country: String?
            let region: String?
            let city: String?
            let org: String?
            let timezone: String?
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard !payload.ip.isEmpty else { throw TextToolError(message: "公网查询缺少 IP 地址") }
        return PublicIPInfo(
            ip: payload.ip,
            country: payload.country,
            region: payload.region,
            city: payload.city,
            connection: payload.org.map { PublicIPInfo.Connection(asn: nil, org: $0, isp: $0) },
            timezone: payload.timezone.map { PublicIPInfo.Zone(id: $0) }
        )
    }

    private static func decodeIPify(_ data: Data, status: Int) throws -> PublicIPInfo {
        guard (200..<300).contains(status) else { throw TextToolError(message: "公网查询失败：HTTP \(status)") }
        struct Payload: Decodable { let ip: String }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard !payload.ip.isEmpty else { throw TextToolError(message: "公网查询缺少 IP 地址") }
        return PublicIPInfo(ip: payload.ip, country: nil, region: nil, city: nil, connection: nil, timezone: nil)
    }

    static func fetch() async throws -> PublicIPInfo {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 8
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let sources: [(String, (Data, Int) throws -> PublicIPInfo)] = [
            ("https://ipwho.is/", decode),
            ("https://ipinfo.io/json", decodeIPInfo),
            ("https://api.ipify.org?format=json", decodeIPify),
        ]

        var lastError: Error = TextToolError(message: "公网信息暂不可用")
        for (urlString, parser) in sources {
            guard let url = URL(string: urlString) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                return try parser(data, status)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}
