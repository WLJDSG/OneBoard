import XCTest
@testable import OneBoardKit

/// 覆盖 agy CLI 配置写入：settings.json 保留未知字段、env.sh 仅写占位认证、zshrc 受管块幂等。
final class AIModelAntigravityWriterTests: XCTestCase {
    func testApplyAntigravityWritesManagedFilesAndPreservesUnknownSettings() throws {
        let context = try makeContext()
        let existing: [String: Any] = ["theme": "dark", "telemetry": false]
        try JSONSerialization.data(withJSONObject: existing).write(to: context.settingsURL)

        let profile = AIProviderProfile(
            client: .antigravity,
            title: "DeepSeek",
            baseURL: "https://api.deepseek.com",
            model: "deepseek-chat",
            apiFormat: .openAIChat
        )
        try context.writer.applyAntigravity(
            profile,
            apiKey: nil,
            routing: AIProxyRouting(baseURL: "http://127.0.0.1:15732")
        )

        let settings = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: context.settingsURL)) as? [String: Any]
        )
        XCTAssertEqual(settings["modelProvider"] as? String, "gemini")
        XCTAssertEqual(settings["theme"] as? String, "dark")
        XCTAssertEqual(settings["telemetry"] as? Bool, false)

        let backup = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: context.backupURL)) as? [String: Any]
        )
        XCTAssertNil(backup["modelProvider"])
        XCTAssertEqual(backup["theme"] as? String, "dark")

        let env = try String(contentsOf: context.envURL, encoding: .utf8)
        XCTAssertTrue(env.contains("export GOOGLE_GEMINI_BASE_URL=\"http://127.0.0.1:15732\""))
        XCTAssertTrue(env.contains("export GEMINI_API_KEY=\"PROXY_MANAGED\""))
        XCTAssertFalse(env.contains("sk-"))

        let zshrc = try String(contentsOf: context.zshrcURL, encoding: .utf8)
        XCTAssertTrue(zshrc.contains(AIModelConfigurationWriter.zshrcBlockStart))
        XCTAssertTrue(zshrc.contains(AIModelConfigurationWriter.zshrcSourceLine))
        XCTAssertTrue(zshrc.contains(AIModelConfigurationWriter.zshrcBlockEnd))
    }

    func testClearAntigravityCustomModelRemovesOverrideAndIsIdempotent() throws {
        let context = try makeContext()
        let profile = AIProviderProfile(
            client: .antigravity,
            title: "DeepSeek",
            baseURL: "https://api.deepseek.com",
            model: "deepseek-chat",
            apiFormat: .openAIChat
        )
        try context.writer.applyAntigravity(profile, apiKey: nil, routing: nil)
        try context.writer.clearAntigravityCustomModel()

        let settings = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: context.settingsURL)) as? [String: Any]
        )
        XCTAssertNil(settings["modelProvider"])

        let env = try String(contentsOf: context.envURL, encoding: .utf8)
        XCTAssertTrue(env.contains("unset GOOGLE_GEMINI_BASE_URL"))
        XCTAssertTrue(env.contains("unset GEMINI_API_KEY"))
        XCTAssertFalse(env.contains("export GOOGLE_GEMINI_BASE_URL"))

        let zshrcOnce = try String(contentsOf: context.zshrcURL, encoding: .utf8)
        try context.writer.clearAntigravityCustomModel()
        let zshrcTwice = try String(contentsOf: context.zshrcURL, encoding: .utf8)
        XCTAssertEqual(zshrcOnce, zshrcTwice)
        XCTAssertEqual(
            zshrcTwice.components(separatedBy: AIModelConfigurationWriter.zshrcBlockStart).count - 1,
            1
        )
    }

    func testRewriteZshrcReplacesExistingManagedBlockOnly() {
        let existing = """
        export PATH="/usr/local/bin:$PATH"

        # >>> OneBoard Antigravity >>>
        export GOOGLE_GEMINI_BASE_URL="http://127.0.0.1:9999"
        # <<< OneBoard Antigravity <<<

        alias ll="ls -la"
        """
        let rewritten = AIModelConfigurationWriter.rewriteZshrc(existing)
        XCTAssertEqual(
            rewritten.components(separatedBy: AIModelConfigurationWriter.zshrcBlockStart).count - 1,
            1
        )
        XCTAssertTrue(rewritten.contains(AIModelConfigurationWriter.zshrcSourceLine))
        XCTAssertFalse(rewritten.contains("127.0.0.1:9999"))
        XCTAssertTrue(rewritten.contains("export PATH="))
        XCTAssertTrue(rewritten.contains("alias ll="))
    }

    func testAntigravityEnvContentsNeverExposeRealKey() {
        let env = AIModelConfigurationWriter.antigravityEnvContents(baseURL: "http://127.0.0.1:15732")
        XCTAssertTrue(env.contains("PROXY_MANAGED"))
        XCTAssertFalse(env.contains("\"real-secret\""))
        XCTAssertFalse(env.contains("sk-"))
    }

    private func makeContext() throws -> (
        writer: AIModelConfigurationWriter,
        settingsURL: URL,
        backupURL: URL,
        envURL: URL,
        zshrcURL: URL
    ) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-writer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let settingsURL = directory.appendingPathComponent("settings.json")
        let envURL = directory.appendingPathComponent("antigravity-env.sh")
        let zshrcURL = directory.appendingPathComponent(".zshrc")
        let writer = AIModelConfigurationWriter(
            antigravitySettingsURL: settingsURL,
            antigravityEnvURL: envURL,
            zshrcURL: zshrcURL
        )
        return (
            writer,
            settingsURL,
            directory.appendingPathComponent("settings.json.oneboard.bak"),
            envURL,
            zshrcURL
        )
    }
}
