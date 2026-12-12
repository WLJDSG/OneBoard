import SwiftUI

/// 1:1 还原 OneBoardApp.swift 的完整设置窗口（4 大分组 16 个真实 Tab，已上线基线）
struct SettingsWindowPrototypeView: View {
    @ObservedObject var state: PrototypeState
    @Namespace private var sidebarNamespace

    var body: some View {
        HStack(spacing: 0) {
            // 1:1 还原真实左侧分组侧栏（宽度 214pt）
            VStack(alignment: .leading, spacing: 0) {
                WorkspaceSidebarBrand()

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        navigationGroup("日常工具", tabs: [.history, .translation, .schedule, .files])
                        navigationGroup("系统增强", tabs: [.launcher, .macStatus, .gateway])
                        navigationGroup("AI 中心", tabs: [.aiModels, .aiAccounts, .intelligence])
                        navigationGroup("应用", tabs: [.plugins, .appSettings, .hotkeys, .authorization, .storage])
                    }
                }
                .scrollIndicators(.hidden)
                .hideAppKitScrollIndicators()
                Spacer(minLength: 8)
            }
            .padding(14)
            .padding(.top, 10)
            .frame(width: 214)
            .featureCardStyle()
            .padding(.leading, 18)
            .padding(.vertical, 16)

            // 右侧主内容区
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    SettingsBadgeIcon(
                        symbol: state.selectedSettingsTab.systemImage,
                        color: state.selectedSettingsTab.iconColor,
                        size: 28
                    )
                    Text(state.selectedSettingsTab.title)
                        .font(.system(size: 24, weight: .semibold))
                    Spacer()
                    if state.selectedSettingsTab == .hotkeys {
                        Toggle("模拟安全输入锁定", isOn: $state.secureInputLocked)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    } else if state.selectedSettingsTab == .plugins {
                        SettingsSegmentedPicker(
                            selection: $state.pluginSectionTab,
                            options: ProtoPluginSectionTab.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                            compact: true
                        )
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)
                .padding(.bottom, 14)

                tabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.trailing, 10)
        }
        .sheet(isPresented: Binding(get: { state.editingKeycap != nil }, set: { if !$0 { state.editingKeycap = nil } })) {
            if let key = state.editingKeycap {
                keycapBindingSheet(for: key)
            }
        }
        .sheet(isPresented: Binding(get: { state.pluginPendingInstallID != nil }, set: { if !$0 { state.pluginPendingInstallID = nil } })) {
            if let id = state.pluginPendingInstallID, let item = state.pluginItems.first(where: { $0.id == id }) {
                pluginInstallSheet(for: item)
            }
        }
        .sheet(isPresented: Binding(get: { state.pluginPendingUninstallID != nil }, set: { if !$0 { state.pluginPendingUninstallID = nil } })) {
            if let id = state.pluginPendingUninstallID, let item = state.pluginItems.first(where: { $0.id == id }) {
                pluginUninstallSheet(for: item)
            }
        }
    }

    private func navigationGroup(_ title: String, tabs: [ProtoSettingsTab]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 13)
                .padding(.top, 10)
                .padding(.bottom, 5)
            ForEach(tabs) { tab in
                WorkspaceNavigationItem(
                    title: tab.title,
                    icon: tab.systemImage,
                    iconColor: tab.iconColor,
                    selected: tab == state.selectedSettingsTab,
                    namespace: sidebarNamespace
                ) {
                    state.selectedSettingsTab = tab
                }
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch state.selectedSettingsTab {
        case .plugins:
            pluginsPage
        case .hotkeys:
            hotkeysPage
        case .history:
            // 1:1 还原真实 HistorySettingsView.swift
            SettingsForm {
                Section {
                    SettingsDropdownPicker(
                        title: "历史记录容量",
                        selection: $state.clipboardMaxItems,
                        options: [
                            SettingsPickerOption(100, "100 条"),
                            SettingsPickerOption(200, "200 条（默认）"),
                            SettingsPickerOption(500, "500 条"),
                            SettingsPickerOption(1000, "1000 条"),
                        ]
                    )
                    SettingsDropdownPicker(
                        title: "保留时长",
                        selection: $state.clipboardRetentionDays,
                        options: [
                            SettingsPickerOption(7, "7 天"),
                            SettingsPickerOption(14, "14 天"),
                            SettingsPickerOption(30, "30 天（默认）"),
                            SettingsPickerOption(90, "90 天"),
                            SettingsPickerOption(-1, "永久"),
                        ]
                    )
                } header: { Text("剪贴板历史") }

                Section {
                    SettingsDropdownPicker(
                        title: "保留时长",
                        selection: $state.screenshotRetentionDays,
                        options: [
                            SettingsPickerOption(7, "7 天"),
                            SettingsPickerOption(30, "30 天（默认）"),
                            SettingsPickerOption(90, "90 天"),
                            SettingsPickerOption(-1, "永久保留"),
                        ]
                    )
                    SettingsDropdownPicker(
                        title: "最多保留条数",
                        selection: $state.screenshotMaxCount,
                        options: [
                            SettingsPickerOption(50, "50 条"),
                            SettingsPickerOption(100, "100 条（默认）"),
                            SettingsPickerOption(200, "200 条"),
                            SettingsPickerOption(500, "500 条"),
                        ]
                    )
                } header: { Text("截图与录屏历史") }
            }
        case .translation:
            // 1:1 还原真实 TranslationSettingsView.swift
            SettingsForm {
                Section {
                    SettingsDropdownPicker(
                        title: "翻译源语言",
                        selection: $state.translationSourceLang,
                        options: ["自动检测", "简体中文", "繁体中文", "英语", "日语", "韩语"].map { SettingsPickerOption($0, $0) }
                    )
                    SettingsDropdownPicker(
                        title: "翻译目标语言",
                        selection: $state.translationTargetLang,
                        options: ["简体中文", "繁体中文", "英语", "日语", "韩语"].map { SettingsPickerOption($0, $0) }
                    )
                    SettingsDropdownPicker(
                        title: "OCR 识别语言",
                        selection: $state.ocrLanguage,
                        options: ["中文（简体）", "中文（繁体）", "英文", "日文"].map { SettingsPickerOption($0, $0) }
                    )
                } header: { Text("语言偏好") }

                Section {
                    SettingsDropdownPicker(
                        title: "翻译服务",
                        selection: $state.translationService,
                        options: ["Apple 翻译", "Google 翻译", "AI 翻译"].map { SettingsPickerOption($0, $0) }
                    )
                } header: { Text("翻译服务") }

                Section {
                    SettingsDropdownPicker(
                        title: "文字识别服务",
                        selection: $state.ocrService,
                        options: ["Apple Vision（离线）", "AI 识别"].map { SettingsPickerOption($0, $0) }
                    )
                } header: { Text("文字识别") }
            }
        case .schedule:
            // 1:1 还原真实 ScheduleSettingsView.swift
            SettingsForm {
                Section {
                    SettingsSegmentedPicker(
                        title: "每周开始于",
                        selection: $state.calendarWeekStart,
                        options: ["周日", "周一"].map { SettingsPickerOption($0, $0) }
                    )
                    Toggle("在菜单栏显示日程", isOn: $state.calendarShowInMenuBar)
                    Toggle("同步系统日历", isOn: $state.calendarSyncApple)
                } header: { Text("日历") }

                Section {
                    SettingsDropdownPicker(
                        title: "历史保留天数",
                        selection: $state.todoRetentionDays,
                        options: [
                            SettingsPickerOption(7, "7 天"),
                            SettingsPickerOption(14, "14 天"),
                            SettingsPickerOption(30, "30 天"),
                            SettingsPickerOption(90, "90 天"),
                            SettingsPickerOption(-1, "永久（默认）"),
                        ]
                    )
                    Toggle("到期提醒通知", isOn: $state.todoNotifyEnabled)
                    Toggle("同步系统提醒事项", isOn: $state.todoSyncReminders)
                } header: { Text("待办") }
            }
        case .files, .contextMenu:
            filesAndFinderPage
        case .launcher, .mouseScrolling:
            // 合并页：启动器（快捷搜索 + 启动台）+ 鼠标滚动
            SettingsForm {
                Section {
                    Toggle("启用快捷搜索", isOn: $state.commandPaletteEnabled)
                    if state.commandPaletteEnabled {
                        Toggle("替代系统聚焦搜索（⌘Space）", isOn: $state.replaceSpotlightEnabled)
                        Toggle("搜索本机文件（支持 f / file 前缀）", isOn: $state.fileSearchEnabled)
                        if state.fileSearchEnabled {
                            SettingsDropdownPicker(
                                title: "搜索范围",
                                selection: $state.fileSearchScope,
                                options: ["主目录（~）", "桌面与文稿", "自定义目录"].map { SettingsPickerOption($0, $0) }
                            )
                        }
                        Toggle("搜索浏览器标签页（支持 tab / t 前缀）", isOn: $state.browserTabSearchEnabled)
                        LabeledContent("终端命令速查（sh / cmd）") {
                            Text("本地模板 + AI 生成与静态高危拦截")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("快捷搜索") }

                Section {
                    Toggle("启用全屏启动台", isOn: $state.launchpadEnabled)
                    if state.launchpadEnabled {
                        Toggle("触控板四指 / 五指捏合打开", isOn: $state.pinchEnabled)
                        SettingsSegmentedPicker(
                            title: "网格密度",
                            selection: $state.gridPreset,
                            options: ["宽松 6×4", "标准 7×5", "紧凑 8×6"].map { SettingsPickerOption($0, $0) },
                            compact: true
                        )
                    }
                } header: { Text("全屏启动台") }

                Section {
                    Toggle("启用鼠标滚动调整", isOn: $state.mouseScrollMasterEnabled)
                    if state.mouseScrollMasterEnabled {
                        Toggle("平滑滚动", isOn: $state.smoothScrollEnabled)
                        Toggle("反转滚轮方向", isOn: $state.reverseScrollEnabled)
                        SettingsSegmentedPicker(
                            title: "手感预设",
                            selection: $state.mouseScrollPreset,
                            options: ["柔和", "标准", "跟手"].map { SettingsPickerOption($0, $0) },
                            compact: true
                        )
                        DisclosureGroup("高级参数", isExpanded: $state.showMouseScrollAdvanced) {
                            VStack(spacing: 10) {
                                HStack {
                                    Text("最短步长").font(.system(size: 12)).frame(width: 68, alignment: .leading)
                                    Slider(value: $state.scrollMinStep, in: 1...100, step: 1)
                                    Text("\(Int(state.scrollMinStep)) px").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                                }
                                HStack {
                                    Text("速度增益").font(.system(size: 12)).frame(width: 68, alignment: .leading)
                                    Slider(value: $state.scrollSpeed, in: 0.1...5.0, step: 0.1)
                                    Text(String(format: "%.1fx", state.scrollSpeed)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                                }
                                HStack {
                                    Text("持续时间").font(.system(size: 12)).frame(width: 68, alignment: .leading)
                                    Slider(value: $state.scrollDuration, in: 0.1...2.0, step: 0.05)
                                    Text(String(format: "%.2fs", state.scrollDuration)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                                }
                                HStack {
                                    Spacer()
                                    Button("恢复默认参数") {
                                        state.scrollMinStep = 24; state.scrollSpeed = 1.6; state.scrollDuration = 0.45
                                    }
                                    .buttonStyle(SettingsActionStyle())
                                    .controlSize(.small)
                                }
                            }
                            .padding(.top, 6)
                        }
                    }
                } header: { Text("鼠标滚动") }
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            }
        case .macStatus:
            SettingsForm {
                Section {
                    HStack(spacing: 10) {
                        Text("菜单栏效果预览")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(SettingsPalette.accent)
                            Text(state.macStatusMenuMode == "上传 / 下载速度"
                                 ? "↑ 1.2 MB/s  ↓ 8.4 MB/s"
                                 : (state.macStatusMenuMode == "CPU 使用率" ? "CPU 18%" : "内存 14.2 / 24 GB"))
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                        .opacity(state.macStatusShowInMenuBar ? 1 : 0.45)
                    }
                    Toggle("在菜单栏显示 Mac 状态", isOn: $state.macStatusShowInMenuBar)
                    if state.macStatusShowInMenuBar {
                        SettingsSegmentedPicker(
                            title: "显示指标",
                            selection: $state.macStatusMenuMode,
                            options: ["上传 / 下载速度", "CPU 使用率", "内存使用率"].map { SettingsPickerOption($0, $0) },
                            compact: true
                        )
                    }
                } header: { Text("菜单栏监控") }
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                Section {
                    Toggle("USB / Wi-Fi 读取已配对 iPhone / iPad", isOn: $state.usbWiFiBatteryEnabled)
                    Toggle("低电量提醒通知", isOn: $state.lowBatteryAlertEnabled)
                    if state.lowBatteryAlertEnabled {
                        SettingsSegmentedPicker(
                            title: "提醒阈值",
                            selection: $state.lowBatteryThreshold,
                            options: [15, 20, 30].map { SettingsPickerOption($0, "\($0)%") },
                            compact: true
                        )
                    }
                    HStack {
                        Text("iPhone / iPad 快捷指令同步")
                            .font(.system(size: 13))
                        Spacer()
                        Button("配置") {}
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)
                    }
                } header: { Text("多设备电量") }
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            }
        case .gateway:
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsCard {
                        HStack(spacing: 12) {
                            Circle().fill(Color.teal).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("代理网关").font(.system(size: 14, weight: .semibold))
                                    Text("Wi-Fi · en0").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(Color.primary.opacity(0.05), in: Capsule())
                                }
                                Text("本机 192.168.31.147  ·  网关 192.168.31.3  ·  DNS 192.168.31.3")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("刷新") {}
                                .buttonStyle(SettingsActionStyle())
                        }
                        .padding(14)
                    }
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                    SettingsCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("网关配置").font(.system(size: 14, weight: .semibold))
                                Text("2").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                Spacer()
                                Button("+ 新增网关") {}.buttonStyle(SettingsActionStyle(prominent: true))
                            }
                            gatewayProfileRow("国内网关", "网关 192.168.31.1 · DNS 192.168.31.1", active: state.selectedGateway.contains("10.0.1.1") == false && state.selectedGateway.contains("192.168.31.1")) {
                                state.selectedGateway = "国内网关 (192.168.31.1)"
                            }
                            gatewayProfileRow("代理网关", "网关 192.168.31.3 · DNS 192.168.31.3", active: state.selectedGateway.contains("10.0.1.1") || state.selectedGateway.contains("192.168.31.3")) {
                                state.selectedGateway = "代理网关 (192.168.31.3)"
                            }
                        }
                        .padding(14)
                    }
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        case .aiModels:
            SettingsForm {
                Section {
                    SettingsDropdownPicker(
                        title: "当前激活配置",
                        selection: $state.selectedAIProfile,
                        options: [
                            SettingsPickerOption("Claude Code · Anthropic 官方", "Claude Code · Anthropic 官方"),
                            SettingsPickerOption("Codex · OpenAI 工作区", "Codex · OpenAI 工作区"),
                            SettingsPickerOption("Antigravity · Gemini 2.5", "Antigravity · Gemini 2.5"),
                        ]
                    )
                    LabeledContent("内置 Rust 代理") { Text("运行中 · 协议转换与本机 Token 统计") }
                } header: { Text("Agent 客户端模型切换") }
            }
        case .aiAccounts:
            SettingsForm {
                Section {
                    LabeledContent("OpenAI Codex") { Text("已授权 2 个工作区 · 7 天额度 92%") }
                    LabeledContent("Google / Antigravity") { Text("已同步本地登录态 · 5h 75% / 7d 45%") }
                    LabeledContent("DeepSeek") { Text("API 余额 ¥ 48.20 · 源站实时查询") }
                    LabeledContent("WorkBuddy") { Text("固定积分 100 · 今日已自动签到 +100") }
                } header: { Text("官方账号与 API 供应商") }
            }
        case .intelligence:
            SettingsForm {
                Section {
                    Toggle("开启回想与本地知识库", isOn: $state.kbRecordingEnabled)
                    SettingsDropdownPicker(
                        title: "推理方式",
                        selection: $state.kbEngineMode,
                        options: ["仅在本机（MLX）", "自动混合", "云端 AI"].map { SettingsPickerOption($0, $0) }
                    )
                    SettingsDropdownPicker(
                        title: "语义嵌入模型",
                        selection: $state.kbEmbeddingModel,
                        options: ["bge-small-zh-v1.5（已就绪）", "bge-base-zh-v1.5", "bge-small-en-v1.5"].map { SettingsPickerOption($0, $0) }
                    )
                    SettingsDropdownPicker(
                        title: "推理生成模型",
                        selection: $state.kbGenerationModel,
                        options: ["Qwen2.5-3B-4bit（推荐 · 已就绪）", "Qwen2.5-1.5B-4bit", "Qwen2.5-0.5B-4bit"].map { SettingsPickerOption($0, $0) }
                    )
                } header: { Text("本地模型与状态") }

                Section {
                    SettingsDropdownPicker(
                        title: "全盘文件索引范围",
                        selection: $state.kbFileScopeMode,
                        options: ["整个主目录（~）", "桌面 / 文稿 / 下载", "自定义目录"].map { SettingsPickerOption($0, $0) }
                    )
                    Toggle("包含代码与配置", isOn: $state.kbIncludeCodeFiles)
                    HStack {
                        Text("存储与保留周期").font(.system(size: 13, weight: .medium))
                        Spacer()
                        Button("前往数据与备份") { state.selectedSettingsTab = .storage }
                    }
                } header: { Text("文件索引与数据管理") }

                Section {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("保存目录").font(.system(size: 13, weight: .medium))
                            Text(state.webArchiveDirectory.isEmpty ? "未配置（首次归档时引导选择）" : state.webArchiveDirectory)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(state.webArchiveDirectory.isEmpty ? .orange : .secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("选择目录…") {
                            if state.webArchiveDirectory == "~/Documents/OneBoard 网页归档" {
                                state.webArchiveDirectory = "~/Obsidian/WebClips"
                            } else if state.webArchiveDirectory == "~/Obsidian/WebClips" {
                                state.webArchiveDirectory = ""
                            } else {
                                state.webArchiveDirectory = "~/Documents/OneBoard 网页归档"
                            }
                        }
                        if !state.webArchiveDirectory.isEmpty {
                            Button { } label: {
                                Image(systemName: "folder")
                            }
                            .help("在 Finder 中打开")
                        }
                    }
                    HStack(spacing: 8) {
                        Text("触发方式").font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text("⌘Space 输入 clip").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
                        Button("配置快捷键") { state.selectedSettingsTab = .hotkeys }
                        Button("预览提示") {
                            state.webArchiveToastState = "done"
                            state.surface = .screenMemory
                            state.kbActiveTab = "回想"
                        }
                    }
                } header: { Text("网页离线归档") }
            }
        case .appSettings, .about:
            // 合并页：通用（外观 / 语言 / 启动）+ 关于与更新
            SettingsForm {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("外观").font(.system(size: 13, weight: .semibold))
                        HStack(spacing: 10) {
                            ForEach([("跟随系统", "desktopcomputer"), ("浅色", "sun.max"), ("深色", "moon")], id: \.0) { item in
                                Button {
                                    state.appAppearanceMode = item.0
                                    if item.0 == "深色" { state.darkMode = true }
                                    if item.0 == "浅色" { state.darkMode = false }
                                } label: {
                                    Label(item.0, systemImage: item.1).frame(maxWidth: .infinity)
                                }
                                .buttonStyle(SettingsActionStyle(prominent: state.appAppearanceMode == item.0))
                            }
                        }
                    }
                }
                Section {
                    SettingsDropdownPicker(
                        title: "界面语言",
                        selection: $state.appLanguage,
                        options: ["简体中文", "繁體中文", "English"].map { SettingsPickerOption($0, $0) }
                    )
                    Toggle("开机自启", isOn: $state.launchAtLogin)
                } header: { Text("语言与启动") }

                Section {
                    HStack(spacing: 14) {
                        SettingsBadgeIcon(symbol: "square.stack.3d.up.fill", color: SettingsPalette.accent, size: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text("OneBoard")
                                    .font(.system(size: 16, weight: .bold))
                                Text("v\(state.appVersion)")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(SettingsPalette.accent.opacity(0.08), in: Capsule())
                                Text("已是最新版本")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(Color.green.opacity(0.12), in: Capsule())
                            }
                            Text("一个轻巧、专注的 macOS 效率工具")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("更新日志") {}
                            .buttonStyle(SettingsActionStyle())
                        Button("检查更新") {}
                            .buttonStyle(SettingsActionStyle(prominent: true))
                    }
                    .padding(.vertical, 4)

                    Toggle("自动检查更新", isOn: $state.autoCheckUpdates)
                } header: { Text("关于与更新") }
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            }
        case .authorization:
            SettingsForm {
                Section {
                    LabeledContent("辅助功能") { Text("已授权").foregroundStyle(.green) }
                    LabeledContent("屏幕录制") { Text("已授权").foregroundStyle(.green) }
                    LabeledContent("通知与日历") { Text("已授权").foregroundStyle(.green) }
                    LabeledContent("文件夹快速查看扩展") { Text("由 macOS 系统设置管理").foregroundStyle(.secondary) }
                    LabeledContent("输入监控") { Text("不需要（严格遵守零输入监控红线）").foregroundStyle(.secondary) }
                } header: { Text("系统权限与扩展") }
            }
        case .storage, .iCloud:
            // 1:1 还原真实 StorageManagementSettingsView（本机数据）+ CloudSyncSettingsView（iCloud 备份）合并页
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsCard {
                        VStack(alignment: .leading, spacing: 12) {
                            let total = max(1, state.dbSizeMB + state.screenshotSizeMB + state.recallImageSizeMB + state.localModelSizeMB + state.captureSizeMB + state.cacheSizeMB)
                            HStack(alignment: .firstTextBaseline) {
                                Text("本机数据")
                                    .font(.system(size: 14, weight: .semibold))
                                Spacer()
                                Text(String(format: "%.2f GB", total / 1024))
                                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                            }

                            GeometryReader { geo in
                                HStack(spacing: 2) {
                                    RoundedRectangle(cornerRadius: 4).fill(Color.blue)
                                        .frame(width: max(6, geo.size.width * (state.dbSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.indigo)
                                        .frame(width: max(6, geo.size.width * (state.screenshotSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.purple)
                                        .frame(width: max(6, geo.size.width * (state.recallImageSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.orange)
                                        .frame(width: max(6, geo.size.width * (state.localModelSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.teal)
                                        .frame(width: max(6, geo.size.width * (state.captureSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.gray.opacity(0.6))
                                        .frame(width: max(6, geo.size.width * (state.cacheSizeMB / total)))
                                }
                            }
                            .frame(height: 8)
                            .clipShape(Capsule())

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                                storageLegend("主数据库", state.dbSizeMB, .blue)
                                storageLegend("截图与录屏", state.screenshotSizeMB, .indigo)
                                storageLegend("回想原图", state.recallImageSizeMB, .purple)
                                storageLegend("本地模型", state.localModelSizeMB, .orange)
                                storageLegend("抓包与缓存", state.captureSizeMB + state.cacheSizeMB, .teal)
                            }

                            Divider().opacity(0.45)

                            HStack(spacing: 8) {
                                Button("打开目录") { state.storageActionMessage = "已在 Finder 中显示" }
                                    .buttonStyle(SettingsActionStyle())
                                Button("清理缓存") { state.clearTemporaryCaches() }
                                    .buttonStyle(SettingsActionStyle())
                                Button("清理回想原图") {}
                                    .buttonStyle(SettingsActionStyle())
                                Spacer(minLength: 8)
                                Button("整理数据库") { state.vacuumDatabase() }
                                    .buttonStyle(SettingsActionStyle(prominent: true))
                            }
                        }
                        .padding(16)
                    }
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                    SettingsCard {
                        VStack(spacing: 0) {
                            backupRow {
                                HStack {
                                    Text("原图保留").font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Text("14 天").font(.system(size: 12.5)).foregroundStyle(.secondary)
                                }
                            }
                            backupDivider
                            backupRow {
                                HStack {
                                    Text("摘要保留").font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Text("365 天").font(.system(size: 12.5)).foregroundStyle(.secondary)
                                }
                            }
                            backupDivider
                            backupRow {
                                HStack {
                                    Text("个人知识库").font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Text("5 条").font(.system(size: 12.5)).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                    SettingsCard {
                        VStack(spacing: 0) {
                            backupRow {
                                HStack(spacing: 10) {
                                    Toggle("自动备份到 iCloud", isOn: $state.iCloudBackupEnabled)
                                    Spacer(minLength: 8)
                                    Text(state.iCloudBackupEnabled ? "已开启" : "未开启")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(state.iCloudBackupEnabled ? SettingsPalette.teal : .secondary)
                                }
                            }

                            backupDivider

                            backupRow {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("备份位置").font(.system(size: 12.5, weight: .medium))
                                        Text("iCloud Drive/app/oneboard")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    Button("更改") {}
                                    Button { } label: { Image(systemName: "folder").frame(width: 16, height: 16) }
                                    Button("断开") {}
                                }
                            }

                            backupDivider

                            backupRow {
                                HStack(spacing: 10) {
                                    Button("立即备份") {}
                                    Button("从备份恢复") {}
                                    Spacer(minLength: 8)
                                    Text("上次备份 2026/12/4 04:09")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            backupDivider

                            backupRow {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 10) {
                                        Toggle("端到端加密", isOn: $state.iCloudEncryptionEnabled)
                                        Spacer(minLength: 8)
                                        Text(state.iCloudEncryptionEnabled ? "已加密" : "未加密")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(state.iCloudEncryptionEnabled ? SettingsPalette.teal : .secondary)
                                    }
                                    Text(state.iCloudEncryptionEnabled
                                         ? "备份用你的主密码加密，只有这台设备能解开。"
                                         : "开启后备份内容加密，别人拿到文件也打不开。")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if state.iCloudEncryptionEnabled {
                                backupDivider

                                backupRow {
                                    HStack(spacing: 8) {
                                        Text("恢复密钥").font(.system(size: 12.5))
                                        Text(state.showRecoveryKeySheet ? state.recoveryKeyText : "OBRK-••••-••••-••••-••••-••••")
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        Spacer(minLength: 8)
                                        Button(state.showRecoveryKeySheet ? "隐藏" : "查看") {
                                            state.showRecoveryKeySheet.toggle()
                                        }
                                        Button("复制") {}
                                    }
                                }

                                backupDivider

                                backupRow {
                                    HStack {
                                        Button("修改主密码") { state.showMasterPasswordSheet.toggle() }
                                        Spacer()
                                    }
                                }
                            }

                            backupDivider

                            backupRow {
                                Toggle("包含个人知识库（长期记忆）", isOn: $state.iCloudIncludeKnowledgeBase)
                            }
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                }
                .padding(.top, 8)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .hideAppKitScrollIndicators()
            .toggleStyle(SettingsToggleStyle())
        }
    }

    private func gatewayMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func gatewayProfileRow(_ title: String, _ summary: String, active: Bool, onSwitch: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: "network", color: active ? SettingsPalette.accent : .gray, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13.5, weight: .semibold))
                    if active {
                        Text("使用中").font(.system(size: 10, weight: .semibold)).foregroundStyle(.teal)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                    }
                }
                Text(summary).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
            }
            Spacer()
            if !active { Button("切换", action: onSwitch) }
            Button("编辑") {}
        }
        .padding(11)
        .background(active ? SettingsPalette.accent.opacity(0.04) : SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? SettingsPalette.accent.opacity(0.4) : SettingsPalette.border))
    }

    private func storageLegend(_ title: String, _ mb: Double, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary)
            Text(String(format: "%.1f MB", mb)).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
        }
    }

    private var backupDivider: some View {
        Divider().opacity(0.45).padding(.horizontal, 20)
    }

    private func backupRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
    }

    // MARK: - 1:1 还原真实「设置 → 快捷键」+ 模块七增量改造

    private var hotkeysPage: some View {
        let keyboardRows: [[String]] = [
            (1...12).map { "F\($0)" },
            Array("1234567890").map(String.init),
            Array("QWERTYUIOP").map(String.init),
            Array("ASDFGHJKL").map(String.init),
            Array("ZXCVBNM").map(String.init),
            ["Space"],
        ]

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 新增 1：安全输入锁定提示条
                if state.secureInputLocked {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("全局快捷键已暂停：\(state.secureInputAppName) 正在使用安全输入")
                                .font(.system(size: 13, weight: .semibold))
                            Text("macOS 在密码框或安全输入期间屏蔽所有第三方热键，离开密码框或重启应用后自动恢复。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("切换到 Chrome") {}
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.32)))
                }

                // 白色键盘卡片 + 顶部嵌入「速启触发修饰键」
                SettingsCard {
                    VStack(spacing: 14) {
                        HStack(alignment: .center, spacing: 12) {
                            Text("点击键位配置快捷键")
                                .font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            HStack(spacing: 8) {
                                Text("触发修饰键")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                SettingsSegmentedPicker(
                                    selection: $state.modifierPreset,
                                    options: QuickLaunchModifierPreset.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                                    compact: true
                                )
                            }
                        }

                        Divider().opacity(0.45)

                        VStack(spacing: 6) {
                            ForEach(0..<keyboardRows.count, id: \.self) { row in
                                let isFunctionRow = row == 0
                                let isSpaceRow = keyboardRows[row] == ["Space"]
                                HStack(spacing: 5) {
                                    ForEach(keyboardRows[row], id: \.self) { key in
                                        Button {
                                            state.editingKeycap = key
                                        } label: {
                                            keycapView(
                                                key: key,
                                                binding: state.keyBindings[key],
                                                modifier: state.modifierPreset.rawValue,
                                                compact: isFunctionRow,
                                                isSpace: isSpaceRow
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, isFunctionRow ? 0 : (isSpaceRow ? 140 : CGFloat(row - 1) * 14))
                            }
                        }
                    }
                    .padding(18)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    private func keycapView(
        key: String,
        binding: ProtoKeyBinding?,
        modifier: String,
        compact: Bool,
        isSpace: Bool
    ) -> some View {
        let bound = binding != nil
        return Group {
            if isSpace {
                HStack(spacing: 8) {
                    if let b = binding {
                        SettingsBadgeIcon(symbol: b.symbol, color: b.color, size: 22)
                        Text(state.replaceSpotlightEnabled ? "⌘Space" : "\(modifier)Space")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(b.title).font(.system(size: 12.5, weight: .medium))
                    } else {
                        Text("Space").font(.system(size: 12, weight: .medium))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            } else if compact {
                Text(key)
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
            } else if let b = binding {
                VStack(spacing: 3) {
                    SettingsBadgeIcon(symbol: b.symbol, color: b.color, size: 24)
                    Text("\(modifier)\(key)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(b.title)
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .frame(height: 66)
            } else {
                Text(key)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 66)
            }
        }
        .background(
            bound ? SettingsPalette.accent.opacity(0.10) : SettingsPalette.canvas,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(bound ? SettingsPalette.accent.opacity(0.32) : SettingsPalette.border, lineWidth: 1)
        )
    }

    private func keycapBindingSheet(for key: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("配置快捷键：\(state.modifierPreset.rawValue) + \(key)")
                .font(.system(size: 16, weight: .semibold))
            Text("选择一个 OneBoard 工具立即绑定到此键位（原型交互演示）：")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            let options: [(String, String, Color)] = [
                ("归档当前网页", "globe", .teal),
                ("文本 Diff 对比", "arrow.left.arrow.right.square", .blue),
                ("二维码扫码", "qrcode.viewfinder", .green),
                ("录屏", "record.circle.fill", .red),
                ("剪贴板", "doc.on.clipboard.fill", .indigo),
            ]
            VStack(spacing: 6) {
                ForEach(options, id: \.0) { item in
                    Button {
                        state.keyBindings[key] = .init(title: item.0, symbol: item.1, color: item.2)
                        state.editingKeycap = nil
                    } label: {
                        HStack {
                            SettingsBadgeIcon(symbol: item.1, color: item.2, size: 22)
                            Text(item.0).font(.system(size: 13))
                            Spacer()
                            Text("绑定").font(.system(size: 11.5)).foregroundStyle(SettingsPalette.accent)
                        }
                        .padding(8)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                if state.keyBindings[key] != nil {
                    Button("清除绑定") {
                        state.keyBindings.removeValue(forKey: key)
                        state.editingKeycap = nil
                    }
                }
                Spacer()
                Button("取消") { state.editingKeycap = nil }
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    // MARK: - 插件与插件市场（已安装 / 插件市场 / 开发者）

    private var pluginsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !state.pluginToastMessage.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(SettingsPalette.teal)
                        Text(state.pluginToastMessage)
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Button { state.pluginToastMessage = "" } label: {
                            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(SettingsPalette.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }

                switch state.pluginSectionTab {
                case .installed:
                    pluginsInstalledView
                case .market:
                    pluginsMarketView
                case .developer:
                    pluginsDeveloperView
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
        .buttonStyle(SettingsActionStyle())
        .toggleStyle(SettingsToggleStyle())
    }

    private var pluginsInstalledView: some View {
        let installed = state.pluginItems.filter(\.isInstalled)
        let enabledCount = installed.filter(\.isEnabled).count
        let totalMB = installed.reduce(0.0) { $0 + $1.sizeMB }
        let updatableCount = installed.filter { $0.latestVersion != nil }.count

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("已安装 \(installed.count) 个 · 已启用 \(enabledCount) 个 · 占用 \(String(format: "%.1f MB", totalMB))")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                if updatableCount > 0 {
                    Button("全部更新 (\(updatableCount))") {
                        for p in installed where p.latestVersion != nil {
                            state.updatePlugin(p.id)
                        }
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                } else {
                    Button("检查更新") {
                        state.pluginToastMessage = "所有已安装插件均为最新版本"
                    }
                }
            }

            SettingsCard {
                VStack(spacing: 0) {
                    if installed.isEmpty {
                        HStack {
                            Text("暂未安装插件").font(.system(size: 13)).foregroundStyle(.secondary)
                            Spacer()
                            Button("前往插件市场") { state.pluginSectionTab = .market }
                                .buttonStyle(SettingsActionStyle(prominent: true))
                        }
                        .padding(16)
                    } else {
                        ForEach(Array(installed.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Divider().opacity(0.45).padding(.horizontal, 16)
                            }
                            installedPluginRow(item)
                        }
                    }
                }
            }
            .prototypeStatus(.iterating("微内核插件管理"), highlightIterating: state.highlightIteratingOnly)
        }
    }

    private func installedPluginRow(_ item: ProtoPluginItem) -> some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: item.icon, color: item.isEnabled ? item.color : .gray, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .opacity(item.isEnabled ? 1 : 0.6)
                    Text("v\(item.version)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    pluginRuntimeBadge(item.runtime)
                    Text(String(format: "%.1f MB", item.sizeMB))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Text(item.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let latest = item.latestVersion {
                Button("更新 v\(latest)") { state.updatePlugin(item.id) }
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
            Button {
                state.pluginToastMessage = "打开「\(item.name)」插件配置"
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .help("插件设置")
            Button("卸载") {
                state.pluginUninstallDeleteData = false
                state.pluginPendingUninstallID = item.id
            }
            Toggle("", isOn: Binding(
                get: { item.isEnabled },
                set: { _ in state.togglePluginEnabled(item.id) }
            ))
            .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var pluginsMarketView: some View {
        let categories = ["全部", "官方", "效率工具", "AI 扩展", "系统增强"]
        let query = state.pluginSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = state.pluginItems.filter { item in
            let matchCat: Bool = {
                switch state.pluginMarketCategory {
                case "全部": return true
                case "官方": return item.isOfficial
                default: return item.category == state.pluginMarketCategory
                }
            }()
            let matchQuery = query.isEmpty
                || item.name.lowercased().contains(query)
                || item.summary.lowercased().contains(query)
                || item.category.lowercased().contains(query)
            return matchCat && matchQuery
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("搜索插件名称或能力", text: $state.pluginSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !state.pluginSearchQuery.isEmpty {
                        Button { state.pluginSearchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsPalette.border))
                .frame(width: 220)

                HStack(spacing: 6) {
                    ForEach(categories, id: \.self) { cat in
                        let active = state.pluginMarketCategory == cat
                        Button(cat) { state.pluginMarketCategory = cat }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(active ? SettingsPalette.accent : Color.primary.opacity(0.05), in: Capsule())
                    }
                }
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(filtered) { item in
                    marketPluginCard(item)
                }
            }
            .prototypeStatus(.iterating("零运维静态插件市场"), highlightIterating: state.highlightIteratingOnly)
        }
    }

    private func marketPluginCard(_ item: ProtoPluginItem) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    SettingsBadgeIcon(symbol: item.icon, color: item.color, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(item.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .lineLimit(1)
                            if item.isOfficial {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(SettingsPalette.accent)
                            }
                        }
                        HStack(spacing: 6) {
                            Text("v\(item.version)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            pluginRuntimeBadge(item.runtime)
                            Text(String(format: "%.1f MB", item.sizeMB))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Spacer(minLength: 4)
                }

                Text(item.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(item.permissions.prefix(2).joined(separator: " · "))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if item.isInstalled {
                        if let latest = item.latestVersion {
                            Button("更新 v\(latest)") { state.updatePlugin(item.id) }
                                .buttonStyle(SettingsActionStyle(prominent: true))
                        } else {
                            Text("已安装")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(SettingsPalette.teal)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(SettingsPalette.teal.opacity(0.12), in: Capsule())
                        }
                    } else {
                        Button("安装") {
                            state.pluginPendingInstallID = item.id
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    }
                }
            }
            .padding(12)
        }
    }

    private func pluginRuntimeBadge(_ runtime: ProtoPluginRuntime) -> some View {
        let color: Color = runtime == .js ? .teal : .purple
        return Text(runtime.rawValue)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.12), in: Capsule())
    }

    private var pluginsDeveloperView: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("本地开发目录").font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Button("全部重载") {
                            for idx in state.devPlugins.indices {
                                state.devPlugins[idx].lastReload = "00:22:31"
                            }
                            state.pluginDevLogs.append("[00:22:31] [HotReload] 已重载全部本地插件")
                            state.pluginToastMessage = "已重载 \(state.devPlugins.count) 个本地插件"
                        }
                        Button("+ 加载目录…") {
                            let count = state.devPlugins.count + 1
                            state.devPlugins.append(.init(
                                id: "dev.local.sample-\(count)",
                                name: "自定义插件 #\(count)",
                                path: "~/Projects/oneboard-plugin-\(count)",
                                version: "0.1.0-dev",
                                watching: true,
                                lastReload: "00:22:35"
                            ))
                            state.pluginDevLogs.append("[00:22:35] [Host] 已挂载本地开发插件 #\(count)")
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    }

                    ForEach(state.devPlugins) { dev in
                        HStack(spacing: 10) {
                            Circle().fill(Color.green).frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(dev.name).font(.system(size: 13, weight: .semibold))
                                    Text("v\(dev.version)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                                    Text("热重载 · \(dev.lastReload)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SettingsPalette.teal)
                                }
                                Text(dev.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("重载") {
                                state.pluginDevLogs.append("[00:22:40] [HotReload] \(dev.id) 重新加载完成 (11ms)")
                            }
                            Button("移除") {
                                state.devPlugins.removeAll { $0.id == dev.id }
                            }
                        }
                        .padding(10)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border))
                    }
                }
                .padding(14)
            }
            .prototypeStatus(.iterating("开发者本地热重载"), highlightIterating: state.highlightIteratingOnly)

            SettingsCard {
                HStack(spacing: 10) {
                    Text("从仓库安装").font(.system(size: 13, weight: .semibold))
                    TextField("输入插件仓库或清单地址", text: $state.pluginCustomURL)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(SettingsPalette.border))
                    Button("解析安装") {
                        let target = state.pluginCustomURL.isEmpty ? "owner/oneboard-demo" : state.pluginCustomURL
                        state.pluginDevLogs.append("[00:22:44] [Source] 解析第三方源清单 -> \(target)")
                        state.pluginToastMessage = "已解析远端 manifest.json（第三方未审核源）"
                    }
                }
                .padding(14)
            }

            SettingsCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("运行日志").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("清空") { state.pluginDevLogs.removeAll() }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if state.pluginDevLogs.isEmpty {
                            Text("暂无日志").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary)
                        } else {
                            ForEach(state.pluginDevLogs.suffix(8), id: \.self) { line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .padding(14)
            }
        }
    }

    private func pluginInstallSheet(for item: ProtoPluginItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: item.icon, color: item.color, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name).font(.system(size: 15, weight: .semibold))
                        Text("v\(item.version)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        pluginRuntimeBadge(item.runtime)
                        Text(item.isOfficial ? "官方校验" : "社区开源").font(.system(size: 11)).foregroundStyle(.secondary)
                        Text(String(format: "%.1f MB", item.sizeMB)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
            }
            Divider().opacity(0.45)
            VStack(alignment: .leading, spacing: 6) {
                Text("申请权限").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(item.permissions, id: \.self) { perm in
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield").font(.system(size: 11.5)).foregroundStyle(SettingsPalette.accent)
                        Text(perm).font(.system(size: 12.5))
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("取消") { state.pluginPendingInstallID = nil }
                Button("确认安装") {
                    state.installPlugin(item.id)
                    state.pluginPendingInstallID = nil
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private func pluginUninstallSheet(for item: ProtoPluginItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("卸载「\(item.name)」？")
                .font(.system(size: 15, weight: .semibold))
            Toggle("同时清理本地数据（PluginData）", isOn: $state.pluginUninstallDeleteData)
                .font(.system(size: 12.5))
            HStack(spacing: 8) {
                Spacer()
                Button("取消") { state.pluginPendingUninstallID = nil }
                Button("确认卸载") {
                    state.uninstallPlugin(item.id, deleteData: state.pluginUninstallDeleteData)
                    state.pluginPendingUninstallID = nil
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(18)
        .frame(width: 320)
    }
}
