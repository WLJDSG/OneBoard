import SwiftUI

/// 「授权」中的本机工具访问页，演示操作独立放在页脚。
@MainActor
struct ToolAccessPage: View {
    typealias Model = ToolAccessPreview
    @Binding var model: Model
    @State private var configured = Set<String>()
    @State private var previous: [String: Bool] = [:]
    @State private var detail: String?
    @State private var scanned = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if model.enabled { enabledContent } else { clients; introduction }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.vertical, 16)
                    .id("accessTop")
                }
                .scrollIndicators(.hidden).hideAppKitScrollIndicators()
                .onChange(of: model.request?.id) { _, _ in proxy.scrollTo("accessTop", anchor: .top) }
                .onChange(of: model.confirmation?.id) { _, _ in proxy.scrollTo("accessTop", anchor: .top) }
                .onChange(of: model.notice) { _, _ in proxy.scrollTo("accessTop", anchor: .top) }
            }
            demoBar
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 14)
        .buttonStyle(SettingsActionStyle())
        .font(.system(size: 13))
        .task(id: model.nextExpiry) {
            guard let end = model.nextExpiry else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)), tolerance: .milliseconds(80))
                if !Task.isCancelled { model.expire() }
            } catch { return }
        }
        .onAppear { model.expire() }
        .onDisappear { dismissPending() }
    }

    private func dismissPending() {
        if let request = model.request { model.reject(request.id) }
        if let confirmation = model.confirmation { model.resolve(confirmation.id, allow: false) }
    }

    private var connectionStatus: String {
        if !model.enabled { return "开启后，这台 Mac 上的客户端可通过 MCP 请求配对。" }
        if let request = model.request, request.replacing == nil {
            return request.matched ? "配对码已核对，等待授权。" : "收到来自这台 Mac 的配对请求。"
        }
        if model.connections.isEmpty { return "正在等待本机客户端发起配对。" }
        return "关闭后将断开所有连接并撤销授权。"
    }

    private var master: some View {
        SettingsCard {
            HStack(spacing: 12) {
                SettingsBadgeIcon(symbol: "macwindow.on.rectangle", color: SettingsPalette.accent, size: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text("允许本机 AI 客户端连接").font(.system(size: 14, weight: .semibold))
                    Text(connectionStatus)
                        .foregroundStyle(.secondary).font(.system(size: 12))
                }
                Spacer()
                Toggle("允许本机 AI 客户端连接", isOn: Binding(
                    get: { model.enabled }, set: { model.setEnabled($0) }))
                    .toggleStyle(.switch).labelsHidden()
                    .accessibilityIdentifier("access.enabled")
            }.padding(16)
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("连接与授权")
            SettingsCard {
                VStack(spacing: 0) {
                    info("number", "核对配对码", "只接受由你发起、两端数字一致的请求。")
                    Divider()
                    info("checklist", "选择工具和期限", "按客户端授权。未验证的客户端本次只能使用 JSON 格式化。")
                    Divider()
                    info("hand.raised", "逐次确认写入", "添加或更改待办前可查看具体内容并拒绝操作。")
                }.padding(.horizontal, 16)
            }
        }
    }

    private func info(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium))
                .foregroundStyle(SettingsPalette.accent).frame(width: 28)
            Text(title).fontWeight(.medium).frame(width: 118, alignment: .leading)
            Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 18)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var enabledContent: some View {
        if let request = model.request {
            requestCard(request)
        } else if let call = model.confirmation {
            confirmationCard(call)
        } else if let notice = model.notice {
            noticeCard(notice)
        }
        if !model.connections.isEmpty || !model.busy {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    heading("已连接的客户端")
                    Spacer()
                    if !model.connections.isEmpty {
                        Button("断开全部") { model.disconnectAll() }
                    }
                }
                if model.connections.isEmpty {
                    SettingsCard {
                        HStack(spacing: 12) {
                            Image(systemName: "desktopcomputer").font(.title2).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("暂无连接").fontWeight(.medium)
                                Text("配置后在客户端启用 OneBoard，随后在这里核对配对码。").foregroundStyle(.secondary)
                            }
                        }.padding(18)
                    }
                } else {
                    ForEach(model.connections) { connection in connectionCard(connection) }
                }
            }
        }
        if !model.busy { clients }
        if !model.activity.isEmpty && !model.busy { recent }
    }

    private var clients: some View {
        let names = ["Codex", "WorkBuddy", "Antigravity", "DeepSeek Harness"]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                heading("客户端管理")
                Spacer()
                Button("重新检测") { scanned = true }
            }
            SettingsCard {
                VStack(spacing: 0) {
                    ForEach(names, id: \.self) { name in
                        if name != names.first { Divider() }
                        previewClient(name)
                    }
                }.padding(.horizontal, 16)
            }
            Text(scanned ? "已检测到四个示例客户端。" : "配置只添加 OneBoard 服务。首次连接需核对配对码，撤权后需重新配对。")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func previewClient(_ name: String) -> some View {
        let added = configured.contains(name)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: "macwindow").foregroundStyle(.secondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).fontWeight(.medium)
                    Text(added ? "已配置，未连接" : "已安装，未配置").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(detail == name ? "收起" : "诊断") { detail = detail == name ? nil : name }
                if previous[name] != nil {
                    Button("还原") {
                        if previous.removeValue(forKey: name) == true { configured.insert(name) }
                        else { configured.remove(name) }
                    }
                }
                if added {
                    Button("移除") { previous[name] = true; configured.remove(name) }
                } else {
                    Button("一键配置") { previous[name] = false; configured.insert(name) }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                }
            }
            if detail == name {
                Text(added ? "已找到配置。请启动客户端，在 MCP 服务中连接 OneBoard。" : "可添加本机 OneBoard 服务。配置前将备份本次变更。")
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 32)
            }
        }.padding(.vertical, 11)
    }

    private func clientLabel(_ client: Model.Client) -> some View {
        HStack(spacing: 7) {
            Text(client.rawValue).font(.system(size: 15, weight: .semibold))
            if client.verified {
                Label("身份已验证", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(SettingsPalette.accent)
            }
        }
    }

    private func countdown(_ date: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let left = max(0, Int(ceil(date.timeIntervalSince(tick.date))))
            Label(String(format: "%d:%02d", left / 60, left % 60) + " 后失效", systemImage: "clock")
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func requestCard(_ draft: Model.Request) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    SettingsBadgeIcon(symbol: draft.client.verified ? "checklist" : "questionmark.app",
                                      color: draft.client.verified ? .indigo : .orange, size: 38)
                    VStack(alignment: .leading, spacing: 4) {
                        clientLabel(draft.client)
                        Text("这台 Mac · " + draft.client.purpose).foregroundStyle(.secondary)
                    }
                    Spacer()
                    countdown(draft.expires)
                }
                Divider()
                if draft.matched { grants(draft) } else { comparison(draft) }
            }.padding(16)
        }
    }

    private func comparison(_ draft: Model.Request) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("核对配对码")
            Text("请核对两端显示的 6 位数字，配对后再选择可用工具。").foregroundStyle(.secondary)
            HStack(spacing: 12) {
                code(draft.code, label: "OneBoard", icon: "lock.shield")
                Image(systemName: draft.codesMatch ? "arrow.left.arrow.right" : "exclamationmark.triangle.fill")
                    .font(.system(size: 17)).foregroundStyle(draft.codesMatch ? Color.secondary : .orange)
                code(draft.counterpart, label: draft.client.rawValue + "（模拟）", icon: "macwindow")
            }
            HStack {
                if !draft.codesMatch {
                    Text("配对码不一致，请拒绝此请求。").foregroundStyle(.orange)
                }
                Spacer()
                Button("拒绝") { model.reject(draft.id) }
                    .keyboardShortcut(.cancelAction)
                Button("两端一致，继续") { model.match(draft.id) }
                    .buttonStyle(SettingsActionStyle(prominent: true)).disabled(!draft.codesMatch)
            }
        }
    }

    private func code(_ text: String, label: String, icon: String) -> some View {
        VStack(spacing: 9) {
            Label(label, systemImage: icon).foregroundStyle(.secondary)
            Text(text).font(.system(size: 32, weight: .semibold, design: .monospaced)).tracking(3)
                .accessibilityLabel(text.map(String.init).joined(separator: " "))
        }
        .frame(maxWidth: .infinity).padding(.vertical, 20)
        .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 10))
    }

    private func grants(_ draft: Model.Request) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading(draft.replacing == nil ? "选择允许使用的工具" : "管理权限")
                Spacer()
                if draft.client.verified {
                    SettingsSegmentedPicker(title: "有效期", selection: Binding(
                        get: { draft.grant.term }, set: { term in model.update(draft.id) { $0.term = term } }),
                        options: Model.Term.allCases.map { SettingsPickerOption($0, $0.rawValue) }, compact: true)
                } else {
                    Text("仅本次连接").foregroundStyle(.secondary)
                }
            }
            if !draft.client.verified {
                Text("无法确认客户端身份，只能授权格式化 JSON。").foregroundStyle(.secondary)
            }
            ForEach(Model.Tool.allCases.filter(draft.client.eligible.contains)) { tool in
                toolRow(tool, draft)
            }
            if !draft.grant.tools.isDisjoint(with: [.read, .complete]) {
                HStack {
                    Text("本地清单 · 允许访问的待办")
                    Spacer()
                    SettingsSegmentedPicker(selection: Binding(
                        get: { draft.grant.item }, set: { item in model.update(draft.id) { $0.item = item } }),
                        options: Model.Item.allCases.map { SettingsPickerOption($0, $0.rawValue) }, compact: true)
                }
            }
            if draft.grant.tools.contains(.read) || draft.grant.tools.contains(.plugins) {
                Label("「" + draft.client.rawValue + "」会收到所选数据，并可能将其发送到云端。",
                      systemImage: "arrow.up.right.square")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text("已选 \(draft.grant.tools.count) 项").foregroundStyle(.secondary)
                Spacer()
                Button(draft.replacing == nil ? "拒绝" : "取消") { model.reject(draft.id) }
                    .keyboardShortcut(.cancelAction)
                Button(draft.replacing == nil ? "授权并连接" : "保存权限") { model.approve(draft.id) }
                    .buttonStyle(SettingsActionStyle(prominent: true)).disabled(!draft.canGrant)
            }
        }
    }

    private func toolRow(_ tool: Model.Tool, _ draft: Model.Request) -> some View {
        Toggle(isOn: Binding(get: { draft.grant.tools.contains(tool) }, set: { selected in
            model.update(draft.id) { grant in
                if selected { grant.tools.insert(tool) } else { grant.tools.remove(tool) }
            }
        })) {
            HStack(spacing: 10) {
                Image(systemName: tool.symbol).foregroundStyle(SettingsPalette.accent).frame(width: 20)
                Text(tool.rawValue).fontWeight(.medium).frame(width: 104, alignment: .leading)
                Text(tool.detail).foregroundStyle(.secondary)
                Spacer()
                if tool.writes {
                    Text("每次确认").foregroundStyle(.secondary).font(.system(size: 12, weight: .medium))
                }
            }.contentShape(Rectangle()).padding(.vertical, 5)
        }
        .toggleStyle(.checkbox)
        .accessibilityLabel(tool.rawValue).accessibilityHint(tool.detail)
    }

    private func confirmationCard(_ call: Model.Confirmation) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Label("允许「" + call.connection.client.rawValue + "」" + call.tool.rawValue + "？",
                          systemImage: "hand.raised.fill").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    countdown(call.expires)
                }
                Text(call.connection.client.purpose).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Image(systemName: call.tool.symbol).font(.title2).foregroundStyle(SettingsPalette.accent)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(call.item.rawValue).font(.system(size: 14, weight: .medium))
                        Text(call.tool == .create ? "本地清单 · 新建 1 项待办" : "本地清单 · 将 1 项待办从未完成改为已完成")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("同步已关闭").foregroundStyle(.secondary)
                }.padding(14).background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 10))
                HStack {
                    Text("内容发生变化时需要重新确认。").foregroundStyle(.secondary)
                    Spacer()
                    Button("拒绝") { model.resolve(call.id, allow: false) }
                        .keyboardShortcut(.cancelAction)
                    Button("允许一次") { model.resolve(call.id, allow: true) }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                }
            }.padding(18)
        }
    }

    private func connectionCard(_ connection: Model.Connection) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    SettingsBadgeIcon(symbol: connection.client.verified ? "checklist" : "questionmark.app",
                                      color: connection.client.verified ? .indigo : .orange, size: 34)
                    VStack(alignment: .leading, spacing: 4) {
                        clientLabel(connection.client)
                        HStack(spacing: 5) {
                            Circle().fill(.green).frame(width: 6, height: 6)
                            Text("已连接 · " + connection.client.purpose)
                            if let end = connection.deadline {
                                Text("·").foregroundStyle(.tertiary)
                                Text(end, style: .time).monospacedDigit()
                                Text("到期")
                            } else { Text("· 本次连接") }
                        }.foregroundStyle(.secondary).font(.system(size: 12))
                    }
                    Spacer()
                    Button("管理权限") { model.edit(connection) }.disabled(model.busy)
                    Button("撤销") { model.revoke(connection) }
                        .accessibilityLabel("撤销" + connection.client.rawValue + "的权限")
                }
                Divider()
                HStack(alignment: .top, spacing: 16) {
                    Text("允许使用").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(connection.grant.summary).fixedSize(horizontal: false, vertical: true)
                        if !connection.grant.tools.isDisjoint(with: [.read, .complete]) {
                            Text("指定待办 · " + connection.grant.item.rawValue).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if connection.grant.tools.contains(where: \.writes) {
                        Text("写入需确认").foregroundStyle(.secondary)
                    }
                }
            }.padding(16)
        }
    }

    @ViewBuilder private func noticeCard(_ notice: Model.Notice) -> some View {
        SettingsCard {
            HStack(spacing: 12) {
                switch notice {
                case .message(let text):
                    Label(text, systemImage: "info.circle")
                case .denied(let client, let tool):
                    VStack(alignment: .leading, spacing: 5) {
                        Text("客户端未获授权").fontWeight(.semibold)
                        Text("「" + client.rawValue + "」无权执行「" + tool.rawValue + "」。")
                            .foregroundStyle(.secondary)
                    }
                    if client.eligible.contains(tool), let current = model.connections.first(where: { $0.client == client }) {
                        Button("查看权限") { model.edit(current) }
                    } else {
                        Text("未验证的客户端无法访问此工具。").foregroundStyle(.secondary)
                    }
                case .reminders:
                    VStack(alignment: .leading, spacing: 5) {
                        Text("系统权限未授予 · 同步示例").fontWeight(.semibold)
                        Text("若要同步系统提醒事项，请在「系统设置 → 隐私与安全性 → 提醒事项」中允许 OneBoard 访问。")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Button { model.notice = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("关闭提示")
            }.padding(15)
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("最近活动")
            SettingsCard {
                VStack(spacing: 0) {
                    ForEach(model.activity) { log in
                        if log.id != model.activity.first?.id { Divider() }
                        HStack(spacing: 15) {
                            Text(log.time, style: .time).monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 86, alignment: .leading)
                            Text(log.client.rawValue).frame(width: 130, alignment: .leading)
                            Text(log.action)
                            Spacer()
                            Text(log.result).foregroundStyle(.secondary)
                        }.padding(.vertical, 10)
                    }
                }.padding(.horizontal, 16)
            }
        }
    }

    private var demoBar: some View {
        VStack(spacing: 10) {
            Divider()
            HStack(spacing: 10) {
                Label("交互原型 · 使用示例数据", systemImage: "play.rectangle").foregroundStyle(.secondary)
                Spacer()
                if model.enabled {
                    if !model.busy {
                        if let client = Model.Client.allCases.first(where: { candidate in
                            !model.connections.contains { $0.client == candidate }
                        }) {
                            Button("模拟配对") { model.invite(client) }
                        }
                        if let first = model.connections.first,
                           let tool = [Model.Tool.create, .complete, .read, .format, .plugins].first(where: first.grant.tools.contains) {
                            Button("模拟调用") { model.call(tool, on: first, item: tool == .create ? .review : nil) }
                        }
                    }
                    Menu("演示场景") {
                        if !model.busy {
                            ForEach(Model.Client.allCases) { client in
                                if let connection = model.connections.first(where: { $0.client == client }) {
                                    Menu(client.rawValue) {
                                        ForEach(Model.Tool.allCases) { tool in
                                            Button(tool.rawValue) { model.call(tool, on: connection) }
                                        }
                                    }
                                } else {
                                    Button("配对 · " + client.rawValue) { model.invite(client) }
                                }
                            }
                            if let available = Model.Client.allCases.first(where: { client in
                                !model.connections.contains { $0.client == client }
                            }) {
                                Button("配对码不一致") { model.invite(available, mismatch: true) }
                            }
                            Button("缺少系统权限") { model.notice = .reminders }
                        }
                        if let expiry = model.nextExpiry {
                            Button("模拟超时") { model.expire(now: expiry) }
                        }
                        Divider()
                        Button("重新演示") { model = Model() }
                    }
                    .fixedSize()
                }
            }.frame(minHeight: 32)
        }
    }
}
