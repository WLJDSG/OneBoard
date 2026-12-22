import Foundation

/// 配置来源只用于显示及诊断。它来自启动参数，不能用来认定客户端身份。
package enum MCPProfile: String, Sendable, CaseIterable {
    case codex, workbuddy, antigravity, deepseek

    package var title: String {
        switch self {
        case .codex: "Codex"
        case .workbuddy: "WorkBuddy"
        case .antigravity: "Antigravity"
        case .deepseek: "DeepSeek Harness"
        }
    }
}

package struct BridgeGreeting: Sendable {
    package static let size = PeerIdentity.tokenSize + 7 + 36
    package let token: Data
    package let profile: MCPProfile?
    package let entry: UUID?
    package let code: String

    package init(profile: MCPProfile?, entry: UUID?) {
        self.profile = profile
        self.entry = entry
        token = PeerIdentity.standardStreamProof()
        code = String(Int.random(in: 100000...999999))
    }

    package var bytes: Data {
        let number = profile.flatMap { MCPProfile.allCases.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        // 本地管理条目的公开编号只关联诊断状态，无凭证或授权含义。
        let tag = entry.map { Data($0.uuidString.utf8) } ?? Data(count: 36)
        return token + Data([UInt8(number)]) + tag + Data(code.utf8)
    }

    package init?(bytes: Data) {
        guard bytes.count == Self.size, let value = bytes.dropFirst(PeerIdentity.tokenSize).first,
              Int(value) <= MCPProfile.allCases.count, bytes.suffix(6).allSatisfy({ (48...57).contains($0) }) else { return nil }
        token = bytes.prefix(PeerIdentity.tokenSize)
        entry = UUID(uuidString: String(decoding: bytes.dropLast(6).suffix(36), as: UTF8.self))
        profile = value == 0 ? nil : MCPProfile.allCases[Int(value) - 1]
        code = String(decoding: bytes.suffix(6), as: UTF8.self)
    }
}
