import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
struct CaptureWorkbenchView: View {
    @ObservedObject var model: CaptureViewModel
    @State private var aiVisible = false
    @State private var sortOrder = [KeyPathComparator(\CaptureFlow.timestamp)]
    @State private var copied = false
    @State private var showAIActivity = false
    @State private var activityTask: Task<Void, Never>?
    @State private var copiedTask: Task<Void, Never>?
    @State private var breakpointBody = ""
    @State private var favoriteTitle = ""
    @State private var favoriteTags = ""
    @State private var favoriteNotes = ""
    @State private var editingBreakpoint: String?
    @State private var runningApps: [NSRunningApplication] = []
    @StateObject private var localMockServer = CaptureLocalMockServer()
    @State private var showLocalMock = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 186)
                Divider()
                HSplitView {
                    traffic.frame(minWidth: 550)
                    if aiVisible {
                        ai.frame(minWidth: 330, idealWidth: 360, maxWidth: 410)
                            .transition(.opacity.combined(with: .offset(x: reducedMotion ? 0 : 8)))
                    }
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: aiVisible ? 1080 : 900, minHeight: 640)
        .font(.system(size: 12)).foregroundStyle(SettingsPalette.ink)
        .background(SettingsPalette.canvas).tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
        .sheet(isPresented: $model.showSetup) { setup }
        .sheet(isPresented: $model.showCertificate) { certificateSheet }
        .sheet(isPresented: $model.showSend) { sendSheet }
        .sheet(isPresented: $model.showReplay) { replaySheet }
        .sheet(isPresented: $model.showRules) { rulesSheet }
        .sheet(isPresented: $model.showHistory) { historySheet }
        .sheet(isPresented: $model.showBatch) { batchSheet }
        .sheet(isPresented: $model.showCompare) { compareSheet }
        .sheet(isPresented: $model.showFavoriteEditor) { favoriteSheet }
        .sheet(isPresented: $showLocalMock) { localMockSheet }
        .alert("删除历史会话？", isPresented: $model.showDeleteHistory) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { Task { await model.deleteHistory() } }
        } message: { Text("将删除“\(model.deleteCandidate?.name ?? "")”中的请求和消息，独立收藏会保留。") }
        .alert("清空当前会话？", isPresented: $model.showClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { Task { await model.clear() } }
        } message: { Text("删除本次请求，已收藏的独立快照会保留。") }
        .alert("在独立工作区实现？", isPresented: $model.showAgentConfirmation) {
            Button("取消", role: .cancel) {}
            Button("开始实现") { model.implement() }
        } message: {
            Text("执行器：\(model.agentName)\n项目：\(model.targetProject?.path ?? "未选择")\nGit 干净项目创建独立工作区；有未提交内容或非 Git 项目创建文件副本，再交给执行器读取和修改，并使用其当前登录账号。任务内容为上方生成的方案。\(model.agentName == "Claude Code" ? "此适配器仅允许文件工具，测试需要手动运行。" : "执行器可在工作区运行检查。")")
        }
        .task { await model.load() }
        .onChange(of: model.analyzing) { _, busy in
            activityTask?.cancel(); showAIActivity = false
            if busy { activityTask = Task { try? await Task.sleep(for: .milliseconds(200)); if !Task.isCancelled { showAIActivity = true } } }
        }
        .onDisappear { copiedTask?.cancel(); activityTask?.cancel() }
        .onChange(of: model.includeBody) { _, _ in model.refreshPreview() }
    }
    private var header: some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: "network", color: .cyan, size: 28)
            Text("网络抓包").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 6) {
                Circle()
                    .fill(model.state == .running ? SettingsPalette.teal : Color.secondary.opacity(0.45))
                    .frame(width: 6, height: 6)
                Text(model.state.rawValue)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(model.state == .running ? SettingsPalette.teal : SettingsPalette.muted)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background((model.state == .running ? SettingsPalette.teal : Color.primary).opacity(0.07), in: Capsule())
            Spacer()
            if model.active {
                if model.state != .replayReady {
                    Button(model.state == .paused ? "继续记录" : "暂停记录") { model.pause() }
                        .disabled(model.state != .paused && model.state != .running)
                }
                Button("停止") { model.stop() }.disabled(model.state == .stopping)
            } else {
                Button { model.start() } label: { Label("开始抓包", systemImage: "play.fill") }
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
            FeaturePanelIconButton(icon: "sidebar.right", title: aiVisible ? "收起 AI 助手" : "展开 AI 助手", selected: aiVisible) {
                withAnimation(reducedMotion ? nil : (aiVisible ? CaptureMotion.exit : CaptureMotion.enter)) { aiVisible.toggle() }
            }
            FeaturePanelIconButton(icon: "slider.horizontal.3", title: "抓包设置") { model.showSetup = true }.disabled(model.active)
        }.padding(.horizontal, 20).padding(.vertical, 11)
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("工作区").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 6)
            navigation("本次抓包", "tray.full", model.flows.count)
            navigation("我的收藏", "star", model.favorites.count)
            navigation("重放记录", "arrow.clockwise", model.flows.filter { $0.replayOf != nil }.count)
            Button { model.showHistory = true; Task { await model.load() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").frame(width: 16)
                    Text("历史会话")
                    Spacer()
                }
            }
            .buttonStyle(FeatureSelectionStyle(selected: false))
            Divider().padding(.vertical, 8)
            Text("工具").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 4)
            Button { model.showRules = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up").frame(width: 16)
                    Text("规则与断点")
                    Spacer()
                    if !model.rules.isEmpty {
                        Text("\(model.rules.count)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }
            }
            .buttonStyle(FeatureSelectionStyle(selected: false))
            Button { showLocalMock = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "server.rack").frame(width: 16)
                    Text(L10n.tr("本地 Mock 服务"))
                    Spacer()
                    if localMockServer.isRunning {
                        HStack(spacing: 4) {
                            Circle().fill(SettingsPalette.teal).frame(width: 6, height: 6)
                            Text(":\(localMockServer.port)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(SettingsPalette.teal)
                        }
                    } else if !localMockServer.routes.isEmpty {
                        Text("\(localMockServer.routes.count)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(FeatureSelectionStyle(selected: false))
            Button { model.showSetup = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield").frame(width: 16)
                    Text("设备与证书")
                    Spacer()
                    Circle()
                        .fill(model.isCertificateTrusted ? SettingsPalette.teal : OneBoardColors.warning)
                        .frame(width: 6, height: 6)
                }
            }
            .buttonStyle(FeatureSelectionStyle(selected: false))
            .disabled(model.active)
            .help(model.certificateStatus)
            navigation("连接与消息", "point.3.connected.trianglepath.dotted", model.flows.filter { ["TCP", "UDP", "DNS"].contains($0.method) }.count)
            Spacer()
            Button { Task { await model.newSession() } } label: {
                Label("新建会话", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.active)
        }.padding(10)
    }
    private func navigation(_ title: String, _ icon: String, _ count: Int) -> some View {
        Button { model.changeScope(title) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16)
                Text(title)
                Spacer()
                Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            }
        }.buttonStyle(FeatureSelectionStyle(selected: model.scope == title))
    }
    private var traffic: some View {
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
                            .background(SettingsPalette.hover.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("会话操作")

                    Spacer(minLength: 4)

                    Button("对比") { model.compareSelection() }
                        .disabled(model.selected.count != 2)
                    Menu {
                        Button(L10n.tr("一键转为本地 Mock…")) {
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
                        .frame(height: InterfaceMetrics.controlHeight)
                        .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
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
                    .frame(height: InterfaceMetrics.controlHeight)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
                    .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius).stroke(searchFocused ? SettingsPalette.accent : SettingsPalette.border))

                    SettingsSegmentedPicker(
                        selection: $model.filter,
                        options: ["全部", "JSON", "异常", "慢请求"].map { SettingsPickerOption($0, $0) },
                        compact: true
                    )

                    FeaturePanelIconButton(icon: "line.3.horizontal.decrease", title: "更多筛选", selected: model.showFilters) { model.showFilters.toggle() }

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
                        .frame(height: InterfaceMetrics.controlHeight)
                        .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    if model.hasFilters {
                        Button("重置") { model.resetFilters() }.buttonStyle(.borderless).foregroundStyle(SettingsPalette.accent)
                    }
                    Button("搜索") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).hidden().frame(width: 0, height: 0)
                }
                }

                if model.showFilters {
                    HStack {
                        SettingsDropdownPicker(
                            selection: $model.methodFilter,
                            options: ["全部", "GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].map { SettingsPickerOption($0, $0) },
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

    private var isIdleEmpty: Bool {
        model.source.isEmpty && !model.active && !model.hasFilters && model.scope == "本次抓包"
    }

    /// 首次进入的引导：只说三步，把证书这类前置条件收在下面一行，不铺满整屏。
    private var captureOnboarding: some View {
        VStack {
            Spacer(minLength: 20)
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(LinearGradient(colors: [SettingsPalette.accent, SettingsPalette.teal],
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
                    .buttonStyle(SettingsActionStyle(prominent: true))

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
                        .foregroundStyle(SettingsPalette.accent)
                    }
                }
            }
            .frame(maxWidth: 540, alignment: .leading)
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SettingsPalette.surface)
        .transition(.opacity)
    }

    private func onboardingStep(_ index: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(index)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(SettingsPalette.accent)
                .frame(width: 22, height: 22)
                .background(SettingsPalette.accent.opacity(0.12), in: Circle())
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
    private var requestList: some View {
        if model.visible.isEmpty {
            emptyRequestView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SettingsPalette.surface)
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
    private var emptyRequestView: some View {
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
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .padding(.top, 2)
            }
        }
        .padding(24)
    }
    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let flow = model.focused {
                HStack {
                    Text(flow.method).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SettingsPalette.accent)
                    Text(flow.title?.isEmpty == false ? flow.title! : flow.url)
                        .font(.system(size: 11, design: .monospaced)).lineLimit(1)
                        .truncationMode(.middle).textSelection(.enabled).help(flow.url)
                    Spacer(minLength: 8)
                    if model.scope == "我的收藏" {
                        Button("编辑资料") {
                            model.editingFavorite = flow; favoriteTitle = flow.title ?? ""; favoriteTags = flow.tags ?? ""; favoriteNotes = flow.notes ?? ""; model.showFavoriteEditor = true
                        }
                    }
                    FeaturePanelIconButton(icon: model.favoriteIDs.contains(flow.id) ? "star.fill" : "star", title: "收藏当前请求") { model.toggleFavorite(flow) }
                    FeaturePanelIconButton(icon: copied ? "checkmark" : "doc.on.doc", title: copied ? "已复制" : "复制脱敏 cURL") { copy(CaptureTransfer.curl(flow)) }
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
                    .background(SettingsPalette.surface)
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
    private func detailText(_ f: CaptureFlow) -> String {
        switch model.detailTab {
        case "请求": return f.headerText + "\n\n" + f.requestText
        case "响应": return f.responseHeaders.map { "\($0.name): \($0.value)" }.joined(separator: "\n") + "\n\n" + f.responseText
        case "消息": return model.streams[f.id]?.joined(separator: "\n\n") ?? "暂无 WebSocket 消息；SSE 内容见响应正文。"
        default: return "\(f.method) \(f.url)\n协议：\(f.protocol)\n状态：\(f.status)\n时间：\(Date(timeIntervalSince1970: f.timestamp).formatted())\n总耗时：\(Int(f.duration)) ms\n\((f.timings ?? [:]).keys.sorted().map { "\($0)：\(Int(f.timings?[$0] ?? 0)) ms" }.joined(separator: "\n"))\n请求：\(f.requestBytes) bytes\n响应：\(f.responseBytes) bytes\n截断：\(f.truncated ? "是" : "否")\n来源：\(f.replayOf.map { "重放 " + $0 } ?? "捕获")\n\(f.error)"
        }
    }
    private var ai: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Label("AI 接口助手", systemImage: "sparkles").font(.system(size: 14, weight: .semibold)); Spacer(); FeaturePanelIconButton(icon: "xmark", title: "关闭 AI 助手") { withAnimation(reducedMotion ? nil : CaptureMotion.exit) { aiVisible = false } } }
            SettingsSegmentedPicker(
                selection: $model.delivery,
                options: ["生成代码", "写方案", "帮我实现"].map { SettingsPickerOption($0, $0) },
                compact: true
            )
            AIConfiguredModelPicker(selection: $model.providerID)
            TextField("描述分析目标或代码需求", text: $model.goal, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.plain).padding(10).featureCardStyle().accessibilityLabel("想获取什么数据")
            if model.delivery == "生成代码" {
                HStack(spacing: 8) {
                    Text("语言").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    SettingsDropdownPicker(
                        selection: $model.language,
                        options: ["Python", "JavaScript", "Java", "Swift", "cURL"].map { SettingsPickerOption($0, $0) },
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
                        SettingsDropdownPicker(
                            selection: $model.agentName,
                            options: [
                                SettingsPickerOption("Codex", "Codex"),
                                SettingsPickerOption("Claude Code", "Claude Code"),
                            ],
                            width: nil,
                            compact: true
                        )
                        .disabled(model.agentRunning)
                    }
                    Button(model.targetProject?.lastPathComponent ?? "选择目标项目…") { model.chooseProject() }.disabled(model.agentRunning)
                    HStack {
                        if model.agentRunning { Button("停止实现") { model.agent.cancel() } }
                        else { Button("开始实现…") { model.showAgentConfirmation = true }.buttonStyle(SettingsActionStyle(prominent: true)).disabled(model.targetProject == nil || model.analyzing) }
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
    private var footer: some View {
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
    private var setup: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("抓包设置").font(.system(size: 19, weight: .semibold))
            Group {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        TextField("域名限制（留空抓取全部）", text: $model.configuration.domains).textFieldStyle(.roundedBorder)
                        Text("只在需要缩小范围时填写，例如 api.example.com；多个域名用逗号分隔。")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        SettingsDropdownPicker(
                            title: "来源",
                            selection: $model.configuration.mode,
                            options: [
                                SettingsPickerOption("regular", "当前设备（默认）"),
                                SettingsPickerOption("local", "指定 App / 进程"),
                                SettingsPickerOption("reverse", "反向代理"),
                                SettingsPickerOption("upstream", "上游代理"),
                                SettingsPickerOption("wireguard", "手机 WireGuard（待设备验收）"),
                            ],
                            width: 220
                        )
                        if model.configuration.mode == "regular" && model.configuration.listenHost == "127.0.0.1" {
                            Toggle("自动连接系统代理（停止时恢复）", isOn: $model.configuration.useSystemProxy)
                            if model.configuration.useSystemProxy {
                                let services = model.networkServices.isEmpty ? [model.configuration.networkService] : model.networkServices
                                SettingsDropdownPicker(
                                    title: "网络服务",
                                    selection: Binding(get: { model.configuration.automaticallySelectNetworkService != false ? "" : model.configuration.networkService }, set: { value in
                                        model.configuration.automaticallySelectNetworkService = value.isEmpty
                                        if !value.isEmpty { model.configuration.networkService = value }
                                    }),
                                    options: [SettingsPickerOption("", "自动选择当前网络")] + services.map { SettingsPickerOption($0, $0) },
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
                        HStack {
                            Button("查看证书目录") { NSWorkspace.shared.open(CaptureRuntime.directory) }
                            Button("刷新状态") { Task { await model.refreshCertificate() } }
                        }
                    }.padding(.vertical, 10)
                }.frame(height: 410)
            }
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.orange).font(.system(size: 11)) }
            HStack { Spacer(); Button("完成") { model.saveConfiguration(); model.showSetup = false }.buttonStyle(SettingsActionStyle(prominent: true)) }
        }.padding(24).frame(width: 560)
    }
    private var certificateSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("首次使用，安装抓包证书", systemImage: "lock.shield")
                .font(.system(size: 19, weight: .semibold))
            Text("查看 HTTPS 请求需要本机信任抓包证书。点击下方按钮，完成 macOS 授权后会自动开始。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                Label("本机证书已准备好", systemImage: "checkmark.circle.fill").foregroundStyle(SettingsPalette.accent)
                Label( model.installingCertificate ? "请完成系统弹出的授权" : "只需授权一次，以后直接开始", systemImage: "person.crop.circle.badge.checkmark")
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).featureCardStyle()
            if !model.error.isEmpty { Text(model.error).font(.system(size: 12)).foregroundStyle(.orange).textSelection(.enabled) }
            DisclosureGroup("证书详情与手动安装") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("SHA-256：" + model.certificateFingerprint).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                    Text("若系统未完成自动授权，可在钥匙串中安装此证书，将 SSL 信任设为“始终信任”；返回后会自动检测。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("在钥匙串中打开") { openCertificate() }
                }.padding(.top, 8)
            }
            HStack {
                if model.installingCertificate { ProgressView().controlSize(.small); Text("等待系统授权…").foregroundStyle(.secondary) }
                Spacer()
                Button("取消") { model.stop() }.disabled(model.installingCertificate)
                Button("安装并开始") { model.installCertificate() }
                    .buttonStyle(SettingsActionStyle(prominent: true)).disabled(model.installingCertificate)
            }
        }.padding(24).frame(width: 490)
            .interactiveDismissDisabled()
            .task {
                while !Task.isCancelled && model.showCertificate {
                    await model.resumeAfterCertificate()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
    }
    private var sendSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("发送 \(model.sendSnapshot.count) 条请求给 AI").font(.system(size: 18, weight: .semibold))
            Text("材料已固定，本次抓包的新请求不会追加进来。检查正文是否仍有需要删除的信息。") .foregroundStyle(.secondary)
            Toggle("包含可脱敏的 JSON / 表单正文", isOn: $model.includeBody)
            if model.preparingMaterial { ProgressView("正在准备脱敏材料…") }
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.orange).font(.system(size: 11)) }
            TextEditor(text: $model.preview).font(.system(size: 11, design: .monospaced)).frame(height: 330).border(SettingsPalette.border)
            Text("可直接编辑上方材料；切换正文选项会重新生成。非结构化、二进制内容默认不发送。") .font(.system(size: 11)).foregroundStyle(.secondary)
            HStack { Text("约 \(max(1, model.preview.utf8.count / 3)) 输入 Token · \(model.preview.count > 24000 ? "自动分批" : "单批")").foregroundStyle(.secondary); Spacer(); Button("取消") { model.showSend = false }; Button("发送并\(model.delivery == "生成代码" ? "生成代码" : "生成方案")") { model.analyze() }.buttonStyle(SettingsActionStyle(prominent: true)).disabled(model.preparingMaterial || model.preview.isEmpty || model.providerID.isEmpty || model.goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            if model.providerID.isEmpty || model.goal.isEmpty { Text("请先在 AI 区选择模型，并填写数据目标。") .foregroundStyle(.orange).font(.system(size: 11)) }
        }.padding(24).frame(width: 720)
    }
    private var replaySheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑并重放请求").font(.system(size: 18, weight: .semibold))
            HStack {
                SettingsDropdownPicker(
                    selection: $model.replayDraft.method,
                    options: ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].map { SettingsPickerOption($0, $0) },
                    width: nil,
                    compact: true
                )
                TextField("URL", text: $model.replayDraft.url)
            }
            Text("请求头").fontWeight(.medium)
            TextEditor(text: $model.replayHeaders).font(.system(size: 11, design: .monospaced)).frame(height: 130)
            Text("请求正文").fontWeight(.medium)
            TextEditor(text: $model.replayBody).font(.system(size: 11, design: .monospaced)).frame(height: 160).onChange(of: model.replayBody) { _, _ in model.replayBodyEdited = true }
            Text("重放会真实访问上方地址，可能再次创建、修改或删除数据。原始请求保留，结果作为新请求记录。") .font(.system(size: 11)).foregroundStyle(.secondary)
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.orange) }
            if !model.runtime.isRunning {
                HStack { Text(model.active ? model.state.rawValue : "重放引擎未启动").foregroundStyle(.secondary); Spacer()
                    Button("启用重放") { model.startReplayEngine() }.disabled(model.active)
                }
            }
            HStack { Spacer(); Button("取消") { model.showReplay = false }; Button("发送请求") { model.replay() }.buttonStyle(SettingsActionStyle(prominent: true)).disabled(!model.replayDraft.canReplay || !model.canSendReplay) }
        }.padding(24).frame(width: 700)
    }
    private var rulesSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("规则与断点").font(.system(size: 18, weight: .semibold)); Spacer(); Button("添加规则") { model.rules.append(CaptureRule()) }.disabled(model.rules.count >= 50) }
            Text("按列表顺序匹配完整 URL，* 表示任意字符。断点超时自动放行；延迟以秒计。") .font(.system(size: 11)).foregroundStyle(.secondary)
            ScrollView {
                ForEach($model.rules) { $rule in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Toggle("启用", isOn: $rule.enabled)
                            SettingsDropdownPicker(
                                selection: $rule.stage,
                                options: [
                                    SettingsPickerOption("request", "请求"),
                                    SettingsPickerOption("response", "响应"),
                                ],
                                width: nil,
                                compact: true
                            )
                            SettingsDropdownPicker(
                                selection: $rule.kind,
                                options: [
                                    SettingsPickerOption("mock", "Mock"),
                                    SettingsPickerOption("rewrite", "改写"),
                                    SettingsPickerOption("delay", "延迟"),
                                    SettingsPickerOption("breakpoint", "断点"),
                                    SettingsPickerOption("block", "拦截"),
                                ],
                                width: nil,
                                compact: true
                            )
                            Button("删除") { model.rules.removeAll { $0.id == rule.id } }
                        }
                        TextField("URL 匹配", text: $rule.pattern)
                        if rule.kind == "rewrite" {
                            let targetOptions = [
                                SettingsPickerOption("body", "正文"),
                                SettingsPickerOption("header", "Header"),
                            ] + (rule.stage == "request" ? [SettingsPickerOption("url", "URL")] : [])
                            HStack(spacing: 8) {
                                Text("改写内容").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                                SettingsDropdownPicker(
                                    selection: Binding(get: { rule.target ?? "body" }, set: { rule.target = $0 }),
                                    options: targetOptions,
                                    width: nil,
                                    compact: true
                                )
                            }
                            if rule.target == "header" { TextField("Header 名称", text: Binding(get: { rule.headerName ?? "" }, set: { rule.headerName = $0 })) }
                        }
                        if rule.kind == "mock" { TextField("HTTP 状态", value: $rule.status, format: .number.grouping(.never)) }
                        if rule.kind == "delay" || rule.kind == "breakpoint" { TextField(rule.kind == "delay" ? "延迟秒数（最多 30）" : "超时秒数（1–60）", value: $rule.delay, format: .number) }
                        if rule.kind == "mock" || rule.kind == "rewrite" { TextEditor(text: $rule.value).font(.system(size: 11, design: .monospaced)).frame(height: 85) }
                    }.padding(12).featureCardStyle()
                }
            }.frame(height: 390)
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.orange).font(.system(size: 11)) }
            HStack { Spacer(); Button("关闭") { model.showRules = false }; Button("保存并应用") { model.applyRules(dismissOnSuccess: true) }.buttonStyle(SettingsActionStyle(prominent: true)) }
        }.padding(24).frame(width: 780)
    }
    private var historySheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("历史会话").font(.system(size: 18, weight: .semibold))
            if model.sessions.isEmpty {
                FeatureEmptyState(title: "暂无历史会话", subtitle: "每次抓包或导入的会话会自动归档在这里。", icon: "clock.arrow.circlepath")
                    .frame(height: 340)
                    .featureCardStyle()
            } else {
                List(model.sessions) { saved in
                    HStack { VStack(alignment: .leading) { Text(saved.name); Text(Date(timeIntervalSince1970: saved.createdAt).formatted()).font(.system(size: 10)).foregroundStyle(.secondary) }; Spacer(); Button("打开") { Task { await model.openSession(saved) } }.disabled(model.active); Button("对比") { Task { await model.compareSession(saved) } }.disabled(model.active || saved.id == model.session.id); Button("删除") { model.deleteCandidate = saved; model.showDeleteHistory = true }.disabled(model.active) }
                }.frame(height: 340)
            }
            HStack { Spacer(); Button("关闭") { model.showHistory = false } }
        }.padding(24).frame(width: 580)
    }
    private var breakpointBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.breakpoints.keys.sorted(), id: \.self) { id in
                HStack { Text("断点 · " + (model.breakpoints[id] ?? "")).lineLimit(1); Spacer(); Button("编辑") { editingBreakpoint = id; breakpointBody = model.flows.first { $0.id == id }.map { $0.status == 0 ? $0.requestText : $0.responseText } ?? "" }; Button("放行") { model.resolve(id) }; Button("终止") { model.resolve(id, abort: true) } }
            }
            if let id = editingBreakpoint, model.breakpoints[id] != nil {
                TextEditor(text: $breakpointBody).font(.system(size: 11, design: .monospaced)).frame(height: 70)
                Button("应用正文并放行") { model.resolve(id, body: breakpointBody); editingBreakpoint = nil }
            }
        }.padding(10).background(Color.orange.opacity(0.1))
    }
    private var batchSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("批量重放队列").font(.system(size: 18, weight: .semibold))
            Text("按列表顺序逐条发送；总计最多 50 次。遇到失败、超时或取消即停止后续请求。") .foregroundStyle(.secondary)
            ScrollView { ForEach(model.batchSnapshot) { flow in Text("\(flow.method) \(flow.url)").frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) } }.frame(height: 120)
            Stepper("重复 \(model.batchRepeats) 轮 · 共 \(model.batchSnapshot.count * model.batchRepeats) 次", value: $model.batchRepeats, in: 1...5)
            TextField("请求间隔（0.1–30 秒）", value: $model.batchInterval, format: .number)
            DisclosureGroup("变量与顺序依赖") {
                VStack(alignment: .leading) {
                    Text("请求中的 ${name} 将替换为变量值。可从每条响应的 JSON 路径提取值，供下一条请求使用。") .font(.system(size: 11))
                    TextEditor(text: $model.batchVariables).font(.system(size: 11, design: .monospaced)).frame(height: 70)
                    HStack { TextField("提取路径，例如 data.token", text: $model.extractionPath); TextField("变量名，例如 token", text: $model.extractionName) }
                }.padding(.top, 8)
            }
            Text("发送会真实影响目标服务；已发出的请求无法通过取消队列撤销。") .font(.system(size: 11)).foregroundStyle(.secondary)
            if !model.runtime.isRunning {
                HStack { Text(model.active ? model.state.rawValue : "重放引擎未启动").foregroundStyle(.secondary); Spacer()
                    Button("启用重放") { model.startReplayEngine() }.disabled(model.active)
                }
            }
            HStack { Spacer(); Button("取消") { model.showBatch = false }; Button("开始重放") { model.runBatch() }.buttonStyle(SettingsActionStyle(prominent: true)).disabled(!model.canSendReplay || model.batchSnapshot.count * model.batchRepeats > 50) }
        }.padding(24).frame(width: 680)
    }
    private var compareSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("请求对比").font(.system(size: 18, weight: .semibold))
            if !model.sessionComparison.isEmpty {
                ScrollView { Text(model.sessionComparison).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }.frame(height: 450)
            } else {
                CaptureComparisonView(flows: model.compareFlows) { unifiedDiff in
                    model.showCompare = false
                    aiVisible = true
                    model.delivery = "写方案"
                    model.goal = L10n.format("请分析以下两次接口请求的 JSON/Header 差异，列出新增、删除、变更的字段及其对前端联调的潜在影响：\n%@", String(unifiedDiff.prefix(3500)))
                }
                .frame(height: 500)
            }
            HStack { Spacer(); Button("关闭") { model.showCompare = false } }
        }.padding(24).frame(width: 920)
    }

    private var localMockSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Label(L10n.tr("独立本地 Mock 服务"), systemImage: "server.rack")
                    .font(.system(size: 18, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(localMockServer.isRunning ? SettingsPalette.teal : Color.secondary.opacity(0.45))
                        .frame(width: 6, height: 6)
                    Text(localMockServer.isRunning ? L10n.tr("运行中") : L10n.tr("已停止"))
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(localMockServer.isRunning ? SettingsPalette.teal : SettingsPalette.muted)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background((localMockServer.isRunning ? SettingsPalette.teal : Color.primary).opacity(0.08), in: Capsule())
                Spacer()
                HStack(spacing: 6) {
                    Text(L10n.tr("监听端口")).font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("9090", value: $localMockServer.port, format: .number.grouping(.never))
                        .frame(width: 72)
                        .textFieldStyle(.roundedBorder)
                        .disabled(localMockServer.isRunning)
                }
                if localMockServer.isRunning {
                    Button(L10n.tr("停止服务")) { localMockServer.stop() }
                } else {
                    Button(L10n.tr("启动 Mock")) { localMockServer.start() }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                }
            }

            HStack(spacing: 10) {
                Text(L10n.tr("仅绑定 127.0.0.1，无需系统代理与 HTTPS 证书，默认放行 CORS 跨域。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(localMockServer.baseURLString)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                Button(L10n.tr("复制地址")) { copy(localMockServer.baseURLString) }
            }

            if !localMockServer.lastError.isEmpty {
                Text(localMockServer.lastError)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Button(L10n.tr("添加空白路由")) {
                    localMockServer.routes.append(CaptureLocalMockRoute())
                }
                Button(L10n.format("从选中导入 (%@)", String(model.selected.count))) {
                    localMockServer.importFlows(model.selected)
                }
                .disabled(model.selected.isEmpty)
                Spacer()
                Text(L10n.format("共 %@ 条路由 · 命中 %@ 次", String(localMockServer.routes.count), String(localMockServer.recentHits.count)))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                if localMockServer.routes.isEmpty {
                    FeatureEmptyState(
                        title: L10n.tr("暂无本地 Mock 路由"),
                        subtitle: L10n.tr("在抓包列表中选中接口右键「转为本地 Mock 路由」，或点击上方添加空白路由。"),
                        icon: "server.rack"
                    )
                    .frame(height: 280)
                    .featureCardStyle()
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach($localMockServer.routes) { $route in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Toggle("", isOn: $route.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                                    SettingsDropdownPicker(
                                        selection: $route.method,
                                        options: ["GET", "POST", "PUT", "PATCH", "DELETE", "*"].map { SettingsPickerOption($0, $0) },
                                        width: 82,
                                        compact: true
                                    )
                                    TextField("/api/v1/orders/:id", text: $route.pathPattern)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .textFieldStyle(.roundedBorder)
                                    SettingsDropdownPicker(
                                        selection: $route.statusCode,
                                        options: [200, 201, 204, 400, 401, 403, 404, 429, 500, 503].map { SettingsPickerOption($0, "\($0)") },
                                        width: 72,
                                        compact: true
                                    )
                                    HStack(spacing: 4) {
                                        TextField("0", value: $route.delayMs, format: .number.grouping(.never))
                                            .frame(width: 54)
                                            .textFieldStyle(.roundedBorder)
                                        Text("ms").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    }
                                    Text(L10n.format("命中 %@", String(route.hitCount)))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Button(L10n.tr("删除")) {
                                        localMockServer.routes.removeAll { $0.id == route.id }
                                    }
                                }
                                TextEditor(text: $route.responseBody)
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(height: 82)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(SettingsPalette.border))
                            }
                            .padding(10)
                            .featureCardStyle()
                        }
                    }
                }
            }
            .frame(height: 360)

            if !localMockServer.recentHits.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.tr("最近请求日志")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(localMockServer.recentHits.prefix(8)) { hit in
                                HStack(spacing: 8) {
                                    Text(hit.timestamp.formatted(date: .omitted, time: .standard))
                                        .foregroundStyle(.tertiary)
                                    Text(hit.method).foregroundStyle(SettingsPalette.accent)
                                    Text(hit.path).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text("\(hit.statusCode)")
                                        .foregroundStyle(hit.statusCode >= 400 ? .orange : SettingsPalette.teal)
                                    if hit.delayMs > 0 {
                                        Text("+\(hit.delayMs)ms").foregroundStyle(.secondary)
                                    }
                                }
                                .font(.system(size: 10.5, design: .monospaced))
                            }
                        }
                    }
                    .frame(maxHeight: 74)
                    .padding(8)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                }
            }

            HStack {
                Spacer()
                Button(L10n.tr("关闭")) { showLocalMock = false }
            }
        }
        .padding(24)
        .frame(width: 860)
    }
    private var favoriteSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("收藏资料").font(.system(size: 18, weight: .semibold))
            TextField("名称", text: $favoriteTitle)
            TextField("标签 / 收藏夹（用逗号分隔）", text: $favoriteTags)
            TextEditor(text: $favoriteNotes).frame(height: 150)
            HStack { Spacer(); Button("取消") { model.showFavoriteEditor = false }; Button("保存") {
                if var flow = model.editingFavorite { flow.title = String(favoriteTitle.prefix(100)); flow.tags = String(favoriteTags.prefix(500)); flow.notes = String(favoriteNotes.prefix(8000)); model.saveFavoriteMetadata(flow) }
            }.buttonStyle(SettingsActionStyle(prominent: true)) }
        }.padding(24).frame(width: 480)
    }
    private func importCurl() {
        let alert = NSAlert(); alert.messageText = "导入 cURL"; alert.informativeText = "只解析参数，不执行命令，不读取 @文件；不支持 shell 替换、管道或脚本。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 570, height: 100)); field.placeholderString = "curl https://example.com/api"
        alert.accessoryView = field; alert.addButton(withTitle: "导入"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { let flow = try CaptureCurlParser.parse(field.stringValue); Task { await model.importCaptured([flow]) } }
        catch { model.error = error.localizedDescription }
    }
    private func exportPackage() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "capture.oneboard.json"; panel.message = "包含原始请求、规则和消息，请保存在可信位置。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let package = CaptureSessionPackage(flows: model.flows, rules: model.rules, streams: model.streams)
        Task {
            do { try await Task.detached { try package.encoded().write(to: url, options: .atomic) }.value; model.notice = "已导出完整会话包" }
            catch { model.error = error.localizedDescription }
        }
    }
    private func copy(_ text: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        copiedTask?.cancel(); copied = true
        copiedTask = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { copied = false } }
    }
    private func openCertificate() {
        let url = CaptureRuntime.directory.appendingPathComponent("mitmproxy-ca-cert.cer")
        guard FileManager.default.fileExists(atPath: url.path) else { model.error = "请先启动一次引擎生成本机证书"; return }
        NSWorkspace.shared.open(url)
    }
    private func exportFlows(har: Bool) {
        let snapshot = model.selected
        guard !snapshot.isEmpty else { model.error = "请先选择请求"; return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = har ? "capture.har" : "capture.json"; panel.message = "导出包含原始请求与认证信息，请保存在可信位置。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do { try await Task.detached { let data = try har ? CaptureTransfer.har(snapshot) : JSONEncoder().encode(snapshot); try data.write(to: url, options: .atomic) }.value; model.notice = "已导出 \(snapshot.count) 条请求" }
            catch { model.error = error.localizedDescription }
        }
    }
    private func importFlows() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let package = try await Task.detached { try CaptureSessionPackage.read(url) }.value
                if let package {
                    guard await model.importCaptured(package.flows) else { return }
                    model.streams = package.streams; await model.saveImportedStreams(); model.rules = package.rules; model.applyRules()
                    model.notice = "会话包已导入；导入的规则默认关闭，请审查后启用。"
                } else {
                    let loaded = try await Task.detached { try CaptureTransfer.read(url) }.value
                    await model.importCaptured(loaded)
                }
            } catch { model.error = error.localizedDescription }
        }
    }
    private func exportHandoff() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.prompt = "导出到这里"
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let result = model.output, material = model.confirmedMaterial, goal = model.goal
        Task {
            do {
                let folder = try await Task.detached { try CaptureTransfer.handoff(parent: parent, output: result, evidence: material, goal: goal) }.value
                NSWorkspace.shared.activateFileViewerSelecting([folder]); model.notice = "已导出任务书、证据与执行提示"
            } catch { model.error = error.localizedDescription }
        }
    }
}

@MainActor
final class CaptureWindowManager: NSObject, NSWindowDelegate {
    static let shared = CaptureWindowManager()
    private var window: NSWindow?
    private(set) var model: CaptureViewModel?
    private var deferredReleaseTask: Task<Void, Never>?

    func show() {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        if window == nil {
            let model = CaptureViewModel(); self.model = model
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 830), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.delegate = self
            w.title = L10n.tr("网络抓包"); w.isReleasedWhenClosed = false; w.minSize = NSSize(width: 920, height: 680)
            w.isMovableByWindowBackground = false
            let host = NSHostingView(rootView: CaptureWorkbenchView(model: model)); host.sizingOptions = []
            w.contentView = host; w.center(); window = w

        }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model?.cancelAnalysis()
        scheduleDeferredReleaseIfIdle()
    }

    private func scheduleDeferredReleaseIfIdle() {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.window?.isVisible != true, self.model?.runtime.isRunning != true else { return }
            self.window?.delegate = nil
            self.window?.contentView = nil
            self.window = nil
            self.model = nil
            self.deferredReleaseTask = nil
        }
    }

    func shutdown() async {
        deferredReleaseTask?.cancel()
        deferredReleaseTask = nil
        await model?.shutdown()
    }
}
