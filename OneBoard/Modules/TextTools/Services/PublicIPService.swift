import OneBoardCore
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
    static func fetch() async throws -> PublicIPInfo {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(from: URL(string: "https://ipwho.is/")!)
        return try decode(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
