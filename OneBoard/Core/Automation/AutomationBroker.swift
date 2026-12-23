import Foundation

/// 进程内业务路由。没有默认会话、客户端入口或自动启动插件的路径。
@MainActor
final class AutomationBroker {
    typealias Reply = @MainActor (Result<Data, AutomationFailure>) -> Void

    @MainActor private final class Job {
        let id = UUID()
        let session: AutomationSession
        let generation: UUID
        let tool: AutomationTool
        let arguments: Data
        let deadline: TimeInterval
        let lease: AutomationLease
        let reply: Reply
        var task: Task<Void, Never>?
        var timeout: Task<Void, Never>?
        weak var runtime: NativeBundlePluginRuntime?
        var running = false

        init(session: AutomationSession, tool: AutomationTool, arguments: Data, reply: @escaping Reply) {
            self.session = session
            self.generation = session.generation
            self.tool = tool
            self.arguments = arguments
            self.reply = reply
            let limit = Double(tool.descriptor.timeoutMs) / 1000
            deadline = min(ProcessInfo.processInfo.systemUptime + limit, session.grant.expiresAt)
            lease = AutomationLease(deadline: deadline, connected: session.grant.connected)
        }

        deinit {
            lease.revoke()
            task?.cancel()
            timeout?.cancel()
        }
    }

    private let store: InstalledPluginStore
    private let contract: AutomationContract
    private let resources: ResourceManager
    private let memoryHook = "automation." + UUID().uuidString
    private var sessions: [UUID: AutomationSession] = [:]
    private var order: [UUID] = []
    private var jobs: [UUID: Job] = [:]
    private var draining = false

    var connectionCount: Int { sessions.count }
    var pendingCount: Int { sessions.values.reduce(0) { $0 + $1.queue.pendingCount } }
    var activeCount: Int { sessions.values.reduce(0) { $0 + $1.active } }

    init(store: InstalledPluginStore, contract: AutomationContract, resources: ResourceManager = .shared) throws {
        guard store.automationBroker == nil, !store.isSafeMode else { throw AutomationFailure(.denied) }
        self.store = store
        self.contract = contract
        self.resources = resources
        store.automationBroker = self
        resources.memory.registerEvictionHook(id: memoryHook) { [weak self] level in
            guard level == .critical else { return }
            Task { @MainActor [weak self] in self?.discardPending() }
        }
    }

    deinit { resources.memory.unregisterEvictionHook(id: memoryHook) }

    func connect(grant: AutomationGrant, approve: @escaping @MainActor (AutomationApproval) -> Bool = { _ in false },
                 changed: @escaping @MainActor () -> Void = {}) throws -> UUID {
        guard !draining, sessions.count < 4, resources.memory.pressureLevel != .critical else { throw AutomationFailure(.busy) }
        let remaining = grant.expiresAt - ProcessInfo.processInfo.systemUptime
        guard !store.isSafeMode, remaining.isFinite, remaining > 0 else { throw AutomationFailure(.denied) }
        var bindings: [String: UUID] = [:]
        for tool in contract.tools where grant.providers.contains(tool.descriptor.providerId) {
            let provider = tool.descriptor.providerId
            if let route = signedRoute(tool) { bindings[provider] = route.session }
        }
        let session = AutomationSession(grant: grant, bindings: bindings, approve: approve, changed: changed)
        let id = session.id
        sessions[id] = session
        order.append(id)
        session.expiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            self?.disconnect(id)
        }
        return id
    }

    private func signedRoute(_ tool: AutomationTool) -> (runtime: NativeBundlePluginRuntime, session: UUID)? {
        let provider = tool.descriptor.providerId
        guard provider != "host", let route = store.automationProvider(provider) else { return nil }
        let known = Set(contract.tools.filter { $0.descriptor.providerId == provider }.map { $0.descriptor.actionId })
        guard tool.accepts(route.runtime.manifest, known: known) else { return nil }
        return route
    }

    func available(_ tool: AutomationTool) -> Bool {
        guard !store.isSafeMode else { return false }
        if tool.descriptor.providerId == "host" {
            if let required = tool.descriptor.requiredPlugin {
                return store.canRunFeature(required)
            }
            return true
        }
        return signedRoute(tool) != nil
    }

    func binding(_ connection: UUID, tool: AutomationTool) -> UUID? {
        guard let session = sessions[connection], allowed(tool, for: session) else { return nil }
        if tool.descriptor.providerId == "host" { return session.generation }
        return session.bindings[tool.descriptor.providerId]
    }

    private func allowed(_ tool: AutomationTool, for session: AutomationSession) -> Bool {
        let d = tool.descriptor
        guard !store.isSafeMode, sessions[session.id] === session,
              session.grant.expiresAt > ProcessInfo.processInfo.systemUptime,
              session.grant.connected(), session.grant.actions?.contains(d.actionId) != false,
              session.grant.scopes.contains(d.scope) else { return false }
        if d.providerId == "host" {
            if let required = d.requiredPlugin {
                return store.canRunFeature(required)
            }
            return true
        }
        guard let bound = session.bindings[d.providerId] else { return false }
        return signedRoute(tool)?.session == bound
    }

    func list(_ connection: UUID, cursor: String? = nil, limit: Int = 20) throws -> Data {
        guard let session = sessions[connection], session.grant.expiresAt > ProcessInfo.processInfo.systemUptime else {
            throw AutomationFailure(.denied)
        }
        let cards = try contract.tools.filter { allowed($0, for: session) }.map { tool in
            guard let card = try JSONSerialization.jsonObject(with: tool.card) as? AutomationContract.Object else {
                throw AutomationFailure(.denied)
            }
            return card
        }
        return try session.page(cards, key: "tools", cursor: cursor, limit: limit)
    }

    private func pluginList(_ request: AutomationContract.Prepared, session: AutomationSession) throws -> String {
        struct Page: Decodable {
            struct Arguments: Decodable { let cursor: String?; let limit: Int }
            let arguments: Arguments
        }
        let args = try JSONDecoder().decode(Page.self, from: Data(request.request.utf8)).arguments
        let items: [AutomationContract.Object] = store.installedPlugins.filter {
            session.grant.providers.contains($0.id) && !$0.isDeveloperLink
        }.sorted { $0.id < $1.id }.map {
            ["id": $0.id, "version": $0.manifest.version,
             "enabled": !store.pendingRestartPluginIDs.contains($0.id) && store.canRunFeature($0.id)]
        }
        let page = try session.page(items, key: "plugins", cursor: args.cursor, limit: args.limit)
        return #"{"result":\#(String(decoding: page, as: UTF8.self))}"#
    }

    @discardableResult
    func submit(_ connection: UUID, name: String, arguments: Data, reply: @escaping Reply) throws -> UUID {
        guard let session = sessions[connection], let tool = contract.tools.first(where: { $0.descriptor.name == name }),
              allowed(tool, for: session) else { throw AutomationFailure(.denied) }
        guard arguments.count <= contract.frameLimit else { throw AutomationFailure(.invalidInput) }
        guard resources.memory.pressureLevel != .critical else { throw AutomationFailure(.busy) }
        let job = Job(session: session, tool: tool, arguments: arguments, reply: reply)
        guard session.queue.tryEnqueue(taskId: job.id.uuidString) else { throw AutomationFailure(.busy) }
        jobs[job.id] = job
        let delay = max(0, job.deadline - ProcessInfo.processInfo.systemUptime)
        job.timeout = Task { @MainActor [weak self, weak job] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            if let job { self?.abort(job, .timeout) }
        }
        pump()
        return job.id
    }

    private func pump() {
        guard !draining, resources.memory.pressureLevel != .critical else { return }
        while activeCount < resources.cpu.maxBackgroundConcurrency,
              let next = order.firstIndex(where: { id in
                  guard let session = sessions[id] else { return false }
                  return session.active < 2 && session.queue.pendingCount > 0
              }) {
            let id = order.remove(at: next)
            order.append(id)
            guard let session = sessions[id], let key = session.queue.dequeue(),
                  let jobID = UUID(uuidString: key), let job = jobs[jobID] else { continue }
            session.active += 1
            job.running = true
            job.task = Task { @MainActor [weak self, weak job] in
                guard let self, let job else { return }
                await self.execute(job)
            }
        }
    }

    private func recheck(_ job: Job) throws {
        guard jobs[job.id] === job, !Task.isCancelled else { throw AutomationFailure(.cancelled) }
        guard ProcessInfo.processInfo.systemUptime < job.deadline else { throw AutomationFailure(.timeout) }
        guard allowed(job.tool, for: job.session) else { throw AutomationFailure(.pluginDisabled) }
        if job.tool.descriptor.providerId == "host", job.generation != job.session.generation {
            throw AutomationFailure(.pluginDisabled)
        }
    }

    private func execute(_ job: Job) async {
        do {
            try recheck(job)
            let session = job.session, grant = session.grant, d = job.tool.descriptor
            let input = try await contract.prepare(job.tool, arguments: job.arguments, subject: grant.subject, domain: grant.domain)
            try recheck(job)
            if d.providerId == "host" {
                if d.write {
                    let approval = AutomationApproval(connection: session.id, request: job.id, subject: grant.subject,
                                                      domain: grant.domain, runtime: job.generation, action: d.actionId,
                                                      digest: input.digest)
                    guard session.approve(approval) else { throw AutomationFailure(.denied) }
                    try recheck(job)
                    job.lease.authorizeWrite()
                }
                let lease = job.lease
                let result: String
                if d.actionId == "plugin.list" {
                    result = try pluginList(input, session: session)
                } else {
                    result = try await HostCapabilityRouter.execute(
                        tool: job.tool,
                        prepared: input,
                        store: store,
                        items: ToolAccessController.shared.items,
                        itemsFiltered: ToolAccessController.shared.itemsFiltered,
                        subject: grant.subject,
                        domain: grant.domain,
                        beginCommit: { lease.beginCommit() },
                        sessionScopes: Array(grant.scopes).sorted(),
                        sessionExpiresIn: max(0, min(86_400, Int(grant.expiresAt - ProcessInfo.processInfo.systemUptime)))
                    )
                }
                await accept(result, for: job)
                return
            }
            guard let route = signedRoute(job.tool) else { throw AutomationFailure(.pluginDisabled) }
            if d.write {
                let approval = AutomationApproval(connection: session.id, request: job.id, subject: grant.subject,
                                                  domain: grant.domain, runtime: route.session, action: d.actionId,
                                                  digest: input.digest)
                guard session.approve(approval) else { throw AutomationFailure(.denied) }
                try recheck(job)
                job.lease.authorizeWrite()
            }
            job.runtime = route.runtime
            let lease = job.lease
            let started = route.runtime.performAutomation(job.id.uuidString, requestJSON: input.request,
                                                           beginCommit: { lease.beginCommit() }) { [weak self, weak job] response in
                guard lease.acceptReply() else { return }
                Task { @MainActor [weak self, weak job] in
                    guard let self, let job else { return }
                    await self.accept(response, for: job)
                }
            }
            if !started { throw AutomationFailure(.pluginDisabled) }
        } catch {
            abort(job, (error as? AutomationFailure)?.code ?? .denied)
        }
    }

    private func accept(_ response: String, for job: Job) async {
        do {
            try recheck(job)
            let data = try await contract.validate(response, for: job.tool)
            try recheck(job)
            // 插件可以在事务前拒绝请求。成功的写响应必须有本次提交许可。
            guard !job.tool.descriptor.write || job.lease.didBeginCommit else { throw AutomationFailure(.denied) }
            finish(job, .success(data))
        } catch {
            let failure = (error as? AutomationFailure) ?? AutomationFailure(.denied)
            finish(job, .failure(job.lease.revoke() ? AutomationFailure(.outcomeUnknown) : failure))
        }
    }

    private func finish(_ job: Job, _ result: Result<Data, AutomationFailure>) {
        guard jobs.removeValue(forKey: job.id) != nil else { return }
        job.lease.revoke()
        job.timeout?.cancel()
        job.task?.cancel()
        if job.running { job.session.active -= 1 }
        else { job.session.queue.remove(taskId: job.id.uuidString) }
        job.reply(result)
        pump()
    }

    private func abort(_ job: Job, _ code: AutomationFailure.Code) {
        guard jobs[job.id] === job else { return }
        let crossedBoundary = job.lease.revoke()
        job.runtime?.cancelAutomation(job.id.uuidString)
        finish(job, .failure(AutomationFailure(crossedBoundary ? .outcomeUnknown : code)))
    }

    func cancel(_ request: UUID, connection: UUID) {
        guard let job = jobs[request], job.session.id == connection else { return }
        abort(job, .cancelled)
    }

    private func discardPending() {
        for job in jobs.values.filter({ !$0.running }) { abort(job, .busy) }
        pump()
    }

    func providerDidChange(_ id: String) {
        let affected = sessions.values.filter { $0.grant.providers.contains(id) }
        guard !affected.isEmpty else { return }
        let previous = jobs.values.filter {
            $0.tool.descriptor.providerId == id ||
            ($0.tool.descriptor.providerId == "host" && $0.session.grant.providers.contains(id))
        }
        // 先统一封住提交边界，再向各调用方回调，避免慢回调留下可提交的请求。
        for job in previous { job.lease.revoke() }
        for session in affected { session.invalidate(id) }
        for job in previous { abort(job, .pluginDisabled) }
    }

    func disconnect(_ id: UUID) {
        guard let session = sessions.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        session.close()
        let outstanding = jobs.values.filter { $0.session === session }
        for job in outstanding { job.lease.revoke() }
        for job in outstanding { abort(job, .denied) }
    }

    func disconnectAll() {
        draining = true
        for id in Array(sessions.keys) { disconnect(id) }
        draining = false
    }
}
