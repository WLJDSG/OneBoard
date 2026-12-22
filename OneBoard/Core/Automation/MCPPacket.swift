import Foundation
import OneBoardMCPTransport

/// 字符串和数字请求号分开关联。它们不进入审计、持久化或内部任务键。
enum MCPIdentifier: Hashable, Sendable, Decodable {
    case text(String)
    case number(Int64)

    init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if let value = try? single.decode(Int64.self) { self = .number(value) }
        else { self = .text(try single.decode(String.self)) }
    }

    var value: Any {
        switch self {
        case .number(let n): n
        case .text(let s): s
        }
    }
}

struct MCPPacket: Sendable {
    enum Kind: String, Decodable, Sendable { case initialize, ready, cancel, list, call, ping, error, ignore }
    private struct Header: Decodable {
        let kind: Kind
        let id: MCPIdentifier?
        let code: Int?
        let cursor, name, version: String?
    }
    let kind: Kind
    let id: MCPIdentifier?
    let code: Int?
    let cursor, name, version: String?
    let arguments: Data

    init(line: Data, contract: AutomationContract) throws {
        let decoded = try contract.bridge.automation(Data("mcp\n".utf8) + line)
        let header = try JSONDecoder().decode(Header.self, from: decoded)
        kind = header.kind
        id = header.id
        code = header.code
        cursor = header.cursor
        name = header.name
        version = header.version
        if kind == .call,
           let fields = try JSONSerialization.jsonObject(with: decoded) as? AutomationContract.Object,
           let args = fields["arguments"] as? AutomationContract.Object {
            arguments = try JSONSerialization.data(withJSONObject: args, options: .withoutEscapingSlashes)
        } else {
            arguments = Data()
        }
    }
}

extension AutomationContract {
    func subject(_ client: PeerIdentity?, domain: UUID) throws -> UUID {
        guard let client else { return UUID() }
        let input = "subject\n\(domain.uuidString)\n\(client.team)\n\(client.identifier)"
        let data = try bridge.automation(Data(input.utf8))
        struct Subject: Decodable { let subject: UUID }
        return try JSONDecoder().decode(Subject.self, from: data).subject
    }
}

extension MCPChannel {
    func error(_ id: MCPIdentifier?, _ code: Int) {
        let message: String
        switch code {
        case -32700: message = "Parse error"
        case -32600: message = "Invalid request"
        case -32601: message = "Method not found"
        case -32602: message = "Invalid parameters or unavailable tool"
        case -32002: message = "Complete initialization first"
        case -32003: message = "Connection busy"
        default: message = "Request failed"
        }
        send(["jsonrpc": "2.0", "id": id?.value ?? NSNull(), "error": ["code": code, "message": message]])
    }

    func result(_ id: MCPIdentifier, _ value: AutomationContract.Object) {
        send(["jsonrpc": "2.0", "id": id.value, "result": value])
    }

    static func successFrame(_ id: MCPIdentifier, _ data: Data, structured: Bool) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? AutomationContract.Object else { return nil }
        var result: AutomationContract.Object = [
            "content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]], "isError": false
        ]
        if structured { result["structuredContent"] = object }
        return frame(["jsonrpc": "2.0", "id": id.value, "result": result])
    }

    func toolResult(_ id: MCPIdentifier, _ value: Result<Data, AutomationFailure>, structured: Bool) -> AutomationFailure.Code? {
        switch value {
        case .success(let data):
            guard let frame = Self.successFrame(id, data, structured: structured) else {
                return toolResult(id, .failure(AutomationFailure(.invalidInput)), structured: structured)
            }
            sendFrame(frame)
            return nil
        case .failure(let failure):
            var message = failure.code.rawValue
            if let line = failure.line, let column = failure.column { message += " (\(line), \(column))" }
            result(id, ["content": [["type": "text", "text": message]], "isError": true])
            return failure.code
        }
    }

    func changed() {
        send(["jsonrpc": "2.0", "method": "notifications/tools/list_changed"])
    }
}
