import Foundation
import Network

// MARK: - Gemini Native ↔ OpenAI Chat 协议转换（纯函数，便于定向测试）

enum AntigravityGeminiProtocol {
    static func openAIChatRequest(gemini: [String: Any], model: String, stream: Bool) -> [String: Any] {
        var messages: [[String: Any]] = []
        let systemText = textParts(gemini["systemInstruction"])
        if !systemText.isEmpty {
            messages.append(["role": "system", "content": systemText])
        }

        var functionIDs: [String: String] = [:]
        var callCounter = 0
        for content in gemini["contents"] as? [[String: Any]] ?? [] {
            let role = (content["role"] as? String)?.lowercased() == "model" ? "assistant" : "user"
            let parts = content["parts"] as? [[String: Any]] ?? []
            var texts: [String] = []
            var calls: [[String: Any]] = []
            var toolResults: [[String: Any]] = []
            for part in parts {
                if let text = part["text"] as? String { texts.append(text) }
                if let call = part["functionCall"] as? [String: Any] {
                    let name = call["name"] as? String ?? "function"
                    let id = "call_\(callCounter)"
                    callCounter += 1
                    functionIDs[name] = id
                    calls.append([
                        "id": id,
                        "type": "function",
                        "function": [
                            "name": name,
                            "arguments": jsonString(call["args"] as? [String: Any] ?? [:]),
                        ],
                    ])
                }
                if let response = part["functionResponse"] as? [String: Any] {
                    let name = response["name"] as? String ?? "function"
                    toolResults.append([
                        "role": "tool",
                        "tool_call_id": functionIDs[name] ?? "call_\(name)",
                        "content": jsonString(response["response"] as? [String: Any] ?? [:]),
                    ])
                }
            }
            if !calls.isEmpty {
                let text = texts.joined(separator: "\n")
                messages.append([
                    "role": "assistant",
                    "content": text.isEmpty ? NSNull() : text,
                    "tool_calls": calls,
                ])
            } else if !texts.isEmpty {
                messages.append(["role": role, "content": texts.joined(separator: "\n")])
            }
            messages.append(contentsOf: toolResults)
        }

        var body: [String: Any] = ["model": model, "messages": messages, "stream": stream]
        if stream { body["stream_options"] = ["include_usage": true] }

        var tools: [[String: Any]] = []
        for tool in gemini["tools"] as? [[String: Any]] ?? [] {
            for declaration in tool["functionDeclarations"] as? [[String: Any]] ?? [] {
                var function: [String: Any] = ["name": declaration["name"] as? String ?? "function"]
                if let description = declaration["description"] { function["description"] = description }
                if let parameters = declaration["parameters"] { function["parameters"] = parameters }
                tools.append(["type": "function", "function": function])
            }
        }
        if !tools.isEmpty { body["tools"] = tools }

        if let config = gemini["generationConfig"] as? [String: Any] {
            if let temperature = config["temperature"] { body["temperature"] = temperature }
            if let topP = config["topP"] { body["top_p"] = topP }
            if let maxTokens = config["maxOutputTokens"] { body["max_tokens"] = maxTokens }
            if let stop = config["stopSequences"] { body["stop"] = stop }
        }
        return body
    }

    static func geminiResponse(openAI: [String: Any]) -> [String: Any] {
        let choice = (openAI["choices"] as? [[String: Any]])?.first ?? [:]
        let message = choice["message"] as? [String: Any] ?? [:]
        var parts = contentParts(from: message)
        for call in message["tool_calls"] as? [[String: Any]] ?? [] {
            let function = call["function"] as? [String: Any] ?? [:]
            parts.append([
                "functionCall": [
                    "name": function["name"] as? String ?? "function",
                    "args": parseJSONObject(function["arguments"] as? String),
                ],
            ])
        }
        var response: [String: Any] = [
            "candidates": [[
                "index": 0,
                "content": ["role": "model", "parts": parts],
                "finishReason": finishReason(choice["finish_reason"] as? String),
                "safetyRatings": [],
            ]],
            "modelVersion": openAI["model"] as? String ?? "",
        ]
        if let usage = openAI["usage"] as? [String: Any],
           let metadata = usageMetadata(fromOpenAI: usage) {
            response["usageMetadata"] = metadata
        }
        return response
    }

    /// OpenAI Chat SSE delta → Gemini GenerateContentResponse chunk；返回 nil 表示无需下发。
    static func geminiStreamChunk(
        openAI: [String: Any],
        toolCalls: inout [Int: [String: Any]]
    ) -> [String: Any]? {
        let choice = (openAI["choices"] as? [[String: Any]])?.first
        let delta = choice?["delta"] as? [String: Any] ?? [:]
        var parts = contentParts(from: delta)

        for call in delta["tool_calls"] as? [[String: Any]] ?? [] {
            let index = call["index"] as? Int ?? 0
            var accumulated = toolCalls[index] ?? [:]
            if let id = call["id"] as? String { accumulated["id"] = id }
            let function = call["function"] as? [String: Any] ?? [:]
            if let name = function["name"] as? String { accumulated["name"] = name }
            if let arguments = function["arguments"] as? String {
                accumulated["arguments"] = (accumulated["arguments"] as? String ?? "") + arguments
            }
            toolCalls[index] = accumulated
        }

        let finish = choice?["finish_reason"] as? String
        let usage = openAI["usage"] as? [String: Any]
        if finish != nil {
            for index in toolCalls.keys.sorted() {
                let accumulated = toolCalls[index] ?? [:]
                parts.append([
                    "functionCall": [
                        "name": accumulated["name"] as? String ?? "function",
                        "args": parseJSONObject(accumulated["arguments"] as? String),
                    ],
                ])
            }
            toolCalls.removeAll()
        }

        guard !parts.isEmpty || finish != nil || usage != nil else { return nil }
        var candidate: [String: Any] = [
            "index": 0,
            "content": ["role": "model", "parts": parts],
        ]
        if let finish { candidate["finishReason"] = finishReason(finish) }
        var response: [String: Any] = ["candidates": [candidate]]
        if let usage, let metadata = usageMetadata(fromOpenAI: usage) {
            response["usageMetadata"] = metadata
        }
        return response
    }

    static func usageTokens(fromOpenAI usage: [String: Any]?) -> (input: Int64, output: Int64, cacheRead: Int64, cacheCreation: Int64)? {
        guard let usage,
              let prompt = integer(usage["prompt_tokens"]),
              let completion = integer(usage["completion_tokens"]) else { return nil }
        let cached = integer((usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"]) ?? 0
        let cacheRead = min(cached, prompt)
        return (max(0, prompt - cacheRead), completion, cacheRead, 0)
    }

    static func usageTokens(fromGemini metadata: [String: Any]?) -> (input: Int64, output: Int64, cacheRead: Int64, cacheCreation: Int64)? {
        guard let metadata,
              let prompt = integer(metadata["promptTokenCount"]),
              let completion = integer(metadata["candidatesTokenCount"]) else { return nil }
        let cached = integer(metadata["cachedContentTokenCount"]) ?? 0
        let cacheRead = min(cached, prompt)
        return (max(0, prompt - cacheRead), completion, cacheRead, 0)
    }

    static func usageMetadata(fromOpenAI usage: [String: Any]) -> [String: Any]? {
        guard let tokens = usageTokens(fromOpenAI: usage) else { return nil }
        return [
            "promptTokenCount": tokens.input + tokens.cacheRead,
            "candidatesTokenCount": tokens.output,
            "totalTokenCount": tokens.input + tokens.cacheRead + tokens.output,
            "cachedContentTokenCount": tokens.cacheRead,
        ]
    }

    static func openAIChatURL(baseURL: String) -> String {
        let root = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if root.hasSuffix("/chat/completions") { return root }
        return root + "/chat/completions"
    }

    static func nativeUpstreamURL(profile: AIProviderProfile, path: String, streaming: Bool) -> URL? {
        let raw = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        guard let marker = raw.range(of: "/models/") else { return nil }
        let tail = String(raw[marker.upperBound...])
        guard let colon = tail.range(of: ":") else { return nil }
        let model = String(tail[..<colon.lowerBound])
        let action = String(tail[colon.upperBound...])
        var root = profile.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if root.hasSuffix("/v1beta") { root = String(root.dropLast(7)) }
        var components = URLComponents(string: root + "/v1beta/models/" + model + ":" + action)
        if streaming { components?.queryItems = [URLQueryItem(name: "alt", value: "sse")] }
        return components?.url
    }

    static func makeUpstream(
        profile: AIProviderProfile,
        apiKey: String,
        geminiBody: [String: Any],
        path: String,
        streaming: Bool
    ) throws -> (request: URLRequest, needsTransform: Bool) {
        let format = profile.apiFormat ?? .defaultValue(for: .antigravity)
        var request: URLRequest
        let needsTransform: Bool
        if format == .openAIChat {
            guard let url = URL(string: openAIChatURL(baseURL: profile.baseURL)) else {
                throw AIModelSwitchError.invalidConfiguration("第三方模型 API 地址无效")
            }
            let body = openAIChatRequest(gemini: geminiBody, model: profile.model, stream: streaming)
            request = URLRequest(url: url)
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue(streaming ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
            needsTransform = true
        } else {
            guard let url = nativeUpstreamURL(profile: profile, path: path, streaming: streaming) else {
                throw AIModelSwitchError.invalidConfiguration("无法解析 Gemini 请求路径")
            }
            request = URLRequest(url: url)
            request.httpBody = try JSONSerialization.data(withJSONObject: geminiBody)
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            needsTransform = false
        }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120
        return (request, needsTransform)
    }

    static func modelsListResponse(profile: AIProviderProfile) -> [String: Any] {
        [
            "models": [[
                "name": "models/\(profile.model)",
                "baseModelId": profile.model,
                "displayName": profile.title,
                "description": "OneBoard 本地代理提供的模型（仅 agy CLI 生效）",
                "supportedGenerationMethods": ["generateContent", "streamGenerateContent"],
            ]],
        ]
    }

    // MARK: - 私有辅助

    private static func contentParts(from message: [String: Any]) -> [[String: Any]] {
        var parts: [[String: Any]] = []
        if let reasoning = message["reasoning_content"] as? String, !reasoning.isEmpty {
            parts.append(["text": reasoning, "thought": true])
        }
        if let text = message["content"] as? String, !text.isEmpty {
            parts.append(["text": text])
        }
        return parts
    }

    private static func textParts(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let container = value as? [String: Any], let parts = container["parts"] as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        if let parts = value as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        return ""
    }

    private static func finishReason(_ raw: String?) -> String {
        switch raw?.lowercased() {
        case "length": return "MAX_TOKENS"
        case "content_filter": return "SAFETY"
        case "tool_calls", "stop", nil: return "STOP"
        default: return "OTHER"
        }
    }

    private static func jsonString(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    private static func parseJSONObject(_ raw: String?) -> [String: Any] {
        guard let raw, let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    private static func integer(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let string = value as? String { return Int64(string) }
        return nil
    }
}

// MARK: - 本地 HTTP 代理

/// 代理启停抽象，便于切换流程的定向测试。
protocol AntigravityProxyServing: AnyObject {
    @discardableResult
    func start(profile: AIProviderProfile, apiKey: String) throws -> UInt16
    func stop()
}

/// 绑定 127.0.0.1:15732，把 agy CLI 的 Gemini Native 请求转发到当前激活的第三方模型。
/// 真实 API Key 只存在于内存中；客户端配置中仅写入占位认证。
final class AntigravityGeminiProxyServer: AntigravityProxyServing, @unchecked Sendable {
    static let shared = AntigravityGeminiProxyServer()
    static let defaultPort: UInt16 = 15732

    struct HTTPRequest {
        let method: String
        let path: String
        let body: Data
    }

    private final class StartOutcome: @unchecked Sendable {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private(set) var error: Error?
        private var signaled = false

        func signal(_ error: Error?) {
            lock.withLock {
                guard !signaled else { return }
                signaled = true
                self.error = error
            }
            semaphore.signal()
        }

        func wait(timeout: DispatchTime) -> DispatchTimeoutResult { semaphore.wait(timeout: timeout) }
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "oneboard.antigravity.proxy", attributes: .concurrent)
    private let session: URLSession
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var profile: AIProviderProfile?
    private var apiKey: String?

    init(session: URLSession = .shared) { self.session = session }

    /// 启动或重载代理；同一份配置重复调用不会重建监听。
    @discardableResult
    func start(profile: AIProviderProfile, apiKey: String) throws -> UInt16 {
        if let snapshot = configuration(),
           snapshot.profile.id == profile.id, snapshot.apiKey == apiKey, listener != nil {
            return Self.defaultPort
        }
        stop()

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: Self.defaultPort)!
        )
        let newListener = try NWListener(using: parameters)
        let outcome = StartOutcome()
        newListener.stateUpdateHandler = { state in
            switch state {
            case .ready: outcome.signal(nil)
            case .failed(let error): outcome.signal(error)
            default: break
            }
        }
        newListener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        lock.withLock {
            self.listener = newListener
            self.profile = profile
            self.apiKey = apiKey
        }
        newListener.start(queue: queue)
        if outcome.wait(timeout: .now() + 3) == .timedOut {
            throw AIModelSwitchError.proxyFailure("本地代理端口 \(Self.defaultPort) 启动超时")
        }
        if let error = outcome.error {
            throw AIModelSwitchError.proxyFailure("本地代理启动失败：\(error.localizedDescription)")
        }
        return Self.defaultPort
    }

    func stop() {
        let snapshot = lock.withLock { () -> (NWListener?, [NWConnection]) in
            let current = listener
            let active = Array(connections.values)
            listener = nil
            connections.removeAll()
            profile = nil
            apiKey = nil
            return (current, active)
        }
        snapshot.1.forEach { $0.cancel() }
        snapshot.0?.cancel()
    }

    private func configuration() -> (profile: AIProviderProfile, apiKey: String)? {
        lock.withLock {
            guard let profile, let apiKey else { return nil }
            return (profile, apiKey)
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        lock.withLock { connections[ObjectIdentifier(connection)] = connection }
        receiveLoop(connection, buffer: Data())
    }

    private func receiveLoop(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            var data = buffer
            if let content { data.append(content) }
            if let request = Self.parseHTTPRequest(data) {
                self.process(request, on: connection)
                return
            }
            if isComplete || error != nil || data.count > 8 * 1024 * 1024 {
                self.close(connection)
                return
            }
            self.receiveLoop(connection, buffer: data)
        }
    }

    static func parseHTTPRequest(_ data: Data) -> HTTPRequest? {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: separator) else { return nil }
        guard let headerText = String(data: Data(data[..<range.lowerBound]), encoding: .utf8) else { return nil }
        var lines = headerText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().components(separatedBy: " ")
        guard requestLine.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).lowercased()
            headers[key] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "") ?? 0
        let bodyStart = range.upperBound
        guard data.count >= bodyStart + length else { return nil }
        return HTTPRequest(
            method: requestLine[0],
            path: requestLine[1],
            body: Data(data[bodyStart..<(bodyStart + length)])
        )
    }

    private func process(_ request: HTTPRequest, on connection: NWConnection) {
        guard let configuration = configuration() else {
            sendError("本地代理尚未配置第三方模型", status: 503, on: connection)
            return
        }
        let path = request.path
        if request.method.uppercased() == "GET", path.contains("/models"), !path.contains(":") {
            sendJSON(AntigravityGeminiProtocol.modelsListResponse(profile: configuration.profile), on: connection)
            return
        }
        let streaming = path.contains(":streamGenerateContent")
        guard path.contains(":generateContent") else {
            sendError("不支持的请求路径", status: 404, on: connection)
            return
        }
        guard let geminiBody = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
            sendError("请求体不是有效的 JSON 对象", status: 400, on: connection)
            return
        }
        do {
            let upstream = try AntigravityGeminiProtocol.makeUpstream(
                profile: configuration.profile,
                apiKey: configuration.apiKey,
                geminiBody: geminiBody,
                path: path,
                streaming: streaming
            )
            if streaming {
                stream(upstream: upstream, profile: configuration.profile, apiKey: configuration.apiKey, on: connection)
            } else {
                fetch(upstream: upstream, profile: configuration.profile, apiKey: configuration.apiKey, on: connection)
            }
        } catch {
            sendError("构造上游请求失败", status: 502, on: connection)
        }
    }

    private func fetch(
        upstream: (request: URLRequest, needsTransform: Bool),
        profile: AIProviderProfile,
        apiKey: String,
        on connection: NWConnection
    ) {
        Task {
            do {
                let (data, response) = try await session.data(for: upstream.request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 502
                    sendError("上游返回 HTTP \(code)", status: code, on: connection)
                    return
                }
                if upstream.needsTransform {
                    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                    recordUsage(json["usage"] as? [String: Any], profile: profile, apiKey: apiKey, openAI: true)
                    let converted = AntigravityGeminiProtocol.geminiResponse(openAI: json)
                    let body = try JSONSerialization.data(withJSONObject: converted)
                    sendJSON(body, on: connection)
                } else {
                    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                    recordUsage(json?["usageMetadata"] as? [String: Any], profile: profile, apiKey: apiKey, openAI: false)
                    sendJSON(data, on: connection)
                }
            } catch {
                sendError("上游请求失败", status: 502, on: connection)
            }
        }
    }

    private func stream(
        upstream: (request: URLRequest, needsTransform: Bool),
        profile: AIProviderProfile,
        apiKey: String,
        on connection: NWConnection
    ) {
        let header = Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n".utf8)
        connection.send(content: header, contentContext: .defaultMessage, isComplete: false, completion: .idempotent)
        Task {
            do {
                let (bytes, response) = try await session.bytes(for: upstream.request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    finishStream(connection)
                    return
                }
                var toolCalls: [Int: [String: Any]] = [:]
                for try await line in bytes.lines {
                    guard line.hasPrefix("data:") else { continue }
                    let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if payload.isEmpty { continue }
                    if payload == "[DONE]" { break }
                    guard let chunkData = payload.data(using: .utf8),
                          let chunk = (try? JSONSerialization.jsonObject(with: chunkData)) as? [String: Any] else { continue }
                    if let usage = chunk["usage"] as? [String: Any] {
                        recordUsage(usage, profile: profile, apiKey: apiKey, openAI: true)
                    }
                    let output: Data?
                    if upstream.needsTransform {
                        if let converted = AntigravityGeminiProtocol.geminiStreamChunk(openAI: chunk, toolCalls: &toolCalls) {
                            output = try? JSONSerialization.data(withJSONObject: converted)
                        } else {
                            output = nil
                        }
                    } else {
                        if let metadata = chunk["usageMetadata"] as? [String: Any] {
                            recordUsage(metadata, profile: profile, apiKey: apiKey, openAI: false)
                        }
                        output = chunkData
                    }
                    if let output {
                        let frame = Data("data: ".utf8) + output + Data("\n\n".utf8)
                        connection.send(content: frame, contentContext: .defaultMessage, isComplete: false, completion: .idempotent)
                    }
                }
            } catch {
                // 上游中断时以 EOF 结束流，不把 Key 或正文写入日志。
            }
            finishStream(connection)
        }
    }

    private func finishStream(_ connection: NWConnection) {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.close(connection)
        })
    }

    private func sendJSON(_ object: [String: Any], on connection: NWConnection) {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        sendJSON(body, on: connection)
    }

    private func sendJSON(_ body: Data, on connection: NWConnection, status: Int = 200) {
        let header = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\n"
            + "Content-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        let payload = Data(header.utf8) + body
        connection.send(content: payload, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.close(connection)
        })
    }

    private func sendError(_ message: String, status: Int, on connection: NWConnection) {
        let payload: [String: Any] = ["error": ["code": status, "message": message, "status": "INTERNAL"]]
        let body = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        sendJSON(body, on: connection, status: status)
    }

    private func recordUsage(
        _ usage: [String: Any]?,
        profile: AIProviderProfile,
        apiKey: String,
        openAI: Bool
    ) {
        let tokens = openAI
            ? AntigravityGeminiProtocol.usageTokens(fromOpenAI: usage)
            : AntigravityGeminiProtocol.usageTokens(fromGemini: usage)
        guard let tokens else { return }
        let event = AIUsageEvent(
            id: UUID().uuidString,
            credentialID: AIUsageIdentity.make(profile: profile, key: apiKey),
            timestamp: Date().timeIntervalSince1970,
            input: tokens.input,
            output: tokens.output,
            cacheRead: tokens.cacheRead,
            cacheCreation: tokens.cacheCreation
        )
        try? AIUsageStore.shared.record(event)
    }

    private func close(_ connection: NWConnection) {
        lock.withLock { _ = connections.removeValue(forKey: ObjectIdentifier(connection)) }
        connection.cancel()
    }
}
