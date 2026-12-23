import AppKit
import Foundation

/// 剪贴板历史签名自动化服务。
/// 排除密码管理器来源，仅返回脱敏元数据与绑定主体/数据域的短期不透明 `itemRef`；
/// `clipboard.copy` 与 `clipboard.pin` 均需 `beginCommit()` 租约并核验回读状态。
@MainActor
final class ClipboardAutomationService {
    struct ItemsArgs: Decodable, Sendable {
        let query: String?
        let limit: Int
        let offset: Int
    }

    struct CopyArgs: Decodable, Sendable {
        let itemRef: String
    }

    struct PinArgs: Decodable, Sendable {
        let itemRef: String
        let pinned: Bool
    }

    struct ItemOutput: Encodable, Sendable {
        let itemRef: String
        let contentType: String
        let createdAt: String
        let isPinned: Bool
        let textLength: Int
        let ocrLength: Int
    }

    struct ItemsOutput: Encodable, Sendable {
        let items: [ItemOutput]
        let hasMore: Bool
    }

    struct CopyOutput: Encodable, Sendable {
        let copied: Bool
        let itemRef: String
    }

    struct PinOutput: Encodable, Sendable {
        let itemRef: String
        let isPinned: Bool
    }

    private struct ResultWrapper<T: Encodable>: Encodable { let result: T }

    private struct RefEntry {
        let subject: UUID
        let domain: UUID
        let entryID: Int64
        let expiresAt: Date
    }

    static let shared = ClipboardAutomationService()

    private static let passwordManagers: Set<String> = [
        "com.apple.Passwords", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.Dashlane",
        "org.keepassxc.keepassxc", "com.apple.keychainaccess",
    ]

    private var refs: [String: RefEntry] = [:]
    private let refTTL: TimeInterval = 600
    private let maxRefs = 256

    func perform(_ requestJSON: String, beginCommit: @escaping @Sendable () -> Bool) async throws -> String {
        struct Header: Decodable {
            let actionID: String
            let subject: UUID
            let domain: UUID
        }
        guard let data = requestJSON.data(using: .utf8),
              let header = try? JSONDecoder().decode(Header.self, from: data) else {
            throw PluginAutomationError.invalidInput
        }
        switch header.actionID {
        case "clipboard.items":
            let req = try PluginAutomationRequest<ItemsArgs>.decode(requestJSON)
            return encodeResult(listItems(req.arguments, subject: req.subject, domain: req.domain))
        case "clipboard.copy":
            let req = try PluginAutomationRequest<CopyArgs>.decode(requestJSON)
            return encodeResult(try copyItem(req.arguments, subject: req.subject, domain: req.domain, beginCommit: beginCommit))
        case "clipboard.pin":
            let req = try PluginAutomationRequest<PinArgs>.decode(requestJSON)
            return encodeResult(try await pinItem(req.arguments, subject: req.subject, domain: req.domain, beginCommit: beginCommit))
        default:
            throw PluginAutomationError.denied
        }
    }

    private func listItems(_ args: ItemsArgs, subject: UUID, domain: UUID) -> ItemsOutput {
        let now = Date()
        refs = refs.filter { $0.value.expiresAt > now }
        let limit = max(1, min(30, args.limit))
        let offset = max(0, min(500, args.offset))
        let repo = ClipboardRepository()
        let query = (args.query ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fetchLimit = min(500, offset + limit + 20)
        let raw = query.isEmpty ? repo.fetchAllSync(limit: fetchLimit) : repo.searchSync(query: query, limit: fetchLimit)
        let filtered = raw.filter { entry in
            guard let source = entry.sourceAppBundleId, !source.isEmpty else { return true }
            return !Self.passwordManagers.contains(source)
        }
        let iso = ISO8601DateFormatter()
        let page = Array(filtered.dropFirst(offset).prefix(limit))
        let items: [ItemOutput] = page.compactMap { entry in
            guard let id = entry.id, id > 0 else { return nil }
            let token = issueRef(entryID: id, subject: subject, domain: domain, now: now)
            return ItemOutput(
                itemRef: token,
                contentType: entry.contentType,
                createdAt: iso.string(from: entry.createdAt),
                isPinned: entry.isPinned,
                textLength: entry.plainText?.count ?? 0,
                ocrLength: entry.ocrText?.count ?? 0
            )
        }
        return ItemsOutput(items: items, hasMore: filtered.count > offset + limit)
    }

    private func copyItem(_ args: CopyArgs, subject: UUID, domain: UUID,
                          beginCommit: @escaping @Sendable () -> Bool) throws -> CopyOutput {
        guard let entryID = resolveRef(args.itemRef, subject: subject, domain: domain) else {
            throw PluginAutomationError.denied
        }
        let repo = ClipboardRepository()
        let entries = repo.fetchAllSync(limit: 500)
        guard let entry = entries.first(where: { $0.id == entryID }),
              !Self.passwordManagers.contains(entry.sourceAppBundleId ?? "") else {
            throw PluginAutomationError.denied
        }
        guard beginCommit() else { throw PluginAutomationError.denied }
        let beforeCount = NSPasteboard.general.changeCount
        ClipboardListViewModel().copy(entry)
        let afterCount = NSPasteboard.general.changeCount
        return CopyOutput(copied: afterCount != beforeCount, itemRef: args.itemRef)
    }

    private func pinItem(_ args: PinArgs, subject: UUID, domain: UUID,
                         beginCommit: @escaping @Sendable () -> Bool) async throws -> PinOutput {
        guard let entryID = resolveRef(args.itemRef, subject: subject, domain: domain) else {
            throw PluginAutomationError.denied
        }
        let repo = ClipboardRepository()
        let beforeEntries = repo.fetchAllSync(limit: 500)
        guard let entry = beforeEntries.first(where: { $0.id == entryID }),
              !Self.passwordManagers.contains(entry.sourceAppBundleId ?? "") else {
            throw PluginAutomationError.denied
        }
        guard beginCommit() else { throw PluginAutomationError.denied }
        if entry.isPinned != args.pinned {
            try await repo.togglePin(id: entryID)
        }
        let afterEntries = repo.fetchAllSync(limit: 500)
        let currentPinned = afterEntries.first(where: { $0.id == entryID })?.isPinned ?? entry.isPinned
        return PinOutput(itemRef: args.itemRef, isPinned: currentPinned)
    }

    private func issueRef(entryID: Int64, subject: UUID, domain: UUID, now: Date) -> String {
        let token = "clip_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)
        refs[token] = RefEntry(subject: subject, domain: domain, entryID: entryID, expiresAt: now.addingTimeInterval(refTTL))
        if refs.count > maxRefs, let oldest = refs.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
            refs.removeValue(forKey: oldest)
        }
        return token
    }

    private func resolveRef(_ token: String, subject: UUID, domain: UUID) -> Int64? {
        guard let entry = refs[token], entry.expiresAt > Date(),
              entry.subject == subject, entry.domain == domain else {
            return nil
        }
        return entry.entryID
    }

    private func encodeResult<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(ResultWrapper(result: value)) else {
            return PluginAutomationError.unknown.response
        }
        return String(decoding: data, as: UTF8.self)
    }
}
