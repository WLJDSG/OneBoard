import SwiftUI

struct EvolutionWorkbenchView: View {
    @ObservedObject var model: EvolutionDesignModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                topBar
                Divider().opacity(0.45)
                ScrollView {
                    Group {
                        switch model.screen {
                        case .shortcuts:
                            shortcutsScreen
                        case .textTools:
                            textToolsScreen
                        case .commandPalette:
                            commandPaletteScreen
                        case .clipboardAndShelf:
                            clipboardAndShelfScreen
                        case .widgetAndRecording:
                            widgetAndRecordingScreen
                        }
                    }
                    .padding(24)
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(SettingsBackdrop())
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
    }

    // MARK: - 左侧导航

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceSidebarBrand()
            Text("七大模块 UI 原型")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(EvolutionScreen.allCases) { item in
                    WorkspaceNavigationItem(
                        title: item.title,
                        icon: item.icon,
                        iconColor: item.color,
                        selected: model.screen == item
                    ) {
                        model.screen = item
                    }
                }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 6) {
                Divider().opacity(0.45)
                HStack(spacing: 6) {
                    Image(systemName: "paintbrush.pointed.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsPalette.accent)
                    Text("直接编译仓库真实主题")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 8)
        }
        .padding(14)
        .frame(width: 224)
        .featureCardStyle()
        .padding(.leading, 16)
        .padding(.vertical, 16)
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: model.screen.icon, color: model.screen.color, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.screen.title)
                    .font(.system(size: 17, weight: .semibold))
                Text("原生 SwiftUI 渲染 · 复用 SettingsDesign 与 FeaturePanelDesign")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            SettingsSegmentedPicker(
                selection: $model.darkMode,
                options: [
                    SettingsPickerOption(false, "浅色"),
                    SettingsPickerOption(true, "深色"),
                ],
                compact: true
            )
            .onChange(of: model.darkMode) { _, dark in
                NSApp.windows.first?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    // MARK: - 1. 模块七：快捷键增强（安全输入提示 + 速启触发修饰键）

    private var shortcutsScreen: some View {
        let keyboardRows: [[String]] = [
            (1...12).map { "F\($0)" },
            Array("1234567890").map(String.init),
            Array("QWERTYUIOP").map(String.init),
            Array("ASDFGHJKL").map(String.init),
            Array("ZXCVBNM").map(String.init),
            ["Space"],
        ]
        let demoBindings: [String: (title: String, symbol: String, color: Color)] = [
            "1": ("录屏", "record.circle.fill", .red),
            "3": ("ChatGPT", "sparkles", .primary),
            "4": ("哔哩哔哩", "play.rectangle.fill", .pink),
            "Q": ("解释选中报错", "ladybug.fill", .orange),
            "T": ("翻译", "character.bubble.fill", .teal),
            "A": ("截图", "viewfinder", .blue),
            "G": ("网关", "network", .cyan),
            "H": ("截图历史", "clock.arrow.circlepath", .indigo),
            "L": ("启动台", "square.grid.3x3.fill", .purple),
            "V": ("剪贴板", "doc.on.clipboard.fill", .indigo),
            "Space": ("快捷搜索", "magnifyingglass", .blue),
        ]

        return VStack(alignment: .leading, spacing: 14) {
            // 1. 安全输入锁定提示条（直接插入原「快捷键」标题下方、「可视化快捷启动」上方）
            if model.secureInputLocked {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全局快捷键已暂停：\(model.secureInputAppName) 正在使用安全输入")
                            .font(.system(size: 13, weight: .semibold))
                        Text("离开密码输入框或重启 \(model.secureInputAppName) 后自动恢复。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("切换到 \(model.secureInputAppName)") {}
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.32)))
            }

            HStack {
                Text("可视化快捷启动")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Toggle("模拟安全输入锁定", isOn: $model.secureInputLocked)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.horizontal, 4)

            // 2. 原「可视化快捷启动」白色卡片：头部嵌入「速启触发修饰键」，下方完整 6 行实体键盘
            SettingsCard {
                VStack(spacing: 12) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("速启触发修饰键")
                                .font(.system(size: 13, weight: .semibold))
                            Text("整套绑定、独立截图进程与长按速查面板同步切换")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        SettingsSegmentedPicker(
                            selection: $model.modifierPreset,
                            options: ModifierPresetOption.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                            compact: true
                        )
                    }

                    Divider().opacity(0.45)

                    VStack(spacing: 3) {
                        Text("点击键位配置快捷键")
                            .font(.system(size: 14, weight: .semibold))
                        Text("按 \(model.modifierPreset.rawValue) ＋ 键位执行，按住 \(model.modifierPreset.rawValue) 1 秒查看。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)

                    VStack(spacing: 6) {
                        ForEach(0..<keyboardRows.count, id: \.self) { row in
                            let isFunctionRow = row == 0
                            let isSpaceRow = keyboardRows[row] == ["Space"]
                            HStack(spacing: 5) {
                                ForEach(keyboardRows[row], id: \.self) { key in
                                    keyboardKeycap(
                                        key: key,
                                        binding: demoBindings[key],
                                        modifierSymbol: model.modifierPreset.rawValue,
                                        compact: isFunctionRow,
                                        isSpace: isSpaceRow
                                    )
                                }
                            }
                            .padding(.horizontal, isFunctionRow ? 0 : (isSpaceRow ? 140 : CGFloat(row - 1) * 14))
                        }
                    }
                }
                .padding(18)
            }
        }
    }

    private func keyboardKeycap(
        key: String,
        binding: (title: String, symbol: String, color: Color)?,
        modifierSymbol: String,
        compact: Bool,
        isSpace: Bool
    ) -> some View {
        let bound = binding != nil
        return Group {
            if isSpace {
                HStack(spacing: 8) {
                    if let b = binding {
                        SettingsBadgeIcon(symbol: b.symbol, color: b.color, size: 22)
                        Text("⌘Space").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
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
                    .frame(height: 40)
            } else if let b = binding {
                VStack(spacing: 3) {
                    SettingsBadgeIcon(symbol: b.symbol, color: b.color, size: 24)
                    Text("\(modifierSymbol)\(key)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(b.title)
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .frame(height: 68)
            } else {
                Text(key)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 68)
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

    // MARK: - 2. 模块六：开发工具箱补全 6 项高频工具

    private var textToolsScreen: some View {
        HStack(alignment: .top, spacing: 16) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 4) {
                    Text("新增本地开发工具")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 6)
                    ForEach(DemoTextTool.allCases) { tool in
                        WorkspaceNavigationItem(
                            title: tool.rawValue,
                            icon: tool.icon,
                            iconColor: tool.color,
                            selected: model.selectedTool == tool
                        ) {
                            model.selectedTool = tool
                        }
                    }
                }
                .padding(10)
            }
            .frame(width: 210)

            SettingsCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        SettingsBadgeIcon(symbol: model.selectedTool.icon, color: model.selectedTool.color, size: 26)
                        Text(model.selectedTool.rawValue)
                            .font(.system(size: 16, weight: .semibold))
                        Spacer()
                        Text("纯本地离线运算")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.green.opacity(0.12), in: Capsule())
                    }
                    Divider().opacity(0.45)

                    switch model.selectedTool {
                    case .diff:
                        HStack {
                            SettingsSegmentedPicker(
                                selection: $model.diffUnified,
                                options: [
                                    SettingsPickerOption(false, "左右分栏"),
                                    SettingsPickerOption(true, "统一视图"),
                                ],
                                compact: true
                            )
                            Spacer()
                            Button("复制 Unified Diff") {}
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            diffLine("-  KeyboardShortcuts.setShortcut(.init(key, modifiers: [.option]))", kind: -1)
                            diffLine("+  KeyboardShortcuts.setShortcut(.init(key, modifiers: preset.flags))", kind: 1)
                            diffLine("   BasicInteractionHost.shared.configureScreenshotKeys(keys, flags: preset.carbonFlags)", kind: 0)
                        }
                        .padding(12)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SettingsPalette.border))

                    case .regex:
                        VStack(alignment: .leading, spacing: 10) {
                            Text("正则模式：(\\d{4}-\\d{2}-\\d{2})\\s+(\\d{2}:\\d{2})   标志：g m")
                                .font(.system(size: 12, design: .monospaced))
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                            Text("命中 2 处匹配（含分组捕获表与替换预览，后台异步执行防回溯卡死）")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                tagBadge("匹配 1：2026-12-03 15:40", SettingsPalette.accent)
                                tagBadge("匹配 2：2026-12-08 18:00", SettingsPalette.accent)
                            }
                        }

                    case .cron:
                        VStack(alignment: .leading, spacing: 10) {
                            Text("0 9 * * 1-5   →   每个工作日上午 09:00 执行")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(SettingsPalette.accent)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("未来触发时间（本地时区）").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                                Text("1. 2026-12-04 09:00:00（周五）").font(.system(size: 12, design: .monospaced))
                                Text("2. 2026-12-07 09:00:00（周一）").font(.system(size: 12, design: .monospaced))
                                Text("3. 2026-12-08 09:00:00（周二）").font(.system(size: 12, design: .monospaced))
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                        }

                    case .uuid:
                        VStack(alignment: .leading, spacing: 8) {
                            Text("ULID（时间有序）：01JEA8Q7X9M4V2K9P3R5T7W8Y1").font(.system(size: 12, design: .monospaced))
                            Text("UUID v7（RFC 9562）：01938b4e-7c20-7a1b-9c3d-4e5f6a7b8c9d").font(.system(size: 12, design: .monospaced))
                            Text("UUID v4（随机）：8f4c2e10-9b3a-4d7e-8a21-6c5f3b9d1e04").font(.system(size: 12, design: .monospaced))
                            Text("支持批量生成 1 / 5 / 10 / 50 条，以及反向解析 ULID / UUID v7 内嵌时间戳。")
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))

                    case .qrGen, .qrScan:
                        HStack(spacing: 16) {
                            VStack(spacing: 8) {
                                Image(systemName: model.selectedTool == .qrGen ? "qrcode" : "qrcode.viewfinder")
                                    .font(.system(size: 64))
                                    .foregroundStyle(SettingsPalette.ink)
                                Text(model.selectedTool == .qrGen ? "CoreImage 矢量渲染" : "Vision 条码识别")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 140, height: 140)
                            .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SettingsPalette.border))

                            VStack(alignment: .leading, spacing: 10) {
                                Text(model.selectedTool == .qrGen
                                     ? "支持 L/M/Q/H 纠错级别、前背景色与导出尺寸，一键复制图片或保存 PNG。"
                                     : "支持拖放/粘贴图片扫码，并复用截图框选能力实现一键框选屏幕扫码。")
                                    .font(.system(size: 12.5))
                                HStack(spacing: 8) {
                                    Button(model.selectedTool == .qrGen ? "复制二维码图片" : "框选屏幕扫码") {}
                                        .buttonStyle(SettingsActionStyle(prominent: true))
                                    Button(model.selectedTool == .qrGen ? "保存 PNG" : "粘贴剪贴板图片") {}
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func diffLine(_ text: String, kind: Int) -> some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(kind < 0 ? .red : (kind > 0 ? .green : .primary))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                kind < 0 ? Color.red.opacity(0.10) : (kind > 0 ? Color.green.opacity(0.10) : .clear),
                in: RoundedRectangle(cornerRadius: 5)
            )
    }

    // MARK: - 3. 模块四：命令面板统一入口

    private var commandPaletteScreen: some View {
        VStack(spacing: 16) {
            SettingsSegmentedPicker(
                selection: $model.paletteMode,
                options: DemoPaletteMode.allCases.map { SettingsPickerOption($0, $0.rawValue) }
            )

            SettingsCard {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(SettingsPalette.accent)
                        Text(paletteQueryText)
                            .font(.system(size: 16, weight: .medium))
                        Spacer()
                        Text(paletteHintText)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)

                    Divider().opacity(0.45)

                    switch model.paletteMode {
                    case .cb:
                        paletteRow("photo.fill", .indigo, "[图片 OCR] Error: connect ECONNREFUSED 127.0.0.1:5432", "来源：终端截图 · 命中图中文字 · ⌘Y Quick Look 预览", "图片 OCR", selected: true)
                        Divider().opacity(0.35).padding(.horizontal, 16)
                        paletteRow("doc.on.clipboard.fill", .blue, "lsof -i :5432", "剪贴板文本 · 10 分钟前 · 回车粘贴到原应用", "剪贴板", selected: false)
                    case .inline:
                        paletteRow("clock.arrow.2.circlepath", .orange, "每个工作日上午 09:00 执行", "下次触发：2026-12-04 09:00 · 回车复制中文说明", "Cron", selected: true)
                        Divider().opacity(0.35).padding(.horizontal, 16)
                        paletteRow("number.square.fill", .teal, "01JEA8Q7X9M4V2K9P3R5T7W8Y1", "新增内联命令：ulid / md5 / sha256 / color #HEX / ts 日期", "ULID", selected: false)
                    case .translate:
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                tagBadge("内联翻译 · 默认 AI 引擎", .teal)
                                Spacer()
                                Text("回车复制译文 · ⌘↩ 打开翻译窗口").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Text("安全输入模式会在系统层屏蔽所有第三方应用的全局快捷键。")
                                .font(.system(size: 14, weight: .medium))
                        }
                        .padding(16)
                    case .ask:
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                tagBadge("AI 快速问答 · 复用工具箱默认模型", SettingsPalette.accent)
                                Spacer()
                                Text("回车复制全文 · ⌘↩ 转工具箱编辑").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Text("调用 Carbon 的 IsSecureEventInputEnabled() 即可零权限检测；如需定位锁定应用，可读取 IOKit IOConsoleUsers 中的 kCGSSessionSecureInputPID。输入变更或关闭面板自动取消请求。")
                                .font(.system(size: 13))
                                .lineSpacing(4)
                        }
                        .padding(16)
                    }
                }
            }
            .frame(maxWidth: 740)
        }
        .frame(maxWidth: .infinity)
    }

    private var paletteQueryText: String {
        switch model.paletteMode {
        case .cb: return "cb ECONNREFUSED"
        case .inline: return "cron 0 9 * * 1-5"
        case .translate: return "tr Secure Event Input blocks global hotkeys"
        case .ask: return "ask Swift 如何零权限检测安全输入？"
        }
    }

    private var paletteHintText: String {
        switch model.paletteMode {
        case .cb: return "全量历史 + 图片 OCR 检索"
        case .inline: return "本地零延迟求值"
        case .translate: return "内联译文卡片"
        case .ask: return "代次保护防串写"
        }
    }

    private func paletteRow(_ icon: String, _ color: Color, _ title: String, _ sub: String, _ badge: String, selected: Bool) -> some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: icon, color: color, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            tagBadge(badge, color)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(selected ? SettingsPalette.accent.opacity(0.09) : .clear)
    }

    // MARK: - 4. 模块二（剪贴板 OCR）+ 模块五（刘海暂存批处理）

    private var clipboardAndShelfScreen: some View {
        VStack(spacing: 18) {
            // 模块二：剪贴板图片 OCR + 跨模块联动
            SettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("模块二：顶部剪贴板图片 OCR 索引与快捷联动")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        tagBadge("搜索命中：ECONNREFUSED", SettingsPalette.accent)
                    }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                tagBadge("图片 · OCR 已索引", .indigo)
                                Spacer()
                                Text("刚刚 · 终端").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Error: connect ECONNREFUSED 127.0.0.1:5432")
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                                Text("at TCPConnectWrap.afterConnect (net.js:1141)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.68))
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 8))

                            HStack(spacing: 6) {
                                Button("贴图") { model.clipboardFeedback = "已以原图位图创建置顶贴图窗口" }
                                Button("二次标注") { model.clipboardFeedback = "已载入截图标注画布" }
                                Button("复制文字") { model.clipboardFeedback = "已复制 OCR 文本：connect ECONNREFUSED..." }
                                Button("AI 解释报错") { model.clipboardFeedback = "已携带原图打开工具箱 · 解释报错" }
                                    .buttonStyle(SettingsActionStyle(prominent: true))
                            }
                        }
                        .padding(12)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SettingsPalette.accent.opacity(0.45)))

                        VStack(alignment: .leading, spacing: 8) {
                            Text("状态反馈")
                                .font(.system(size: 12, weight: .semibold))
                            Text(model.clipboardFeedback)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Divider().opacity(0.45)
                            Text("工程约束保障：\n• SQLite v14 增量迁移新增 ocrText / ocrStatus\n• 单并发低优先级队列，不卡顿列表滚动\n• 大于 15 MB 或小于 32px 自动跳过")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                        }
                        .padding(12)
                        .frame(width: 260, alignment: .leading)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SettingsPalette.border))
                    }
                }
                .padding(16)
            }

            // 模块五：顶部刘海暗色暂存区批处理
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("模块五：顶部刘海文件暂存区 — 轻量批处理动作")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("不修改原文件 · 产物自动入暂存区")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                }
                HStack(spacing: 10) {
                    darkFileTile("首页截图.png", "4.8 MB · 含 GPS/EXIF", highlight: false)
                    darkFileTile("演示图2.png", "7.6 MB · 含 EXIF", highlight: false)
                    darkFileTile("接口文档.md", "24 KB", highlight: false)
                    if let out = model.shelfProcessedResult {
                        darkFileTile("批处理产物", out, highlight: true)
                    }
                }
                Divider().background(Color.white.opacity(0.15))
                HStack(spacing: 8) {
                    Button("一键打包 ZIP") { model.shelfProcessedResult = "OneBoard_打包_1545.zip · 可直接拖出" }
                    Button("图片压缩 / 转 WebP") { model.shelfProcessedResult = "2 张 WebP (75%) · 12.4 MB → 2.1 MB (-83%)" }
                    Button("批量清除 EXIF") { model.shelfProcessedResult = "2 张已清除 GPS/相机元数据图片" }
                    Spacer()
                    Button("AirDrop") {}
                }
                .environment(\.colorScheme, .dark)
            }
            .padding(18)
            .background(Color(red: 0.10, green: 0.11, blue: 0.14), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.12)))
        }
    }

    private func darkFileTile(_ title: String, _ sub: String, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(highlight ? Color(red: 0.43, green: 0.76, blue: 0.69) : .white)
                .lineLimit(1)
            Text(sub)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlight ? Color(red: 0.43, green: 0.76, blue: 0.69).opacity(0.15) : Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(highlight ? Color(red: 0.43, green: 0.76, blue: 0.69).opacity(0.6) : Color.white.opacity(0.1)))
    }

    // MARK: - 5. 模块三（待办倒数日小组件）+ 模块一（录屏后处理与按键回显）

    private var widgetAndRecordingScreen: some View {
        HStack(alignment: .top, spacing: 18) {
            // 模块三：桌面交互式小组件
            SettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("模块三：今日待办 & 倒数日")
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        tagBadge("macOS 15+ 直接勾选", .green)
                    }

                    // 模拟 Medium Widget
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("12月3日 周四").font(.system(size: 12.5, weight: .semibold))
                            Text("农历冬月十三").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("v1.1 发版倒数").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                Text("5 天").font(.system(size: 22, weight: .bold)).foregroundStyle(SettingsPalette.accent)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SettingsPalette.border))
                        }
                        .frame(width: 118)

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach($model.widgetTodos) { $todo in
                                Button {
                                    todo.isDone.toggle()
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(todo.isDone ? SettingsPalette.accent : .secondary)
                                        Text(todo.title)
                                            .font(.system(size: 12))
                                            .strikethrough(todo.isDone)
                                            .foregroundStyle(todo.isDone ? .secondary : .primary)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.vertical, 3)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(SettingsPalette.border))

                    Text("勾选闭环：AppIntent 写入 App Group 队列 + 乐观更新快照 → 通知主应用事务落库 SQLite（零并发锁冲突）。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .frame(width: 410)

            // 模块一：录屏后处理与按键回显
            SettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("模块一：录屏首尾轻剪辑、GIF 导出与按键回显")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        tagBadge("原生 ImageIO", .blue)
                    }

                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color(white: 0.11))
                            .frame(height: 170)
                            .overlay(
                                VStack(spacing: 6) {
                                    Text("录屏预览画面（00:08.4 · H.264 MP4）")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.85))
                                    Text("复用 SecureInputMonitor：安全输入锁定时自动隐藏按键胶囊")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                            )
                        if model.showKeystrokePill {
                            Text(model.keystrokeSample)
                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.75), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25)))
                                .padding(.bottom, 14)
                        }
                    }

                    // 裁剪时间轴示意
                    HStack {
                        Text("00:00").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                        ZStack {
                            RoundedRectangle(cornerRadius: 6).fill(SettingsPalette.canvas).frame(height: 28)
                            RoundedRectangle(cornerRadius: 6)
                                .fill(SettingsPalette.accent.opacity(0.16))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(SettingsPalette.accent, lineWidth: 2))
                                .padding(.horizontal, 48)
                                .frame(height: 28)
                            Text("裁剪区间：00:01.4 — 00:06.6（5.2s）")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(SettingsPalette.accent)
                        }
                        Text("00:08.4").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                    }

                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Text("GIF 参数").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                            SettingsSegmentedPicker(
                                selection: $model.gifFPS,
                                options: [
                                    SettingsPickerOption(10, "10 fps"),
                                    SettingsPickerOption(15, "15 fps"),
                                    SettingsPickerOption(24, "24 fps"),
                                ],
                                compact: true
                            )
                            SettingsSegmentedPicker(
                                selection: $model.gifWidth,
                                options: [
                                    SettingsPickerOption("原尺寸", "原尺寸"),
                                    SettingsPickerOption("720px", "720px"),
                                    SettingsPickerOption("480px", "480px"),
                                ],
                                compact: true
                            )
                            Spacer()
                        }
                        HStack(spacing: 8) {
                            Toggle("按键回显", isOn: $model.showKeystrokePill)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            Spacer()
                            Button("保存裁剪 MP4") {}
                            Button("导出 GIF 并复制") {}
                                .buttonStyle(SettingsActionStyle(prominent: true))
                        }
                    }
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func tagBadge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
}
