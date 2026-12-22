import Foundation

/// 由宿主确认后在进程内创建，不能由客户端参数解码或选择提供方。
struct AutomationGrant: Sendable {
    let subject: UUID
    let domain: UUID
    let providers: Set<String>
    let scopes: Set<String>
    let expiresAt: TimeInterval
    let actions: Set<String>?
    let connected: @Sendable () -> Bool

    init(subject: UUID, domain: UUID, providers: Set<String>, scopes: Set<String>, expiresAt: TimeInterval,
         actions: Set<String>? = nil, connected: @escaping @Sendable () -> Bool = { true }) {
        self.subject = subject
        self.domain = domain
        self.providers = providers
        self.scopes = scopes
        self.expiresAt = expiresAt
        self.actions = actions
        self.connected = connected
    }
}

struct AutomationApproval: Equatable, Sendable {
    let connection, request, subject, domain, runtime: UUID
    let action, digest: String
}

/// 由插件数据库队列和宿主生命周期共同持有。提交许可只能领取一次。
/// 撤销先到则回滚，提交先到时宿主不得向断连方保证回滚。
final class AutomationLease: @unchecked Sendable {
    private let lock = NSLock()
    private let deadline: TimeInterval
    private let connected: @Sendable () -> Bool
    private var authorized = false
    private var revoked = false
    private var committing = false
    private var replied = false

    init(deadline: TimeInterval, connected: @escaping @Sendable () -> Bool = { true }) {
        self.deadline = deadline
        self.connected = connected
    }

    func authorizeWrite() {
        lock.withLock { authorized = !revoked }
    }

    func beginCommit() -> Bool {
        lock.withLock {
            guard authorized, !revoked, !committing, !replied, connected(),
                  ProcessInfo.processInfo.systemUptime < deadline else { return false }
            committing = true
            return true
        }
    }

    func acceptReply() -> Bool {
        lock.withLock {
            guard !revoked, !replied else { return false }
            replied = true
            return true
        }
    }

    var didBeginCommit: Bool { lock.withLock { committing } }

    @discardableResult
    func revoke() -> Bool {
        lock.withLock {
            revoked = true
            return committing
        }
    }
}

@MainActor
final class AutomationSession {
    let id = UUID()
    let grant: AutomationGrant
    let approve: @MainActor (AutomationApproval) -> Bool
    let changed: @MainActor () -> Void
    private(set) var generation = UUID()
    private(set) var bindings: [String: UUID]
    let queue = ResourceManager.BoundedTaskScheduler(capacity: 8)
    var expiry: Task<Void, Never>?
    private var notification: Task<Void, Never>?
    var active = 0

    init(grant: AutomationGrant, bindings: [String: UUID], approve: @escaping @MainActor (AutomationApproval) -> Bool,
         changed: @escaping @MainActor () -> Void) {
        self.grant = grant
        self.bindings = bindings
        self.approve = approve
        self.changed = changed
    }

    deinit {
        expiry?.cancel()
        notification?.cancel()
    }

    func close() {
        expiry?.cancel()
        notification?.cancel()
    }

    func invalidate(_ provider: String) {
        bindings[provider] = nil
        generation = UUID()
        // 重载先撤下旧路由，再激活映像并替换清单。同步失效，下一轮只通知一次。
        guard notification == nil else { return }
        notification = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.notification = nil
            self.changed()
        }
    }

    func page(_ items: [[String: Any]], key: String, cursor: String?, limit: Int) throws -> Data {
        func token(_ index: Int) -> String { "\(generation.uuidString)-\(key)-\(index)" }
        var start = 0
        if let cursor {
            guard let index = items.indices.dropFirst().first(where: { token($0) == cursor }) else {
                throw AutomationFailure(.invalidInput)
            }
            start = index
        }
        guard (1...50).contains(limit) else { throw AutomationFailure(.invalidInput) }
        let end = min(start + limit, items.count)
        var page: [String: Any] = [key: Array(items[start..<end])]
        if end < items.count { page["nextCursor"] = token(end) }
        return try JSONSerialization.data(withJSONObject: page, options: .withoutEscapingSlashes)
    }
}
