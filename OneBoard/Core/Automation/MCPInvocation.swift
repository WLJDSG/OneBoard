import Foundation

@MainActor final class MCPInvocation {
    let id = UUID()
    let rpc: MCPIdentifier
    let started = ProcessInfo.processInfo.systemUptime
    let session: UUID
    let tool: AutomationTool
    let kind: AccessTool
    let arguments: Data
    var job: UUID?
    var preview: Task<Void, Never>?
    var digest: String?
    var binding: UUID?
    var cancelled = false
    var authorized = false

    init(rpc: MCPIdentifier, session: UUID, tool: AutomationTool, kind: AccessTool, arguments: Data) {
        self.rpc = rpc
        self.session = session
        self.tool = tool
        self.kind = kind
        self.arguments = arguments
    }

    var action: AccessActivity.Operation { AccessActivity.Operation(rawValue: kind.rawValue) ?? .unknown }
}

extension ToolAccessController {
    func invoke(_ link: MCPLink, id: MCPIdentifier, message: MCPPacket) {
        let channel = link.channel
        let tool = contract?.tools.first { $0.descriptor.name == message.name }
        let kind = tool.flatMap { AccessTool(rawValue: $0.descriptor.actionId) }
        guard let tool, let kind, let session = link.session, link.grant?.tools.contains(kind) == true else {
            let action = kind.flatMap { AccessActivity.Operation(rawValue: $0.rawValue) } ?? .unknown
            record(channel, action, .deny, .denied)
            channel.error(id, -32602)
            return
        }
        let call = MCPInvocation(rpc: id, session: session, tool: tool, kind: kind, arguments: message.arguments)
        link.calls[id] = call
        guard link.calls.count <= 10, ResourceManager.shared.memory.pressureLevel != .critical else {
            finish(call, on: link, result: .failure(AutomationFailure(.busy)))
            return
        }
        if kind == .read || kind == .complete {
            if let scope = link.grant?.item {
                guard let values = try? JSONSerialization.jsonObject(with: call.arguments) as? AutomationContract.Object,
                      values["id"] as? String == scope.id else {
                    finish(call, on: link, result: .failure(AutomationFailure(.denied)))
                    return
                }
            }
        }
        if tool.descriptor.risk == "safe" && !tool.descriptor.write {
            submit(call, on: link)
        } else {
            preview(call, on: link)
        }
    }

    private func submit(_ call: MCPInvocation, on link: MCPLink, approved: AccessConfirmation? = nil) {
        guard let broker, link.session == call.session, link.channel.connected, link.calls[call.rpc] === call else {
            finish(call, on: link, result: .failure(AutomationFailure(.denied)))
            return
        }
        do {
            let job = try broker.submit(call.session, name: call.tool.descriptor.name, arguments: call.arguments) {
                [weak self, weak link, weak call] result in
                guard let self, let link, let call else { return }
                self.finish(call, on: link, result: result)
            }
            call.job = job
            call.authorized = true
            if let approved, let digest = call.digest, let runtime = call.binding {
                let check = AutomationApproval(connection: call.session, request: job, subject: link.client.subject,
                                               domain: state.domain, runtime: runtime, action: call.kind.rawValue, digest: digest)
                let expectedReminders: ReminderStatus? = (call.kind == .create || call.kind == .complete || call.kind == .todoUpdate)
                    ? (approved.sync ? .synced : .local) : nil
                approval[job] = PendingApproval(approval: check, reminders: expectedReminders, expires: approved.expires)
            }
        } catch {
            finish(call, on: link, result: .failure((error as? AutomationFailure) ?? AutomationFailure(.denied)))
        }
    }

    private func preview(_ call: MCPInvocation, on link: MCPLink) {
        guard let contract, let runtime = broker?.binding(call.session, tool: call.tool) else {
            finish(call, on: link, result: .failure(AutomationFailure(.pluginDisabled)))
            return
        }
        guard request == nil, confirmation == nil, preparing == nil else {
            finish(call, on: link, result: .failure(AutomationFailure(.busy)))
            return
        }
        preparing = call.id
        call.binding = runtime
        call.preview = Task { [weak self, weak link, weak call] in
            guard let self, let link, let call else { return }
            do {
                let input = try await contract.prepare(call.tool, arguments: call.arguments,
                                                       subject: link.client.subject, domain: self.state.domain)
                struct Payload: Decodable {
                    struct Fields: Decodable {
                        let text, id: String?
                        let expectedRevision: Int?
                        let completed: Bool?
                    }
                    let arguments: Fields
                }
                let args = try JSONDecoder().decode(Payload.self, from: Data(input.request.utf8)).arguments
                let title: String
                var details: [AccessConfirmationField] = []
                let sync: ReminderStatus
                let canRemember: Bool
                let autoApproved: Bool
                if call.kind == .create, let text = args.text {
                    sync = self.reminders()
                    guard sync != .missingPermission else {
                        self.notice = L10n.tr("已开启提醒事项同步，请先在系统权限中允许访问提醒事项。")
                        throw AutomationFailure(.permissionRequired)
                    }
                    title = text
                    canRemember = sync == .local
                    autoApproved = sync == .local && (
                        link.sessionApproved.contains(.create) || (
                            link.client.verified && link.grant?.rememberCreation == true &&
                            self.state.creators?.contains(link.client.subject) == true
                        )
                    )
                } else if call.kind == .read, let id = args.id {
                    guard let current = try await self.items(link.client.subject, self.state.domain, id).first,
                          current.id == id,
                          link.grant?.item == nil || current.id == link.grant?.item?.id
                    else { throw AutomationFailure(.denied) }
                    title = current.title
                    sync = .local
                    canRemember = true
                    autoApproved = link.sessionApproved.contains(.read)
                } else if call.kind == .complete, let id = args.id {
                    guard let current = try await self.items(link.client.subject, self.state.domain, id).first,
                          current.id == id
                    else { throw AutomationFailure(.denied) }
                    if let pinned = link.grant?.item {
                        guard current.id == pinned.id, current.revision == pinned.revision
                        else { throw AutomationFailure(.conflict) }
                    }
                    guard current.revision == args.expectedRevision else { throw AutomationFailure(.conflict) }
                    sync = self.reminders()
                    guard sync != .missingPermission else {
                        self.notice = L10n.tr("已开启提醒事项同步，请先在系统权限中允许访问提醒事项。")
                        throw AutomationFailure(.permissionRequired)
                    }
                    title = current.title
                    canRemember = false
                    autoApproved = false
                } else if call.kind == .todoUpdate {
                    title = Self.previewSummary(for: call.tool, arguments: call.arguments)
                    details = Self.previewFields(for: call.tool, arguments: call.arguments)
                    let r = self.reminders()
                    guard r != .missingPermission else {
                        self.notice = L10n.tr("已开启提醒事项同步，请先在系统权限中允许访问提醒事项。")
                        throw AutomationFailure(.permissionRequired)
                    }
                    sync = r
                    canRemember = false
                    autoApproved = false
                } else if call.kind == .weatherForecast {
                    struct WeatherCheck: Decodable { let allowLocation: Bool? }
                    let w = (try? JSONDecoder().decode(WeatherCheck.self, from: call.arguments))
                    title = Self.previewSummary(for: call.tool, arguments: call.arguments)
                    details = Self.previewFields(for: call.tool, arguments: call.arguments)
                    sync = .local
                    if w?.allowLocation == true {
                        canRemember = false
                        autoApproved = false
                    } else {
                        canRemember = true
                        autoApproved = link.sessionApproved.contains(.weatherForecast)
                    }
                } else if call.tool.descriptor.risk == "confirm" {
                    title = Self.previewSummary(for: call.tool, arguments: call.arguments)
                    details = Self.previewFields(for: call.tool, arguments: call.arguments)
                    sync = .local
                    canRemember = true
                    autoApproved = link.sessionApproved.contains(call.kind)
                } else if call.tool.descriptor.risk == "high" {
                    title = Self.previewSummary(for: call.tool, arguments: call.arguments)
                    details = Self.previewFields(for: call.tool, arguments: call.arguments)
                    sync = .local
                    canRemember = false
                    autoApproved = false
                } else { throw AutomationFailure(.invalidInput) }
                try Task.checkCancellation()
                guard link.calls[call.rpc] === call, self.preparing == call.id, self.request == nil,
                      self.confirmation == nil, self.broker?.binding(call.session, tool: call.tool) == runtime,
                      link.channel.connected else { throw AutomationFailure(.denied) }
                call.digest = input.digest
                self.preparing = nil
                self.confirmation = AccessConfirmation(id: call.id, client: link.client, tool: call.kind, title: title,
                                                       details: details, completed: args.completed, sync: sync == .synced,
                                                       canRemember: canRemember,
                                                       expires: Date().addingTimeInterval(60))
                if autoApproved {
                    self.resolve(call.id, allow: true)
                } else { self.prompt() }
            } catch {
                self.finish(call, on: link, result: .failure((error as? AutomationFailure) ?? AutomationFailure(.denied)))
            }
        }
    }

    static func previewSummary(for tool: AutomationTool, arguments: Data) -> String {
        let fields = previewFields(for: tool, arguments: arguments)
        guard !fields.isEmpty else {
            return tool.descriptor.actionId
        }
        return fields.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
    }

    static func previewFields(for tool: AutomationTool, arguments: Data) -> [AccessConfirmationField] {
        guard let obj = try? JSONSerialization.jsonObject(with: arguments) as? [String: Any], !obj.isEmpty else {
            return []
        }
        var fields: [AccessConfirmationField] = []
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for key in obj.keys.sorted() {
            let value = obj[key] as Any
            let label = localizedPreviewLabel(for: key)
            let isPathKey = (key == "paths" || key == "path" || key == "sourcePath")
            if key == "paths", let array = value as? [Any] {
                let strings = array.compactMap { $0 as? String }
                if strings.count == array.count, !strings.isEmpty {
                    let displayLimit = 5
                    for (idx, raw) in strings.prefix(displayLimit).enumerated() {
                        fields.append(AccessConfirmationField(
                            id: "\(key).\(idx)",
                            label: idx == 0 ? label : "",
                            value: abbreviateHomePath(raw, home: home),
                            isPath: true
                        ))
                    }
                    if strings.count > displayLimit {
                        fields.append(AccessConfirmationField(
                            id: "\(key).more",
                            label: "",
                            value: L10n.format("… 共 %@ 项", String(strings.count)),
                            isPath: false
                        ))
                    }
                    continue
                }
            }
            let formatted = formatPreviewValue(value, home: home, isPath: isPathKey)
            fields.append(AccessConfirmationField(
                id: key,
                label: label,
                value: formatted,
                isPath: isPathKey && (value is String)
            ))
        }
        return fields
    }

    private static func localizedPreviewLabel(for key: String) -> String {
        switch key {
        case "paths": return L10n.tr("文件")
        case "path", "sourcePath": return L10n.tr("路径")
        case "target": return L10n.tr("目标")
        case "mode": return L10n.tr("模式")
        case "query": return L10n.tr("关键词")
        case "text": return L10n.tr("内容")
        case "op": return L10n.tr("操作")
        case "id": return L10n.tr("编号")
        case "themeID": return L10n.tr("主题")
        case "name": return L10n.tr("名称")
        case "limit": return L10n.tr("上限")
        case "stageRefs": return L10n.tr("暂存项")
        default: return key
        }
    }

    private static func abbreviateHomePath(_ raw: String, home: String) -> String {
        if !home.isEmpty && raw.hasPrefix(home + "/") {
            return "~/" + raw.dropFirst(home.count + 1)
        }
        return raw
    }

    private static func truncatePreviewText(_ text: String, maxLength: Int = 240) -> String {
        if text.count <= maxLength { return text }
        return String(text.prefix(maxLength)) + "…"
    }

    private static func formatPreviewValue(_ value: Any, home: String, isPath: Bool) -> String {
        if value is NSNull { return "—" }
        if let str = value as? String {
            let normalized = isPath ? abbreviateHomePath(str, home: home) : str
            return truncatePreviewText(normalized)
        }
        if let num = value as? NSNumber {
            if CFGetTypeID(num as CFTypeRef) == CFBooleanGetTypeID() {
                return num.boolValue ? L10n.tr("是") : L10n.tr("否")
            }
            return num.stringValue
        }
        if let array = value as? [Any] {
            if array.isEmpty { return "[]" }
            let displayLimit = 5
            let items = array.prefix(displayLimit).map { formatPreviewValue($0, home: home, isPath: isPath) }
            if array.count > displayLimit {
                return (items + [L10n.format("… 共 %@ 项", String(array.count))]).joined(separator: "\n")
            }
            return items.joined(separator: "\n")
        }
        if let dict = value as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes]) {
            return truncatePreviewText(String(decoding: data, as: UTF8.self))
        }
        return truncatePreviewText(String(describing: value))
    }

    public func resolve(_ id: UUID, allow: Bool, rememberSession: Bool = false) {
        guard allow else { refuse(id, .denied); return }
        guard let prompt = confirmation, prompt.id == id, let link = links[prompt.client.id],
              let call = link.calls.values.first(where: { $0.id == id }) else { return }
        guard prompt.expires > .now,
              call.digest != nil, call.binding != nil, broker?.binding(call.session, tool: call.tool) == call.binding else {
            refuse(id, prompt.expires <= .now ? .timeout : .denied)
            return
        }
        if rememberSession && prompt.canRemember {
            link.sessionApproved.insert(prompt.tool)
        }
        if !call.tool.descriptor.write {
            confirmation = nil
            submit(call, on: link, approved: nil)
            scheduleExpiry()
            return
        }
        if call.kind == .create || call.kind == .complete || call.kind == .todoUpdate {
            let sync = reminders()
            guard sync != .missingPermission, prompt.sync == (sync == .synced) else {
                refuse(id, .denied)
                return
            }
        }
        confirmation = nil
        submit(call, on: link, approved: prompt)
        scheduleExpiry()
    }

    func refuse(_ id: UUID, _ reason: AutomationFailure.Code) {
        guard let prompt = confirmation, prompt.id == id, let link = links[prompt.client.id],
              let call = link.calls.values.first(where: { $0.id == id }) else { return }
        finish(call, on: link, result: .failure(AutomationFailure(reason)))
    }

    func cancel(_ call: MCPInvocation, on link: MCPLink) {
        call.cancelled = true
        if let job = call.job { broker?.cancel(job, connection: call.session) }
        else { finish(call, on: link, result: .failure(AutomationFailure(.cancelled))) }
    }

    func finish(_ call: MCPInvocation, on link: MCPLink, result: Result<Data, AutomationFailure>) {
        guard link.calls[call.rpc] === call else { return }
        link.calls[call.rpc] = nil
        if preparing == call.id { preparing = nil }
        if confirmation?.id == call.id { confirmation = nil }
        if let job = call.job { approval[job] = nil }
        call.preview?.cancel()
        var reply = result
        if case .success(let data) = result, call.kind == .read || call.kind == .complete {
            let item = try? JSONSerialization.jsonObject(with: data) as? AutomationContract.Object
            if let scope = link.grant?.item, item?["id"] as? String == scope.id, let revision = item?["revision"] as? Int {
                if call.kind == .read, revision != scope.revision { reply = .failure(AutomationFailure(.conflict)) }
                if call.kind == .complete, let completed = item?["completed"] as? Bool, revision == scope.revision + 1 {
                    link.grant?.item = AccessItem(id: scope.id, title: scope.title, completed: completed, revision: revision)
                }
            } else { reply = .failure(AutomationFailure(.denied)) }
        }
        var code: AutomationFailure.Code?
        if case .failure(let failure) = reply { code = failure.code }
        if !call.cancelled, link.channel.connected {
            code = link.channel.toolResult(call.rpc, reply, structured: link.structured)
        }
        record(link.channel, call.action, call.authorized ? .allow : .deny, code, id: call.id, since: call.started)
    }
}
