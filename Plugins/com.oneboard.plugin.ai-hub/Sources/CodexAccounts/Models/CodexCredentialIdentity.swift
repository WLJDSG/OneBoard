import Foundation

/// account_id 是工作区标识；邮箱相同不代表同一个工作区。
struct CodexCredentialIdentity {
    let email: String?
    let accountID: String?

    init(_ data: Data) {
        let document = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let tokens = document?["tokens"] as? [String: Any] ?? [:]
        let access = Self.payload(tokens["access_token"])
        let id = Self.payload(tokens["id_token"])
        let accessAuth = access["https://api.openai.com/auth"] as? [String: Any] ?? [:]
        let idAuth = id["https://api.openai.com/auth"] as? [String: Any] ?? [:]
        accountID = Self.clean(tokens["account_id"])
            ?? Self.clean(accessAuth["chatgpt_account_id"]) ?? Self.clean(accessAuth["account_id"])
            ?? Self.clean(idAuth["chatgpt_account_id"]) ?? Self.clean(idAuth["account_id"])
        let profile = id["https://api.openai.com/profile"] as? [String: Any]
        email = (Self.clean(id["email"]) ?? Self.clean(profile?["email"]))?.lowercased()
    }

    func matches(_ profile: CodexAccountProfile) -> Bool {
        if let expected = Self.clean(profile.accountID), accountID != expected { return false }
        if let email, let expected = Self.clean(profile.email), email != expected.lowercased() { return false }
        return true
    }

    static func clean(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func payload(_ value: Any?) -> [String: Any] {
        guard let token = value as? String else { return [:] }
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return [:] }
        var encoded = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
