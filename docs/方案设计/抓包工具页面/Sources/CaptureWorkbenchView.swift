import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 可迁入 OneBoardKit 的原生页面；演示模型可替换为正式协调器。
@MainActor
struct CaptureWorkbenchView: View {
    @ObservedObject var model: CaptureDesignModel
    @State private var hoveredFlowID: Int?
    @State private var copiedValue = ""
    @State private var showAdvanced = false
    @State private var showAnalysis = true
    @State private var analysisDesired = true
    @State private var panelVisible = true
    @State private var panelTask: Task<Void, Never>?
    @State private var copyTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var motionReduced: Bool { systemReduceMotion || model.reduceMotionPreview }
    @FocusState private var searchFocused: Bool

    // 只用于独立渲染设计稿；正式窗口直接使用 body。
    func designScreen(_ name: String) -> AnyView {
        switch name {
        case "send": return AnyView(sendPreview)
        case "replay": return AnyView(replaySheet)
        case "rules": return AnyView(rulesSheet)
        case "settings": return AnyView(settingsSheet)
        case "sessions": return AnyView(sessionsSheet)
        default: return AnyView(self)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            beginnerGuide
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 156)
                Divider()
                HSplitView {
                    trafficPane.frame(minWidth: 460, idealWidth: 740)
                    if showAnalysis {
                        analysisPane.frame(minWidth: 350, idealWidth: 380, maxWidth: 410)
                            .opacity(panelVisible ? 1 : 0)
                            .offset(x: panelVisible || motionReduced ? 0 : 12)
                            .allowsHitTesting(analysisDesired)
                            .accessibilityHidden(!analysisDesired)
                    }
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: 1040, minHeight: 700)
        .background(SettingsPalette.canvas)
        .foregroundStyle(SettingsPalette.ink)
        .font(.system(size: 12))
        .buttonStyle(SettingsActionStyle())
        .tint(SettingsPalette.accent)
        .preferredColorScheme(model.darkMode ? .dark : .light)
        .transaction { transaction in
            if motionReduced { transaction.animation = nil; transaction.disablesAnimations = true }
        }
        .sheet(isPresented: $model.showSendPreview) { sendPreview }
        .sheet(isPresented: $model.showSettings) { settingsSheet }
        .sheet(isPresented: $model.showReplay) { replaySheet }
        .sheet(isPresented: $model.showRules) { rulesSheet }
        .sheet(isPresented: $model.showSessions) { sessionsSheet }
        .alert("清空当前会话？", isPresented: $model.showClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { model.clear() }
        } message: { Text("清除当前演示请求与分析结果。正式版应保留独立收藏快照。") }
        .onChange(of: model.modelName) { _, _ in model.invalidate() }
        .onChange(of: model.includeBody) { _, _ in model.invalidate() }
        .onChange(of: model.goal) { _, _ in model.invalidate() }
        .onChange(of: motionReduced) { _, reduced in
            if reduced {
                panelTask?.cancel()
                showAnalysis = analysisDesired
                panelVisible = true
            }
        }
        .onDisappear { panelTask?.cancel(); copyTask?.cancel(); model.invalidate() }
    }

    private func setAnalysisVisible(_ target: Bool) {
        panelTask?.cancel()
        analysisDesired = target
        if motionReduced {
            showAnalysis = target; panelVisible = true
            return
        }
        if target {
            let wasMounted = showAnalysis
            showAnalysis = true
            if wasMounted {
                withAnimation(CaptureMotion.enter) { panelVisible = true }
            } else {
                panelVisible = false
                panelTask = Task {
                    try? await Task.sleep(for: .milliseconds(16))
                    guard !Task.isCancelled else { return }
                    withAnimation(CaptureMotion.enter) { panelVisible = true }
                }
            }
        } else {
            withAnimation(CaptureMotion.exit) { panelVisible = false }
            panelTask = Task {
                try? await Task.sleep(for: .seconds(CaptureMotion.exitDuration))
                guard !Task.isCancelled else { return }
                showAnalysis = false
            }
        }
    }

    private var beginnerGuide: some View {
        HStack(spacing: 18) {
            Label("1  开始抓包", systemImage: "play.circle")
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            Label("2  操作网页或 App", systemImage: "cursorarrow.click")
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            Label("3  交给 AI", systemImage: "sparkles")
            Spacer(minLength: 0)
            Text(model.runState == .recording ? "操作完成后停止，再发送给 AI" : "示例体验 · 选请求，再描述你想要的数据")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }.font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(SettingsPalette.surface)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "network").font(.system(size: 23, weight: .medium))
                .foregroundStyle(SettingsPalette.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("网络抓包").font(.system(size: 18, weight: .semibold))
                Text("OneBoard / 开发工具").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            badge("交互原型 · 模拟数据", color: .secondary)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Circle().fill(model.runState == .recording ? Color.green : Color.orange).frame(width: 6, height: 6)
                Text(model.runState.rawValue).font(.system(size: 11, weight: .medium))
            }
            if model.runState == .stopped {
                Button { model.runState = .recording; model.notice = "演示记录已开启；可用“载入示例”添加请求。" } label: {
                    Label("开始抓包", systemImage: "play.fill")
                }.buttonStyle(SettingsActionStyle(prominent: true))
            } else {
                Button {
                    model.runState = model.runState == .paused ? .recording : .paused
                } label: {
                    Label(model.runState == .paused ? "继续记录" : "暂停记录",
                          systemImage: model.runState == .paused ? "play.fill" : "pause.fill")
                }
                Button { model.stop() } label: { Label("停止", systemImage: "stop.fill") }
            }
            FeaturePanelIconButton(icon: model.darkMode ? "sun.max" : "moon", title: "切换深浅色") { model.darkMode.toggle() }
            FeaturePanelIconButton(icon: "sidebar.right", title: analysisDesired ? "收起 AI 面板" : "展开 AI 面板", selected: analysisDesired) { setAnalysisVisible(!analysisDesired) }
            FeaturePanelIconButton(icon: "slider.horizontal.3", title: "抓包设置") { model.showSettings = true }
        }.padding(.horizontal, 20).padding(.vertical, 10)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionLabel("工作区").padding(.top, 18)
            nav("全部请求", icon: "tray.full", count: model.flows.count)
            nav("商品接口", icon: "curlybraces", count: model.flows.filter(\.isProduct).count)
            nav("异常请求", icon: "exclamationmark.circle", count: model.flows.filter { $0.status >= 400 }.count)
            sectionLabel("资料库").padding(.top, 16)
            nav("我的收藏", icon: "star", count: model.favoriteIDs.count)
            nav("重放记录", icon: "arrow.clockwise", count: model.replayLinks.count)
            sideButton("历史会话", icon: "clock.arrow.circlepath") { model.showSessions = true }
            DisclosureGroup("高级工具", isExpanded: $showAdvanced) {
                sideButton("规则与断点", icon: "switch.2") { model.showRules = true }
                sideButton("设备与证书", icon: "lock.shield") { model.showSettings = true }
            }.font(.system(size: 11)).padding(.top, 16)
            Spacer(minLength: 12)
            Text("先用示例走一遍流程，再连接网页或 App。")
                .font(.system(size: 11)).foregroundStyle(.secondary).padding(8)
            Button("载入示例") { model.reset() }.frame(maxWidth: .infinity)
                .padding(.top, 6).help("重置为内置的六条模拟请求")
        }.padding(.horizontal, 10).padding(.bottom, 14)
    }

    private func nav(_ title: String, icon: String, count: Int) -> some View {
        Button { model.scope = title } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 17)
                Text(title).lineLimit(1)
                Spacer(minLength: 2)
                Text("\(count)").monospacedDigit().font(.system(size: 11)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(FeatureSelectionStyle(selected: model.scope == title))
    }
    private func sideButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(FeatureSelectionStyle(selected: false))
    }

    private var trafficPane: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.scope).font(.system(size: 15, weight: .semibold))
                Text("\(model.visible.count)").foregroundStyle(.secondary)
                Spacer()
                Button { model.operationMarked.toggle() } label: {
                    Label(model.operationMarked ? "结束标记" : "标记操作", systemImage: "flag")
                }.help("演示操作范围标记；正式版按时间区间筛选")
                Menu {
                    Button("导出演示请求 JSON…") { exportJSON() }
                    Button("导入演示请求 JSON…") { importJSON() }
                    Button("保存会话") { model.showSessions = true }
                    Divider()
                    Button("清空当前会话", role: .destructive) { model.showClear = true }
                } label: { Image(systemName: "ellipsis").frame(width: 20) }
                .menuStyle(.borderlessButton).fixedSize().help("会话和导入导出")
            }.padding(16)
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索域名、路径…", text: $model.query).textFieldStyle(.plain)
                        .accessibilityLabel("搜索请求").focused($searchFocused)
                    Button("搜索") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).hidden().frame(width: 0, height: 0)
                    if !model.query.isEmpty {
                        Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("清除搜索")
                    }
                }.padding(.horizontal, 10).frame(height: 30).background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(searchFocused ? SettingsPalette.accent : SettingsPalette.border, lineWidth: searchFocused ? 1.5 : 1))
                Picker("类型", selection: $model.filter) {
                    ForEach(["全部", "JSON", "异常"], id: \.self) { Text($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 155)
            }.padding(.horizontal, 16).padding(.bottom, 12)
            selectionBar
            Divider()
            VSplitView {
                requestList.frame(minHeight: 175, idealHeight: 290)
                requestDetail.frame(minHeight: 235, idealHeight: 350)
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 7) {
            Menu {
                Button("全选筛选结果（\(model.visible.count) 条）") { model.selectVisible() }
                Button("全选当前会话（\(model.flows.count) 条）") { model.selectAll() }
                Button("取消全部选择") { model.deselectAll() }
            } label: { Label("调整范围", systemImage: "checklist") }
            .menuStyle(.borderlessButton).fixedSize()
            Text(model.selected.count == model.flows.count && !model.flows.isEmpty ? "本次全部 · \(model.selected.count) 条" : "已选 \(model.selected.count) 条").monospacedDigit().foregroundStyle(SettingsPalette.accent)
            if model.hiddenSelectionCount > 0 {
                Text("含 \(model.hiddenSelectionCount) 条隐藏项").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { model.favoriteSelected() } label: { Image(systemName: "star") }
                .disabled(model.selected.isEmpty).help("收藏选中请求").accessibilityLabel("收藏选中请求")
            Button { setAnalysisVisible(true); model.showSendPreview = true } label: { Label("发送 AI", systemImage: "sparkles") }
                .buttonStyle(SettingsActionStyle(prominent: true)).disabled(model.selected.isEmpty)
        }.padding(.horizontal, 16).padding(.bottom, 10)
    }

    private var requestList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("方法").frame(width: 42, alignment: .leading)
                Text("请求 / 参数")
                Spacer()
                Text("状态").frame(width: 40)
                Text("耗时").frame(width: 52, alignment: .trailing)
            }.font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                .padding(.leading, 48).padding(.trailing, 16).padding(.vertical, 9)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if model.visible.isEmpty {
                        FeatureEmptyState(title: model.flows.isEmpty ? "等待请求" : "没有匹配的请求",
                            subtitle: model.flows.isEmpty ? "点击“载入示例”体验页面。真实引擎尚未接入。" : "调整搜索、类型或左侧范围。", icon: "line.3.horizontal.decrease.circle")
                    }
                    ForEach(model.visible) { flow in flowRow(flow) }
                }
            }
        }.background(SettingsPalette.surface)
    }

    private func flowRow(_ flow: CaptureDesignFlow) -> some View {
        HStack(spacing: 8) {
            Button { model.toggleSelection(flow) } label: {
                Image(systemName: model.selectedIDs.contains(flow.id) ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14)).foregroundStyle(model.selectedIDs.contains(flow.id) ? SettingsPalette.accent : .secondary)
                    .frame(width: 24, height: 38).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("选择请求 \(flow.id)")
                .accessibilityAddTraits(model.selectedIDs.contains(flow.id) ? .isSelected : [])
            Button { model.focus(flow) } label: {
                HStack(spacing: 8) {
                    Text(flow.method).font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(flow.method == "GET" ? SettingsPalette.accent : Color.orange)
                        .frame(width: 42, height: 24)
                        .background((flow.method == "GET" ? SettingsPalette.accent : Color.orange).opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(flow.path.components(separatedBy: "?").first ?? flow.path)
                                .font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            if model.favoriteIDs.contains(flow.id) {
                                Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.orange).accessibilityLabel("已收藏")
                            }
                        }
                        Text(flow.path.contains("?") ? String(flow.path.split(separator: "?", maxSplits: 1).last!) : "\(flow.host) · \(flow.kind)")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text("\(flow.status)").font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(flow.status >= 400 ? Color.orange : Color.secondary).frame(width: 40)
                    Text("\(flow.duration) ms").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("#\(flow.id) · \(flow.url)")
                .accessibilityAddTraits(model.focusedID == flow.id ? .isSelected : [])
        }.padding(.leading, 12).padding(.trailing, 16).padding(.vertical, 5)
            .background(model.focusedID == flow.id ? SettingsPalette.accent.opacity(0.09) : hoveredFlowID == flow.id ? SettingsPalette.hover : Color.clear)
            .onHover { hovering in
                withAnimation(motionReduced ? nil : CaptureMotion.feedback) {
                    hoveredFlowID = hovering ? flow.id : nil
                }
            }
            .contextMenu {
                Button("查看请求") { model.focus(flow) }
                Button(model.favoriteIDs.contains(flow.id) ? "取消收藏" : "收藏") { model.toggleFavorite(flow.id) }
                Button("编辑并重放") { model.focus(flow); model.prepareReplay() }
                Button("仅分析此请求") { model.invalidate(); model.selectedIDs = [flow.id]; model.showSendPreview = true }
            }
    }

    @ViewBuilder private var requestDetail: some View {
        if let flow = model.focused {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("请求详情").font(.system(size: 13, weight: .semibold))
                    Text("#\(flow.id)").foregroundStyle(.secondary)
                    Spacer()
                    FeaturePanelIconButton(icon: model.favoriteIDs.contains(flow.id) ? "star.fill" : "star", title: "收藏当前请求") { model.toggleFavorite(flow.id) }
                    Button { copy(model.curl, notice: "已复制脱敏 cURL 示例。") } label: { Image(systemName: copiedValue == model.curl ? "checkmark" : "doc.on.doc") }.help("复制 cURL").accessibilityLabel("复制 cURL")
                    Button { model.prepareReplay() } label: { Label("重放", systemImage: "arrow.clockwise") }
                }.padding(.horizontal, 16).padding(.top, 12)
                Text(flow.url).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled).lineLimit(2).padding(.horizontal, 16).padding(.vertical, 10)
                HStack(spacing: 3) {
                    ForEach(["概览", "请求", "响应", "时间线"], id: \.self) { tab in
                        Button(tab) { model.detailTab = tab }.buttonStyle(FeatureSelectionStyle(selected: model.detailTab == tab))
                    }
                    Spacer()
                    Text("\(flow.kind) · \(flow.size)").font(.system(size: 10)).foregroundStyle(.secondary)
                }.padding(.horizontal, 12).padding(.bottom, 8)
                Divider()
                GeometryReader { viewport in
                ScrollView([.vertical, .horizontal]) {
                    Group {
                        if model.detailTab == "概览" {
                            VStack(alignment: .leading, spacing: 14) {
                                keyValue("方法", flow.method); keyValue("状态", "\(flow.status)")
                                keyValue("协议", "HTTP/2 · 演示"); keyValue("时间", flow.time)
                                keyValue("正文", "\(flow.kind) · \(flow.size)")
                                keyValue("认证", "Bearer · 已脱敏")
                                if let original = model.replayLinks[flow.id] { keyValue("来源", "重放自 #\(original)") }
                            }
                        } else if model.detailTab == "时间线" {
                            VStack(alignment: .leading, spacing: 16) {
                                keyValue("开始", flow.time)
                                keyValue("DNS / TCP / TLS", "未采集")
                                keyValue("总耗时", "\(flow.duration) ms")
                                Text("设计数据只有总耗时；未知阶段不填充估算值。").foregroundStyle(.secondary)
                            }
                        } else {
                            codeText(model.detailTab == "响应" ? flow.response : flow.request)
                        }
                    }.padding(16).frame(minWidth: viewport.size.width, alignment: .topLeading)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(SettingsPalette.surface)
                }
            }
        } else {
            FeatureEmptyState(title: "选择请求查看详情", subtitle: "点击行查看，勾选框用于批量操作。", icon: "cursorarrow.click")
                .frame(maxHeight: .infinity)
        }
    }

    private var analysisPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("AI 接口分析", systemImage: "sparkles").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(model.selected.count) 条请求").monospacedDigit().font(.system(size: 11)).foregroundStyle(.secondary)
            }.padding(16)
            VStack(alignment: .leading, spacing: 10) {
                Picker("交付方式", selection: $model.deliveryMode) {
                    ForEach(["生成代码", "技术方案", "项目实现"], id: \.self) { Text($0 == "技术方案" ? "写方案" : $0 == "项目实现" ? "帮我实现" : $0).tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
                Text(model.deliveryMode == "生成代码" ? "生成可复制的接口调用代码。" : model.deliveryMode == "技术方案" ? "生成任务书，交给 Codex 或 Claude Code 实现。" : "选择项目，查看 AI 的修改步骤与结果。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Picker("模型", selection: $model.modelName) {
                    Text("已配置模型 · 演示").tag("已配置模型 · 演示")
                    Text("另一个模型 · 演示").tag("另一个模型 · 演示")
                }.frame(maxWidth: .infinity, alignment: .leading)
                TextField("想获取什么数据？", text: $model.goal, axis: .vertical)
                    .font(.system(size: 12)).lineLimit(2...3).textFieldStyle(.plain).padding(12)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(SettingsPalette.border))
                    .accessibilityLabel("AI 分析目标")
                HStack {
                    Label("凭据脱敏", systemImage: "checkmark.shield").font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer()
                    Button("发送预览") { model.showSendPreview = true }.buttonStyle(.borderless)
                        .disabled(model.selected.isEmpty)
                }
            }.padding(.horizontal, 16).padding(.bottom, 12)
            if model.deliveryMode == "生成代码" {
            HStack(spacing: 3) {
                Button("分析") { model.analysisTab = "分析" }.buttonStyle(FeatureSelectionStyle(selected: model.analysisTab == "分析"))
                Button(model.deliveryMode == "生成代码" ? "代码" : "交付") { model.analysisTab = "代码" }.buttonStyle(FeatureSelectionStyle(selected: model.analysisTab == "代码"))
                Spacer()
                if model.analysisState == .ready { badge("示例 · 未执行", color: .secondary) }
            }.padding(.horizontal, 12).padding(.bottom, 8)
            } else {
                HStack {
                    Text("交付预览").font(.system(size: 12, weight: .medium))
                    Spacer()
                    badge("示例 · 未执行", color: .secondary)
                }.padding(.horizontal, 16).padding(.bottom, 12)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    analysisContent
                        .modifier(CaptureResultReveal(revision: model.analysisRevision, reduced: motionReduced))
                    if model.analysisTab == "分析" {
                        ForEach(model.replies) { reply in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(reply.question).fontWeight(.medium)
                                Text(reply.answer).foregroundStyle(.secondary).lineSpacing(4)
                            }.padding(12).featureCardStyle()
                        }
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: .infinity)
            Divider()
            HStack(alignment: .bottom, spacing: 8) {
                TextField("追问接口、分页或字段…", text: $model.followup, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...3).padding(10)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                    .onSubmit { submitFollowup() }
                Button { submitFollowup() } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(SettingsActionStyle(prominent: true)).accessibilityLabel("发送追问")
                    .disabled(model.analysisState != .ready || model.followup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(12)
        }.background(SettingsPalette.canvas)
    }

    private func submitFollowup() {
        guard model.analysisState == .ready else { return }
        model.analysisTab = "分析"; model.sendFollowup()
    }

    @ViewBuilder private var analysisContent: some View {
        switch model.analysisState {
        case .idle:
            FeatureEmptyState(title: "分析选中的请求", subtitle: "将搜索和翻页请求一起发送，帮助识别参数变化与数据关系。", icon: "sparkles")
            Button("预览并分析") { model.showSendPreview = true }
                .buttonStyle(SettingsActionStyle(prominent: true)).disabled(model.selected.isEmpty)
        case .working:
            CaptureAnalysisLoading(visible: model.analysisActivityVisible) { model.invalidate() }
        case .failed:
            Label("模型暂时不可用", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            Text("演示错误状态。请求材料仍保留，抓包不受影响。").foregroundStyle(.secondary)
            Button("重试演示") { model.simulateFailure = false; model.analyze() }
        case .ready:
            if model.deliveryMode == "项目实现" {
                projectDelivery
            } else if model.deliveryMode == "技术方案" {
                documentDelivery
            } else if model.analysisTab == "代码" {
                HStack {
                    Picker("语言", selection: $model.language) {
                        ForEach(["Python", "cURL", "JavaScript", "Java"], id: \.self) { Text($0) }
                    }.labelsHidden().frame(width: 120)
                    Spacer()
                    Button { copy(model.code, notice: "已复制 \(model.language) 演示代码。") } label: {
                        Label(copiedValue == model.code ? "已复制" : "复制", systemImage: copiedValue == model.code ? "checkmark" : "doc.on.doc")
                    }
                }
                Text("示例域名需替换；凭据从环境变量读取。").font(.system(size: 11)).foregroundStyle(.secondary)
                ScrollView(.horizontal) { codeText(model.code).padding(12) }
                    .frame(maxWidth: .infinity, alignment: .leading).featureCardStyle()
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    Text(model.title).font(.system(size: 17, weight: .semibold))
                    Text(model.productsOnly ? "data.items 是商品数组，可提取名称、价格和链接。" : "以下为界面示例，正式结果由所选模型生成。")
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(4)
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(model.selected) { flow in
                                Button("#\(flow.id) \(flow.method)") { model.focus(flow) }
                                    .buttonStyle(FeatureSelectionStyle(selected: model.focusedID == flow.id))
                                    .help("查看证据请求 #\(flow.id)")
                            }
                        }
                    }
                }
                Divider()
                if model.productsOnly {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("调用参数", systemImage: "slider.horizontal.3").fontWeight(.semibold)
                        keyValue("keyword", "keyboard")
                        keyValue("page", model.selected.count > 1 ? "1 → 2 · 两条样本" : "1 · 待补充分页")
                        keyValue("limit", "20")
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Label("认证与分页", systemImage: "key.horizontal").fontWeight(.semibold)
                        Text("Bearer Token 从 API_TOKEN 读取。")
                        Text(model.selected.count > 1 ? "样本证明 page 参数发生变化；完整翻页规则仍需调用验证。" : "补抓下一页请求后，再判断分页规则。")
                            .foregroundStyle(.secondary).lineSpacing(4)
                    }.font(.system(size: 12))
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("提取为 CSV").fontWeight(.semibold)
                            Text("name · price · url").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("查看代码") { model.analysisTab = "代码" }.buttonStyle(SettingsActionStyle(prominent: true))
                    }.padding(12).featureCardStyle()
                } else {
                    Text("检查选中请求的状态和正文，确认它们是否属于同一次操作。异常请求需要先解决认证或参数问题。")
                        .foregroundStyle(.secondary).lineSpacing(4)
                    Button("查看代码示例") { model.analysisTab = "代码" }
                }
            }
        }
    }

    private var documentDelivery: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("可交接的实现任务书", systemImage: "doc.text").font(.system(size: 16, weight: .semibold))
            Text("将本次抓包证据与实现要求一起交给 Codex 或 Claude Code。").foregroundStyle(.secondary).lineSpacing(4)
            VStack(alignment: .leading, spacing: 12) {
                deliveryRow("1", "接口证据", "请求、响应、参数差异与编号")
                deliveryRow("2", "实现要求", "目标行为、凭据、分页与错误处理")
                deliveryRow("3", "工程适配", "先读取目标项目约定，再确定文件位置")
                deliveryRow("4", "验收标准", "测试要求、未验证事项与改动清单")
            }.padding(14).featureCardStyle()
            HStack {
                Button { copy(model.handoffDocument, notice: "已复制演示任务书。") } label: {
                    Label(copiedValue == model.handoffDocument ? "已复制" : "复制任务书", systemImage: copiedValue == model.handoffDocument ? "checkmark" : "doc.on.doc")
                }
                Button("导出 Markdown…") { exportHandoff() }.buttonStyle(SettingsActionStyle(prominent: true))
            }
            DisclosureGroup("查看完整任务书") {
                Text(model.handoffDocument).font(.system(size: 11)).lineSpacing(4).textSelection(.enabled).padding(.top, 8)
            }
            Text("当前为示例任务书，未调用模型。").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private var projectDelivery: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("在目标项目中实现", systemImage: "folder.badge.gearshape").font(.system(size: 16, weight: .semibold))
            Text("让编码执行器读取项目、修改代码并返回差异与验证结果。").foregroundStyle(.secondary).lineSpacing(4)
            VStack(alignment: .leading, spacing: 12) {
                Picker("执行器", selection: $model.executor) { Text("Codex").tag("Codex"); Text("Claude Code").tag("Claude Code") }
                Divider()
                HStack {
                    Label("目标项目", systemImage: "folder")
                    Spacer()
                    Button(model.targetProject.isEmpty ? "选择目录…" : "更改…") { chooseProject() }
                }
                Text(model.targetProject.isEmpty ? "尚未选择项目" : model.targetProject)
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                Text("待检查分支与已有改动").font(.system(size: 10)).foregroundStyle(.secondary)
            }.padding(14).featureCardStyle()
            Button { model.implementationPreviewStarted = true } label: {
                Label("预览实现流程 · 不执行", systemImage: "play.fill")
            }.buttonStyle(SettingsActionStyle(prominent: true)).disabled(model.targetProject.isEmpty)
            if model.implementationPreviewStarted {
                VStack(alignment: .leading, spacing: 12) {
                    Text("执行流程预览").fontWeight(.semibold)
                    deliveryRow("1", "检查工程", "目录、分支、约定、未提交改动")
                    deliveryRow("2", "实现功能", "由 \(model.executor) 在授权范围内执行")
                    deliveryRow("3", "验证与审查", "改动文件、测试结果、代码 diff")
                    Text("以上均为待执行步骤；当前没有启动执行器或修改项目。").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Button("先导出任务书") { exportHandoff() }
            Text("正式版可在本面板查看进度、取消、处理权限请求与审查改动。").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func deliveryRow(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number).font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20)
                .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func chooseProject() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false; panel.prompt = "选择项目"
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            model.targetProject = url.path
            model.implementationPreviewStarted = false
        }
    }
    private func exportHandoff() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "接口实现任务书.md"
        let snapshot = model.handoffDocument
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do { try snapshot.write(to: url, atomically: true, encoding: .utf8); model.notice = "已导出演示任务书。" }
            catch { model.notice = "导出失败：\(error.localizedDescription)" }
        }
    }

    private func codeText(_ source: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text((1...max(1, source.components(separatedBy: "\n").count)).map(String.init).joined(separator: "\n"))
                .foregroundStyle(.tertiary).multilineTextAlignment(.trailing).accessibilityHidden(true)
            Text(source).textSelection(.enabled).foregroundStyle(SettingsPalette.ink)
        }.font(.system(size: 12, design: .monospaced)).lineSpacing(5)
            .fixedSize(horizontal: true, vertical: true)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(model.notice.isEmpty ? "\(model.flows.count) 条请求  ·  本地演示会话  ·  未连接抓包引擎或 AI" : model.notice)
                .lineLimit(1).help(model.notice)
            Spacer(minLength: 8)
            if model.operationMarked { Label("操作标记中", systemImage: "flag.fill").foregroundStyle(SettingsPalette.accent) }
            Text("查看 #\(model.focusedID)  /  勾选 \(model.selected.count) 条")
        }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 30)
    }

    private var sendPreview: some View {
        sheetShell("发送给 AI", subtitle: "只发送已勾选请求；当前为本地模拟，不访问模型。") {
            VStack(alignment: .leading, spacing: 14) {
                HStack { keyValue("目标模型", model.modelName); Spacer(); badge("\(model.selected.count) 条请求", color: SettingsPalette.accent) }
                Text("\(model.evidence) · 隐藏选中项 \(model.hiddenSelectionCount) 条").font(.system(size: 11)).foregroundStyle(.secondary)
                Toggle("包含响应正文样本", isOn: $model.includeBody).toggleStyle(.switch)
                Label("Authorization / Cookie 等值使用占位符。正式版将显示实际供应商与 token 预算。", systemImage: "checkmark.shield")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                ScrollView([.vertical, .horizontal]) {
                    Text(model.payload).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding(12)
                }.frame(height: 300).frame(maxWidth: .infinity, alignment: .leading).featureCardStyle()
                HStack {
                    Toggle("演示模型失败", isOn: $model.simulateFailure).toggleStyle(.checkbox)
                    Spacer()
                    Button("取消") { model.showSendPreview = false }.keyboardShortcut(.cancelAction)
                    Button("发送 \(model.selected.count) 条 · 演示") { model.analyze() }
                        .buttonStyle(SettingsActionStyle(prominent: true)).disabled(model.selected.isEmpty).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var replaySheet: some View {
        sheetShell("编辑并重放", subtitle: "原请求保持不变，新记录关联来源；演示只生成本地模拟响应。") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("方法", selection: $model.replayMethod) { ForEach(["GET", "POST", "PUT", "PATCH", "DELETE"], id: \.self) { Text($0) } }.labelsHidden().frame(width: 105)
                    TextField("https://…", text: $model.replayURL).textFieldStyle(.roundedBorder).accessibilityLabel("重放 URL")
                }
                Text("请求头").fontWeight(.semibold)
                TextEditor(text: $model.replayHeaders).font(.system(size: 11, design: .monospaced)).frame(height: 80).border(SettingsPalette.border)
                Text("请求正文").fontWeight(.semibold)
                TextEditor(text: $model.replayBody).font(.system(size: 11, design: .monospaced)).frame(height: 105).border(SettingsPalette.border)
                Label("正式版每次手动发送一次，不自动重试写操作。占位凭据需在本机补充。", systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if !model.replayMessage.isEmpty { Text(model.replayMessage).foregroundStyle(SettingsPalette.accent) }
                HStack {
                    if !model.validReplay { Text("请输入有效的 HTTP/HTTPS 地址。").foregroundStyle(.orange) }
                    Spacer()
                    Button("完成") { model.showReplay = false }.keyboardShortcut(.cancelAction)
                    Button("发送一次 · 模拟") { model.replay() }.buttonStyle(SettingsActionStyle(prominent: true)).disabled(!model.validReplay)
                }
            }
        }
    }

    private var settingsSheet: some View {
        sheetShell("抓包设置", subtitle: "以下操作只改变原型状态，不修改系统配置或安装证书。") {
            VStack(alignment: .leading, spacing: 16) {
                analysisCard("接入方式", icon: "network") {
                    Picker("模式", selection: $model.mode) {
                        ForEach(["指定客户端", "系统代理", "指定应用", "移动设备"], id: \.self) { Text($0) }
                    }
                    if model.mode == "指定应用" {
                        Picker("应用 · 演示", selection: $model.chosenApp) {
                            ForEach(["Safari", "Chrome", "目标 App"], id: \.self) { Text($0) }
                        }
                        Text("正式版按真实进程枚举；不保证所有 App 能解密。").foregroundStyle(.secondary)
                    } else if model.mode == "移动设备" {
                        Text("正式版展示局域网地址、配对二维码和设备信任步骤，连接后再显示已连接。").foregroundStyle(.secondary)
                    } else { keyValue("本机地址", "127.0.0.1:8899 · 演示") }
                }
                analysisCard("HTTPS 解密", icon: "lock.shield") {
                    Toggle("启用域名限定解密", isOn: $model.httpsEnabled).toggleStyle(.switch)
                    TextField("例如 api.example.com", text: $model.domains).textFieldStyle(.roundedBorder)
                    HStack {
                        Text(model.certificateState).foregroundStyle(.secondary)
                        Spacer()
                        Button(model.certificateState.hasPrefix("已") ? "模拟移除" : "模拟信任") {
                            model.certificateState = model.certificateState.hasPrefix("已") ? "未信任 · 演示" : "已信任 · 演示"
                        }
                    }
                }
                analysisCard("动效与原型", icon: "accessibility") {
                    Toggle("预览减少动态效果", isOn: $model.reduceMotionPreview).toggleStyle(.switch)
                    Text("上游代理、资源限额、证书详情和设备配对的正式行为见方案文档。主页面深浅色可独立切换。").foregroundStyle(.secondary)
                }
                HStack { Spacer(); Button("完成") { model.showSettings = false }.buttonStyle(SettingsActionStyle(prominent: true)).keyboardShortcut(.defaultAction) }
            }
        }
    }

    private var rulesSheet: some View {
        sheetShell("规则与断点", subtitle: "配置页面演示。保存仅保留在内存，不改写任何网络请求。") {
            VStack(alignment: .leading, spacing: 14) {
                Picker("类型", selection: $model.ruleKind) {
                    ForEach(["断点", "Mock", "重写", "限速"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                TextField("域名与路径匹配", text: $model.ruleMatch).textFieldStyle(.roundedBorder)
                if model.ruleKind == "断点" {
                    Text("请求发送前暂停，超时默认放行；正式版队列支持单条放行/终止和明确的批量处理。").foregroundStyle(.secondary)
                    TextField("超时秒数", text: $model.ruleTimeout).textFieldStyle(.roundedBorder)
                } else {
                    Text(model.ruleKind == "Mock" ? "模拟响应正文" : model.ruleKind == "限速" ? "示例：延迟 300 ms，下载 100 KB/s" : "示例：将请求头 X-Debug 设置为 1")
                    TextEditor(text: $model.ruleValue).font(.system(size: 11, design: .monospaced)).frame(height: 170).border(SettingsPalette.border)
                }
                Toggle("启用此规则 · 演示", isOn: $model.ruleEnabled).toggleStyle(.switch)
                if !model.savedRule.isEmpty { Label(model.savedRule, systemImage: "checkmark.circle").foregroundStyle(SettingsPalette.accent) }
                HStack {
                    Spacer()
                    Button("关闭") { model.showRules = false }
                    Button("保存规则") { model.savedRule = "已保存 \(model.ruleKind) 演示配置，未应用到网络。" }
                        .buttonStyle(SettingsActionStyle(prominent: true)).disabled(model.ruleMatch.isEmpty)
                }
            }
        }
    }

    private var sessionsSheet: some View {
        sheetShell("会话资料库", subtitle: "演示保存状态；正式版持久化、收藏快照与会话删除相互独立。") {
            VStack(alignment: .leading, spacing: 16) {
                TextField("会话名称", text: $model.sessionName).textFieldStyle(.roundedBorder)
                HStack {
                    Image(systemName: "tray.full").foregroundStyle(SettingsPalette.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.sessionName.isEmpty ? "未命名会话" : model.sessionName).fontWeight(.semibold)
                        Text("\(model.flows.count) 条请求 · \(model.saved ? "已保存到演示内存" : "临时会话")").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(model.saved ? "取消保存" : "保存会话") { model.saved.toggle() }
                }.padding(16).featureCardStyle()
                HStack {
                    Button("导出演示 JSON…") { exportJSON() }
                    Button("导入演示 JSON…") { importJSON() }
                    Spacer()
                    Button("完成") { model.showSessions = false }.buttonStyle(SettingsActionStyle(prominent: true))
                }
                if !model.transferMessage.isEmpty { Text(model.transferMessage).foregroundStyle(.secondary) }
            }
        }
    }

    private func sheetShell<Content: View>(_ title: String, subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.system(size: 20, weight: .semibold))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            content()
        }.padding(24).frame(width: 650).background(SettingsPalette.canvas)
            .font(.system(size: 12)).buttonStyle(SettingsActionStyle()).tint(SettingsPalette.accent)
            .preferredColorScheme(model.darkMode ? .dark : .light)
    }

    private func analysisCard<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.system(size: 12, weight: .semibold))
            content().font(.system(size: 11)).lineSpacing(4)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).featureCardStyle()
    }
    private func keyValue(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(key).foregroundStyle(.secondary).frame(width: 85, alignment: .leading)
            Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(size: 11))
    }
    private func sectionLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 4)
    }
    private func badge(_ title: String, color: Color) -> some View {
        Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 4).background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
    }
    private func copy(_ value: String, notice: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string)
        model.notice = notice
        copiedValue = value
        copyTask?.cancel()
        copyTask = Task {
            try? await Task.sleep(for: CaptureMotion.copyFeedbackDuration)
            guard !Task.isCancelled else { return }
            copiedValue = ""
        }
    }
    private func exportJSON() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "oneboard-capture-demo.json"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let rows: [[String: Any]] = model.flows.map { ["id": $0.id, "method": $0.method, "path": $0.path, "status": $0.status, "response": $0.response] }
                let data = try JSONSerialization.data(withJSONObject: ["format": "oneboard-capture-design-v1", "demo": true, "flows": rows], options: [.prettyPrinted, .sortedKeys])
                try data.write(to: url, options: .atomic)
                model.transferMessage = "已导出 \(rows.count) 条演示记录。此格式不是 HAR。"; model.notice = model.transferMessage
            } catch { model.transferMessage = error.localizedDescription; model.notice = model.transferMessage }
        }
    }
    private func importJSON() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                guard (values.fileSize ?? 0) <= 2_000_000 else { throw CocoaError(.fileReadTooLarge) }
                let data = try Data(contentsOf: url)
                guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], root["format"] as? String == "oneboard-capture-design-v1",
                      let rows = root["flows"] as? [[String: Any]], rows.count <= 1000 else { throw CocoaError(.fileReadCorruptFile) }
                var imported: [CaptureDesignFlow] = []
                let base = (model.flows.map(\.id).max() ?? 0) + 1
                for (index, row) in rows.enumerated() {
                    guard let method = row["method"] as? String, let path = row["path"] as? String, let status = row["status"] as? Int,
                          let body = row["response"] as? String else { throw CocoaError(.fileReadCorruptFile) }
                    imported.append(.init(id: base + index, method: method, path: path, status: status, duration: 0, size: "导入", kind: "JSON", request: "（演示格式未包含原始请求头）", response: body))
                }
                model.flows += imported
                model.transferMessage = "已导入 \(imported.count) 条演示记录，分配新的请求编号。"; model.notice = model.transferMessage
            } catch { model.transferMessage = "导入失败：\(error.localizedDescription)"; model.notice = model.transferMessage }
        }
    }
}
