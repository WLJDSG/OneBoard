import Foundation

extension ToolAccessPreview {
    struct InvalidExample: Error, CustomStringConvertible {
        let description: String
        init(_ text: String) { description = text }
    }

    /// 同一套动作驱动交互、截图与回归，不注入客户端身份或真实权限。
    static func example(_ scene: String, now: Date = .now) throws -> Self {
        var model = Self()
        if scene == "off" { return model }
        model.setEnabled(true, now: now)
        if scene == "waiting" { return model }
        let client: Client = scene == "unknown" ? .unknown : .planner
        model.invite(client, mismatch: scene == "mismatch", now: now)
        guard let request = model.request else { throw InvalidExample("缺少配对请求") }
        if ["pair", "mismatch"].contains(scene) { return model }
        model.match(request.id, now: now)
        model.update(request.id) {
            $0.tools = client.verified ? [.format, .read, .create] : [.format]
            $0.term = client.verified ? .minutes : .session
        }
        if ["grant", "unknown"].contains(scene) { return model }
        model.approve(request.id, now: now)
        guard let current = model.connections.first else { throw InvalidExample("未建立连接") }
        model.call(.format, on: current, now: now)
        switch scene {
        case "connected":
            model.invite(.unknown, now: now)
            guard let next = model.request else { throw InvalidExample("缺少第二个客户端") }
            model.match(next.id, now: now)
            model.update(next.id) { $0.tools = [.format] }
            model.approve(next.id, now: now)
        case "confirm": model.call(.create, on: current, item: .review, now: now)
        case "denied": model.call(.complete, on: current, now: now)
        case "system": model.notice = .reminders
        case "revoked": model.revoke(current, now: now)
        default: throw InvalidExample("未知场景 " + scene)
        }
        return model
    }

    static func checkExamples() throws {
        func expect(_ passed: Bool, _ reason: String) throws {
            if !passed { throw InvalidExample(reason) }
        }
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        var model = Self()
        model.invite(.planner, now: now)
        try expect(!model.enabled && !model.busy && model.connections.isEmpty, "默认关闭")
        model = try example("mismatch", now: now)
        guard let first = model.request else { throw InvalidExample("配对码不一致场景") }
        model.match(first.id, now: now)
        model.approve(first.id, now: now)
        try expect(model.request?.matched == false && model.connections.isEmpty, "配对码不一致")
        model.reject(first.id, now: now)
        model.invite(.planner, now: now)
        model.match(first.id, now: now)
        try expect(model.request?.matched == false, "重放旧配对请求")
        model.expire(now: now.addingTimeInterval(90))
        try expect(!model.busy && model.connections.isEmpty, "配对超时")

        model = try example("unknown", now: now)
        guard let unverified = model.request else { throw InvalidExample("未验证客户端") }
        for tool in Tool.allCases where tool != .format {
            model.update(unverified.id) { $0.tools = [tool] }
            model.approve(unverified.id, now: now)
            try expect(model.connections.isEmpty, "未验证客户端越权")
        }
        model.update(unverified.id) { $0.tools = [.format]; $0.term = .minutes }
        model.approve(unverified.id, now: now)
        try expect(model.connections.isEmpty, "未验证客户端持久授权")
        model.update(unverified.id) { $0.term = .session }
        model.approve(unverified.id, now: now)
        guard let unknown = model.connections.first else { throw InvalidExample("本次连接") }
        model.call(.read, on: unknown, now: now)
        try expect(model.notice == .denied(.unknown, .read), "未授权读取")
        model.call(.format, on: unknown, now: now)
        try expect(model.activity.first?.result == "已允许", "低风险调用")

        model = try example("connected", now: now)
        guard let planner = model.connections.first, let guest = model.connections.last,
              planner.client == .planner, guest.client == .unknown else { throw InvalidExample("双连接") }
        model.call(.read, on: planner, item: .review, now: now)
        try expect(model.notice == .denied(.planner, .read), "越过单条记录范围")
        model.call(.read, on: planner, now: now)
        try expect(model.activity.first?.result == "已允许" && model.notice == nil, "正确的记录")
        model.call(.create, on: planner, now: now)
        guard let old = model.confirmation else { throw InvalidExample("一次写入") }
        model.resolve(old.id, allow: false, now: now)
        model.call(.create, on: planner, item: .review, now: now)
        model.resolve(old.id, allow: true, now: now)
        guard let second = model.confirmation else { throw InvalidExample("对象变化必须重新确认") }
        try expect(second.item == .review && second.id != old.id, "确认单内容")
        model.resolve(second.id, allow: true, now: now)
        let log = model.activity.first?.id
        model.resolve(second.id, allow: true, now: now)
        try expect(model.activity.first?.id == log && model.activity.first?.result == "已允许一次", "一次有效")
        model.call(.create, on: planner, now: now)
        guard let pending = model.confirmation else { throw InvalidExample("撤销前待处理请求") }
        model.revoke(planner, now: now)
        model.resolve(pending.id, allow: true, now: now)
        model.call(.format, on: planner, now: now)
        try expect(!model.busy && model.connections.map(\.id) == [guest.id]
                   && model.activity.first?.action == "撤销访问", "单独撤销并阻止旧请求")
        model.call(.format, on: guest, now: now)
        try expect(model.activity.first?.result == "已允许", "另一个客户端不受影响")
        model.disconnectAll(now: now)
        try expect(model.enabled && model.connections.isEmpty, "断开全部保留总开关")
        model.invite(.planner, now: now)
        model.setEnabled(false, now: now)
        try expect(!model.enabled && !model.busy, "关闭时取消配对")

        model = try example("confirm", now: now)
        guard let call = model.confirmation else { throw InvalidExample("确认单超时") }
        model.resolve(call.id, allow: true, now: now.addingTimeInterval(60))
        try expect(!model.busy && model.activity.first?.result == "已超时", "超时后拒绝")
        model.edit(call.connection, now: now)
        guard let settings = model.request else { throw InvalidExample("管理权限") }
        model.update(settings.id) { $0.tools = [] }
        model.approve(settings.id, now: now)
        try expect(model.request != nil, "空授权")
        model.update(settings.id) { $0.tools = [.complete] }
        model.approve(settings.id, now: now)
        guard let edited = model.connections.first else { throw InvalidExample("权限更新") }
        model.call(.create, on: call.connection, now: now)
        try expect(!model.busy && edited.id != call.connection.id, "原授权失效")
        model.call(.complete, on: edited, now: now.addingTimeInterval(890))
        try expect(model.confirmation?.tool == .complete, "标记完成需确认")
        model.expire(now: now.addingTimeInterval(900))
        try expect(!model.busy && model.connections.isEmpty && model.activity.count <= 5, "期限优先于确认单")
        model = try example("confirm", now: now)
        model.setEnabled(false, now: now)
        try expect(!model.enabled && !model.busy && model.connections.isEmpty, "总开关取消未执行的写入")
    }
}
