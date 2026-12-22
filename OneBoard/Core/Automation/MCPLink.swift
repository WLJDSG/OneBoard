import Foundation

/// 所有授权与调用状态都绑定到这条流。客户端提供的 ID 只在当前流内有意义。
@MainActor final class MCPLink {
    let channel: MCPChannel
    let client: AccessClient
    let version: String
    let started = ProcessInfo.processInfo.systemUptime
    var ready = false
    var session: UUID?
    var grant: AccessGrant?
    var sessionApproved = Set<AccessTool>()
    var calls: [MCPIdentifier: MCPInvocation] = [:]

    init(_ channel: MCPChannel, version: String) {
        self.channel = channel
        client = AccessClient(channel)
        self.version = version
    }

    var structured: Bool { version >= "2025-06-18" }

}

extension ToolAccessController {
    func receive(_ channel: MCPChannel, _ message: MCPPacket?) {
        guard let message else { disconnect(channel.id, reason: .cancelled, revoked: false); return }
        guard channel.connected else { return }
        let id = message.id
        let link = links[channel.id]
        if let id, message.kind != .cancel, link?.calls[id] != nil {
            channel.error(id, -32600)
            return
        }
        switch message.kind {
        case .error:
            channel.error(id, message.code ?? -32600)
            record(channel, .unknown, .deny, message.code == -32601 ? .denied : .invalidInput)
        case .ping:
            if let id { channel.result(id, [:]) }
        case .ignore: break
        case .initialize:
            guard link == nil, let id, let version = message.version else { channel.error(id, -32600); return }
            guard links.count < 4, request == nil, confirmation == nil, preparing == nil else {
                record(channel, .pair, .deny, .busy)
                channel.close()
                return
            }
            let link = MCPLink(channel, version: version)
            links[channel.id] = link
            guard state.permits(link.client.subject, verified: link.client.verified) else {
                record(channel, .grant, .deny, .denied)
                disconnect(channel.id, reason: .denied)
                return
            }
            let instructions = "Use tools/list for current permissions. Manage additional access in OneBoard."
            channel.result(id, ["protocolVersion": version, "capabilities": ["tools": ["listChanged": true]],
                                "serverInfo": ["name": "OneBoard", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"],
                                "instructions": instructions])
            connectBasic(link)
        case .ready: link?.ready = true
        case .cancel:
            if let link, let id {
                if let call = link.calls[id] { cancel(call, on: link) }
            }
        case .list, .call:
            guard let link, link.ready, let id else { channel.error(id, -32002); return }
            if message.kind == .list {
                list(link, id: id, cursor: message.cursor)
            } else {
                invoke(link, id: id, message: message)
            }
        }
    }

    func list(_ link: MCPLink, id: MCPIdentifier, cursor: String?) {
        guard let session = link.session, let broker else {
            guard cursor == nil else { link.channel.error(id, -32602); return }
            link.channel.result(id, ["tools": []])
            return
        }
        do {
            let data = try broker.list(session, cursor: cursor)
            guard var page = try JSONSerialization.jsonObject(with: data) as? AutomationContract.Object else {
                throw AutomationFailure(.denied)
            }
            if !link.structured, let cards = page["tools"] as? [AutomationContract.Object] {
                page["tools"] = cards.map { card in card.filter { $0.key != "outputSchema" } }
            }
            link.channel.result(id, page)
        } catch { link.channel.error(id, -32602) }
    }

    public func revoke(_ id: UUID) {
        guard let client = links[id]?.client else { return }
        state.revoke(client.subject, verified: client.verified)
        revokeMatching { other in
            other.subject == client.subject || (!client.verified && !other.verified) || (client.entry != nil && other.entry == client.entry && other.profile == client.profile)
        }
    }

    func revokeMatching(_ matches: (AccessClient) -> Bool) {
        let ids = links.values.map(\.client).filter(matches).map(\.id)
        for id in ids { disconnect(id, reason: nil) }
    }

    public func disconnectAll() {
        for id in Array(links.keys) { disconnect(id, reason: nil) }
    }

    func disconnect(_ id: UUID, reason: AutomationFailure.Code?, revoked: Bool = true) {
        guard let link = links[id] else { return }
        link.channel.close()
        if request?.client.id == id { request = nil; selection?.cancel() }
        if confirmation?.client.id == id { confirmation = nil }
        clearSession(link)
        links[id] = nil
        let action: AccessActivity.Operation = revoked ? .revoke : .disconnect
        record(link.channel, action, revoked ? .revoke : .end, reason)
    }

    func clearSession(_ link: MCPLink) {
        if let session = link.session {
            link.session = nil
            broker?.disconnect(session)
        }
        for call in Array(link.calls.values) { finish(call, on: link, result: .failure(AutomationFailure(.denied))) }
        link.grant = nil
        link.sessionApproved.removeAll()
        connections.removeAll { $0.id == link.client.id }
    }
}
