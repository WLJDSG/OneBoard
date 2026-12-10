import OneBoardCore
import Foundation

struct CaptureHeader: Codable, Hashable {
    var name: String
    var value: String
}

struct CaptureFlow: Codable, Identifiable, Hashable {
    static let unexecutedDraftMarker = "导入草稿，尚未执行"
    var id: String = UUID().uuidString
    var sessionID: String = ""
    var method = "GET"
    var url = ""
    var status = 0
    var duration: Double = 0
    var timings: [String: Double]?
    var storedBodyBytes: Int { requestBody.count + responseBody.count + (requestDecoded?.count ?? 0) + (responseDecoded?.count ?? 0) }
    var timestamp: Double = Date().timeIntervalSince1970
    var requestHeaders: [CaptureHeader] = []
    var responseHeaders: [CaptureHeader] = []
    var requestBody: Data = Data()
    var responseBody: Data = Data()
    var requestBytes = 0
    var responseBytes = 0
    var truncated = false
    var requestTruncated: Bool?
    var responseTruncated: Bool?
    var requestDecoded: Data?
    var responseDecoded: Data?
    var error = ""
    var `protocol` = "HTTP/1.1"
    var title: String?
    var tags: String?
    var notes: String?
    var replayToken: String?
    var completed: Bool? = true
    var replayOf: String?
    var favorite = false
    var isUnexecutedDraft: Bool { status == 0 && error == Self.unexecutedDraftMarker }
    var hasFailure: Bool { !isUnexecutedDraft && (!error.isEmpty || status >= 400 || completed != false && status == 0) }
    var statusLabel: String {
        completed == false ? "等待" : status == 0 ? (isUnexecutedDraft ? "未执行" : "失败") : String(status)
    }
    var statusSymbol: String {
        completed == false ? "clock" : isUnexecutedDraft ? "doc.badge.clock" : hasFailure ? "exclamationmark.circle" : "checkmark.circle"
    }
    var validImportedMetadata: Bool {
        duration.isFinite && (0...1e12).contains(duration) && timestamp.isFinite && (-62135596800...253402300799).contains(timestamp)
            && (timings ?? [:]).values.allSatisfy { $0.isFinite && (0...1e12).contains($0) }
            && requestBytes >= 0 && responseBytes >= 0 && url.utf8.count <= 65536
    }
    var host: String { URL(string: url)?.host ?? url }
    var path: String {
        guard let parts = URLComponents(string: url) else { return url }
        return parts.path + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
    }
    var contentType: String { responseHeaders.first { $0.name.lowercased() == "content-type" }?.value ?? "" }
    var isJSON: Bool { contentType.localizedCaseInsensitiveContains("json") }
    var requestText: String { Self.text(requestDecoded ?? requestBody) }
    var responseText: String { Self.text(responseDecoded ?? responseBody) }
    static func text(_ bytes: Data) -> String {
        bytes.isEmpty ? "" : String(data: bytes, encoding: .utf8) ?? "[二进制或压缩正文，\(bytes.count) bytes；可导出原始内容]"
    }
    var headerText: String { requestHeaders.map { "\($0.name): \($0.value)" }.joined(separator: "\n") }
    var canReplay: Bool { !(requestTruncated ?? truncated) && URL(string: url)?.host != nil && ["http", "https"].contains(URL(string: url)?.scheme ?? "") }
}

struct CaptureSession: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var name = "新会话"
    var createdAt = Date().timeIntervalSince1970
}

struct CaptureRule: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var enabled = true
    var stage = "request"
    var kind = "mock"
    var pattern = "https://example.com/api/*"
    var target: String? = "body"
    var headerName: String? = ""
    var value = "{}"
    var status = 200
    var delay: Double = 1
}

struct CaptureFailure: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// Materials are data, never model instructions. Mask recursively before preview and transmission.
enum CaptureRedaction {
    static func sensitive(_ name: String) -> Bool {
        let n = name.lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "")
        return ["authorization", "cookie", "setcookie", "password", "passwd", "secret", "token", "apikey", "session", "credential"].contains { n.contains($0) }
    }
    static func url(_ raw: String, mask: (String) -> String = { _ in "REDACTED" }) -> String {
        guard var parts = URLComponents(string: raw) else { return "[无效 URL]" }
        if parts.user != nil { parts.user = mask(parts.user ?? "") }
        if parts.password != nil { parts.password = mask(parts.password ?? "") }
        parts.queryItems = parts.queryItems?.map { URLQueryItem(name: $0.name, value: sensitive($0.name) ? mask($0.value ?? "") : $0.value) }
        parts.fragment = nil
        return parts.string ?? "[无效 URL]"
    }
    static func json(_ value: Any, mask: (String) -> String = { _ in "[REDACTED]" }) -> Any {
        if let dict = value as? [String: Any] {
            return dict.mapValues { $0 }.reduce(into: [String: Any]()) { result, pair in
                result[pair.key] = sensitive(pair.key) ? mask(String(describing: pair.value)) : json(pair.value, mask: mask)
            }
        }
        if let list = value as? [Any] { return list.map { json($0, mask: mask) } }
        return value
    }
    static func body(_ data: Data, headers: [CaptureHeader], mask: (String) -> String = { _ in "[REDACTED]" }) -> String {
        guard !data.isEmpty else { return "" }
        if let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           let safe = try? JSONSerialization.data(withJSONObject: json(value, mask: mask), options: [.sortedKeys, .fragmentsAllowed]),
           let text = String(data: safe, encoding: .utf8) { return text }
        let type = headers.first { $0.name.lowercased() == "content-type" }?.value ?? ""
        if type.contains("application/x-www-form-urlencoded"), let text = String(data: data, encoding: .utf8) {
            return url("https://redaction.invalid/?" + text, mask: mask).components(separatedBy: "?").dropFirst().joined(separator: "?")
        }
        return "[非 JSON/表单正文未自动发送；\(data.count) bytes]"
    }
    static func material(_ flows: [CaptureFlow], includeBody: Bool) -> String {
        var placeholders: [String: String] = [:]
        func mask(_ value: String) -> String {
            if let known = placeholders[value] { return known }
            let name = "[REDACTED_\(placeholders.count + 1)]"; placeholders[value] = name; return name
        }
        return flows.map { f in
            let h = f.requestHeaders.map { "\($0.name): \(sensitive($0.name) ? mask($0.value) : $0.value)" }.joined(separator: "\n")
            let rh = f.responseHeaders.map { "\($0.name): \(sensitive($0.name) ? mask($0.value) : $0.value)" }.joined(separator: "\n")
            return "[证据 \(f.id)] \(f.method) \(url(f.url, mask: mask))\n\(h)\n请求正文：\(includeBody ? body(f.requestDecoded ?? f.requestBody, headers: f.requestHeaders, mask: mask) : "[未包含]")\n响应 \(f.status) \(f.protocol)\n\(rh)\n响应正文：\(includeBody ? body(f.responseDecoded ?? f.responseBody, headers: f.responseHeaders, mask: mask) : "[未包含]")\n截断：\(f.truncated)；失败：\(f.isUnexecutedDraft ? "无（尚未执行）" : f.error.isEmpty ? "无" : "网络错误，见本地详情")"
        }.joined(separator: "\n\n")
    }
}
