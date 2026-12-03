import SwiftUI

/// 1:1 还原 OneBoardApp.swift 的完整设置窗口（4 大分组 15 个真实 Tab + 模块七完整嵌入）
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
                        navigationGroup("系统增强", tabs: [.launcher, .mouseScrolling, .macStatus, .gateway])
                        navigationGroup("AI 中心", tabs: [.aiModels, .aiAccounts])
                        navigationGroup("应用", tabs: [.appSettings, .hotkeys, .authorization, .iCloud, .about])
                    }
                }
                .scrollIndicators(.hidden)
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
                SettingsNavigationItem(tab: tab.settingsTab, selected: tab == state.selectedSettingsTab, namespace: sidebarNamespace) {
                    state.selectedSettingsTab = tab
                }
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch state.selectedSettingsTab {
        case .hotkeys:
            hotkeysPage
        case .history:
            SettingsForm {
                Section {
                    SettingsSegmentedPicker(
                        title: "历史保留周期",
                        selection: $state.clipboardRetentionDays,
                        options: [
                            SettingsPickerOption(7, "7 天"),
                            SettingsPickerOption(30, "30 天"),
                            SettingsPickerOption(90, "90 天"),
                        ],
                        compact: true
                    )
                    LabeledContent("剪贴板图片后台 OCR 索引") {
                        Text("已开启 · 单并发低优先级")
                            .font(.system(size: 12))
                            .foregroundStyle(SettingsPalette.accent)
                    }
                    .newFeatureHighlight(state.highlightNewFeatures, badge: "模块二")
                } header: { Text("剪贴板与截图录屏历史") }
            }
        case .translation:
            SettingsForm {
                Section {
                    LabeledContent("OCR 引擎") { Text("Apple Vision（离线免费）") }
                    LabeledContent("默认翻译服务") { Text("AI 翻译 · 复用供应商配置") }
                    LabeledContent("默认目标语言") { Text("自动互译（中 ↔ 英）") }
                } header: { Text("翻译与识图") }
            }
        case .schedule:
            SettingsForm {
                Section {
                    LabeledContent("日程面板尺寸") { Text("960 × 590pt（左侧月历农历 + 右侧待办）") }
                    LabeledContent("桌面小组件同步") {
                        Text("设备电量 · 供应商额度 · 今日待办 & 倒数日")
                            .foregroundStyle(SettingsPalette.accent)
                    }
                    .newFeatureHighlight(state.highlightNewFeatures, badge: "模块三")
                } header: { Text("日程与待办") }
            }
        case .files:
            SettingsForm {
                Section {
                    LabeledContent("刘海文件暂存区") { Text("悬停 0.5 秒或文件拖拽自动展开") }
                    LabeledContent("轻量批处理动作") {
                        Text("一键打包 ZIP · 图片转 WebP · 批量清除 EXIF")
                            .foregroundStyle(SettingsPalette.accent)
                    }
                    .newFeatureHighlight(state.highlightNewFeatures, badge: "模块五")
                    LabeledContent("Finder 右键扩展") { Text("新建文件（Markdown / TXT / 自定义后缀）· 打开终端") }
                } header: { Text("文件暂存与 Finder") }
            }
        case .launcher:
            SettingsForm {
                Section {
                    Toggle("替代系统 ⌘Space 唤起快捷搜索", isOn: $state.replaceSpotlightEnabled)
                    LabeledContent("搜索范围") { Text("应用 · Spotlight 本机文件 · 剪贴板 OCR · 内联工具 · AI 翻译/问答") }
                        .newFeatureHighlight(state.highlightNewFeatures, badge: "模块四")
                    LabeledContent("全屏启动台") { Text("支持四指捏合手势与拼音模糊检索") }
                } header: { Text("命令面板与启动台") }
            }
        case .mouseScrolling:
            SettingsForm {
                Section {
                    Toggle("开启普通鼠标平滑滚动", isOn: $state.smoothScrollEnabled)
                    LabeledContent("运行架构") { Text("独立滚轮子进程 · 触控板保持原生手势") }
                } header: { Text("鼠标滚轮增强") }
            }
        case .macStatus:
            SettingsForm {
                Section {
                    LabeledContent("菜单栏指标") { Text("实时网速（等宽两行）· CPU · 内存") }
                    LabeledContent("多设备电量") { Text("Mac · iPhone · iPad · AirPods（4 台卡片 + 桌面小组件）") }
                } header: { Text("Mac 状态监控") }
            }
        case .gateway:
            SettingsForm {
                Section {
                    SettingsDropdownPicker(
                        title: "当前网络方案",
                        selection: $state.selectedGateway,
                        options: [
                            SettingsPickerOption("系统默认 DHCP", "系统默认 DHCP"),
                            SettingsPickerOption("公司透明代理 (10.0.1.1)", "公司透明代理 (10.0.1.1)"),
                            SettingsPickerOption("家里旁路由 (192.168.50.2)", "家里旁路由 (192.168.50.2)"),
                        ]
                    )
                    LabeledContent("提权校验") { Text("受限 Helper 已安装 · Touch ID 免密切换") }
                } header: { Text("网关与 DNS") }
            }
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
        case .appSettings:
            SettingsForm {
                Section {
                    SettingsSegmentedPicker(
                        title: "外观模式",
                        selection: $state.darkMode,
                        options: [
                            SettingsPickerOption(false, "浅色"),
                            SettingsPickerOption(true, "深色"),
                        ],
                        compact: true
                    )
                    LabeledContent("界面语言") { Text("简体中文（同步校验 English.swift）") }
                } header: { Text("外观与语言") }
            }
        case .authorization:
            SettingsForm {
                Section {
                    LabeledContent("辅助功能") { Text("已授权").foregroundStyle(.green) }
                    LabeledContent("屏幕录制") { Text("已授权").foregroundStyle(.green) }
                    LabeledContent("通知与日历") { Text("已授权").foregroundStyle(.green) }
                    LabeledContent("输入监控") { Text("不需要（严格遵守零输入监控红线）").foregroundStyle(.secondary) }
                } header: { Text("系统权限与扩展") }
            }
        case .iCloud:
            SettingsForm {
                Section {
                    Toggle("自动备份配置至 iCloud Drive", isOn: $state.iCloudBackupEnabled)
                    LabeledContent("备份目录") { Text("iCloud Drive/app/oneboard") }
                } header: { Text("配置备份与恢复") }
            }
        case .about:
            SettingsForm {
                Section {
                    VStack(spacing: 10) {
                        SettingsBadgeIcon(symbol: "square.stack.3d.up.fill", color: SettingsPalette.accent, size: 52)
                        Text("OneBoard").font(.system(size: 22, weight: .bold))
                        Text("v1.0.6 → v1.1.0 高保真原型样板间")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(SettingsPalette.accent)
                        Toggle("每 6 小时自动检查 GitHub Releases 更新", isOn: $state.autoCheckUpdates)
                            .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            }
        }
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
                    .newFeatureHighlight(state.highlightNewFeatures, badge: "模块七 · 安全输入提示")
                }

                Text("可视化快捷启动")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                // 原白色键盘卡片 + 顶部嵌入「速启触发修饰键」
                SettingsCard {
                    VStack(spacing: 12) {
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("速启触发修饰键")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("整套字母/数字绑定、独立截图进程与长按速查面板同步切换，无需逐个重绑")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            SettingsSegmentedPicker(
                                selection: $state.modifierPreset,
                                options: QuickLaunchModifierPreset.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                                compact: true
                            )
                        }
                        .padding(10)
                        .background(SettingsPalette.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                        .newFeatureHighlight(state.highlightNewFeatures, badge: "模块七 · 修饰键可选")

                        Divider().opacity(0.45)

                        VStack(spacing: 3) {
                            Text("点击键位配置快捷键")
                                .font(.system(size: 14, weight: .semibold))
                            Text("按 \(state.modifierPreset.rawValue) ＋ 键位执行，按住 \(state.modifierPreset.rawValue) 1 秒查看。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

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
}
