import Foundation

protocol AIModelConfigurationWriting {
    func apply(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws
    func restoreBackup(for client: AIClient) throws
    func applyAntigravity(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws
    func clearAntigravityCustomModel() throws
}

extension AIModelConfigurationWriting {
    func apply(_ profile: AIProviderProfile, apiKey: String?) throws {
        try apply(profile, apiKey: apiKey, routing: nil)
    }

    /// 默认空实现让仅覆盖 Codex / Claude 的测试替身保持兼容。
    func applyAntigravity(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws {}
    func clearAntigravityCustomModel() throws {}
}

final class AIModelConfigurationWriter: AIModelConfigurationWriting {
    private let codexConfigURL: URL
    private let claudeSettingsURL: URL
    private let codexModelCatalogURL: URL
    private let antigravitySettingsURL: URL
    private let antigravityEnvURL: URL
    private let workBuddyModelsURL: URL
    private let zshrcURL: URL
    private let fileManager: FileManager

    init(
        codexConfigURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("config.toml"),
        claudeSettingsURL: URL = AIModelConfigurationWriter.defaultClaudeSettingsURL(),
        codexModelCatalogURL: URL? = nil,
        antigravitySettingsURL: URL? = nil,
        antigravityEnvURL: URL? = nil,
        workBuddyModelsURL: URL? = nil,
        zshrcURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.codexConfigURL = codexConfigURL
        self.claudeSettingsURL = claudeSettingsURL
        self.codexModelCatalogURL = codexModelCatalogURL
            ?? codexConfigURL.deletingLastPathComponent().appendingPathComponent("oneboard-model-catalog.json")
        let home = fileManager.homeDirectoryForCurrentUser
        self.antigravitySettingsURL = antigravitySettingsURL
            ?? home.appendingPathComponent(".gemini/antigravity-cli/settings.json")
        self.antigravityEnvURL = antigravityEnvURL
            ?? home.appendingPathComponent(".oneboard/antigravity-env.sh")
        self.workBuddyModelsURL = workBuddyModelsURL
            ?? home.appendingPathComponent(".workbuddy/models.json")
        self.zshrcURL = zshrcURL ?? home.appendingPathComponent(".zshrc")
        self.fileManager = fileManager
    }

    func apply(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws {
        let profile = try profile.validated()
        if profile.kind == .custom, apiKey?.isEmpty != false { throw AIModelSwitchError.apiKeyMissing }
        switch profile.client {
        case .codex: try applyCodex(profile, apiKey: apiKey, routing: routing)
        case .claude: try applyClaude(profile, apiKey: apiKey, routing: routing)
        case .antigravity: try applyAntigravity(profile, apiKey: apiKey, routing: routing)
        case .workbuddy: try applyWorkBuddy(profile, apiKey: apiKey, routing: routing)
        }
    }

    func restoreBackup(for client: AIClient) throws {
        let target: URL
        switch client {
        case .codex: target = codexConfigURL
        case .claude: target = claudeSettingsURL
        case .antigravity:
            try clearAntigravityCustomModel()
            return
        case .workbuddy:
            target = workBuddyModelsURL
        }
        let backup = backupURL(for: target)
        guard fileManager.fileExists(atPath: backup.path) else {
            throw AIModelSwitchError.backupMissing(backup.path)
        }
        try validateSafePath(backup)
        try atomicWrite(try Data(contentsOf: backup), to: target)
    }

    /// 仅对 Antigravity CLI（agy）生效：settings.json 指定 Gemini 协议，环境变量指向 OneBoard 本地代理。
    func applyAntigravity(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws {
        let validated = try profile.validated()
        guard validated.client == .antigravity else {
            throw AIModelSwitchError.invalidConfiguration("Antigravity 配置的目标客户端不正确")
        }
        let baseURL = routing?.baseURL
            ?? "http://127.0.0.1:\(AntigravityGeminiProxyServer.defaultPort)"
        try writeAntigravitySettings(modelProvider: "gemini")
        try writeAntigravityEnv(baseURL: baseURL)
        try ensureManagedZshrcBlock()
    }

    /// 切回官方 Google 账号：移除协议覆盖并取消导出代理环境变量，保留用户其它配置。
    func clearAntigravityCustomModel() throws {
        if fileManager.fileExists(atPath: antigravitySettingsURL.path) {
            try writeAntigravitySettings(modelProvider: nil)
        }
        try writeAntigravityEnv(baseURL: nil)
        try ensureManagedZshrcBlock()
    }

    /// 写入 WorkBuddy `~/.workbuddy/models.json`（JSON 数组），保留用户原有自定义条目并更新或追加当前模型。
    func applyWorkBuddy(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws {
        let validated = try profile.validated()
        guard validated.client == .workbuddy else {
            throw AIModelSwitchError.invalidConfiguration("WorkBuddy 配置的目标客户端不正确")
        }
        let existing = try readDataIfPresent(workBuddyModelsURL)
        var list: [[String: Any]] = []
        if let existing {
            guard let parsed = try? JSONSerialization.jsonObject(with: existing) as? [[String: Any]] else {
                throw AIModelSwitchError.invalidConfiguration("WorkBuddy models.json 必须是 JSON 数组")
            }
            list = parsed
        }
        let backup = backupURL(for: workBuddyModelsURL)
        if !fileManager.fileExists(atPath: backup.path) {
            try atomicWrite(existing ?? Data("[]\n".utf8), to: backup)
        }

        let effectiveURL: String
        if let routing {
            let trimmed = routing.baseURL.hasSuffix("/") ? String(routing.baseURL.dropLast()) : routing.baseURL
            effectiveURL = "\(trimmed)/v1/chat/completions"
        } else {
            let trimmed = validated.baseURL.hasSuffix("/") ? String(validated.baseURL.dropLast()) : validated.baseURL
            effectiveURL = trimmed.hasSuffix("/chat/completions") ? trimmed : "\(trimmed)/chat/completions"
        }
        let effectiveKey = routing != nil ? AIProxyRouting.placeholderToken : (apiKey ?? AIProxyRouting.placeholderToken)

        var entry: [String: Any] = [
            "id": validated.model,
            "name": "\(validated.title) · \(validated.model)",
            "vendor": validated.title,
            "url": effectiveURL,
            "apiKey": effectiveKey,
            "supportsToolCall": true,
            "supportsImages": true,
            "supportsReasoning": true,
        ]
        if let existingIndex = list.firstIndex(where: { ($0["id"] as? String) == validated.model }) {
            for (k, v) in list[existingIndex] where entry[k] == nil {
                entry[k] = v
            }
            list[existingIndex] = entry
        } else {
            list.append(entry)
        }

        let data = try JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .sortedKeys])
        try atomicWrite(data + Data([0x0A]), to: workBuddyModelsURL)
    }

    private func writeAntigravitySettings(modelProvider: String?) throws {
        let existing = try readDataIfPresent(antigravitySettingsURL)
        var root: [String: Any] = [:]
        if let existing {
            guard let object = try? JSONSerialization.jsonObject(with: existing),
                  let dictionary = object as? [String: Any] else {
                throw AIModelSwitchError.invalidConfiguration("Antigravity settings.json 必须是 JSON 对象")
            }
            root = dictionary
        }
        let backup = antigravitySettingsURL.deletingLastPathComponent()
            .appendingPathComponent("settings.json.oneboard.bak")
        if !fileManager.fileExists(atPath: backup.path) {
            try atomicWrite(existing ?? Data("{}\n".utf8), to: backup)
        }
        if let modelProvider {
            root["modelProvider"] = modelProvider
        } else {
            root.removeValue(forKey: "modelProvider")
        }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try atomicWrite(data + Data([0x0A]), to: antigravitySettingsURL)
    }

    private func writeAntigravityEnv(baseURL: String?) throws {
        let contents = Self.antigravityEnvContents(baseURL: baseURL)
        try atomicWrite(Data(contents.utf8), to: antigravityEnvURL)
    }

    private func ensureManagedZshrcBlock() throws {
        let existing = try readTextIfPresent(zshrcURL) ?? ""
        let rewritten = Self.rewriteZshrc(existing)
        guard rewritten != existing else { return }
        try atomicWrite(Data(rewritten.utf8), to: zshrcURL)
    }

    static let zshrcBlockStart = "# >>> OneBoard Antigravity >>>"
    static let zshrcBlockEnd = "# <<< OneBoard Antigravity <<<"
    static let zshrcSourceLine = "[ -f \"$HOME/.oneboard/antigravity-env.sh\" ] && source \"$HOME/.oneboard/antigravity-env.sh\""

    static func antigravityEnvContents(baseURL: String?) -> String {
        let header = "# >>> OneBoard Antigravity (managed) >>>\n"
        let footer = "# <<< OneBoard Antigravity <<<\n"
        let body: String
        if let baseURL, !baseURL.isEmpty {
            let escaped = baseURL.replacingOccurrences(of: "\"", with: "\\\"")
            body = "export GOOGLE_GEMINI_BASE_URL=\"\(escaped)\"\n"
                + "export GEMINI_API_KEY=\"\(AIProxyRouting.placeholderToken)\"\n"
        } else {
            body = "unset GOOGLE_GEMINI_BASE_URL\nunset GEMINI_API_KEY\n"
        }
        return header + body + footer
    }

    static func rewriteZshrc(_ existing: String) -> String {
        var lines = existing.isEmpty ? [] : existing.components(separatedBy: .newlines)
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        var start: Int?
        var end: Int?
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == zshrcBlockStart { start = index }
            if let s = start, index > s, trimmed == zshrcBlockEnd { end = index; break }
        }
        let block = [zshrcBlockStart, zshrcSourceLine, zshrcBlockEnd]
        if let s = start, let e = end {
            lines.replaceSubrange(s...e, with: block)
        } else if let s = start {
            lines.removeSubrange(s...)
            lines.append(contentsOf: block)
        } else {
            if !lines.isEmpty { lines.append("") }
            lines.append(contentsOf: block)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func applyCodex(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws {
        let existing = try readTextIfPresent(codexConfigURL) ?? ""
        try createBackupIfNeeded(for: codexConfigURL, data: Data(existing.utf8))
        let modelCatalogPath: String?
        if profile.kind == .custom {
            try atomicWrite(try Self.codexModelCatalogData(for: profile), to: codexModelCatalogURL)
            modelCatalogPath = codexModelCatalogURL.path
        } else {
            modelCatalogPath = nil
        }
        let output = Self.rewriteCodexConfig(
            existing,
            profile: profile,
            apiKey: apiKey,
            routing: routing,
            modelCatalogPath: modelCatalogPath
        )
        try atomicWrite(Data(output.utf8), to: codexConfigURL)
    }

    private func applyClaude(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws {
        let existingData = try readDataIfPresent(claudeSettingsURL)
        let root: [String: Any]
        if let existingData {
            guard let object = try? JSONSerialization.jsonObject(with: existingData),
                  let dictionary = object as? [String: Any] else {
                throw AIModelSwitchError.invalidConfiguration("Claude settings.json 必须是 JSON 对象")
            }
            root = dictionary
        } else {
            root = [:]
        }
        try createBackupIfNeeded(for: claudeSettingsURL, data: existingData ?? Data("{}\n".utf8))

        var updated = root
        if root["env"] != nil, !(root["env"] is [String: Any]) {
            throw AIModelSwitchError.invalidConfiguration("Claude settings.json 的 env 必须是 JSON 对象")
        }
        var env = root["env"] as? [String: Any] ?? [:]
        Self.managedClaudeEnvironmentKeys.forEach { env.removeValue(forKey: $0) }
        env["ANTHROPIC_MODEL"] = profile.model
        env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = profile.claudeHaikuModel ?? profile.model
        env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = profile.claudeSonnetModel ?? profile.model
        env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = profile.claudeOpusModel ?? profile.model
        env["ANTHROPIC_DEFAULT_FABLE_MODEL"] = profile.claudeFableModel
            ?? profile.claudeOpusModel
            ?? profile.model
        Self.setIfPresent(profile.claudeHaikuModelName, key: "ANTHROPIC_DEFAULT_HAIKU_MODEL_NAME", in: &env)
        Self.setIfPresent(profile.claudeSonnetModelName, key: "ANTHROPIC_DEFAULT_SONNET_MODEL_NAME", in: &env)
        Self.setIfPresent(profile.claudeOpusModelName, key: "ANTHROPIC_DEFAULT_OPUS_MODEL_NAME", in: &env)
        Self.setIfPresent(profile.claudeFableModelName, key: "ANTHROPIC_DEFAULT_FABLE_MODEL_NAME", in: &env)
        Self.setIfPresent(profile.claudeSubagentModel, key: "CLAUDE_CODE_SUBAGENT_MODEL", in: &env)
        if profile.kind == .custom, let apiKey {
            env["ANTHROPIC_BASE_URL"] = routing?.baseURL ?? profile.baseURL
            env[profile.claudeAPIKeyField.rawValue] = routing == nil
                ? apiKey
                : AIProxyRouting.placeholderToken
        }
        if profile.kind == .official, profile.officialAccountID != nil {
            guard let apiKey, !apiKey.isEmpty else { throw AIModelSwitchError.apiKeyMissing }
            env["CLAUDE_CODE_OAUTH_TOKEN"] = apiKey
        }
        updated["env"] = env

        let data = try JSONSerialization.data(withJSONObject: updated, options: [.prettyPrinted, .sortedKeys])
        try atomicWrite(data + Data([0x0A]), to: claudeSettingsURL)
    }

    private static func setIfPresent(_ value: String?, key: String, in environment: inout [String: Any]) {
        if let value { environment[key] = value }
    }

    static func rewriteCodexConfig(
        _ existing: String,
        profile: AIProviderProfile,
        apiKey: String?,
        routing: AIProxyRouting? = nil,
        modelCatalogPath: String? = nil
    ) -> String {
        var lines: [String] = []
        var inManagedTable = false
        var reachedFirstTable = false

        for line in existing.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                if trimmed == "[model_providers.oneboard]" {
                    inManagedTable = true
                    reachedFirstTable = true
                    continue
                }
                inManagedTable = false
                reachedFirstTable = true
            }
            if inManagedTable { continue }
            if !reachedFirstTable,
               Self.isTopLevelAssignment(trimmed, key: "model") ||
                (!reachedFirstTable && Self.isTopLevelAssignment(trimmed, key: "model_provider")) ||
                (!reachedFirstTable && Self.isTopLevelAssignment(trimmed, key: "model_catalog_json")) {
                continue
            }
            lines.append(line)
        }

        while lines.last?.isEmpty == true { lines.removeLast() }
        var prefix = ["model = \(tomlString(profile.model))"]
        if profile.kind == .custom {
            if let modelCatalogPath {
                prefix.insert("model_catalog_json = \(tomlString(modelCatalogPath))", at: 0)
            }
            prefix.insert("model_provider = \"oneboard\"", at: 0)
        }
        var output = prefix.joined(separator: "\n") + "\n"
        if !lines.isEmpty { output += "\n" + lines.joined(separator: "\n") + "\n" }
        if profile.kind == .custom, let apiKey {
            output += "\n[model_providers.oneboard]\n"
            output += "name = \(tomlString(profile.title))\n"
            output += "base_url = \(tomlString(routing?.baseURL ?? profile.baseURL))\n"
            output += "wire_api = \"responses\"\n"
            output += "requires_openai_auth = false\n"
            output += "experimental_bearer_token = \(tomlString(routing == nil ? apiKey : AIProxyRouting.placeholderToken))\n"
        }
        return output
    }

    private static func codexModelCatalogData(for profile: AIProviderProfile) throws -> Data {
        let reasoningLevels: [[String: Any]] = [
            ["effort": "low", "description": "Fast responses with lighter reasoning"],
            ["effort": "medium", "description": "Balances speed and reasoning depth"],
            ["effort": "high", "description": "Greater reasoning depth"],
        ]
        let model: [String: Any] = [
            "slug": profile.model,
            "display_name": profile.title,
            "description": "OneBoard 配置的模型：\(profile.model)",
            "default_reasoning_level": "medium",
            "supported_reasoning_levels": reasoningLevels,
            "shell_type": "unified_exec",
            "visibility": "list",
            "supported_in_api": true,
            "priority": 0,
            "support_verbosity": false,
            "truncation_policy": ["mode": "tokens", "limit": 10_000],
            "experimental_supported_tools": [],
            "base_instructions": codexCustomModelBaseInstructions,
        ]
        let data = try JSONSerialization.data(
            withJSONObject: ["models": [model]],
            options: [.prettyPrinted, .sortedKeys]
        )
        return data + Data([0x0A])
    }

    private static func isTopLevelAssignment(_ line: String, key: String) -> Bool {
        guard let equals = line.firstIndex(of: "=") else { return false }
        return line[..<equals].trimmingCharacters(in: .whitespaces) == key
    }

    private static func tomlString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "\"\(escaped)\""
    }

    private func readTextIfPresent(_ url: URL) throws -> String? {
        guard let data = try readDataIfPresent(url) else { return nil }
        guard let text = String(data: data, encoding: .utf8) else {
            throw AIModelSwitchError.invalidConfiguration("\(url.path) 不是 UTF-8 文本")
        }
        return text
    }

    private func readDataIfPresent(_ url: URL) throws -> Data? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        try validateSafePath(url)
        return try Data(contentsOf: url)
    }

    private func createBackupIfNeeded(for url: URL, data: Data) throws {
        let backup = backupURL(for: url)
        guard !fileManager.fileExists(atPath: backup.path) else { return }
        try atomicWrite(data, to: backup)
    }

    private func backupURL(for url: URL) -> URL {
        url.appendingPathExtension("oneboard-backup")
    }

    private func atomicWrite(_ data: Data, to url: URL) throws {
        try validateSafePath(url)
        let directory = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try data.write(to: url, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func validateSafePath(_ url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        if try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
            throw AIModelSwitchError.unsafePath(url.path)
        }
    }

    private static func defaultClaudeSettingsURL() -> URL {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
        let settings = directory.appendingPathComponent("settings.json")
        let legacy = directory.appendingPathComponent("claude.json")
        if FileManager.default.fileExists(atPath: settings.path) { return settings }
        if FileManager.default.fileExists(atPath: legacy.path) { return legacy }
        return settings
    }

    private static let managedClaudeEnvironmentKeys: Set<String> = [
        "CLAUDE_CODE_OAUTH_TOKEN",
        "ANTHROPIC_BASE_URL",
        "ANTHROPIC_AUTH_TOKEN",
        "ANTHROPIC_API_KEY",
        "ANTHROPIC_MODEL",
        "ANTHROPIC_DEFAULT_HAIKU_MODEL",
        "ANTHROPIC_DEFAULT_HAIKU_MODEL_NAME",
        "ANTHROPIC_DEFAULT_SONNET_MODEL",
        "ANTHROPIC_DEFAULT_SONNET_MODEL_NAME",
        "ANTHROPIC_DEFAULT_OPUS_MODEL",
        "ANTHROPIC_DEFAULT_OPUS_MODEL_NAME",
        "ANTHROPIC_DEFAULT_FABLE_MODEL",
        "ANTHROPIC_DEFAULT_FABLE_MODEL_NAME",
        "CLAUDE_CODE_SUBAGENT_MODEL",
    ]

    private static let codexCustomModelBaseInstructions = """
    You are Codex, a coding agent. Follow developer and user instructions, use tools to inspect and modify the workspace, verify your work, and report results concisely.
    """
}
