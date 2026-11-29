import XCTest
@testable import OneBoardKit

/// 覆盖 Antigravity 本地代理的 Gemini Native ↔ OpenAI Chat（DeepSeek）协议转换纯函数。
final class AntigravityGeminiProxyTests: XCTestCase {
    // MARK: - 请求转换

    func testOpenAIChatRequestMapsSystemContentsToolsAndGenerationConfig() throws {
        let gemini = try jsonObject("""
        {
          "systemInstruction": {"parts": [{"text": "Be concise."}]},
          "contents": [
            {"role": "user", "parts": [{"text": "Weather?"}]},
            {"role": "model", "parts": [
              {"text": "Checking."},
              {"functionCall": {"name": "get_weather", "args": {"city": "Paris"}}}
            ]},
            {"role": "user", "parts": [
              {"functionResponse": {"name": "get_weather", "response": {"temp": 18}}}
            ]}
          ],
          "tools": [{"functionDeclarations": [{
            "name": "get_weather",
            "description": "Lookup weather",
            "parameters": {"type": "object", "properties": {"city": {"type": "string"}}}
          }]}],
          "generationConfig": {"temperature": 0.2, "topP": 0.9, "maxOutputTokens": 256, "stopSequences": ["END"]}
        }
        """)

        let body = AntigravityGeminiProtocol.openAIChatRequest(gemini: gemini, model: "deepseek-chat", stream: true)
        XCTAssertEqual(body["model"] as? String, "deepseek-chat")
        XCTAssertEqual(body["stream"] as? Bool, true)
        let options = body["stream_options"] as? [String: Any]
        XCTAssertEqual(options?["include_usage"] as? Bool, true)

        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages[0]["role"] as? String, "system")
        XCTAssertEqual(messages[0]["content"] as? String, "Be concise.")
        XCTAssertEqual(messages[1]["role"] as? String, "user")
        XCTAssertEqual(messages[1]["content"] as? String, "Weather?")

        let assistant = messages[2]
        XCTAssertEqual(assistant["role"] as? String, "assistant")
        let calls = try XCTUnwrap(assistant["tool_calls"] as? [[String: Any]])
        XCTAssertEqual(calls.count, 1)
        let function = try XCTUnwrap(calls[0]["function"] as? [String: Any])
        XCTAssertEqual(function["name"] as? String, "get_weather")
        XCTAssertEqual(function["arguments"] as? String, "{\"city\":\"Paris\"}")

        let toolMessage = messages[3]
        XCTAssertEqual(toolMessage["role"] as? String, "tool")
        XCTAssertEqual(toolMessage["tool_call_id"] as? String, calls[0]["id"] as? String)

        let tools = try XCTUnwrap(body["tools"] as? [[String: Any]])
        XCTAssertEqual(tools[0]["type"] as? String, "function")
        XCTAssertEqual((body["temperature"] as? NSNumber)?.doubleValue, 0.2)
        XCTAssertEqual((body["top_p"] as? NSNumber)?.doubleValue, 0.9)
        XCTAssertEqual((body["max_tokens"] as? NSNumber)?.intValue, 256)
        XCTAssertEqual(body["stop"] as? [String], ["END"])
    }

    func testOpenAIChatRequestHandlesPureUserTextWithoutTools() throws {
        let gemini = try jsonObject("""
        {"contents": [{"role": "user", "parts": [{"text": "Hello"}, {"text": "World"}]}]}
        """)
        let body = AntigravityGeminiProtocol.openAIChatRequest(gemini: gemini, model: "deepseek-reasoner", stream: false)
        let messages = body["messages"] as? [[String: Any]]
        XCTAssertEqual(messages?.count, 1)
        XCTAssertEqual(messages?.first?["content"] as? String, "Hello\nWorld")
        XCTAssertNil(body["tools"])
        XCTAssertNil(body["stream_options"])
    }

    // MARK: - 非流式响应转换

    func testGeminiResponseMapsTextReasoningToolCallsAndUsage() throws {
        let openAI = try jsonObject("""
        {
          "model": "deepseek-chat",
          "choices": [{
            "finish_reason": "tool_calls",
            "message": {
              "reasoning_content": "thinking...",
              "content": "result",
              "tool_calls": [{
                "id": "call_1",
                "type": "function",
                "function": {"name": "lookup", "arguments": "{\\"q\\":1}"}
              }]
            }
          }],
          "usage": {"prompt_tokens": 100, "completion_tokens": 40, "prompt_tokens_details": {"cached_tokens": 20}}
        }
        """)

        let response = AntigravityGeminiProtocol.geminiResponse(openAI: openAI)
        let candidates = try XCTUnwrap(response["candidates"] as? [[String: Any]])
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate["finishReason"] as? String, "STOP")
        let content = try XCTUnwrap(candidate["content"] as? [String: Any])
        let parts = try XCTUnwrap(content["parts"] as? [[String: Any]])
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0]["text"] as? String, "thinking...")
        XCTAssertEqual(parts[0]["thought"] as? Bool, true)
        XCTAssertEqual(parts[1]["text"] as? String, "result")
        let call = try XCTUnwrap(parts[2]["functionCall"] as? [String: Any])
        XCTAssertEqual(call["name"] as? String, "lookup")
        XCTAssertEqual((call["args"] as? [String: Any])?["q"] as? Int, 1)

        let metadata = try XCTUnwrap(response["usageMetadata"] as? [String: Any])
        XCTAssertEqual((metadata["promptTokenCount"] as? NSNumber)?.intValue, 100)
        XCTAssertEqual((metadata["candidatesTokenCount"] as? NSNumber)?.intValue, 40)
        XCTAssertEqual((metadata["cachedContentTokenCount"] as? NSNumber)?.intValue, 20)
    }

    func testGeminiResponseMapsLengthFinishReason() throws {
        let openAI = try jsonObject("""
        {"choices": [{"finish_reason": "length", "message": {"content": "trunc"}}]}
        """)
        let response = AntigravityGeminiProtocol.geminiResponse(openAI: openAI)
        let candidates = response["candidates"] as? [[String: Any]]
        XCTAssertEqual(candidates?.first?["finishReason"] as? String, "MAX_TOKENS")
    }

    // MARK: - SSE 流式转换

    func testGeminiStreamChunkAccumulatesToolCallArgumentsAndEmitsOnFinish() throws {
        var toolCalls: [Int: [String: Any]] = [:]

        let delta1 = AntigravityGeminiProtocol.geminiStreamChunk(
            openAI: try jsonObject("""
            {"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "call_1", "function": {"name": "lookup", "arguments": "{\\"q\\":"}}]}}]}
            """),
            toolCalls: &toolCalls
        )
        XCTAssertNil(delta1)

        let delta2 = AntigravityGeminiProtocol.geminiStreamChunk(
            openAI: try jsonObject("""
            {"choices": [{"delta": {"tool_calls": [{"index": 0, "function": {"arguments": "1}"}}]}}]}
            """),
            toolCalls: &toolCalls
        )
        XCTAssertNil(delta2)

        let finalChunk = try XCTUnwrap(AntigravityGeminiProtocol.geminiStreamChunk(
            openAI: try jsonObject("""
            {"choices": [{"delta": {}, "finish_reason": "tool_calls"}]}
            """),
            toolCalls: &toolCalls
        ))
        let candidates = try XCTUnwrap(finalChunk["candidates"] as? [[String: Any]])
        let content = try XCTUnwrap(candidates[0]["content"] as? [String: Any])
        let parts = try XCTUnwrap(content["parts"] as? [[String: Any]])
        let call = try XCTUnwrap(parts.first?["functionCall"] as? [String: Any])
        XCTAssertEqual(call["name"] as? String, "lookup")
        XCTAssertEqual((call["args"] as? [String: Any])?["q"] as? Int, 1)
        XCTAssertEqual(candidates[0]["finishReason"] as? String, "STOP")
        XCTAssertTrue(toolCalls.isEmpty)
    }

    func testGeminiStreamChunkPassesTextAndUsage() throws {
        var toolCalls: [Int: [String: Any]] = [:]
        let chunk = try XCTUnwrap(AntigravityGeminiProtocol.geminiStreamChunk(
            openAI: try jsonObject("""
            {"choices": [{"delta": {"content": "hi"}}], "usage": {"prompt_tokens": 5, "completion_tokens": 2}}
            """),
            toolCalls: &toolCalls
        ))
        let candidates = try XCTUnwrap(chunk["candidates"] as? [[String: Any]])
        let content = try XCTUnwrap(candidates[0]["content"] as? [String: Any])
        let parts = try XCTUnwrap(content["parts"] as? [[String: Any]])
        XCTAssertEqual(parts[0]["text"] as? String, "hi")
        XCTAssertNotNil(chunk["usageMetadata"])
    }

    // MARK: - 上游构造与 URL

    func testMakeUpstreamForOpenAIChatUsesBearerAndConvertedBody() throws {
        let profile = AIProviderProfile(
            client: .antigravity,
            title: "DeepSeek",
            baseURL: "https://api.deepseek.com",
            model: "deepseek-chat",
            apiFormat: .openAIChat
        )
        let geminiBody = try jsonObject("""
        {"contents": [{"role": "user", "parts": [{"text": "hi"}]}]}
        """)
        let (request, needsTransform) = try AntigravityGeminiProtocol.makeUpstream(
            profile: profile,
            apiKey: "sk-test",
            geminiBody: geminiBody,
            path: "/v1beta/models/gemini-2.5-pro:generateContent",
            streaming: false
        )
        XCTAssertTrue(needsTransform)
        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "deepseek-chat")
    }

    func testMakeUpstreamForGeminiNativeUsesAPIKeyAndPreservesPath() throws {
        let profile = AIProviderProfile(
            client: .antigravity,
            title: "Gemini Relay",
            baseURL: "https://relay.example",
            model: "gemini-2.5-pro",
            apiFormat: .geminiNative
        )
        let (request, needsTransform) = try AntigravityGeminiProtocol.makeUpstream(
            profile: profile,
            apiKey: "native-key",
            geminiBody: ["contents": [] as [Any]],
            path: "/v1beta/models/gemini-2.5-pro:streamGenerateContent",
            streaming: true
        )
        XCTAssertFalse(needsTransform)
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example/v1beta/models/gemini-2.5-pro:streamGenerateContent?alt=sse")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "native-key")
    }

    // MARK: - 用量统计

    func testUsageTokensHandleCacheAndValidation() throws {
        let openAI = AntigravityGeminiProtocol.usageTokens(fromOpenAI: try jsonObject("""
        {"prompt_tokens": 100, "completion_tokens": 40, "prompt_tokens_details": {"cached_tokens": 20}}
        """))
        XCTAssertEqual(openAI?.input, 80)
        XCTAssertEqual(openAI?.cacheRead, 20)
        XCTAssertEqual(openAI?.output, 40)

        let gemini = AntigravityGeminiProtocol.usageTokens(fromGemini: try jsonObject("""
        {"promptTokenCount": 100, "candidatesTokenCount": 40, "cachedContentTokenCount": 30}
        """))
        XCTAssertEqual(gemini?.input, 70)
        XCTAssertEqual(gemini?.cacheRead, 30)
        XCTAssertNil(AntigravityGeminiProtocol.usageTokens(fromOpenAI: ["prompt_tokens": 10]))
    }

    // MARK: - HTTP 解析

    func testParseHTTPRequestReadsHeadersAndBody() throws {
        let body = Data(#"{"contents":[]}"#.utf8)
        let raw = Data("POST /v1beta/models/x:generateContent HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body
        let request = try XCTUnwrap(AntigravityGeminiProxyServer.parseHTTPRequest(raw))
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/v1beta/models/x:generateContent")
        XCTAssertEqual(request.body, body)
        XCTAssertNil(AntigravityGeminiProxyServer.parseHTTPRequest(Data("incomplete".utf8)))
    }

    private func jsonObject(_ json: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            file: file,
            line: line
        )
    }
}
