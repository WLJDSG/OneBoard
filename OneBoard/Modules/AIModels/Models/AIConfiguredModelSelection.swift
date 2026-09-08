import Foundation

/// 工具只提供已有凭据、默认模型和有效请求地址的配置，不混入账号占位项。
enum AIConfiguredModelSelection {
    static func available(_ profiles: [AIProviderProfile], hasKey: (AIProviderProfile) -> Bool) -> [AIProviderProfile] {
        profiles.filter { profile in
            let model = profile.model.replacingOccurrences(of: "[1M]", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let format = profile.apiFormat ?? .recommendedValue(for: profile.client, baseURL: profile.baseURL)
            guard profile.kind == .custom, !model.isEmpty, hasKey(profile),
                  let url = AIEndpointResolver.requestURL(baseURL: profile.baseURL, format: format, model: model, legacyFullURL: profile.isFullURL == true),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return false }
            return true
        }
    }

    static func normalized(_ selectedID: String, available profiles: [AIProviderProfile]) -> String {
        profiles.contains { $0.id.uuidString == selectedID } ? selectedID : ""
    }
}
