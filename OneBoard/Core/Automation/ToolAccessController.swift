import Combine
import Foundation
import OneBoardMCPTransport

/// 首次手动开启或一键配置后监听。重连时重新核验签名，不恢复单条待办或敏感写入确认。
@MainActor public final class ToolAccessController: ObservableObject {
    public static let shared = ToolAccessController()
    public enum Status { case loading, off, starting, listening, paused, unavailable, storageError }
    public enum ReminderStatus { case local, synced, missingPermission }
    public typealias Items = @Sendable (UUID, UUID, String?) async throws -> [AccessItem]
    public typealias FilteredItems = @Sendable (UUID, UUID, String?, Bool?, Int, Int) async throws -> [AccessItem]

    @Published public internal(set) var status = Status.loading
    @Published public var showingTools = false
    @Published public internal(set) var request: AccessRequest?
    @Published public internal(set) var confirmation: AccessConfirmation?
    @Published public internal(set) var connections: [AccessConnection] = []
    @Published public internal(set) var notice: String?
    @Published public internal(set) var activity: [AccessActivity] = []
    @Published public internal(set) var enabled = false

    public var formatAvailable: Bool {
        guard let tool = contract?.tools.first(where: { $0.descriptor.actionId == AccessTool.format.rawValue })
        else { return false }
        return broker?.available(tool) == true
    }

    let storage: ToolAccessStorage
    let store: InstalledPluginStore
    var state = ToolAccessState()
    var listener: MCPListener?
    var contract: AutomationContract?
    var broker: AutomationBroker?
    var links: [UUID: MCPLink] = [:]
    struct PendingApproval {
        let approval: AutomationApproval
        let reminders: ReminderStatus?
        let expires: Date
    }
    var approval: [UUID: PendingApproval] = [:]
    var preparing: UUID?
    var items: Items = { _, _, _ in [] }
    var itemsFiltered: FilteredItems = { _, _, _, _, _, _ in [] }
    var reminders: @MainActor () -> ReminderStatus = { .missingPermission }
    var present: @MainActor () -> Void = {}
    var selection: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var nextExpiry: Date?
    private var generation = UUID()
    private var paused = false
    private var quitting = false
    private var initialized = false

    init(storage: ToolAccessStorage = ToolAccessStorage(), store: InstalledPluginStore? = nil) {
        self.storage = storage
        self.store = store ?? .shared
    }

    public func start(paused: Bool, items: @escaping Items,
                      itemsFiltered: FilteredItems? = nil,
                      reminders: @escaping @MainActor () -> ReminderStatus,
                      present: @escaping @MainActor () -> Void) {
        guard !initialized else { return }
        initialized = true
        self.items = items
        self.itemsFiltered = itemsFiltered ?? { subject, domain, record, completed, limit, offset in
            let all = try await items(subject, domain, record)
            let filtered = all.filter { completed == nil || $0.completed == completed }
            return Array(filtered.dropFirst(max(0, offset)).prefix(max(1, min(100, limit))))
        }
        self.reminders = reminders
        self.present = present
        self.paused = paused
        loading = Task { [weak self, storage] in
            do {
                let saved = try await storage.load()
                guard let self, !Task.isCancelled, !self.quitting else { return }
                self.state = saved
                self.activity = Array(saved.activity.suffix(5).reversed())
                self.enabled = saved.enabled
                self.status = .off
                self.scheduleExpiry()
                if saved.enabled { self.listen() }
            } catch { self?.storageFailed() }
        }
    }

    public func setEnabled(_ value: Bool) {
        guard !quitting, status != .loading, status != .storageError, enabled != value else { return }
        if !value { state.creators = nil }
        enabled = value
        notice = nil
        if value { listen() } else { stop(.off) }
        persist()
    }

    public func setPaused(_ value: Bool) {
        guard paused != value, !quitting else { return }
        paused = value
        guard enabled else { return }
        if value { stop(.paused) } else { listen() }
    }

    public func shutDown() -> Bool {
        quitting = true
        stop(.off)
        expiry?.cancel()
        return storage.isWriting
    }

    public func flush() async { await storage.flush() }

    private func listen() {
        guard enabled, !paused, !quitting else { status = .paused; return }
        guard !store.isSafeMode else { failed(); return }
        status = .starting
        let current = UUID()
        generation = current
        loading = Task { [weak self] in
            do {
                let contract = try await AutomationContract.load()
                guard let self, self.generation == current, !Task.isCancelled else { return }
                self.contract = contract
                self.broker = try AutomationBroker(store: self.store, contract: contract)
                let listener = MCPListener(contract: contract, domain: self.state.domain) { [weak self] channel, packet in
                    guard let self, self.generation == current, self.enabled, !self.paused else { channel.close(); return }
                    self.receive(channel, packet)
                }
                self.listener = listener
                listener.start { [weak self] started in
                    guard let self, self.generation == current else { return }
                    if started { self.status = .listening } else { self.failed() }
                }
            } catch {
                if let self, self.generation == current { self.failed() }
            }
        }
    }

    private func failed() {
        enabled = false
        stop(.unavailable)
        persist()
    }

    func stop(_ next: Status) {
        status = next
        generation = UUID()
        loading?.cancel()
        loading = nil
        listener?.stop()
        listener = nil
        disconnectAll()
        broker?.disconnectAll()
        broker = nil
        contract = nil
    }

    private func storageFailed() {
        guard status != .storageError else { return }
        enabled = false
        stop(.storageError)
    }

    public var hasBlockedClients: Bool { state.blockAnonymous == true || state.blocked?.isEmpty == false }

    public func restoreBasicAccess() {
        objectWillChange.send()
        state.blocked = nil
        state.blockAnonymous = nil
        persist()
    }

    func persist() {
        guard status != .storageError else { return }
        state.enabled = enabled
        storage.save(state) { [weak self] in self?.storageFailed() }
    }

    func record(_ channel: MCPChannel, _ action: AccessActivity.Operation, _ decision: AccessActivity.Decision,
                _ failure: AutomationFailure.Code? = nil, id: UUID = UUID(), since: TimeInterval? = nil) {
        let duration = since.map { max(0, Int((ProcessInfo.processInfo.systemUptime - $0) * 1000)) } ?? 0
        let entry = AccessActivity(id: id, time: .now, subject: channel.subject, action: action,
                                   decision: decision, outcome: failure?.rawValue ?? "OK", elapsedMS: duration)
        AppLogger.shared.info("[ToolAccess] subject=\(String(channel.subject.uuidString.prefix(8)), privacy: .public) action=\(action.rawValue, privacy: .public) outcome=\(entry.outcome, privacy: .public)")
        state.activity.append(entry)
        if state.activity.count > 1000 { state.activity.removeFirst(state.activity.count - 1000) }
        activity = Array(state.activity.suffix(5).reversed())
        persist()
        scheduleExpiry()
    }

    func prompt() {
        showingTools = true
        present()
        scheduleExpiry()
    }

    func scheduleExpiry() {
        guard !quitting else { return }
        let audit = state.activity.first?.time.addingTimeInterval(ToolAccessState.retention)
        let deadlines = [request?.expires, confirmation?.expires, audit].compactMap { $0 } + connections.map(\.deadline)
        let deadline = deadlines.min()
        guard nextExpiry != deadline else { return }
        expiry?.cancel()
        nextExpiry = deadline
        guard let first = deadline else { expiry = nil; return }
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, first.timeIntervalSinceNow))) } catch { return }
            guard self?.nextExpiry == first, !Task.isCancelled else { return }
            self?.nextExpiry = nil
            self?.expire()
        }
    }

    func expire(now: Date = .now) {
        if let request, request.expires <= now { reject(request.id, reason: .timeout) }
        if let confirmation, confirmation.expires <= now { refuse(confirmation.id, .timeout) }
        for link in connections where link.deadline <= now { disconnect(link.id, reason: .timeout) }
        if let first = state.activity.first, first.time.addingTimeInterval(ToolAccessState.retention) <= now {
            state.prune(now: now)
            activity = Array(state.activity.suffix(5).reversed())
            persist()
        }
        scheduleExpiry()
    }

    public func dismissPrompt() {
        if let request { reject(request.id) }
        if let confirmation { refuse(confirmation.id, .denied) }
    }
}
