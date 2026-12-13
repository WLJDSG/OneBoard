import Foundation

/// 翻译复用供应商连接和 SQLite 凭据；不切换 Codex/Claude 的活动配置。
struct ConfiguredAITranslationService: TranslationServiceProtocol {
    static let selectionKey = "translation_ai_provider_id"
    var providerID: UUID? = UserDefaults.standard.string(forKey: Self.selectionKey).flatMap(UUID.init(uuidString:))
    var selection: String? = UserDefaults.standard.string(forKey: Self.selectionKey)
    var session: URLSession = .shared

    init(
        providerID: UUID? = UserDefaults.standard.string(forKey: Self.selectionKey).flatMap(UUID.init(uuidString:)),
        selection: String? = nil,
        session: URLSession = .shared
    ) {
        self.providerID = providerID
        self.selection = selection ?? providerID?.uuidString ?? UserDefaults.standard.string(forKey: Self.selectionKey)
        self.session = session
    }

    func translate(_ text: String, from sourceLanguage: String?, to targetLanguage: String) async throws -> String {
        try await complete(prompt: Self.translationPrompt(text, source: sourceLanguage, target: targetLanguage))
    }

    static func resolveCustomTarget(
        selection rawSelection: String,
        profiles: [AIProviderProfile] = AIProviderStore.shared.profiles,
        loadProfileKey: (UUID) throws -> String = { try SQLiteAIProviderSecretVault().load(for: $0) },
        deepSeekAccounts: [DeepSeekAccountProfile] = DeepSeekAccountStore.shared.profiles,
        loadDeepSeekKey: (UUID) throws -> String = { try SQLiteDeepSeekCredentialVault().load(for: $0) }
    ) throws -> (profile: AIProviderProfile, apiKey: String) {
        guard let target = BuiltInAISelectionTarget(rawValue: rawSelection) else {
            throw TranslationServiceError.translationFailed("请先选择已添加的供应商模型")
        }
        switch target {
        case let .providerModel(profileID, model):
            guard var profile = profiles.first(where: { $0.id == profileID && $0.kind == .custom }) else {
                throw TranslationServiceError.translationFailed("所选供应商已移除，请重新选择")
            }
            profile.model = model
            let key = try loadProfileKey(profile.id)
            return (profile, key)
        case let .deepSeekModel(accountID, model):
            guard let account = deepSeekAccounts.first(where: { $0.id == accountID }) else {
                throw TranslationServiceError.translationFailed("所选 DeepSeek 账号已移除，请重新选择")
            }
            let key = try loadDeepSeekKey(account.id)
            let profile = AIProviderProfile(
                id: account.id,
                client: .codex,
                kind: .custom,
                title: account.title,
                websiteURL: "https://platform.deepseek.com",
                baseURL: "https://api.deepseek.com/v1",
                model: model,
                quotaAPI: .deepseek,
                presetID: "deepseek",
                apiFormat: .openAIChat
            )
            return (profile, key)
        case let .legacyProfile(profileID):
            guard let profile = profiles.first(where: { $0.id == profileID && $0.kind == .custom }) else {
                throw TranslationServiceError.translationFailed("请先选择已添加的 API Key")
            }
            let key = try loadProfileKey(profile.id)
            return (profile, key)
        case let .gemini(accountID, model):
            guard let account = GeminiAccountStore.shared.profiles.first(where: { $0.id == accountID }) else {
                throw TranslationServiceError.translationFailed("所选 Google 账号已移除，请重新选择")
            }
            let accessToken: String
            if let oauth = try? SQLiteGeminiCredentialVault().load(for: accountID), !oauth.accessToken.isEmpty {
                accessToken = oauth.accessToken
            } else if let agyHome = account.agyHomePath, !agyHome.isEmpty,
                      let rawToken = AntigravityCLIService.readKeychainToken(homeDirectory: agyHome),
                      let extracted = AntigravityKeychainTokenStore.accessToken(from: rawToken), !extracted.isEmpty {
                accessToken = extracted
            } else {
                throw TranslationServiceError.translationFailed("该 Google 账号缺少可用访问令牌，请重新授权")
            }
            let profile = AIProviderProfile(
                id: account.id,
                client: .antigravity,
                kind: .custom,
                title: account.primaryDisplayTitle,
                websiteURL: "https://aistudio.google.com",
                baseURL: "https://generativelanguage.googleapis.com/v1beta",
                model: model,
                apiFormat: .geminiNative
            )
            return (profile, accessToken)
        case let .claudeOfficial(profileID, model):
            guard var profile = profiles.first(where: { $0.id == profileID && $0.kind == .official }) else {
                throw TranslationServiceError.translationFailed("所选 Claude 账号已移除，请重新选择")
            }
            profile.model = model
            profile.baseURL = "https://api.anthropic.com"
            profile.apiFormat = .anthropic
            let key = try loadProfileKey(profile.id)
            return (profile, key)
        case let .workbuddy(accountID, model):
            guard let account = WorkBuddyAccountStore.shared.profiles.first(where: { $0.id == accountID }) else {
                throw TranslationServiceError.translationFailed("所选 WorkBuddy 账号已移除，请重新选择")
            }
            let cred = try SQLiteWorkBuddyCredentialVault().load(for: accountID)
            let profile = AIProviderProfile(
                id: account.id,
                client: .workbuddy,
                kind: .custom,
                title: account.displayTitle,
                websiteURL: "https://copilot.tencent.com",
                baseURL: "\(cred.baseURL)/v2",
                model: model,
                apiFormat: .openAIChat
            )
            return (profile, cred.token)
        case .codex:
            throw TranslationServiceError.translationFailed("Codex 官方账号请通过 Codex 桥接调用")
        }
    }

    func complete(prompt: String, images: [AIImageAttachment] = []) async throws -> String {
        let raw = selection ?? providerID?.uuidString ?? ""
        let (profile, key) = try Self.resolveCustomTarget(selection: raw)
        let request = try Self.request(profile: profile, key: key, prompt: prompt, images: images)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let hint = images.isEmpty ? "请检查模型和 API Key 权限" : "请确认所选模型支持图片输入，或移除图片后重试"
            throw TranslationServiceError.translationFailed("\(profile.title) 请求失败（HTTP \(code)），\(hint)")
        }
        let format = profile.apiFormat ?? .recommendedValue(for: profile.client, baseURL: profile.baseURL)
        let result = try Self.parse(data, format: format)
        if let usage = result.usage {
            try AIUsageStore.shared.record(AIUsageEvent(id: UUID().uuidString,
                credentialID: AIUsageIdentity.make(profile: profile, key: key), timestamp: Date().timeIntervalSince1970,
                input: usage.input, output: usage.output, cacheRead: usage.read, cacheCreation: usage.creation))
        }
        return result.text
    }

    static func request(profile: AIProviderProfile, key: String, text: String, source: String?, target: String) throws -> URLRequest {
        try request(profile: profile, key: key, prompt: translationPrompt(text, source: source, target: target))
    }

    private static func translationPrompt(_ text: String, source: String?, target: String) -> String {
        "Translate the following text from \(source ?? "auto-detected language") to \(target). Return only the translation, without explanations.\n\n\(text)"
    }

    static func request(profile: AIProviderProfile, key: String, prompt: String, images: [AIImageAttachment] = []) throws -> URLRequest {
        guard !key.isEmpty else { throw TranslationServiceError.missingAPIKey }
        let model = profile.model.replacingOccurrences(of: "[1M]", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw TranslationServiceError.translationFailed("请先为该供应商配置默认模型") }
        let format = profile.apiFormat ?? .recommendedValue(for: profile.client, baseURL: profile.baseURL)
        var body: [String: Any]
        switch format {
        case .openAIChat:
            body = ["model": model, "messages": [["role": "user", "content": prompt]], "stream": false]
        case .openAIResponses:
            body = ["model": model, "input": prompt, "stream": false]
        case .anthropic:
            body = ["model": model, "messages": [["role": "user", "content": prompt]], "max_tokens": profile.maxOutputTokens ?? 4096, "stream": false]
        case .geminiNative:
            body = ["contents": [["role": "user", "parts": [["text": prompt]]]]]
        }
        if !images.isEmpty {
            switch format {
            case .openAIChat:
                let content: [[String: Any]] = [["type": "text", "text": prompt]] + images.map { ["type": "image_url", "image_url": ["url": $0.dataURL]] }
                body["messages"] = [["role": "user", "content": content]]
            case .openAIResponses:
                let content: [[String: Any]] = [["type": "input_text", "text": prompt]] + images.map { ["type": "input_image", "image_url": $0.dataURL] }
                body["input"] = [["role": "user", "content": content]]
            case .anthropic:
                let content: [[String: Any]] = images.map { ["type": "image", "source": ["type": "base64", "media_type": $0.mimeType, "data": $0.data.base64EncodedString()]] } + [["type": "text", "text": prompt]]
                body["messages"] = [["role": "user", "content": content]]
            case .geminiNative:
                let parts: [[String: Any]] = [["text": prompt]] + images.map { ["inlineData": ["mimeType": $0.mimeType, "data": $0.data.base64EncodedString()]] }
                body["contents"] = [["role": "user", "parts": parts]]
            }
        }
        guard let url = AIEndpointResolver.requestURL(baseURL: profile.baseURL, format: format, model: model,
                                                      legacyFullURL: profile.isFullURL == true) else {
            throw TranslationServiceError.translationFailed("请求地址无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if format == .geminiNative { request.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
        else if format == .anthropic {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if profile.claudeAPIKeyField == .apiKey { request.setValue(key, forHTTPHeaderField: "x-api-key") }
            else { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        } else { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let ua = profile.customUserAgent { request.setValue(ua, forHTTPHeaderField: "User-Agent") }
        if let raw = profile.requestHeaderOverridesJSON?.data(using: .utf8),
           let headers = try JSONSerialization.jsonObject(with: raw) as? [String: String] {
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        }
        if let raw = profile.requestBodyOverridesJSON?.data(using: .utf8),
           let overrides = try JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            // 内容由本次输入负责，防止高级参数把附件或正文覆盖掉。
            body.merge(overrides.filter { !["messages", "input", "contents"].contains($0.key) }) { _, value in value }
        }
        // 翻译解析为非流式，避免供应商配置中的 stream 覆盖导致无法解析。
        if format != .geminiNative { body["stream"] = false }
        if url.host == "api.deepseek.com", format == .openAIChat { body["thinking"] = ["type": "disabled"] }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    struct Usage { var input: Int64; var output: Int64; var read: Int64; var creation: Int64 }
    static func parse(_ data: Data, format: AIUpstreamAPIFormat) throws -> (text: String, usage: Usage?) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranslationServiceError.translationFailed("AI 响应格式无效")
        }
        func texts(_ blocks: [[String: Any]]) -> String { blocks.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined() }
        let text: String
        switch format {
        case .openAIChat:
            let first = (root["choices"] as? [[String: Any]])?.first
            text = (first?["message"] as? [String: Any])?["content"] as? String ?? ""
        case .openAIResponses:
            text = (root["output"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "message" }
                .map { texts($0["content"] as? [[String: Any]] ?? []) }.joined()
        case .anthropic: text = texts(root["content"] as? [[String: Any]] ?? [])
        case .geminiNative:
            let first = (root["candidates"] as? [[String: Any]])?.first
            text = texts((first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? [])
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationServiceError.translationFailed("供应商未返回正文")
        }
        let raw = root[format == .geminiNative ? "usageMetadata" : "usage"] as? [String: Any]
        let usage = raw.map { u -> Usage in
            func n(_ key: String) -> Int64 { max(0, (u[key] as? NSNumber)?.int64Value ?? 0) }
            let details = (u["prompt_tokens_details"] ?? u["input_tokens_details"]) as? [String: Any]
            let read: Int64
            if format == .anthropic { read = n("cache_read_input_tokens") }
            else if format == .geminiNative { read = n("cachedContentTokenCount") }
            else if let cached = details?["cached_tokens"] as? NSNumber { read = max(0, cached.int64Value) }
            else { read = n("prompt_cache_hit_tokens") }
            let creation = n("cache_creation_input_tokens")
            let input = n("input_tokens") + n("prompt_tokens") + n("promptTokenCount")
            return Usage(input: format == .anthropic ? input : max(0, input - read),
                         output: n("output_tokens") + n("completion_tokens") + n("candidatesTokenCount") + n("thoughtsTokenCount"), read: read, creation: creation)
        }
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), usage)
    }
}

protocol TranslationServiceProtocol {
    func translate(_ text: String, from sourceLanguage: String?, to targetLanguage: String) async throws -> String
}

enum TranslationServiceError: LocalizedError {
    case missingAPIKey
    case translationFailed(String)
    var errorDescription: String? {
        switch self {
        case .missingAPIKey: return "请先配置 API Key"
        case .translationFailed(let msg): return msg
        }
    }
}
