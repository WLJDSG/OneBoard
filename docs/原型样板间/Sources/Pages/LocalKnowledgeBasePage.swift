import SwiftUI

/// 1:1 还原「回想 / 个人知识库 / 文件与范围」三标签窗口（已上线基线）
struct LocalKnowledgeBasePrototypeView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.5)
            Group {
                switch state.kbActiveTab {
                case "个人知识库":
                    knowledgeFactsView
                case "文件与范围":
                    fileScopeView
                default:
                    recallQAView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SettingsPalette.canvas)
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: "books.vertical.fill", color: .purple, size: 26)
            Text(state.kbActiveTab)
                .font(.system(size: 15, weight: .semibold))
            SettingsSegmentedPicker(
                selection: $state.kbActiveTab,
                options: ["回想", "个人知识库", "文件与范围"].map { SettingsPickerOption($0, $0) },
                compact: true
            )
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(state.kbRecordingEnabled ? Color.green : Color.secondary).frame(width: 7, height: 7)
                Text(state.kbRecordingEnabled ? "记录中" : "已暂停")
                    .font(.system(size: 11.5, weight: .medium))
                Toggle("", isOn: $state.kbRecordingEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                Divider().frame(height: 14)
                Menu {
                    Button("暂停 15 分钟") { state.kbRecordingEnabled = false }
                    Button("抹除最近 15 分钟") {}
                    Button("按应用遗忘…") {}
                } label: {
                    Label("隐私清理", systemImage: "hand.raised")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(SettingsPalette.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(SettingsPalette.border))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(SettingsPalette.surface)
    }

    // MARK: - 回想问答与时间轴

    private var recallQAView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(SettingsPalette.accent)
                        TextField("搜画面、文件、剪贴板，或直接问一句…", text: $state.kbQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SettingsPalette.border))

                    Button("问一句") {}
                        .buttonStyle(SettingsActionStyle(prominent: true))
                }

                HStack(spacing: 8) {
                    ForEach(["全部", "网页归档", "文件", "剪贴板", "画面"], id: \.self) { filter in
                        Button(filter) { state.kbSourceFilter = filter }
                            .buttonStyle(FeatureSelectionStyle(selected: state.kbSourceFilter == filter, horizontalPadding: 9))
                    }
                    Spacer()
                    Menu {
                        Button("归档完成浮窗") { state.webArchiveToastState = "done" }
                        Button("归档中浮窗") { state.webArchiveToastState = "loading" }
                        Button("未配置目录引导") { state.webArchiveToastState = "unconfigured" }
                        Button("隐藏浮窗") { state.webArchiveToastState = "hidden" }
                    } label: {
                        Label("归档浮窗", systemImage: "globe")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    Text("已索引 1,428 条记忆 · 语义向量 98%")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                SettingsCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("本机回答", systemImage: "sparkles")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(SettingsPalette.accent)
                            Spacer()
                            Button("存入知识库") {}
                                .buttonStyle(SettingsActionStyle())
                        }
                        Text("1. OneBoard 构建提速后，日常调试使用 `bash script/dev_app.sh --install`（增量约 17 秒）。\n2. 正式交付与性能/内存验收走 `bash script/package_app.sh` 生成 `build/OneBoard.dmg`。")
                            .font(.system(size: 13))
                            .lineSpacing(4)

                        HStack(spacing: 6) {
                            Text("来源")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            sourceChip("globe", "swift.org · 离线归档", .teal)
                            sourceChip("doc.text.fill", "开发步骤/README.md", .blue)
                            sourceChip("doc.on.clipboard.fill", "剪贴板 · 10:24", .indigo)
                            sourceChip("macwindow", "Terminal · 昨天 21:15", .teal)
                        }
                    }
                    .padding(16)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("命中证据（4 条）")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    webArchiveEvidenceRow(
                        "Swift 6 Concurrency 迁移实战指南",
                        "使用 Sendable 与 @MainActor 隔离共享可变状态，避免数据竞争…",
                        "swift.org · 3 图已离线 · 今天 01:55"
                    )
                    evidenceRow("doc.text.fill", .blue, "docs/开发与发布/开发流程.md", "日常编译验证走默认 debug（按文件增量，改一个 OneBoardKit 文件约 10 秒）…", "本机文件 · 今天 10:12")
                    evidenceRow("doc.on.clipboard.fill", .indigo, "bash script/dev_app.sh --install", "已复制终端命令 · 自动去重归属", "剪贴板 · 今天 10:24")
                    evidenceRow("macwindow", .teal, "OneBoard · Terminal", "Fast build finished in 17s (config=debug)", "画面记忆 · 昨天 21:15")
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
        .overlay(alignment: .topTrailing) {
            if state.webArchiveToastState != "hidden" {
                webArchiveToastOverlay
                    .padding(.top, 14)
                    .padding(.trailing, 20)
            }
        }
    }

    // MARK: - 个人知识库（左列表 + 右详情）

    private var knowledgeFactsView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("立即整理提炼") {}
                    .buttonStyle(SettingsActionStyle(prominent: true))
                Button("+ 手动添加记忆") {}
                    .buttonStyle(SettingsActionStyle())
                Spacer()
                Text("共 \(state.kbFacts.count) 条长期记忆 · 支持 10 个分类")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            Divider().opacity(0.45)

            HStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(state.kbFacts.enumerated()), id: \.offset) { idx, fact in
                            Button {
                                state.kbSelectedFactIndex = idx
                            } label: {
                                HStack(spacing: 8) {
                                    Circle().fill(fact.color).frame(width: 7, height: 7)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 4) {
                                            if fact.pinned {
                                                Image(systemName: "pin.fill")
                                                    .font(.system(size: 9))
                                                    .foregroundStyle(SettingsPalette.accent)
                                            }
                                            Text(fact.title)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .lineLimit(1)
                                        }
                                        Text(fact.summary)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .background(
                                    state.kbSelectedFactIndex == idx ? SettingsPalette.accent.opacity(0.11) : SettingsPalette.surface,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(state.kbSelectedFactIndex == idx ? SettingsPalette.accent.opacity(0.35) : SettingsPalette.border)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                }
                .scrollIndicators(.hidden)
                .hideAppKitScrollIndicators()
                .frame(width: 340)

                Divider().opacity(0.45)

                if state.kbFacts.indices.contains(state.kbSelectedFactIndex) {
                    let selected = state.kbFacts[state.kbSelectedFactIndex]
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(selected.category)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(selected.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(selected.color.opacity(0.12), in: Capsule())
                            Spacer()
                            Button(selected.pinned ? "取消置顶" : "置顶") {}
                            Button("编辑") {}
                            Button("遗忘") {}
                        }
                        Text(selected.title)
                            .font(.system(size: 16, weight: .semibold))
                        Text(selected.detail)
                            .font(.system(size: 13))
                            .lineSpacing(4)
                            .foregroundStyle(.primary)
                        Divider().opacity(0.45)
                        HStack(spacing: 8) {
                            Text("来源：\(selected.source)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("在 Finder 中显示") {}
                        }
                        Spacer()
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    // MARK: - 文件与范围

    private var fileScopeView: some View {
        SettingsForm {
            Section {
                SettingsDropdownPicker(
                    title: "索引范围",
                    selection: $state.kbFileScopeMode,
                    options: ["整个主目录（~）", "桌面 / 文稿 / 下载", "自定义目录"].map { SettingsPickerOption($0, $0) }
                )
                Toggle("包含代码与配置", isOn: $state.kbIncludeCodeFiles)
                HStack(spacing: 8) {
                    directoryChip("~/Documents", active: true)
                    directoryChip("~/Desktop", active: true)
                    directoryChip("/Volumes/NAS-Docs", active: true)
                    Spacer()
                    Button("+ 添加目录") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = true
                        panel.begin { _ in }
                    }.prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                }
            } header: { Text("本机与 NAS 文件索引") }

            Section {
                LabeledContent("支持格式") { Text("文档、代码及 PNG、JPEG、HEIC、WebP 图片") }
                LabeledContent("已索引文档") { Text("842 份 · 扫描中…") }
            } header: { Text("索引状态") }
        }
    }

    private func sourceChip(_ icon: String, _ label: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(color)
            Text(label).font(.system(size: 11)).lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(SettingsPalette.border))
    }

    private func evidenceRow(_ icon: String, _ color: Color, _ title: String, _ snippet: String, _ meta: String) -> some View {
        SettingsCard {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: icon, color: color, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Text(snippet).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(meta).font(.system(size: 10.5)).foregroundStyle(.secondary)
                Button("打开") {}
            }
            .padding(11)
        }
    }

    private func webArchiveEvidenceRow(_ title: String, _ snippet: String, _ meta: String) -> some View {
        SettingsCard {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: "globe", color: .teal, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text("网页归档")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.teal)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                    }
                    Text(snippet).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(meta).font(.system(size: 10.5)).foregroundStyle(.secondary)
                Button("离线版") {}
                Button("原网页") {}
            }
            .padding(11)
        }
    }

    private var webArchiveToastOverlay: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.webArchiveToastState == "loading" {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在去噪归档网页…")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                }
            } else if state.webArchiveToastState == "unconfigured" {
                HStack(spacing: 8) {
                    SettingsBadgeIcon(symbol: "folder.badge.plus", color: .orange, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("请先选择网页归档目录")
                            .font(.system(size: 12, weight: .semibold))
                        Text("选定后自动继续归档")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                HStack(spacing: 6) {
                    Button("选择目录…") {
                        state.webArchiveDirectory = "~/Documents/OneBoard 网页归档"
                        state.webArchiveToastState = "done"
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    Button("取消") { state.webArchiveToastState = "hidden" }
                        .buttonStyle(SettingsActionStyle())
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    SettingsBadgeIcon(symbol: "globe", color: .teal, size: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Swift 6 Concurrency 迁移实战指南")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(2)
                        Text("2,480 字 · 3 张图已离线")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button {
                        state.webArchiveToastState = "hidden"
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 6) {
                    Button("预览") {}.buttonStyle(SettingsActionStyle(prominent: true))
                    Button("打开目录") {}.buttonStyle(SettingsActionStyle())
                    Button("撤销") { state.webArchiveToastState = "hidden" }.buttonStyle(SettingsActionStyle())
                }
            }
        }
        .padding(12)
        .frame(width: 280)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsPalette.border))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
    }

    private func directoryChip(_ path: String, active: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: active ? "checkmark.circle.fill" : "folder")
                .font(.system(size: 11))
                .foregroundStyle(active ? SettingsPalette.accent : .secondary)
            Text(path).font(.system(size: 11.5, design: .monospaced))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(SettingsPalette.canvas, in: Capsule())
        .overlay(Capsule().strokeBorder(SettingsPalette.border))
    }
}
