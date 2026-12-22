import Foundation

/// 样板间内的两个模拟客户端。所有请求、授权和记录都随样板间退出而丢弃。
struct ToolAccessPreview {
    enum Section: String, CaseIterable { case system = "系统权限", tools = "AI 工具访问" }
    enum Client: String, CaseIterable, Identifiable {
        case planner = "计划助手", unknown = "未验证客户端"
        var id: Self { self }
        var verified: Bool { self == .planner }
        var purpose: String { verified ? "整理今天的待办" : "格式化一段 JSON" }
        var eligible: Set<Tool> { verified ? Set(Tool.allCases) : [.format] }
    }

    enum Tool: String, CaseIterable, Identifiable {
        case format = "格式化 JSON", plugins = "查看插件列表", read = "读取待办"
        case create = "新建待办", complete = "标记完成"
        var id: Self { self }
        var writes: Bool { self == .create || self == .complete }
        var detail: String {
            switch self {
            case .format: "处理客户端提供的文本"
            case .plugins: "返回可用插件的标识、版本和启用状态"
            case .read: "读取所选待办的标题和完成状态"
            case .create: "在本地清单中添加一项"
            case .complete: "更改所选待办的完成状态"
            }
        }
        var symbol: String {
            switch self {
            case .format: "curlybraces"
            case .plugins: "puzzlepiece.extension"
            case .read: "list.bullet"
            case .create: "plus.circle"
            case .complete: "checkmark.circle"
            }
        }
    }

    enum Item: String, CaseIterable { case outline = "整理周会提纲", review = "核对设计稿" }
    enum Term: String, CaseIterable { case session = "本次连接", minutes = "15 分钟" }
    struct Grant {
        var tools: Set<Tool> = []
        var item = Item.outline
        var term = Term.session
        var summary: String {
            Tool.allCases.filter(tools.contains).map(\.rawValue).joined(separator: "、")
        }
    }

    struct Connection: Identifiable {
        let id = UUID()
        let client: Client
        let grant: Grant
        let deadline: Date?
    }

    struct Request: Identifiable {
        let id = UUID()
        let client: Client
        let code: String
        let counterpart: String
        let expires: Date
        var matched = false
        var replacing: Connection?
        var grant = Grant()
        var codesMatch: Bool { code == counterpart }
        var canGrant: Bool {
            matched && codesMatch && !grant.tools.isEmpty && grant.tools.isSubset(of: client.eligible)
                && (client.verified || grant.term == .session)
        }
    }

    struct Confirmation: Identifiable {
        let id = UUID()
        let connection: Connection
        let tool: Tool
        let item: Item
        let expires: Date
    }

    struct Activity: Identifiable {
        let id = UUID()
        let time: Date
        let client: Client
        let action: String
        let result: String
    }

    enum Notice: Equatable {
        case message(String)
        case denied(Client, Tool)
        case reminders
    }

    private(set) var enabled = false
    private(set) var connections: [Connection] = []
    private(set) var activity: [Activity] = []
    private(set) var request: Request?
    private(set) var confirmation: Confirmation?
    var notice: Notice?
    var busy: Bool { request != nil || confirmation != nil }
    var nextExpiry: Date? {
        (connections.compactMap(\.deadline) + [request?.expires, confirmation?.expires].compactMap { $0 }).min()
    }

    mutating func setEnabled(_ value: Bool, now: Date = .now) {
        guard enabled != value else { return }
        if !value { disconnectAll(now: now) }
        enabled = value
        notice = nil
    }

    mutating func invite(_ client: Client, mismatch: Bool = false, now: Date = .now) {
        expire(now: now)
        guard enabled, !busy, !connections.contains(where: { $0.client == client }) else { return }
        let digits = String(Int.random(in: 100000...999999))
        let code = String(digits.prefix(3)) + " " + String(digits.suffix(3))
        let other = String(code.dropLast()) + (code.last == "9" ? "0" : "9")
        request = Request(client: client, code: code, counterpart: mismatch ? other : code,
                          expires: now.addingTimeInterval(90))
        notice = nil
    }

    mutating func match(_ id: UUID, now: Date = .now) {
        expire(now: now)
        guard request?.id == id, request?.codesMatch == true else { return }
        request?.matched = true
    }

    mutating func edit(_ connection: Connection, now: Date = .now) {
        expire(now: now)
        guard !busy, connections.contains(where: { $0.id == connection.id }) else { return }
        request = Request(client: connection.client, code: "", counterpart: "",
                          expires: now.addingTimeInterval(90), matched: true,
                          replacing: connection, grant: connection.grant)
        notice = nil
    }

    mutating func update(_ id: UUID, _ change: (inout Grant) -> Void) {
        guard var draft = request, draft.id == id, draft.matched else { return }
        change(&draft.grant)
        request = draft
    }

    mutating func approve(_ id: UUID, now: Date = .now) {
        expire(now: now)
        guard enabled, let draft = request, draft.id == id, draft.canGrant else { return }
        if let old = draft.replacing {
            guard connections.contains(where: { $0.id == old.id }) else { return }
            connections.removeAll { $0.id == old.id }
        }
        let end = draft.grant.term == .minutes ? (draft.replacing?.deadline ?? now.addingTimeInterval(900)) : nil
        let connection = Connection(client: draft.client, grant: draft.grant, deadline: end)
        connections.append(connection)
        request = nil
        notice = nil
        record(draft.client, draft.replacing == nil ? "连接" : "更改权限", "已授权", now)
    }

    mutating func reject(_ id: UUID, now: Date = .now) {
        guard let draft = request, draft.id == id else { return }
        request = nil
        guard draft.replacing == nil else { return }
        record(draft.client, draft.matched ? "授权" : "配对", "已拒绝", now)
        notice = .message("已拒绝「" + draft.client.rawValue + "」的请求")
    }

    mutating func call(_ tool: Tool, on connection: Connection, item: Item? = nil, now: Date = .now) {
        expire(now: now)
        guard enabled, !busy, connections.contains(where: { $0.id == connection.id }) else { return }
        let chosen = item ?? connection.grant.item
        guard connection.grant.tools.contains(tool), connection.client.eligible.contains(tool),
              (tool != .read && tool != .complete) || chosen == connection.grant.item else {
            notice = .denied(connection.client, tool)
            record(connection.client, tool.rawValue, "未授权", now)
            return
        }
        notice = nil
        if tool.writes {
            confirmation = Confirmation(connection: connection, tool: tool, item: chosen,
                                        expires: now.addingTimeInterval(60))
        } else {
            record(connection.client, tool.rawValue, "已允许", now)
        }
    }

    mutating func resolve(_ id: UUID, allow: Bool, now: Date = .now) {
        expire(now: now)
        guard enabled, let call = confirmation, call.id == id,
              connections.contains(where: { $0.id == call.connection.id }) else { return }
        confirmation = nil
        record(call.connection.client, call.tool.rawValue, allow ? "已允许一次" : "已拒绝", now)
    }

    mutating func revoke(_ connection: Connection, now: Date = .now) {
        guard connections.contains(where: { $0.id == connection.id }) else { return }
        if request?.replacing?.id == connection.id { request = nil }
        if confirmation?.connection.id == connection.id { confirmation = nil }
        connections.removeAll { $0.id == connection.id }
        record(connection.client, "撤销访问", "已断开", now)
        notice = .message("已撤销「" + connection.client.rawValue + "」的权限，重新连接需要配对")
    }

    mutating func disconnectAll(now: Date = .now) {
        request = nil
        confirmation = nil
        for connection in connections { record(connection.client, "断开全部", "已断开", now) }
        connections.removeAll()
        notice = .message("已断开全部客户端，仍可接收新的配对请求")
    }

    mutating func expire(now: Date = .now) {
        for connection in connections where connection.deadline.map({ $0 <= now }) == true {
            revoke(connection, now: now)
            notice = .message("「" + connection.client.rawValue + "」的授权已到期，请重新配对")
        }
        if let draft = request, draft.expires <= now {
            request = nil
            record(draft.client, draft.matched ? "授权" : "配对", "已超时", now)
            notice = .message(draft.replacing == nil ? "配对超时，请重新发起请求" : "更改超时，原权限仍然有效")
        }
        if let call = confirmation, call.expires <= now {
            confirmation = nil
            record(call.connection.client, call.tool.rawValue, "已超时", now)
            notice = .message("确认超时，本次操作已取消")
        }
    }

    private mutating func record(_ client: Client, _ action: String, _ result: String, _ time: Date) {
        activity.insert(Activity(time: time, client: client, action: action, result: result), at: 0)
        activity = Array(activity.prefix(5))
    }
}
