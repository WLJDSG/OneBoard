import Foundation

/// 内置 AI 功能（翻译、OCR、文本助手）的统一选型标识。
/// 支持直接指向「供应商」库里的 OpenAI 官方账号、第三方 API 供应商或 DeepSeek 账号并附带独立模型名称，同时兼容旧版纯 UUID。
enum BuiltInAISelectionTarget: Equatable {
    case codex(accountID: UUID, model: String)
    case gemini(accountID: UUID, model: String)
    case claudeOfficial(profileID: UUID, model: String)
    case workbuddy(accountID: UUID, model: String)
    case providerModel(profileID: UUID, model: String)
    case deepSeekModel(accountID: UUID, model: String)
    case legacyProfile(profileID: UUID)

    init?(rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let codex = CodexModelSelection(trimmed) {
            self = .codex(accountID: codex.accountID, model: codex.model)
            return
        }
        if trimmed.hasPrefix("gemini-model::") {
            let rest = String(trimmed.dropFirst("gemini-model::".count))
            let parts = rest.split(separator: "::", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, let id = UUID(uuidString: String(parts[0])) {
                let model = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !model.isEmpty else { return nil }
                self = .gemini(accountID: id, model: model)
                return
            }
            return nil
        }
        if trimmed.hasPrefix("claude-official::") {
            let rest = String(trimmed.dropFirst("claude-official::".count))
            let parts = rest.split(separator: "::", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, let id = UUID(uuidString: String(parts[0])) {
                let model = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !model.isEmpty else { return nil }
                self = .claudeOfficial(profileID: id, model: model)
                return
            }
            return nil
        }
        if trimmed.hasPrefix("workbuddy-model::") {
            let rest = String(trimmed.dropFirst("workbuddy-model::".count))
            let parts = rest.split(separator: "::", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, let id = UUID(uuidString: String(parts[0])) {
                let model = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !model.isEmpty else { return nil }
                self = .workbuddy(accountID: id, model: model)
                return
            }
            return nil
        }
        if trimmed.hasPrefix("provider-model::") {
            let rest = String(trimmed.dropFirst("provider-model::".count))
            let parts = rest.split(separator: "::", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, let id = UUID(uuidString: String(parts[0])) {
                let model = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !model.isEmpty else { return nil }
                self = .providerModel(profileID: id, model: model)
                return
            }
            return nil
        }
        if trimmed.hasPrefix("deepseek-model::") {
            let rest = String(trimmed.dropFirst("deepseek-model::".count))
            let parts = rest.split(separator: "::", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, let id = UUID(uuidString: String(parts[0])) {
                let model = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !model.isEmpty else { return nil }
                self = .deepSeekModel(accountID: id, model: model)
                return
            }
            return nil
        }
        if let uuid = UUID(uuidString: trimmed) {
            self = .legacyProfile(profileID: uuid)
            return
        }
        return nil
    }

    var rawValue: String {
        switch self {
        case let .codex(accountID, model):
            return CodexModelSelection(accountID: accountID, model: model).rawValue
        case let .gemini(accountID, model):
            return "gemini-model::\(accountID.uuidString)::\(model)"
        case let .claudeOfficial(profileID, model):
            return "claude-official::\(profileID.uuidString)::\(model)"
        case let .workbuddy(accountID, model):
            return "workbuddy-model::\(accountID.uuidString)::\(model)"
        case let .providerModel(profileID, model):
            return "provider-model::\(profileID.uuidString)::\(model)"
        case let .deepSeekModel(accountID, model):
            return "deepseek-model::\(accountID.uuidString)::\(model)"
        case let .legacyProfile(profileID):
            return profileID.uuidString
        }
    }

    var modelName: String? {
        switch self {
        case let .codex(_, model), let .gemini(_, model), let .claudeOfficial(_, model), let .workbuddy(_, model), let .providerModel(_, model), let .deepSeekModel(_, model):
            return model
        case .legacyProfile:
            return nil
        }
    }
}

/// 工具只提供已有凭据和有效请求地址的配置，不混入无效占位项。
enum AIConfiguredModelSelection {
    static func available(_ profiles: [AIProviderProfile], hasKey: (AIProviderProfile) -> Bool) -> [AIProviderProfile] {
        profiles.filter { profile in
            let format = profile.apiFormat ?? .recommendedValue(for: profile.client, baseURL: profile.baseURL)
            let probeModel = profile.model.replacingOccurrences(of: "[1M]", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard profile.kind == .custom, !probeModel.isEmpty, hasKey(profile),
                  let url = AIEndpointResolver.requestURL(baseURL: profile.baseURL, format: format, model: probeModel, legacyFullURL: profile.isFullURL == true),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return false }
            return true
        }
    }

    static func normalized(_ selectedID: String, available profiles: [AIProviderProfile]) -> String {
        ConfiguredAISelectionService.isAvailable(selectedID, profiles: profiles) ? selectedID : ""
    }
}
