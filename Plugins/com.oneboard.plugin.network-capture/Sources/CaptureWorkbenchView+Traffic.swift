import SwiftUI
import AppKit
import UniformTypeIdentifiers


@MainActor
extension CaptureWorkbenchView {
    var traffic: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text(model.scope == "本次抓包" ? model.session.name : model.scope)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text("\(model.visible.count) / \(model.source.count)")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                    Menu {
                        Button("重命名会话…") {
                            let alert = NSAlert(); alert.messageText = "会话名称"
                            let field = NSTextField(string: model.session.name); field.frame = NSRect(x: 0, y: 0, width: 360, height: 28)
                            alert.accessoryView = field; alert.addButton(withTitle: "保存"); alert.addButton(withTitle: "取消")
                            if alert.runModal() == .alertFirstButtonReturn { model.saveSessionName(field.stringValue) }
                        }
                        Button("导出选中请求 JSON…") { exportFlows(har: false) }.disabled(model.selected.isEmpty)
                        Button("导出选中请求 HAR…") { exportFlows(har: true) }.disabled(model.selected.isEmpty)
                        Button("导入 JSON / HAR…") { importFlows() }.disabled(model.active)
                        Button("导入 cURL…") { importCurl() }
                        Button("导出完整会话包…") { exportPackage() }
                        Divider()
                        Button("清空当前会话", role: .destructive) { model.showClear = true }.disabled(model.active)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(PluginPalette.hover.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("会话操作")

                    Spacer(minLength: 4)

                    Button("对比") { model.compareSelection() }
                        .disabled(model.selected.count != 2)
                    Menu {
                        Button(PluginHostBridge.localize("一键转为本地 Mock…")) {
                            localMockServer.importFlows(model.selected)
                            showLocalMock = true
                        }
                        Divider()
                        Button("收藏") { model.favoriteSelection() }
                        Button("批量重放…") { model.prepareBatch() }
                        Button("导出 JSON…") { exportFlows(har: false) }
                        Button("导出 HAR…") { exportFlows(har: true) }
                    } label: {
                        HStack(spacing: 4) {
                            Text("批量操作")
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: PluginMetrics.controlHeight)
                        .background(PluginPalette.hover, in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(model.selected.isEmpty)

                    Button { withAnimation(reducedMotion ? nil : CaptureMotion.enter) { aiVisible = true } } label: {
                        Label("AI 助手", systemImage: "sparkles")
                    }
                }

                if !isIdleEmpty {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                        TextField("搜索域名、路径…", text: $model.query).textFieldStyle(.plain).focused($searchFocused)
                        if !model.query.isEmpty { Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("清除搜索") }
                    }
                    .padding(.horizontal, 9)
                    .frame(height: PluginMetrics.controlHeight)
                    .background(PluginPalette.surface, in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius))
                    .overlay(RoundedRectangle(cornerRadius: PluginMetrics.controlRadius).stroke(searchFocused ? PluginPalette.accent : PluginPalette.border))

                    PluginSegmentedPicker(
                        selection: $model.filter,
                        options: ["全部", "JSON", "异常", "慢请求"].map { PluginPickerOption($0, $0) },
                        compact: true
                    )

                    PluginPanelIconButton(icon: "line.3.horizontal.decrease", title: "更多筛选", selected: model.showFilters) { model.showFilters.toggle() }

                    Menu {
                        Button("全选筛选结果") { model.selectVisible() }
                        Button("取消选择") { model.selectRows([]) }
                    } label: {
                        HStack(spacing: 4) {
                            Text(model.selected.isEmpty ? "选择请求" : "已选 \(model.selected.count) 条")
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: PluginMetrics.controlHeight)
                        .background(PluginPalette.hover, in: RoundedRectangle(cornerRadius: PluginMetrics.controlRadius))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    if model.hasFilters {
                        Button("重置") { model.resetFilters() }.buttonStyle(.borderless).foregroundStyle(PluginPalette.accent)
                    }
                    Button("搜索") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).hidden().frame(width: 0, height: 0)
                }
                }

                if model.showFilters {
                    HStack {
                        PluginDropdownPicker(
                            selection: $model.methodFilter,
                            options: ["全部", "GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].map { PluginPickerOption($0, $0) },
                            width: nil,
                            compact: true
                        )
                        TextField("域名", text: $model.hostFilter)
                        if model.scope == "我的收藏" { TextField("收藏标签", text: $model.tagFilter) }
                        Button(model.markedAt == nil ? "标记从现在开始" : "清除时间范围") { model.markedAt = model.markedAt == nil ? Date().timeIntervalSince1970 : nil }
                    }.font(.system(size: 11))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()
            if !model.breakpoints.isEmpty { breakpointBar }
            if !model.batchStatus.isEmpty {
                HStack { Text(model.batchStatus).lineLimit(1); Spacer(); if model.batchRunning { Button("取消队列") { model.cancelBatch() } } }.font(.system(size: 11)).padding(8)
            }
            if isIdleEmpty {
                captureOnboarding
            } else {
                VSplitView {
                    requestList.frame(minHeight: 100, idealHeight: 260)
                    detail.frame(minHeight: 330, idealHeight: 400)
                }
            }
        }
    }

    var isIdleEmpty: Bool {
        model.source.isEmpty && !model.active && !model.hasFilters && model.scope == "本次抓包"
    }

    /// 首次进入的引导：只说三步，把证书这类前置条件收在下面一行，不铺满整屏。
    var captureOnboarding: some View {
        VStack {
            Spacer(minLength: 20)
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(LinearGradient(colors: [PluginPalette.accent, PluginPalette.teal],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: "network")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("看清每个请求")
                            .font(.system(size: 19, weight: .semibold))
                        Text("抓包记录本机网页与 App 的 HTTP/HTTPS 流量，用来排查接口和数据。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 16) {
                    onboardingStep(1, title: "开始抓包", detail: "点右上角「开始抓包」，OneBoard 会自动准备好代理。")
                    onboardingStep(2, title: "操作要观察的网页或 App", detail: "产生的请求会实时出现在这里，可以按域名、状态码筛选。")
                    onboardingStep(3, title: "点开任意一条", detail: "查看请求头、响应正文与耗时，还能复制 cURL 或编辑重放。")
                }

                HStack(spacing: 10) {
                    Button { model.start() } label: {
                        Label("开始抓包", systemImage: "play.fill")
                    }
                    .buttonStyle(PluginActionStyle(prominent: true))

                    Button { model.showSetup = true } label: {
                        Label("抓包设置", systemImage: "slider.horizontal.3")
                    }

                    Spacer(minLength: 8)

                    if !model.isCertificateTrusted {
                        Button { model.showCertificate = true } label: {
                            Label("HTTPS 需要信任证书", systemImage: "checkmark.seal")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(PluginPalette.accent)
                    }
                }
            }
            .frame(maxWidth: 540, alignment: .leading)
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PluginPalette.surface)
        .transition(.opacity)
    }

    func onboardingStep(_ index: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(index)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(PluginPalette.accent)
                .frame(width: 22, height: 22)
                .background(PluginPalette.accent.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    @ViewBuilder
    var requestList: some View {
        if model.visible.isEmpty {
            emptyRequestView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PluginPalette.surface)
        } else {
            CaptureRequestTable(flows: model.sortedVisible(using: sortOrder), selectedIDs: Set(model.selected.map(\.id)),
                                favoriteIDs: model.favoriteIDs, sortOrder: $sortOrder, select: model.selectRows) { ids in
                var actions: [CaptureRequestTable.MenuEntry] = []
                if ids.count == 1, let flow = model.source.first(where: { ids.contains($0.id) }) {
                    actions.append(.init(title: "编辑重放…", enabled: flow.canReplay, action: { model.prepareReplay(flow) }))
                    actions.append(.init(title: "复制 URL", action: { copy(flow.url) }))
                    actions.append(.init(title: "复制脱敏 cURL", action: { copy(CaptureTransfer.curl(flow)) }))
                    actions.append(.init(title: model.favoriteIDs.contains(flow.id) ? "取消收藏" : "收藏", action: { model.toggleFavorite(flow) }))
                    actions.append(.separator)
                    actions.append(.init(title: "仅看此域名", action: { model.hostFilter = flow.host; model.showFilters = true }))
                }
                if ids.count == 2 {
                    actions.append(.init(title: "对比请求", action: { model.selectRows(ids); model.compareSelection() }))
                }
                if !ids.isEmpty {
                    actions.append(.init(title: "转为本地 Mock 路由…", action: {
                        let matched = model.source.filter { ids.contains($0.id) }
                        localMockServer.importFlows(matched)
                        showLocalMock = true
                    }))
                }
                return actions
            }
        }
    }

    @ViewBuilder
    var emptyRequestView: some View {
        let copyInfo: (icon: String, title: String, subtitle: String, showsStart: Bool) = {
            if model.hasFilters {
                return ("line.3.horizontal.decrease.circle", "没有匹配的请求", "尝试清空搜索词或重置筛选条件。", false)
            }
            switch model.scope {
            case "我的收藏":
                return ("star", "暂无收藏的请求", "在抓包列表中点击星标或右键收藏，清空会话也会独立保留。", false)
            case "重放记录":
                return ("arrow.clockwise", "暂无重放记录", "选中任意请求点击「编辑重放」后，结果会归档在这里。", false)
            case "连接与消息":
                return ("point.3.connected.trianglepath.dotted", "暂无连接或流式消息", "捕获到 WebSocket、TCP/UDP 或 DNS 请求后会在这里展示。", false)
            default:
                if model.active {
                    return ("dot.radiowaves.left.and.right", "等待请求", "操作要观察的网页或 App，请求会自动出现。", false)
                }
                return ("network", "还没有开始抓包", "点「开始抓包」后，请求会实时出现在这里。", true)
            }
        }()

        VStack(spacing: 10) {
            Image(systemName: copyInfo.icon)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
                .frame(width: 48, height: 48)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(copyInfo.title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
            Text(copyInfo.subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if model.hasFilters {
                Button("重置筛选") { model.resetFilters() }
                    .padding(.top, 2)
            } else if copyInfo.showsStart {
                Button { model.start() } label: { Label("开始抓包", systemImage: "play.fill") }
                    .buttonStyle(PluginActionStyle(prominent: true))
                    .padding(.top, 2)
            }
        }
        .padding(24)
    }
    var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let flow = model.focused {
                HStack {
                    Text(flow.method).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(PluginPalette.accent)
                    Text(flow.title?.isEmpty == false ? flow.title! : flow.url)
                        .font(.system(size: 11, design: .monospaced)).lineLimit(1)
                        .truncationMode(.middle).textSelection(.enabled).help(flow.url)
                    Spacer(minLength: 8)
                    if model.scope == "我的收藏" {
                        Button("编辑资料") {
                            model.editingFavorite = flow; favoriteTitle = flow.title ?? ""; favoriteTags = flow.tags ?? ""; favoriteNotes = flow.notes ?? ""; model.showFavoriteEditor = true
                        }
                    }
                    PluginPanelIconButton(icon: model.favoriteIDs.contains(flow.id) ? "star.fill" : "star", title: "收藏当前请求") { model.toggleFavorite(flow) }
                    PluginPanelIconButton(icon: copied ? "checkmark" : "doc.on.doc", title: copied ? "已复制" : "复制脱敏 cURL") { copy(CaptureTransfer.curl(flow)) }
                    Button { model.prepareReplay(flow) } label: { Label("编辑重放", systemImage: "arrow.clockwise") }.disabled(!flow.canReplay)
                }.padding(.horizontal, 12).padding(.vertical, 6)
                HStack {
                    ForEach(["概览", "请求", "响应", "消息"], id: \.self) { tab in
                        Button(tab) { model.detailTab = tab }.buttonStyle(FeatureSelectionStyle(selected: model.detailTab == tab))
                    }
                    Spacer()
                    if flow.truncated { Text("正文已截断").foregroundStyle(.orange) }
                }.padding(.horizontal, 10).padding(.bottom, 8)
                Divider()
                Group {
                    if model.detailTab == "请求" || model.detailTab == "响应" {
                        CaptureMessageInspector(flow: flow, request: model.detailTab == "请求").equatable()
                    } else if model.detailTab == "概览" {
                        ScrollView { CaptureOverview(flow: flow).padding(14) }
                    } else {
                        CapturePreviewTextView(text: detailText(flow))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(PluginPalette.surface)
            } else {
                VStack(spacing: 7) {
                    Image(systemName: "cursorarrow.click.2")
                        .font(.system(size: 22, weight: .light))
                    Text("选择一条请求")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("这里会显示请求头、响应正文和耗时")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
    func detailText(_ f: CaptureFlow) -> String {
        switch model.detailTab {
        case "请求": return f.headerText + "\n\n" + f.requestText
        case "响应": return f.responseHeaders.map { "\($0.name): \($0.value)" }.joined(separator: "\n") + "\n\n" + f.responseText
        case "消息": return model.streams[f.id]?.joined(separator: "\n\n") ?? "暂无 WebSocket 消息；SSE 内容见响应正文。"
        default: return "\(f.method) \(f.url)\n协议：\(f.protocol)\n状态：\(f.status)\n时间：\(Date(timeIntervalSince1970: f.timestamp).formatted())\n总耗时：\(Int(f.duration)) ms\n\((f.timings ?? [:]).keys.sorted().map { "\($0)：\(Int(f.timings?[$0] ?? 0)) ms" }.joined(separator: "\n"))\n请求：\(f.requestBytes) bytes\n响应：\(f.responseBytes) bytes\n截断：\(f.truncated ? "是" : "否")\n来源：\(f.replayOf.map { "重放 " + $0 } ?? "捕获")\n\(f.error)"
        }
    }
    var ai: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Label("AI 接口助手", systemImage: "sparkles").font(.system(size: 14, weight: .semibold)); Spacer(); PluginPanelIconButton(icon: "xmark", title: "关闭 AI 助手") { withAnimation(reducedMotion ? nil : CaptureMotion.exit) { aiVisible = false } } }
            PluginSegmentedPicker(
                selection: $model.delivery,
                options: ["生成代码", "写方案", "帮我实现"].map { PluginPickerOption($0, $0) },
                compact: true
            )
            PluginAIModelPicker(selection: $model.providerID, compact: false) { value in
                UserDefaults.standard.set(value, forKey: "capture.aiProviderID")
            }
            TextField("描述分析目标或代码需求", text: $model.goal, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.plain).padding(10).featureCardStyle().accessibilityLabel("想获取什么数据")
            if model.delivery == "生成代码" {
                HStack(spacing: 8) {
                    Text("语言").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    PluginDropdownPicker(
                        selection: $model.language,
                        options: ["Python", "JavaScript", "Java", "Swift", "cURL"].map { PluginPickerOption($0, $0) },
                        width: nil,
                        compact: true
                    )
                }
            }
            HStack {
                Text("已选 \(model.selected.count) 条请求").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Button("预览并发送") { model.prepareSend() }.disabled(model.selected.isEmpty || model.analyzing)
            }
            Divider()
            if model.analyzing {
                HStack { if showAIActivity { ProgressView().controlSize(.small) }; Text(model.progress.isEmpty ? "准备材料…" : model.progress); Spacer(); Button("取消") { model.cancelAnalysis() } }
            }
            ScrollView {
                if model.output.isEmpty {
                    EmptyView()
                } else {
                    Text(model.output).font(.system(size: 12)).lineSpacing(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).modifier(CaptureResultReveal(revision: model.resultRevision, reduced: reducedMotion))
                }
                if !model.agentOutput.isEmpty { Divider(); Text(model.agentOutput).font(.system(size: 10, design: .monospaced)).textSelection(.enabled) }
            }.frame(maxHeight: .infinity)
            if !model.output.isEmpty {
                Text("当前结果基于 \(model.resultEvidenceCount) 条已发送请求").font(.system(size: 10)).foregroundStyle(.secondary)
                HStack {
                    Button(copied ? "已复制" : "复制结果") { copy(model.output) }
                    Button("导出任务包") { exportHandoff() }
                    Menu { Button("用结果创建重放草稿") { model.draftFromResult() } } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    Spacer()
                }
                if model.delivery == "帮我实现" {
                    HStack(spacing: 8) {
                        Text("执行器").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        PluginDropdownPicker(
                            selection: $model.agentName,
                            options: [
                                PluginPickerOption("Codex", "Codex"),
                                PluginPickerOption("Claude Code", "Claude Code"),
                            ],
                            width: nil,
                            compact: true
                        )
                        .disabled(model.agentRunning)
                    }
                    Button(model.targetProject?.lastPathComponent ?? "选择目标项目…") { model.chooseProject() }.disabled(model.agentRunning)
                    HStack {
                        if model.agentRunning { Button("停止实现") { model.agent.cancel() } }
                        else { Button("开始实现…") { model.showAgentConfirmation = true }.buttonStyle(PluginActionStyle(prominent: true)).disabled(model.targetProject == nil || model.analyzing) }
                        Button("打开工作区") { model.agent.reveal() }.disabled(model.agent.workspace == nil)
                    }
                }
                HStack {
                    TextField("继续追问…", text: $model.followup)
                    Button("发送") { let q = model.followup; model.followup = ""; model.analyze(followup: q) }
                        .disabled(model.followup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.analyzing)
                }
            }
        }.padding(16)
    }
    var footer: some View {
        HStack {
            if !model.error.isEmpty {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                Text(model.error).textSelection(.enabled).lineLimit(2)
                Button("关闭提示") { model.error = "" }.buttonStyle(.borderless)
            } else { Text(model.notice.isEmpty ? model.state.rawValue : model.notice).lineLimit(2) }
            Spacer()
            Text("\(model.flows.count) 条").monospacedDigit()
        }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 8)
    }
    var setup: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("抓包设置").font(.system(size: 19, weight: .semibold))
            Group {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        TextField("域名限制（留空抓取全部）", text: $model.configuration.domains).textFieldStyle(.roundedBorder)
                        Text("只在需要缩小范围时填写，例如 api.example.com；多个域名用逗号分隔。")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        PluginDropdownPicker(
                            title: "来源",
                            selection: $model.configuration.mode,
                            options: [
                                PluginPickerOption("regular", "当前设备（默认）"),
                                PluginPickerOption("local", "指定 App / 进程"),
                                PluginPickerOption("reverse", "反向代理"),
                                PluginPickerOption("upstream", "上游代理"),
                                PluginPickerOption("wireguard", "手机 WireGuard（待设备验收）"),
                            ],
                            width: 220
                        )
                        if model.configuration.mode == "regular" && model.configuration.listenHost == "127.0.0.1" {
                            Toggle("自动连接系统代理（停止时恢复）", isOn: $model.configuration.useSystemProxy)
                            if model.configuration.useSystemProxy {
                                let services = model.networkServices.isEmpty ? [model.configuration.networkService] : model.networkServices
                                PluginDropdownPicker(
                                    title: "网络服务",
                                    selection: Binding(get: { model.configuration.automaticallySelectNetworkService != false ? "" : model.configuration.networkService }, set: { value in
                                        model.configuration.automaticallySelectNetworkService = value.isEmpty
                                        if !value.isEmpty { model.configuration.networkService = value }
                                    }),
                                    options: [PluginPickerOption("", "自动选择当前网络")] + services.map { PluginPickerOption($0, $0) },
                                    width: 220
                                )
                            }
                        }
                        if model.configuration.mode == "local" {
                            Menu("选择正在运行的 App") {
                                ForEach(runningApps, id: \.processIdentifier) { app in
                                    Button((app.localizedName ?? "App") + " · " + String(app.processIdentifier)) { model.configuration.target = String(app.processIdentifier) }
                                }
                            }.onAppear { runningApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier } }
                            TextField("App 进程名称或 PID，例如 curl", text: $model.configuration.target)
                            Text("使用引擎的 macOS Local Capture。浏览器的网络子进程可能需要单独选择；系统可能要求授权。") .font(.system(size: 11)).foregroundStyle(.secondary)
                        } else if model.configuration.mode == "wireguard" {
                            Text("使用端口作为 WireGuard UDP 监听端口；首次启动后，在证书目录中导出 wireguard.conf 并导入手机客户端。设备连接和 HTTP/3 需在目标环境验收。") .font(.system(size: 11)).foregroundStyle(.secondary)
                        } else if model.configuration.mode != "regular" {
                            TextField("目标地址，例如 https://example.com", text: $model.configuration.target)
                        }
                        HStack { Text("监听端口"); TextField("8899", value: $model.configuration.port, format: .number.grouping(.never)).frame(width: 90) }
                        DisclosureGroup("手机接入与高级选项") {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    TextField("每连接上传 KB/s", value: $model.configuration.uploadKB, format: .number.grouping(.never))
                                    TextField("每连接下载 KB/s", value: $model.configuration.downloadKB, format: .number.grouping(.never))
                                }
                                Text("0 表示不限速。限速作用于经过本代理的每个 TCP 连接，最大 10240 KB/s；用于 HTTP 代理模式。")
                                Toggle("允许指定手机连接局域网代理", isOn: Binding(get: { model.configuration.listenHost == "0.0.0.0" }, set: { model.configuration.listenHost = $0 ? "0.0.0.0" : "127.0.0.1" }))
                                if model.configuration.listenHost != "127.0.0.1" { TextField("手机的 IPv4 地址", text: $model.configuration.deviceIP) }
                                Text("手机与 Mac 连接同一局域网，在手机 Wi-Fi 设置中填写 Mac 的局域网地址和上方端口。仅允许填写的设备 IP。")
                            }.font(.system(size: 11)).padding(.top, 8)
                        }
                        Divider()
                        Text("HTTPS：" + model.certificateStatus).font(.system(size: 11)).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            if !model.certificateTrusted {
                                Button(model.installingCertificate ? "正在授权…" : "安装并信任证书") {
                                    model.installAndTrustCertificate()
                                }
                                .buttonStyle(PluginActionStyle(prominent: true))
                                .disabled(model.installingCertificate)
                            }
                            Button("查看证书目录") { NSWorkspace.shared.open(CaptureRuntime.directory) }
                            Button("刷新状态") { Task { await model.refreshCertificate() } }
                        }
                    }.padding(.vertical, 10)
                }.frame(height: 410)
            }
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.orange).font(.system(size: 11)) }
            HStack { Spacer(); Button("完成") { model.saveConfiguration(); model.showSetup = false }.buttonStyle(PluginActionStyle(prominent: true)) }
        }.padding(24).frame(width: 560)
    }
}
