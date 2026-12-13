import SwiftUI
import AppKit
import UniformTypeIdentifiers


@MainActor
extension CaptureWorkbenchView {
    var certificateSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("首次使用，安装抓包证书", systemImage: "lock.shield")
                .font(.system(size: 19, weight: .semibold))
            Text("查看 HTTPS 请求需要本机信任抓包证书。点击下方按钮，完成 macOS 授权后会自动开始。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                Label("本机证书已准备好", systemImage: "checkmark.circle.fill").foregroundStyle(PluginPalette.accent)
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
                    .buttonStyle(PluginActionStyle(prominent: true)).disabled(model.installingCertificate)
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
    var sendSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("发送 \(model.sendSnapshot.count) 条请求给 AI").font(.system(size: 18, weight: .semibold))
            Text("材料已固定，本次抓包的新请求不会追加进来。检查正文是否仍有需要删除的信息。") .foregroundStyle(.secondary)
            Toggle("包含可脱敏的 JSON / 表单正文", isOn: $model.includeBody)
            if model.preparingMaterial { ProgressView("正在准备脱敏材料…") }
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.orange).font(.system(size: 11)) }
            TextEditor(text: $model.preview).font(.system(size: 11, design: .monospaced)).frame(height: 330).border(PluginPalette.border)
            Text("可直接编辑上方材料；切换正文选项会重新生成。非结构化、二进制内容默认不发送。") .font(.system(size: 11)).foregroundStyle(.secondary)
            HStack { Text("约 \(max(1, model.preview.utf8.count / 3)) 输入 Token · \(model.preview.count > 24000 ? "自动分批" : "单批")").foregroundStyle(.secondary); Spacer(); Button("取消") { model.showSend = false }; Button("发送并\(model.delivery == "生成代码" ? "生成代码" : "生成方案")") { model.analyze() }.buttonStyle(PluginActionStyle(prominent: true)).disabled(model.preparingMaterial || model.preview.isEmpty || model.providerID.isEmpty || model.goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            if model.providerID.isEmpty || model.goal.isEmpty { Text("请先在 AI 区选择模型，并填写数据目标。") .foregroundStyle(.orange).font(.system(size: 11)) }
        }.padding(24).frame(width: 720)
    }
    var replaySheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑并重放请求").font(.system(size: 18, weight: .semibold))
            HStack {
                PluginDropdownPicker(
                    selection: $model.replayDraft.method,
                    options: ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].map { PluginPickerOption($0, $0) },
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
            HStack { Spacer(); Button("取消") { model.showReplay = false }; Button("发送请求") { model.replay() }.buttonStyle(PluginActionStyle(prominent: true)).disabled(!model.replayDraft.canReplay || !model.canSendReplay) }
        }.padding(24).frame(width: 700)
    }
    var rulesSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("规则与断点").font(.system(size: 18, weight: .semibold)); Spacer(); Button("添加规则") { model.rules.append(CaptureRule()) }.disabled(model.rules.count >= 50) }
            Text("按列表顺序匹配完整 URL，* 表示任意字符。断点超时自动放行；延迟以秒计。") .font(.system(size: 11)).foregroundStyle(.secondary)
            ScrollView {
                ForEach($model.rules) { $rule in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Toggle("启用", isOn: $rule.enabled)
                            PluginDropdownPicker(
                                selection: $rule.stage,
                                options: [
                                    PluginPickerOption("request", "请求"),
                                    PluginPickerOption("response", "响应"),
                                ],
                                width: nil,
                                compact: true
                            )
                            PluginDropdownPicker(
                                selection: $rule.kind,
                                options: [
                                    PluginPickerOption("mock", "Mock"),
                                    PluginPickerOption("rewrite", "改写"),
                                    PluginPickerOption("delay", "延迟"),
                                    PluginPickerOption("breakpoint", "断点"),
                                    PluginPickerOption("block", "拦截"),
                                ],
                                width: nil,
                                compact: true
                            )
                            Button("删除") { model.rules.removeAll { $0.id == rule.id } }
                        }
                        TextField("URL 匹配", text: $rule.pattern)
                        if rule.kind == "rewrite" {
                            let targetOptions = [
                                PluginPickerOption("body", "正文"),
                                PluginPickerOption("header", "Header"),
                            ] + (rule.stage == "request" ? [PluginPickerOption("url", "URL")] : [])
                            HStack(spacing: 8) {
                                Text("改写内容").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                                PluginDropdownPicker(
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
            HStack { Spacer(); Button("关闭") { model.showRules = false }; Button("保存并应用") { model.applyRules(dismissOnSuccess: true) }.buttonStyle(PluginActionStyle(prominent: true)) }
        }.padding(24).frame(width: 780)
    }
    var historySheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("历史会话").font(.system(size: 18, weight: .semibold))
            if model.sessions.isEmpty {
                PluginEmptyState(title: "暂无历史会话", subtitle: "每次抓包或导入的会话会自动归档在这里。", icon: "clock.arrow.circlepath")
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
    var breakpointBar: some View {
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
    var batchSheet: some View {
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
            HStack { Spacer(); Button("取消") { model.showBatch = false }; Button("开始重放") { model.runBatch() }.buttonStyle(PluginActionStyle(prominent: true)).disabled(!model.canSendReplay || model.batchSnapshot.count * model.batchRepeats > 50) }
        }.padding(24).frame(width: 680)
    }
    var compareSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("请求对比").font(.system(size: 18, weight: .semibold))
            if !model.sessionComparison.isEmpty {
                ScrollView { Text(model.sessionComparison).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }.frame(height: 450)
            } else {
                CaptureComparisonView(flows: model.compareFlows) { unifiedDiff in
                    model.showCompare = false
                    aiVisible = true
                    model.delivery = "写方案"
                    model.goal = PluginHostBridge.format("请分析以下两次接口请求的 JSON/Header 差异，列出新增、删除、变更的字段及其对前端联调的潜在影响：\n%@", String(unifiedDiff.prefix(3500)))
                }
                .frame(height: 500)
            }
            HStack { Spacer(); Button("关闭") { model.showCompare = false } }
        }.padding(24).frame(width: 920)
    }

    var localMockSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Label(PluginHostBridge.localize("独立本地 Mock 服务"), systemImage: "server.rack")
                    .font(.system(size: 18, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(localMockServer.isRunning ? PluginPalette.teal : Color.secondary.opacity(0.45))
                        .frame(width: 6, height: 6)
                    Text(localMockServer.isRunning ? PluginHostBridge.localize("运行中") : PluginHostBridge.localize("已停止"))
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(localMockServer.isRunning ? PluginPalette.teal : PluginPalette.muted)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background((localMockServer.isRunning ? PluginPalette.teal : Color.primary).opacity(0.08), in: Capsule())
                Spacer()
                HStack(spacing: 6) {
                    Text(PluginHostBridge.localize("监听端口")).font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("9090", value: $localMockServer.port, format: .number.grouping(.never))
                        .frame(width: 72)
                        .textFieldStyle(.roundedBorder)
                        .disabled(localMockServer.isRunning)
                }
                if localMockServer.isRunning {
                    Button(PluginHostBridge.localize("停止服务")) { localMockServer.stop() }
                } else {
                    Button(PluginHostBridge.localize("启动 Mock")) { localMockServer.start() }
                        .buttonStyle(PluginActionStyle(prominent: true))
                }
            }

            HStack(spacing: 10) {
                Text(PluginHostBridge.localize("仅绑定 127.0.0.1，无需系统代理与 HTTPS 证书，默认放行 CORS 跨域。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(localMockServer.baseURLString)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                Button(PluginHostBridge.localize("复制地址")) { copy(localMockServer.baseURLString) }
            }

            if !localMockServer.lastError.isEmpty {
                Text(localMockServer.lastError)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Button(PluginHostBridge.localize("添加空白路由")) {
                    localMockServer.routes.append(CaptureLocalMockRoute())
                }
                Button(PluginHostBridge.format("从选中导入 (%@)", String(model.selected.count))) {
                    localMockServer.importFlows(model.selected)
                }
                .disabled(model.selected.isEmpty)
                Spacer()
                Text(PluginHostBridge.format("共 %@ 条路由 · 命中 %@ 次", String(localMockServer.routes.count), String(localMockServer.recentHits.count)))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                if localMockServer.routes.isEmpty {
                    PluginEmptyState(
                        title: PluginHostBridge.localize("暂无本地 Mock 路由"),
                        subtitle: PluginHostBridge.localize("在抓包列表中选中接口右键「转为本地 Mock 路由」，或点击上方添加空白路由。"),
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
                                    PluginDropdownPicker(
                                        selection: $route.method,
                                        options: ["GET", "POST", "PUT", "PATCH", "DELETE", "*"].map { PluginPickerOption($0, $0) },
                                        width: 82,
                                        compact: true
                                    )
                                    TextField("/api/v1/orders/:id", text: $route.pathPattern)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .textFieldStyle(.roundedBorder)
                                    PluginDropdownPicker(
                                        selection: $route.statusCode,
                                        options: [200, 201, 204, 400, 401, 403, 404, 429, 500, 503].map { PluginPickerOption($0, "\($0)") },
                                        width: 72,
                                        compact: true
                                    )
                                    HStack(spacing: 4) {
                                        TextField("0", value: $route.delayMs, format: .number.grouping(.never))
                                            .frame(width: 54)
                                            .textFieldStyle(.roundedBorder)
                                        Text("ms").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    }
                                    Text(PluginHostBridge.format("命中 %@", String(route.hitCount)))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Button(PluginHostBridge.localize("删除")) {
                                        localMockServer.routes.removeAll { $0.id == route.id }
                                    }
                                }
                                TextEditor(text: $route.responseBody)
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(height: 82)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(PluginPalette.border))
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
                    Text(PluginHostBridge.localize("最近请求日志")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(localMockServer.recentHits.prefix(8)) { hit in
                                HStack(spacing: 8) {
                                    Text(hit.timestamp.formatted(date: .omitted, time: .standard))
                                        .foregroundStyle(.tertiary)
                                    Text(hit.method).foregroundStyle(PluginPalette.accent)
                                    Text(hit.path).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text("\(hit.statusCode)")
                                        .foregroundStyle(hit.statusCode >= 400 ? .orange : PluginPalette.teal)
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
                    .background(PluginPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                }
            }

            HStack {
                Spacer()
                Button(PluginHostBridge.localize("关闭")) { showLocalMock = false }
            }
        }
        .padding(24)
        .frame(width: 860)
    }
    var favoriteSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("收藏资料").font(.system(size: 18, weight: .semibold))
            TextField("名称", text: $favoriteTitle)
            TextField("标签 / 收藏夹（用逗号分隔）", text: $favoriteTags)
            TextEditor(text: $favoriteNotes).frame(height: 150)
            HStack { Spacer(); Button("取消") { model.showFavoriteEditor = false }; Button("保存") {
                if var flow = model.editingFavorite { flow.title = String(favoriteTitle.prefix(100)); flow.tags = String(favoriteTags.prefix(500)); flow.notes = String(favoriteNotes.prefix(8000)); model.saveFavoriteMetadata(flow) }
            }.buttonStyle(PluginActionStyle(prominent: true)) }
        }.padding(24).frame(width: 480)
    }
    func importCurl() {
        let alert = NSAlert(); alert.messageText = "导入 cURL"; alert.informativeText = "只解析参数，不执行命令，不读取 @文件；不支持 shell 替换、管道或脚本。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 570, height: 100)); field.placeholderString = "curl https://example.com/api"
        alert.accessoryView = field; alert.addButton(withTitle: "导入"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { let flow = try CaptureCurlParser.parse(field.stringValue); Task { await model.importCaptured([flow]) } }
        catch { model.error = error.localizedDescription }
    }
    func exportPackage() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "capture.oneboard.json"; panel.message = "包含原始请求、规则和消息，请保存在可信位置。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let package = CaptureSessionPackage(flows: model.flows, rules: model.rules, streams: model.streams)
        Task {
            do { try await Task.detached { try package.encoded().write(to: url, options: .atomic) }.value; model.notice = "已导出完整会话包" }
            catch { model.error = error.localizedDescription }
        }
    }
    func copy(_ text: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        copiedTask?.cancel(); copied = true
        copiedTask = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { copied = false } }
    }
    func openCertificate() {
        let url = CaptureRuntime.directory.appendingPathComponent("mitmproxy-ca-cert.cer")
        guard FileManager.default.fileExists(atPath: url.path) else { model.error = "请先启动一次引擎生成本机证书"; return }
        NSWorkspace.shared.open(url)
    }
    func exportFlows(har: Bool) {
        let snapshot = model.selected
        guard !snapshot.isEmpty else { model.error = "请先选择请求"; return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = har ? "capture.har" : "capture.json"; panel.message = "导出包含原始请求与认证信息，请保存在可信位置。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do { try await Task.detached { let data = try har ? CaptureTransfer.har(snapshot) : JSONEncoder().encode(snapshot); try data.write(to: url, options: .atomic) }.value; model.notice = "已导出 \(snapshot.count) 条请求" }
            catch { model.error = error.localizedDescription }
        }
    }
    func importFlows() {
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
    func exportHandoff() {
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
