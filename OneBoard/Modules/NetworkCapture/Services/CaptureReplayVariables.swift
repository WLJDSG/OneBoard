import OneBoardCore
import Foundation

enum CaptureReplayVariables {
    static func extract(_ path: String, from bytes: Data) throws -> String {
        guard !path.isEmpty, path.count <= 256 else { throw CaptureFailure(message: "提取路径长度应为 1–256") }
        var value: Any = try JSONSerialization.jsonObject(with: bytes)
        let keys = path.replacingOccurrences(of: "$.", with: "").split(separator: ".")
        for key in keys {
            if let object = value as? [String: Any], let next = object[String(key)] { value = next }
            else if let list = value as? [Any], let index = Int(key), list.indices.contains(index) { value = list[index] }
            else { throw CaptureFailure(message: "响应中找不到提取路径 \(path)") }
        }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        throw CaptureFailure(message: "变量提取仅支持字符串、数字或布尔值")
    }
    static func apply(_ values: [String: String], to flow: CaptureFlow) throws -> CaptureFlow {
        guard values.count <= 50, values.allSatisfy({ !$0.key.isEmpty && $0.value.utf8.count <= 8192 && !$0.value.contains("\r") && !$0.value.contains("\n") }) else { throw CaptureFailure(message: "变量最多 50 个，值最多 8 KB，不能含换行") }
        func replace(_ text: String, url: Bool = false) -> String {
            values.keys.sorted().reduce(text) { result, key in
                let value = values[key]!
                let safe = url ? value.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? "" : value
                return result.replacingOccurrences(of: "${" + key + "}", with: safe)
            }
        }
        var result = flow
        result.url = replace(flow.url, url: true)
        result.requestHeaders = flow.requestHeaders.map { .init(name: $0.name, value: replace($0.value)) }
        if let body = String(data: flow.requestDecoded ?? flow.requestBody, encoding: .utf8), body.contains("${") {
            func substitute(_ object: Any) -> Any {
                if let text = object as? String { return replace(text) }
                if let list = object as? [Any] { return list.map(substitute) }
                if let dict = object as? [String: Any] { return dict.mapValues(substitute) }
                return object
            }
            if let json = try? JSONSerialization.jsonObject(with: Data(body.utf8), options: [.fragmentsAllowed]) {
                result.requestBody = try JSONSerialization.data(withJSONObject: substitute(json), options: [.fragmentsAllowed])
            } else { result.requestBody = Data(replace(body).utf8) }
            result.requestDecoded = nil
            result.requestHeaders.removeAll { $0.name.lowercased() == "content-encoding" }
        }
        guard !result.url.contains("${"), !result.requestHeaders.contains(where: { $0.value.contains("${") }), !result.requestText.contains("${") else { throw CaptureFailure(message: "存在未填写的 ${变量}，未发送请求") }
        return result
    }
}
