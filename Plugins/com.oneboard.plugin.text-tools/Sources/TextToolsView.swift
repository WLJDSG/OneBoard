import SwiftUI

struct TextToolsView: View {
    @ObservedObject var model: TextToolsViewModel
    @State private var showSource = false

    @State private var inputFocused = false
    @State private var copied = false
    @State private var imageTargeted = false
    @ObservedObject private var themeObserver = PluginThemeObserver.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = themeObserver.revision
        HStack(spacing: 0) {
                sidebar
                VStack(spacing: 14) {
                    HStack(spacing: 12) {
                        SettingsBadgeIcon(symbol: icon(model.tool), color: toolColor(model.tool), size: 28, targetID: "menuTool.tools")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(currentCategory.title)
                                .font(pluginThemeFont(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(L10n.tr(model.tool.rawValue)).font(pluginThemeFont(size: 20, weight: .semibold))
                        }
                        Spacer()
                        if model.tool == .ip {
                            if model.networkBusy { ProgressView().controlSize(.small) }
                            Button {
                                Task { await model.refreshIP() }
                            } label: {
                                Label(L10n.tr("刷新"), systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(SettingsActionStyle())
                            .disabled(model.networkBusy)
                            .help(L10n.tr("查询公网出口 IP 与本机网络接口（VPN/代理可能影响出口归属地）"))
                        } else if model.tool != .crypto && !model.tool.usesDedicatedWorkbench {
                            if model.busy {
                                ProgressView().controlSize(.small)
                                Button(L10n.tr("取消")) { model.invalidate() }.buttonStyle(.borderless)
                            }
                            Button { model.run() } label: {
                                Label(model.busy ? L10n.tr("处理中…") : model.tool == .jwt ? L10n.tr(model.jwtMode.actionTitle) : model.tool == .json || model.tool == .xml ? L10n.tr("格式化") : L10n.tr("开始处理"), systemImage: "play.fill")
                            }.buttonStyle(SettingsActionStyle(prominent: true)).disabled(model.busy || model.loadingImages || (model.input.isEmpty && model.images.isEmpty) || (model.tool.usesAI && !OneBoardModuleHooks.isAISelectionAvailable(model.providerID)))
                                .keyboardShortcut(.return, modifiers: .command)
                        }
                    }
                    if model.tool == .ip { ipContent }
                    else if model.tool.usesDedicatedWorkbench { DeveloperToolsWorkbenchView(tool: model.tool) }
                    else {
                        if model.tool == .crypto {
                            CryptoOptionsView(model: model).font(.system(size: 12)).controlSize(.small)
                        } else if model.tool == .jwt {
                            JWTOptionsView(model: model)
                        } else if model.tool != .json && model.tool != .xml {
                            VStack(alignment: .leading, spacing: 8) { options }
                                .font(.system(size: 12)).controlSize(.small)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12).background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
                        }
                        HSplitView {
                            inputPane.frame(minWidth: 220).padding(.trailing, 8)
                            outputPane.frame(minWidth: 240).padding(.leading, 8)
                        }
                    }
                    if let error = model.error {
                        Label(error, systemImage: "exclamationmark.circle").font(.caption)
                            .foregroundStyle(.red).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 18)
        }.background(SettingsBackdrop()).buttonStyle(SettingsActionStyle()).tint(SettingsPalette.accent)
            .onAppear { inputFocused = model.tool != .ip }
            .onChange(of: model.tool) { _, tool in
                showSource = false
                copied = false
                inputFocused = tool != .ip
            }
            .onChange(of: model.providerID) { _, id in UserDefaults.standard.set(id, forKey: "textTools.aiProviderID") }
            .task(id: model.tool) { if model.tool == .ip { await model.refreshIP() } }
    }

    private var currentCategory: TextToolCategory {
        TextToolCategory.category(for: model.tool)
    }

    /// 选中的分类在侧栏就地展开工具：工具始终只隔一次点击，不额外占用一行胶囊。
    private func toolRow(_ tool: TextTool) -> some View {
        let selected = model.tool == tool
        return Button {
            NSApp.keyWindow?.makeFirstResponder(nil)
            model.tool = tool
        } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(selected ? SettingsPalette.accent : Color.clear)
                    .frame(width: 2, height: 12)
                Text(L10n.tr(tool.rawValue))
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? SettingsPalette.accent : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.leading, 20)
            .padding(.trailing, 10)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceSidebarBrand()
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.tr("分类"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 13).padding(.top, 10).padding(.bottom, 5)
                    ForEach(TextToolCategory.allCases) { category in
                        let isCurrent = currentCategory == category
                        VStack(alignment: .leading, spacing: 1) {
                            WorkspaceNavigationItem(
                                title: category.title,
                                icon: categoryIcon(category),
                                iconColor: categoryColor(category),
                                selected: isCurrent
                            ) {
                                NSApp.keyWindow?.makeFirstResponder(nil)
                                if !category.tools.contains(model.tool), let first = category.tools.first {
                                    model.tool = first
                                }
                            }
                            if isCurrent {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(category.tools) { tool in
                                        toolRow(tool)
                                    }
                                }
                                .padding(.top, 1)
                                .padding(.bottom, 6)
                            }
                        }
                    }
                }
            }.scrollIndicators(.hidden)
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Image(systemName: "command").font(.system(size: 11))
                Text(L10n.tr("OneBoard 工具箱")).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }.padding(12)
        }.padding(14).padding(.top, 14).frame(width: 214).featureCardStyle()
            .padding(.leading, 18).padding(.top, 18).padding(.bottom, 18)
    }

    private func categoryIcon(_ category: TextToolCategory) -> String {
        switch category {
        case .ai: return "sparkles"
        case .developer: return "curlybraces"
        case .network: return "network"
        }
    }

    private func categoryColor(_ category: TextToolCategory) -> Color {
        switch category {
        case .ai: return .purple
        case .developer: return .indigo
        case .network: return .cyan
        }
    }

    private var inputPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(model.tool == .jwt && model.jwtMode == .generate ? "Payload JSON" : L10n.tr("输入")).font(.system(size: 12, weight: .semibold))
                if model.input.isEmpty && model.images.isEmpty && (model.tool == .explainError || model.tool == .jwt && model.jwtMode == .generate) {
                    Text(model.tool == .explainError ? L10n.tr("文本或报错截图") : model.tool == .jwt && model.jwtMode == .generate ? L10n.tr("输入 JSON 对象") : L10n.tr("粘贴或输入文本"))
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button {
                    let sources = model.tool == .explainError ? ToolTextEditor.Editor.imageSources(.general) : []
                    if sources.isEmpty { model.input = NSPasteboard.general.string(forType: .string) ?? "" }
                    else { model.importImages(sources) }
                    inputFocused = true
                } label: {
                    Label(L10n.tr("粘贴"), systemImage: "doc.on.clipboard")
                }.buttonStyle(.borderless)
                Button { model.input = ""; inputFocused = true } label: {
                    Image(systemName: "trash").frame(width: 24, height: 28)
                }.buttonStyle(.borderless).help(L10n.tr("清空输入")).accessibilityLabel(L10n.tr("清空输入")).disabled(model.input.isEmpty)
            }.font(.system(size: 11)).padding(.horizontal, 12).frame(height: 42)
            Divider()
            if !model.images.isEmpty { attachmentPreviews }
            ToolTextEditor(text: $model.input, focused: $inputFocused, imageTargeted: $imageTargeted, allowsImages: model.tool == .explainError,
                           monospaced: !model.tool.usesAI, highlightRange: model.errorRange, importImages: { model.importImages($0) })
                .padding(10).id(model.tool).accessibilityLabel(L10n.tr("工具输入"))
            if imageTargeted { Label(L10n.tr("松开以添加报错截图"), systemImage: "photo.badge.plus").font(.caption).foregroundStyle(FeaturePalette.accent).padding(8) }
            if model.tool == .explainError { attachments }
            Divider()
            HStack {
                Text(L10n.format("%@ 字符", String(describing: model.input.count))).monospacedDigit()
                Spacer()
                Text(model.tool == .crypto ? "⌘↩ " + L10n.tr(model.cryptoAlgorithm.forwardTitle) : L10n.tr("⌘↩ 处理"))
            }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 30)
        }.background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder((inputFocused || imageTargeted) ? FeaturePalette.accent.opacity(0.45) : FeaturePalette.border))
    }

    private var attachmentPreviews: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(model.images) { attachment in
                    VStack(alignment: .leading, spacing: 5) {
                        ZStack(alignment: .topTrailing) {
                            if let image = NSImage(data: attachment.data) {
                                Image(nsImage: image).resizable().scaledToFit().frame(width: 100, height: 100)
                            }
                            Button { model.images.removeAll { $0.id == attachment.id } } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 18))
                                    .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.8)).padding(4)
                            }.buttonStyle(.plain).help(L10n.tr("移除图片")).accessibilityLabel(L10n.tr("移除图片"))
                        }.background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SettingsPalette.border))
                        Text(attachment.name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).frame(width: 100)
                    }
                }
            }.padding(12)
        }.frame(height: 144)
    }

    private var attachments: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { chooseImages() } label: { Label(L10n.tr("添加图片"), systemImage: "photo.badge.plus") }.buttonStyle(.borderless)
                if model.loadingImages { ProgressView().controlSize(.mini) }
                Spacer()
                Text(L10n.tr("可拖入或粘贴图片 · 最多 4 张")).foregroundStyle(.secondary)
            }.font(.system(size: 10))
            if !model.images.isEmpty { Text(L10n.tr("图片会发送给所选模型，请使用支持识图的模型")).font(.system(size: 10)).foregroundStyle(.secondary) }
        }.padding(10)
    }

    private func chooseImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        model.importImages(panel.urls.map(ToolImageSource.file))
    }

    private var outputPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L10n.tr("结果")).font(.system(size: 12, weight: .semibold))
                Spacer()
                if model.tool.usesAI || model.tool == .json || model.tool == .xml { Toggle(L10n.tr("原文"), isOn: $showSource).toggleStyle(.checkbox).controlSize(.small) }
                Button {
                    ToolResultWindowController.shared.open(tool: model.tool, output: model.output)
                } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 30, height: 30) }
                    .buttonStyle(SettingsActionStyle()).help(L10n.tr("放大查看")).accessibilityLabel(L10n.tr("放大查看结果")).disabled(model.output.isEmpty)
                Button {
                    copy(model.output)
                    withAnimation(reduceMotion ? nil : InterfaceMotion.feedback) { copied = true }
                } label: { Label(copied ? L10n.tr("已复制") : L10n.tr("复制"), systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(.borderless).disabled(model.output.isEmpty)
            }.font(.system(size: 11)).padding(.horizontal, 12).frame(height: 42)
            Divider()
            ZStack {
                if model.output.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: model.busy ? "text.badge.ellipsis" : "doc.text")
                            .font(.system(size: 24, weight: .light)).foregroundStyle(.tertiary)
                        Text(model.busy ? L10n.tr("正在处理文本") : L10n.tr("处理后在这里查看结果"))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.tool == .crypto && model.cryptoOperation == .md5 && model.cryptoOptions.outputFormat == .hex && model.cryptoOptions.md5Output == .all {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(model.output.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                                let parts = line.components(separatedBy: ": ")
                                if parts.count == 2 {
                                    MD5ResultRow(title: parts[0], value: parts[1])
                                }
                            }
                        }.padding(14)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ToolResultContent(tool: model.tool, output: model.output, showSource: showSource)
                }
            }
            Divider()
            HStack {
                Text(L10n.tr(model.tool == .crypto && model.cryptoOperation.isEncoding ? "\(model.cryptoAlgorithm.title) · UTF-8" : !showSource && model.tool == .json ? "JSON · 可折叠" : !showSource && model.tool == .xml ? "XML · 可折叠" : model.tool.usesAI && !showSource ? "Markdown" : "纯文本")).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("用作输入")) { model.input = model.output; inputFocused = true }
                    .buttonStyle(.borderless).disabled(model.output.isEmpty)
                if model.tool == .crypto && model.cryptoOperation.isEncoding {
                    Divider().frame(height: 12)
                    Button(L10n.tr("反向转换")) { model.reverseEncoding(); inputFocused = true }
                        .buttonStyle(.borderless).disabled(model.output.isEmpty)
                        .help(L10n.tr("将结果用作输入并执行相反方向"))
                }
            }.font(.system(size: 10)).padding(.horizontal, 12).frame(height: 30)
        }.background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FeaturePalette.border))
            .onChange(of: model.output) { _, _ in copied = false }
    }

    @ViewBuilder private var options: some View {
        if model.tool.usesAI {
            OneBoardModuleHooks.modelPickerView($model.providerID)
        } else if model.tool == .timestamp {
            HStack(spacing: 12) {
                Text(L10n.tr("输入单位")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                SettingsDropdownPicker(
                    selection: $model.unit,
                    options: TimestampUnit.allCases.map { SettingsPickerOption($0, L10n.tr($0.rawValue)) },
                    width: nil,
                    compact: true
                )
                Text(L10n.tr("日期解析时区")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                SettingsSegmentedPicker(
                    selection: $model.useUTC,
                    options: [
                        SettingsPickerOption(false, L10n.tr("本地")),
                        SettingsPickerOption(true, "UTC"),
                    ],
                    compact: true
                )
                Spacer(minLength: 0)
                Button(L10n.tr("当前时间")) { model.input = String(Int64(Date().timeIntervalSince1970 * model.unit.divisor)) }
            }
        }
    }

    private func toolColor(_ tool: TextTool) -> Color {
        switch tool {
        case .polish: return .indigo
        case .summarize: return .teal
        case .explainError: return .orange
        case .jwt: return .green
        case .json: return .cyan
        case .xml: return .teal
        case .timestamp: return .orange
        case .crypto: return .purple
        case .diff: return .blue
        case .regex: return .purple
        case .cron: return .orange
        case .uuidUlid: return .teal
        case .qrGen: return .indigo
        case .qrScan: return .green
        case .privacyClean: return .mint
        case .ip: return .blue
        }
    }

    private func icon(_ tool: TextTool) -> String {
        switch tool {
        case .polish: return "pencil.line"
        case .summarize: return "text.alignleft"
        case .explainError: return "exclamationmark.bubble"
        case .jwt: return "checkmark.shield"
        case .json: return "curlybraces"
        case .xml: return "chevron.left.forwardslash.chevron.right"
        case .timestamp: return "clock"
        case .crypto: return "lock"
        case .diff: return "arrow.left.arrow.right.square"
        case .regex: return "textformat.abc"
        case .cron: return "clock.arrow.2.circlepath"
        case .uuidUlid: return "number.square"
        case .qrGen: return "qrcode"
        case .qrScan: return "qrcode.viewfinder"
        case .privacyClean: return "checkmark.shield.fill"
        case .ip: return "network"
        }
    }

    private var ipContent: some View {
        let primaryAddresses = model.addresses.filter { isPrimaryInterface($0) }
        let secondaryAddresses = model.addresses.filter { !isPrimaryInterface($0) }

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(L10n.tr("公网出口 IP"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                if let date = model.networkUpdatedAt {
                                    Text("· " + L10n.format("更新于 %@", String(describing: date.formatted(date: .omitted, time: .standard))))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            if let info = model.publicIP {
                                Text(info.ip)
                                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                                    .textSelection(.enabled)
                            } else {
                                Text(model.networkBusy ? L10n.tr("正在查询出口地址…") : L10n.tr("公网信息暂不可用"))
                                    .font(.system(size: 14))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let info = model.publicIP {
                            Button(L10n.tr("复制 IP")) { copy(info.ip) }
                                .buttonStyle(SettingsActionStyle(prominent: true))
                        }
                    }

                    if let info = model.publicIP {
                        Divider().opacity(0.5)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                            ipMetaCell(L10n.tr("归属地"), info.location)
                            ipMetaCell(L10n.tr("运营商 / ASN"), [info.connection?.org ?? info.connection?.isp, info.connection?.asn.map { "AS\($0)" }].compactMap { $0 }.joined(separator: " · "))
                            ipMetaCell(L10n.tr("时区"), info.timezone?.id)
                        }
                    }

                    if let error = model.networkError {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(OneBoardColors.warning)
                            .textSelection(.enabled)
                    }
                }
                .padding(16)
                .featureCardStyle()

                VStack(alignment: .leading, spacing: 10) {
                    Text(primaryAddresses.isEmpty ? L10n.tr("本机网络接口") : L10n.tr("局域网主接口"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    let mainList = primaryAddresses.isEmpty ? secondaryAddresses : primaryAddresses
                    ForEach(mainList) { item in
                        interfaceRow(item, highlighted: !primaryAddresses.isEmpty)
                    }

                    if !primaryAddresses.isEmpty && !secondaryAddresses.isEmpty {
                        DisclosureGroup {
                            VStack(spacing: 8) {
                                ForEach(secondaryAddresses) { item in
                                    interfaceRow(item, highlighted: false)
                                }
                            }
                            .padding(.top, 8)
                        } label: {
                            Text(L10n.format("其他系统接口 (%@)", String(secondaryAddresses.count)))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .featureCardStyle()
                    }

                    if model.addresses.isEmpty {
                        Text(L10n.tr("暂无可显示的本机地址"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .scrollIndicators(.hidden)
    }

    private func isPrimaryInterface(_ item: LocalIPAddress) -> Bool {
        if item.interface == "lo0" || item.interface.hasPrefix("awdl") || item.interface.hasPrefix("llw") || item.interface.hasPrefix("utun") {
            return false
        }
        if item.isIPv6 && item.address.lowercased().hasPrefix("fe80:") {
            return false
        }
        return true
    }

    private func ipMetaCell(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private func interfaceRow(_ item: LocalIPAddress, highlighted: Bool) -> some View {
        let kindLabel = item.interface == "lo0"
            ? L10n.tr("回环")
            : item.interface.hasPrefix("utun") ? L10n.tr("隧道") : L10n.tr("本机接口")
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(item.interface) · \(item.isIPv6 ? "IPv6" : "IPv4") · \(kindLabel)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(item.address)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
            }
            Spacer()
            Button(L10n.tr("复制")) { copy(item.address) }
                .buttonStyle(SettingsActionStyle())
        }
        .padding(12)
        .featureCardStyle()
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                .strokeBorder(highlighted ? SettingsPalette.accent.opacity(0.3) : .clear, lineWidth: 1)
        )
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct MD5ResultRow: View {
    let title: String
    let value: String
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 30, height: 30)
                }.buttonStyle(.borderless).help(L10n.tr(copied ? "已复制" : "复制"))
                    .accessibilityLabel(L10n.tr("复制") + " " + title)
            }
            Text(value).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
            .onChange(of: value) { _, _ in copied = false }
    }
}
