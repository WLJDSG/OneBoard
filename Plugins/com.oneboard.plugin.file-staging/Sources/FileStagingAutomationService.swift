import Foundation

/// 文件暂存与局域网互传签名自动化服务。
/// 仅操作暂存架引用与本机选设备界面；`staging.remove` 绝不删除磁盘原件，
/// `transfer.prepare` 绝不在未经本机确认的情况下自动发送文件。
@MainActor
final class FileStagingAutomationService {
    struct ListArgs: Decodable, Sendable {
        let limit: Int
        let offset: Int
    }

    struct RemoveArgs: Decodable, Sendable {
        let stageRefs: [String]
    }

    struct PrepareArgs: Decodable, Sendable {
        let paths: [String]
    }

    struct StageItemOutput: Encodable, Sendable {
        let stageRef: String
        let name: String
        let sizeBytes: Int64
        let order: Int
    }

    struct ListOutput: Encodable, Sendable {
        let items: [StageItemOutput]
        let hasMore: Bool
    }

    struct RemoveOutput: Encodable, Sendable {
        let removed: [String]
        let notFound: [String]
    }

    struct PrepareOutput: Encodable, Sendable {
        let prepared: Bool
        let fileCount: Int
    }

    private struct ResultWrapper<T: Encodable>: Encodable { let result: T }

    private struct RefEntry {
        let subject: UUID
        let domain: UUID
        let fileID: Int64
        let expiresAt: Date
    }

    static let shared = FileStagingAutomationService()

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
        case "staging.list":
            let req = try PluginAutomationRequest<ListArgs>.decode(requestJSON)
            return encodeResult(listItems(req.arguments, subject: req.subject, domain: req.domain))
        case "staging.remove":
            let req = try PluginAutomationRequest<RemoveArgs>.decode(requestJSON)
            return encodeResult(try await removeItems(req.arguments, subject: req.subject, domain: req.domain, beginCommit: beginCommit))
        case "transfer.prepare":
            let req = try PluginAutomationRequest<PrepareArgs>.decode(requestJSON)
            return encodeResult(try prepareTransfer(req.arguments))
        default:
            throw PluginAutomationError.denied
        }
    }

    private func listItems(_ args: ListArgs, subject: UUID, domain: UUID) -> ListOutput {
        let now = Date()
        refs = refs.filter { $0.value.expiresAt > now }
        let limit = max(1, min(50, args.limit))
        let offset = max(0, min(500, args.offset))
        let all = FileStagingViewModel.shared.stagedFiles
        let page = Array(all.dropFirst(offset).prefix(limit))
        let items: [StageItemOutput] = page.enumerated().compactMap { idx, file -> StageItemOutput? in
            guard let id = file.id else { return nil }
            let token = issueRef(fileID: id, subject: subject, domain: domain, now: now)
            return StageItemOutput(
                stageRef: token,
                name: String(file.fileName.prefix(256)),
                sizeBytes: max(0, file.fileSize),
                order: offset + idx
            )
        }
        return ListOutput(items: items, hasMore: all.count > offset + limit)
    }

    private func removeItems(_ args: RemoveArgs, subject: UUID, domain: UUID,
                             beginCommit: @escaping @Sendable () -> Bool) async throws -> RemoveOutput {
        guard !args.stageRefs.isEmpty, args.stageRefs.count <= 20 else {
            throw PluginAutomationError.invalidInput
        }
        guard beginCommit() else { throw PluginAutomationError.denied }
        var removed: [String] = []
        var notFound: [String] = []
        let now = Date()
        for token in args.stageRefs {
            guard let entry = refs[token], entry.expiresAt > now,
                  entry.subject == subject, entry.domain == domain,
                  let target = FileStagingViewModel.shared.stagedFiles.first(where: { $0.id == entry.fileID }) else {
                notFound.append(token)
                continue
            }
            await FileStagingViewModel.shared.removeFile(target)
            refs.removeValue(forKey: token)
            removed.append(token)
        }
        return RemoveOutput(removed: removed, notFound: notFound)
    }

    private func prepareTransfer(_ args: PrepareArgs) throws -> PrepareOutput {
        guard LanDropServer.enabled else { throw PluginAutomationError.denied }
        guard !args.paths.isEmpty, args.paths.count <= 20 else {
            throw PluginAutomationError.invalidInput
        }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        let temp = fm.temporaryDirectory.resolvingSymlinksInPath().path
        var urls: [URL] = []
        for raw in args.paths {
            guard !raw.isEmpty, !raw.contains("\0") else { throw PluginAutomationError.invalidInput }
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
            guard url.path.hasPrefix(home + "/") || url.path.hasPrefix(temp + "/") else {
                throw PluginAutomationError.denied
            }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values?.isRegularFile == true, values?.isSymbolicLink != true else {
                throw PluginAutomationError.invalidInput
            }
            urls.append(url)
        }
        LanDropWindowManager.shared.show(files: urls)
        return PrepareOutput(prepared: true, fileCount: urls.count)
    }

    private func issueRef(fileID: Int64, subject: UUID, domain: UUID, now: Date) -> String {
        let token = "stg_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)
        refs[token] = RefEntry(subject: subject, domain: domain, fileID: fileID, expiresAt: now.addingTimeInterval(refTTL))
        if refs.count > maxRefs, let oldest = refs.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
            refs.removeValue(forKey: oldest)
        }
        return token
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
