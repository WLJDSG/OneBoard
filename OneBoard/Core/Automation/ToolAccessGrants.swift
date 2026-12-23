import Foundation

extension ToolAccessController {
    private func eligible(_ link: MCPLink) -> Set<AccessTool> {
        guard let broker, let contract else { return [] }
        return Set(contract.tools.compactMap { tool in
            guard broker.available(tool), let kind = AccessTool(rawValue: tool.descriptor.actionId) else { return nil }
            return kind
        })
    }

    func connectBasic(_ link: MCPLink) {
        let available = eligible(link)
        let local = link.client.verified && available.contains(.create) && reminders() == .local
        let initial = state.initialGrant(for: link.client.subject, verified: link.client.verified,
                                         eligible: available, local: local)
        apply(AccessRequest(client: link.client, expires: .now.addingTimeInterval(90),
                            editing: false, eligible: available, grant: initial), to: link)
    }

    public func manage(_ id: UUID) {
        guard let link = links[id], request == nil, confirmation == nil, preparing == nil else { return }
        request = AccessRequest(client: link.client, expires: .now.addingTimeInterval(90),
                                editing: true, eligible: eligible(link), grant: link.grant ?? AccessGrant())
        notice = nil
        loadItems(link)
        prompt()
    }

    private func loadItems(_ link: MCPLink) {
        guard link.client.verified, let draft = request,
              !draft.eligible.isDisjoint(with: [.read, .complete]) else { return }
        selection?.cancel()
        let subject = link.client.subject
        let domain = state.domain
        selection = Task { [weak self, items] in
            let records = try? await items(subject, domain, nil)
            guard !Task.isCancelled, self?.request?.id == draft.id else { return }
            self?.request?.items = Array((records ?? []).prefix(50))
        }
    }

    public func update(_ id: UUID, _ change: (inout AccessGrant) -> Void) {
        guard var draft = request, draft.id == id else { return }
        change(&draft.grant)
        if draft.grant.minutes || !draft.grant.tools.contains(.create) { draft.grant.rememberCreation = false }
        if !draft.grant.needsItem { draft.grant.item = nil }
        request = draft
    }

    public func reject(_ id: UUID) { reject(id, reason: .denied) }

    func reject(_ id: UUID, reason: AutomationFailure.Code) {
        guard let draft = request, draft.id == id, let link = links[draft.client.id] else { return }
        selection?.cancel()
        request = nil
        record(link.channel, .grant, .deny, reason)
    }

    public func grant(_ id: UUID) {
        guard let draft = request, draft.id == id, draft.canGrant, draft.expires > .now,
              let link = links[draft.client.id], link.channel.connected else { expire(); return }
        apply(draft, to: link)
    }

    private func apply(_ draft: AccessRequest, to link: MCPLink) {
        guard let broker, let contract, status == .listening else { expire(); return }
        guard draft.grant.tools.isSubset(of: eligible(link)) else {
            reject(draft.id)
            notice = L10n.tr("插件状态已改变，请重新连接。")
            return
        }
        if !draft.grant.tools.isDisjoint(with: [.create, .complete]), reminders() == .missingPermission {
            notice = L10n.tr("已开启提醒事项同步，请先在系统权限中允许访问提醒事项。")
            return
        }
        let actions = Set(draft.grant.tools.map(\.rawValue))
        let descriptors = contract.tools.map(\.descriptor).filter { actions.contains($0.actionId) }
        var providers = Set(descriptors.map(\.providerId))
        if draft.grant.tools.contains(.plugins) {
            providers.formUnion(store.installedPlugins.filter { !$0.isDeveloperLink }.map(\.id))
        }
        // 本次连接另设 24 小时硬上限。锁屏、切换用户或断开更早失效。
        let now = ProcessInfo.processInfo.systemUptime
        var duration = 86_400 - (now - link.started)
        if draft.grant.minutes {
            let previous = connections.first { $0.id == link.client.id && $0.grant.minutes }
            duration = min(duration, 900, previous?.deadline.timeIntervalSinceNow ?? 900)
        }
        guard duration > 0 else { disconnect(link.client.id, reason: .timeout); return }
        let channel = link.channel
        let grant = AutomationGrant(subject: draft.client.subject, domain: state.domain, providers: providers,
                                    scopes: Set(descriptors.map(\.scope)), expiresAt: now + duration,
                                    actions: actions, connected: { [weak channel] in channel?.connected == true })
        selection?.cancel()
        request = nil
        clearSession(link)
        do {
            let clientID = link.client.id
            link.session = try broker.connect(grant: grant, approve: { [weak self] check in
                guard let self, let pending = self.approval.removeValue(forKey: check.request) else { return false }
                guard pending.approval == check && pending.expires > .now else { return false }
                if let expectedReminders = pending.reminders {
                    return expectedReminders == self.reminders()
                }
                return true
            }, changed: { [weak self] in
                self?.disconnect(clientID, reason: .pluginDisabled)
                self?.notice = L10n.tr("插件状态已改变，请重新连接。")
            })
            if draft.editing && draft.client.verified {
                state.remember(draft.client.subject, allowed: draft.grant.rememberCreation &&
                               draft.grant.tools.contains(.create) && !draft.grant.minutes)
                revokeMatching { $0.subject == draft.client.subject && $0.id != clientID }
            }
            link.grant = draft.grant
            link.sessionApproved.formIntersection(draft.grant.tools)
            let connection = AccessConnection(client: draft.client, grant: draft.grant,
                                              deadline: Date().addingTimeInterval(duration))
            connections.append(connection)
            notice = nil
            record(channel, .grant, .allow)
            if link.ready {
                channel.changed()
            }
        } catch {
            record(channel, .grant, .deny, .busy)
            disconnect(link.client.id, reason: .busy)
            notice = L10n.tr("暂时无法授权，请稍后重新连接。")
        }
    }
}
