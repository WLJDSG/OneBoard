import OneBoardCore
import Foundation

/// A deliberately bounded parser. It never invokes a shell or reads @files.
enum CaptureCurlParser {
    static func tokenize(_ input: String) throws -> [String] {
        guard input.utf8.count <= 1024 * 1024 else { throw CaptureFailure(message: "cURL 文本超过 1 MB") }
        let clean = input.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.joined(separator: "\n")
        var tokens: [String] = [], current = ""
        var quote: Character?, escaped = false, started = false
        for char in clean {
            if escaped { if char != "\n" { current.append(char) }; escaped = false; continue }
            if char == "\\", quote != "'" { escaped = true; started = true; continue }
            if let q = quote {
                if char == q { quote = nil } else { current.append(char) }
                started = true; continue
            }
            if char == "'" || char == "\"" { quote = char; started = true; continue }
            if [";", "|", "&", "`", "<", ">"].contains(char) { throw CaptureFailure(message: "不支持 shell 操作符，请仅粘贴单条 cURL 请求") }
            if char.isWhitespace {
                if started { tokens.append(current); current = ""; started = false }
            } else { current.append(char); started = true }
        }
        guard quote == nil, !escaped else { throw CaptureFailure(message: "cURL 引号或转义不完整") }
        if started { tokens.append(current) }
        return tokens
    }
    static func fromModelResult(_ output: String) throws -> CaptureFlow {
        let blocks = output.components(separatedBy: "```")
        let candidates = blocks.enumerated().compactMap { index, text -> String? in
            guard index % 2 == 1 else { return nil }
            let lines = text.components(separatedBy: "\n")
            let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return body.hasPrefix("curl ") ? body : nil
        }
        guard candidates.count == 1, let command = candidates.first else { throw CaptureFailure(message: "结果需要包含唯一一条 curl 代码块；可追问 AI 生成验证请求，或使用导入 cURL") }
        return try parse(command)
    }
    static func parse(_ input: String) throws -> CaptureFlow {
        let words = try tokenize(input)
        guard words.first == "curl" else { throw CaptureFailure(message: "命令必须以 curl 开头") }
        var flow = CaptureFlow(); var index = 1; var explicitMethod = false; var bodies: [String] = []
        func value() throws -> String {
            index += 1
            guard index < words.count else { throw CaptureFailure(message: "cURL 选项缺少值") }
            return words[index]
        }
        while index < words.count {
            let word = words[index]
            switch word {
            case "-X", "--request": flow.method = try value(); explicitMethod = true
            case "-H", "--header":
                let header = try value()
                guard let colon = header.firstIndex(of: ":"), !header.contains("\r"), !header.contains("\n") else { throw CaptureFailure(message: "请求头格式不完整") }
                flow.requestHeaders.append(.init(name: String(header[..<colon]), value: String(header[header.index(after: colon)...]).trimmingCharacters(in: .whitespaces)))
            case "-d", "--data", "--data-raw", "--data-binary":
                let body = try value()
                guard !body.hasPrefix("@") else { throw CaptureFailure(message: "不会读取 @文件；请把正文直接粘贴到重放编辑器") }
                bodies.append(body)
            case "--url": flow.url = try value()
            case "-I", "--head": flow.method = "HEAD"; explicitMethod = true
            case "--compressed", "-s", "--silent", "-S", "--show-error": break
            default:
                if word.hasPrefix("http://") || word.hasPrefix("https://") {
                    guard flow.url.isEmpty else { throw CaptureFailure(message: "一次只能导入一个 URL") }; flow.url = word
                } else { throw CaptureFailure(message: "暂不支持 cURL 选项 \(word)；请使用 URL、-X、-H 和 --data-raw") }
            }
            index += 1
        }
        guard let url = URL(string: flow.url), ["http", "https"].contains(url.scheme ?? ""), url.host != nil,
              flow.method.range(of: "^[A-Z]+$", options: .regularExpression) != nil else { throw CaptureFailure(message: "HTTP URL 或方法无效") }
        flow.requestBody = Data(bodies.joined(separator: "&").utf8); flow.requestBytes = flow.requestBody.count
        if !bodies.isEmpty && !explicitMethod { flow.method = "POST" }
        if !bodies.isEmpty && !flow.requestHeaders.contains(where: { $0.name.lowercased() == "content-type" }) { flow.requestHeaders.append(.init(name: "Content-Type", value: "application/x-www-form-urlencoded")) }
        flow.error = CaptureFlow.unexecutedDraftMarker
        return flow
    }
}
