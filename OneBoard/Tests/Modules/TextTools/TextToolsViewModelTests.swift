@testable import OneBoardTextTools
import XCTest
import Combine
@testable import OneBoardKit

final class TextToolsViewModelTests: XCTestCase {
    func testAICommandsReuseAllFourProtocolBodies() throws {
        for format in [AIUpstreamAPIFormat.openAIChat, .openAIResponses, .anthropic, .geminiNative] {
            let profile = AIProviderProfile(client: .codex, title: "Test", baseURL: "https://example.com", model: "test-model", apiFormat: format)
            let prompt = TextTool.summarize.prompt(for: "待摘要内容")
            let request = try ConfiguredAITranslationService.request(profile: profile, key: "test-only", prompt: prompt)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            let encoded = String(decoding: request.httpBody!, as: UTF8.self)
            XCTAssertTrue(encoded.contains("待摘要内容"))
            if format != .geminiNative { XCTAssertEqual(body["stream"] as? Bool, false) }
        }
    }

    @MainActor
    func testGeneratingKeysPreservesWorkUntilExplicitlyApplied() async throws {
        let model = TextToolsViewModel(tool: .crypto, input: "test", keyHistoryLimit: { 0 })
        model.cryptoOperation = .rsaSign
        model.key = "existing key"
        model.output = "existing result"
        let ready = expectation(description: "generated signing key")
        let subscription = model.$generatedKeyPair.compactMap { $0 }.sink { _ in ready.fulfill() }
        model.generateKeyPair()
        await fulfillment(of: [ready], timeout: 5)
        subscription.cancel()
        XCTAssertEqual(model.key, "existing key")
        XCTAssertEqual(model.input, "test")
        XCTAssertEqual(model.output, "existing result")
        let pair = try XCTUnwrap(model.generatedKeyPair)
        model.key = pair.privateKey
        let signature = try OpenSSLCrypto.sign(Data("test".utf8), key: model.key, algorithm: "RS256")
        XCTAssertTrue(try OpenSSLCrypto.verify(Data("test".utf8), signature: signature, key: pair.publicKey, algorithm: "RS256"))
        XCTAssertFalse(signature.isEmpty)
        model.close()
    }

    @MainActor
    func testEditingInputRejectsAnOlderAIResponse() async throws {
        var pending: CheckedContinuation<String, Error>?
        let model = TextToolsViewModel(tool: .polish, input: "old") { _, _ in
            try await withCheckedThrowingContinuation { pending = $0 }
        }
        model.run()
        for _ in 0..<100 where pending == nil { await Task.yield() }
        let continuation = try XCTUnwrap(pending)
        model.input = "new"
        continuation.resume(returning: "obsolete result")
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(model.output, "")
        XCTAssertFalse(model.busy)
    }

    @MainActor
    func testSwitchingAwayAndBackRejectsOldResponse() async throws {
        var pending: CheckedContinuation<String, Error>?
        let model = TextToolsViewModel(tool: .explainError, input: "bbb") { _, _ in
            try await withCheckedThrowingContinuation { pending = $0 }
        }
        model.run()
        for _ in 0..<100 where pending == nil { await Task.yield() }
        let continuation = try XCTUnwrap(pending)
        model.tool = .json
        model.input = "aaa"
        model.tool = .explainError
        continuation.resume(returning: "obsolete result")
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(model.input, "bbb")
        XCTAssertEqual(model.output, "")
        XCTAssertFalse(model.busy)
        model.tool = .json
        XCTAssertEqual(model.input, "aaa")
    }

    @MainActor
    func testAIActionPromptsAndProviderArePassedWithoutTranslation() async throws {
        let id = UUID()
        var receivedPrompt = "", receivedID: UUID?
        let model = TextToolsViewModel(tool: .explainError, input: "NullPointerException") { prompt, provider in
            receivedPrompt = prompt; receivedID = provider
            return "缺少堆栈，无法确定具体原因。"
        }
        model.providerID = id.uuidString
        model.run()
        for _ in 0..<100 where model.busy { await Task.yield() }
        XCTAssertEqual(receivedID, id)
        XCTAssertTrue(receivedPrompt.contains("NullPointerException"))
        XCTAssertTrue(receivedPrompt.contains("不编造"))
        XCTAssertFalse(receivedPrompt.contains("Translate the following"))
        XCTAssertFalse(model.output.isEmpty)
        model.close()
        XCTAssertTrue(model.input.isEmpty); XCTAssertTrue(model.output.isEmpty)
    }

    /// 组合模型串必须整串交给选择服务，不能退化成 UUID 请求（否则会用回翻译旧键并提示未选择模型）。
    @MainActor
    func testCompositeModelSelectionKeepsAccountAndModel() async {
        OneBoardPluginsBootstrap.registerAll()
        let account = UUID().uuidString
        let model = TextToolsViewModel(tool: .polish, input: "把这句话说得顺一点") { _, _ in
            XCTFail("组合模型串不应走纯 UUID 请求")
            return ""
        }
        model.providerID = "deepseek-model::\(account)::deepseek-flash"
        model.run()
        for _ in 0..<200 where model.busy { await Task.yield() }
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.error, "所选 DeepSeek 账号已移除，请重新选择")
        model.close()
    }
}
