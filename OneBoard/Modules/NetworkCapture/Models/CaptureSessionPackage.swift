import OneBoardCore
import Foundation
import CryptoKit

struct CaptureSessionPackage: Codable {
    var flows: [CaptureFlow]
    var rules: [CaptureRule]
    var streams: [String: [String]]
    struct Envelope: Codable { var schemaVersion: Int; var sha256: String; var payload: Data }
    func encoded() throws -> Data {
        let payload = try JSONEncoder().encode(self)
        return try JSONEncoder().encode(Envelope(schemaVersion: 1, sha256: SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined(), payload: payload))
    }
    static func read(_ url: URL) throws -> CaptureSessionPackage? {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        guard size <= 160 * 1024 * 1024 else { throw CaptureFailure(message: "会话包最多 160 MB") }
        let data = try Data(contentsOf: url)
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { return nil }
        guard envelope.schemaVersion == 1, SHA256.hash(data: envelope.payload).map({ String(format: "%02x", $0) }).joined() == envelope.sha256 else { throw CaptureFailure(message: "会话包版本不支持或内容校验失败") }
        var value = try JSONDecoder().decode(CaptureSessionPackage.self, from: envelope.payload)
        guard value.flows.count <= 1000, value.rules.count <= 50, value.streams.count <= 1000,
              value.flows.reduce(0, { $0 + $1.requestBody.count + $1.responseBody.count + ($1.requestDecoded?.count ?? 0) + ($1.responseDecoded?.count ?? 0) }) <= 64 * 1024 * 1024,
              value.streams.values.flatMap({ $0 }).reduce(0, { $0 + $1.utf8.count }) <= 16 * 1024 * 1024,
              value.streams.values.allSatisfy({ $0.count <= 100 && $0.allSatisfy { $0.utf8.count <= 65536 } }),
              value.flows.allSatisfy({ $0.validImportedMetadata }) else { throw CaptureFailure(message: "会话包超过资源限制或元数据无效") }
        guard Set(value.flows.map(\.id)).count == value.flows.count else { throw CaptureFailure(message: "会话包包含重复请求标识") }
        let ids = Dictionary(uniqueKeysWithValues: value.flows.map { ($0.id, UUID().uuidString) })
        value.flows = value.flows.map { original in var f = original; f.id = ids[f.id]!; f.replayOf = f.replayOf.flatMap { ids[$0] }; f.favorite = false; return f }
        value.streams = Dictionary(uniqueKeysWithValues: value.streams.compactMap { key, messages in ids[key].map { ($0, messages) } })
        value.rules = value.rules.map { rule in var r = rule; r.id = UUID().uuidString; r.enabled = false; return r }
        return value
    }
}
