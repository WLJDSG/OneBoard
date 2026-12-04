import SwiftUI

struct NextGenWorkbenchView: View {
    @ObservedObject var model: NextGenDesignModel

    var body: some View {
        VStack(spacing: 0) {
            topNavigationBar
            Divider().opacity(0.4)
            Group {
                switch model.screen {
                case .portRescue:
                    portRescueAndMaskScreen
                case .stepGuide:
                    stepGuideScreen
                case .screenMemory:
                    screenMemoryScreen
                case .localIntelligence:
                    localIntelligenceSettingsScreen
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SettingsBackdrop())
        .preferredColorScheme(model.darkMode ? .dark : .light)
    }

    // MARK: - 顶部原型切换栏

    private var topNavigationBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsPalette.onAccent)
                    .frame(width: 26, height: 26)
                    .background(SettingsPalette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text("OneBoard v1.1 原型预览")
                    .font(.system(size: 13, weight: .semibold))
            }

            Spacer(minLength: 12)

            HStack(spacing: 4) {
                ForEach(NextGenScreen.allCases) { item in
                    Button {
                        model.screen = item
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.icon)
                                .font(.system(size: 11.5, weight: .medium))
                            Text(item.title)
                                .font(.system(size: 12, weight: model.screen == item ? .semibold : .medium))
                        }
                    }
                    .buttonStyle(FeatureSelectionStyle(selected: model.screen == item, horizontalPadding: 11))
                }
            }
            .padding(3)
            .background(SettingsPalette.hover.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Spacer(minLength: 12)

            Button {
                model.darkMode.toggle()
            } label: {
                Label(model.darkMode ? "深色" : "浅色", systemImage: model.darkMode ? "moon.fill" : "sun.max.fill")
            }
            .buttonStyle(SettingsActionStyle())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(SettingsPalette.surface)
    }

    // MARK: - 页面 1：端口急救箱 & L1 离线脱敏

    private var portRescueAndMaskScreen: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeading("命令面板 · 端口与进程急救箱", subtitle: "输入 port 或端口号秒查监听进程，支持一键安全结束或原目录重启")

                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(SettingsPalette.accent)
                        TextField("输入 port 3000 / 进程名…", text: $model.portQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 15, weight: .medium))
                        pillBadge("4 个监听端口", color: SettingsPalette.accent)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)

                    Divider().opacity(0.45)

                    VStack(spacing: 6) {
                        ForEach(model.ports) { item in
                            let selected = model.selectedPortID == item.id
                            HStack(spacing: 12) {
                                Text(":" + String(item.port))
                                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(selected ? SettingsPalette.onAccent : SettingsPalette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        selected ? SettingsPalette.accent : SettingsPalette.accent.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    )

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.processName)
                                            .font(.system(size: 13, weight: .semibold))
                                        Text("PID " + String(item.pid))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        if item.isProtected {
                                            pillBadge("受保护", color: .orange)
                                        }
                                    }
                                    Text(item.command)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 6)

                                if !item.isProtected {
                                    HStack(spacing: 6) {
                                        Button("重启") {
                                            model.portStatusBanner = "已在 \(item.cwd) 重启 :\(item.port) (\(item.processName))"
                                        }
                                        .buttonStyle(SettingsActionStyle())
                                        Button("结束") {
                                            model.portStatusBanner = "已向 PID \(item.pid) 发送 SIGTERM"
                                        }
                                        .buttonStyle(SettingsActionStyle(prominent: selected))
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                selected ? SettingsPalette.accent.opacity(0.09) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture { model.selectedPortID = item.id }
                        }
                    }
                    .padding(10)

                    if let active = model.ports.first(where: { $0.id == model.selectedPortID }) {
                        Divider().opacity(0.45)
                        HStack(spacing: 12) {
                            Image(systemName: "folder")
                                .foregroundStyle(.secondary)
                            Text("启动目录：\(active.cwd)")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("↩ 复制命令 · ⌘O 打开目录 · ⌘R 重启 · ⌘⌫ 结束")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(SettingsPalette.hover.opacity(0.4))
                    }
                }
                .featureCardStyle()

                if let banner = model.portStatusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(banner).font(.system(size: 12))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .featureCardStyle()
                }
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 14) {
                sectionHeading("工具箱 · L1 离线隐私脱敏（零模型 · < 5ms）", subtitle: "本地规则即时打码，也可作为云端 AI 后台分析前的强制脱敏护栏")

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Toggle("联系方式", isOn: $model.maskPhone).toggleStyle(.checkbox)
                        Toggle("凭证字段", isOn: $model.maskSecret).toggleStyle(.checkbox)
                        Toggle("内网主机", isOn: $model.maskIP).toggleStyle(.checkbox)
                        Spacer()
                        pillBadge("已识别 4 处敏感项", color: .green)
                    }
                    .font(.system(size: 12))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("原始日志示例")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("""
                        POST https://internal-node-01:8080/api/order/notify
                        X-Session-Code: sample-session-2026
                        {"contact":"<手机号示例>","mail":"<邮箱示例>","order":"ORDER-2026"}
                        """)
                            .font(.system(size: 11.5, design: .monospaced))
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SettingsPalette.hover.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("脱敏结果（可安全发送或交由云端 AI 分析）")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("复制脱敏结果") {}
                                .buttonStyle(SettingsActionStyle(prominent: true))
                        }
                        Text(maskedPreviewText)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(SettingsPalette.accent)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SettingsPalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.accent.opacity(0.22)))
                    }
                }
                .padding(16)
                .featureCardStyle()
            }
            .frame(width: 470)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var maskedPreviewText: String {
        let host = model.maskIP ? "[HOST_1]" : "internal-node-01"
        let code = model.maskSecret ? "[REDACTED]" : "sample-session-2026"
        let phone = model.maskPhone ? "[PHONE_MASKED]" : "<手机号示例>"
        let email = model.maskPhone ? "[EMAIL_MASKED]" : "<邮箱示例>"
        return """
        POST https://\(host):8080/api/order/notify
        X-Session-Code: \(code)
        {"contact":"\(phone)","mail":"\(email)","order":"ORDER-2026"}
        """
    }

    // MARK: - 页面 2：带标注的操作步骤自动生成

    private var stepGuideScreen: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                sectionHeading("操作步骤自动生成 · 录制结果编辑", subtitle: "点击自动抓帧 + AX 控件语义识别 + 密码框自动跳过，一键导出图文指南")
                Spacer()
                SettingsSegmentedPicker(
                    selection: $model.exportFormat,
                    options: [
                        SettingsPickerOption("Markdown + 图片", "Markdown + 图片"),
                        SettingsPickerOption("图文 PDF", "图文 PDF"),
                    ],
                    compact: true
                )
                Button("AI 润色文案") {}
                    .buttonStyle(SettingsActionStyle())
                Button("导出 \(model.exportFormat)") {}
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }

            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("已捕获 \(model.steps.count) 个步骤")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        pillBadge("已自动跳过 1 次密码输入", color: .orange)
                    }
                    .padding(.horizontal, 4)

                    ForEach(model.steps) { step in
                        let selected = model.selectedStepID == step.id
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(step.id)")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(selected ? SettingsPalette.accent : Color.secondary.opacity(0.5), in: Circle())

                            VStack(alignment: .leading, spacing: 4) {
                                Text(step.title)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(step.controlHint)
                                    .font(.system(size: 11))
                                    .foregroundStyle(SettingsPalette.accent)
                                Text(step.detail)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(
                            selected ? SettingsPalette.accent.opacity(0.09) : SettingsPalette.surface,
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(selected ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border)
                        )
                        .onTapGesture { model.selectedStepID = step.id }
                    }
                    Spacer()
                }
                .frame(width: 390)

                if let activeStep = model.steps.first(where: { $0.id == model.selectedStepID }) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("步骤 \(activeStep.id) 画面预览 · \(activeStep.appName)")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Button("局部马赛克") {}
                                .buttonStyle(SettingsActionStyle())
                            Button("删除此步") {}
                                .buttonStyle(SettingsActionStyle())
                        }

                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.black.opacity(model.darkMode ? 0.45 : 0.08))
                            VStack(spacing: 14) {
                                HStack {
                                    Circle().fill(Color.red.opacity(0.8)).frame(width: 10, height: 10)
                                    Circle().fill(Color.yellow.opacity(0.8)).frame(width: 10, height: 10)
                                    Circle().fill(Color.green.opacity(0.8)).frame(width: 10, height: 10)
                                    Text("录屏预览 · 00:16").font(.system(size: 12, weight: .semibold))
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                                .padding(.top, 12)

                                RoundedRectangle(cornerRadius: 8)
                                    .fill(SettingsPalette.surface.opacity(0.9))
                                    .frame(height: 190)
                                    .overlay(
                                        VStack(spacing: 6) {
                                            Image(systemName: "play.rectangle.fill")
                                                .font(.system(size: 32))
                                                .foregroundStyle(.secondary.opacity(0.5))
                                            Text("自动捕获的窗口静态帧（保留原图可编辑）")
                                                .font(.system(size: 12))
                                                .foregroundStyle(.secondary)
                                        }
                                    )
                                    .padding(.horizontal, 16)

                                ZStack(alignment: .topLeading) {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(SettingsPalette.surface)
                                        .frame(height: 64)
                                        .overlay(
                                            HStack {
                                                RoundedRectangle(cornerRadius: 4).fill(SettingsPalette.accent).frame(width: 10, height: 48)
                                                Spacer()
                                                Text("0:02.4  —  选中 0:09.4  —  0:11.8")
                                                    .font(.system(size: 11.5, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                                Spacer()
                                                RoundedRectangle(cornerRadius: 4).fill(SettingsPalette.accent).frame(width: 10, height: 48)
                                            }
                                            .padding(.horizontal, 12)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .strokeBorder(Color.red, lineWidth: 2)
                                        )

                                    HStack(spacing: 6) {
                                        Text("\(activeStep.id)")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 24, height: 24)
                                            .background(Color.red, in: Circle())
                                        Text(activeStep.controlHint)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.red.opacity(0.92), in: Capsule())
                                    }
                                    .offset(x: 16, y: -14)
                                }
                                .padding(.horizontal, 16)
                                .padding(.bottom, 16)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        HStack(spacing: 10) {
                            Text("步骤说明")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(activeStep.detail)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(SettingsPalette.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(16)
                    .featureCardStyle()
                }
            }
        }
        .padding(24)
    }

    // MARK: - 页面 3：屏幕时光机与混合语义检索

    private var screenMemoryScreen: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                sectionHeading("屏幕时光机 · 本地工作记忆", subtitle: "事件驱动低功耗采集（HEIC + FTS5 + 轻量向量），空闲自动聚合分析，支持自然语言找回")
                Spacer()
                pillBadge("记录中 · 近 1h 占 18 MB", color: .green)
                Button("暂停 15 分钟") {}
                    .buttonStyle(SettingsActionStyle())
                Button("抹除最近 15 分钟") {}
                    .buttonStyle(SettingsActionStyle())
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SettingsPalette.accent)
                    TextField("用自然语言找回屏幕记忆…", text: $model.memoryQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, weight: .medium))
                    Toggle("语义深搜 + 抽答案", isOn: $model.memoryDeepSearch)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                HStack(spacing: 8) {
                    pillBadge("时间：昨天 12:00–18:00", color: SettingsPalette.accent)
                    pillBadge("主色调：红色", color: .red)
                    pillBadge("同义扩展：报价 / 预算 / 总价 / 折扣", color: .purple)
                    Spacer()
                    Text("首屏 38ms · 语义扩展 0.42s")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .featureCardStyle()

            if model.memoryDeepSearch {
                HStack(alignment: .top, spacing: 12) {
                    SettingsBadgeIcon(symbol: "text.magnifyingglass", color: SettingsPalette.accent, size: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("记忆直接抽取（基于下方 3 个历史画面）")
                                .font(.system(size: 12.5, weight: .semibold))
                            pillBadge("本地 Qwen2.5-1.5B", color: SettingsPalette.accent)
                        }
                        Text("昨天 15:42 在 Safari 查看的《2026 Q4 云服务器年付方案对比.pdf》中，红框高亮的企业版年付总价为 ¥18,600（优惠 22%），张工 4 分钟前在微信「项目对接群」发送了该 PDF。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("复制 ¥18,600") {}
                        .buttonStyle(SettingsActionStyle(prominent: true))
                }
                .padding(14)
                .background(SettingsPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsPalette.accent.opacity(0.28)))
            }

            HStack(alignment: .top, spacing: 14) {
                ForEach(model.memoryFrames) { frame in
                    let selected = model.selectedMemoryID == frame.id
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(frame.timeLabel)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(SettingsPalette.accent)
                            Spacer()
                            HStack(spacing: 4) {
                                Circle().fill(frame.colorDot).frame(width: 7, height: 7)
                                Text(frame.colorTag).font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            pillBadge(frame.scoreLabel, color: .green)
                        }

                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.black.opacity(model.darkMode ? 0.35 : 0.06))
                            .frame(height: 110)
                            .overlay(
                                VStack(spacing: 6) {
                                    Image(systemName: frame.appName == "Safari" ? "doc.richtext" : (frame.appName == "微信" ? "message.fill" : "tablecells"))
                                        .font(.system(size: 24))
                                        .foregroundStyle(frame.colorDot.opacity(0.85))
                                    Text(frame.windowTitle)
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                        .padding(.horizontal, 10)
                                }
                            )

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(frame.appName).font(.system(size: 12, weight: .semibold))
                                Text("· \(frame.matchType)").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Text(frame.snippet)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }

                        Spacer(minLength: 0)

                        HStack(spacing: 6) {
                            Button("复制文字") {}
                                .buttonStyle(SettingsActionStyle(prominent: selected))
                            Button("打开原应用") {}
                                .buttonStyle(SettingsActionStyle())
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(
                        selected ? SettingsPalette.accent.opacity(0.06) : SettingsPalette.surface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? SettingsPalette.accent.opacity(0.5) : SettingsPalette.border, lineWidth: selected ? 1.5 : 1)
                    )
                    .onTapGesture { model.selectedMemoryID = frame.id }
                }
            }
        }
        .padding(24)
    }

    // MARK: - 页面 4：智能分析引擎切换与电脑空闲自动分析设置

    private var localIntelligenceSettingsScreen: some View {
        SettingsForm(inset: 28) {
            Section {
                HStack(spacing: 14) {
                    SettingsBadgeIcon(symbol: "cpu", color: SettingsPalette.accent, size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("Apple Silicon 已就绪（M 系列统一内存自动分级）")
                                .font(.system(size: 13.5, weight: .semibold))
                            pillBadge("主应用内存增量 0 MB", color: .green)
                        }
                        Text("本地模型运行在独立 Sidecar 进程中，空闲 60 秒自动退出归还显存；也可随时切换为您已填入的云端 AI 模型。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            } header: {
                Text("硬件与架构状态")
            }

            Section {
                SettingsSegmentedPicker(
                    title: "智能分析引擎",
                    selection: $model.intelligenceMode,
                    options: IntelligenceMode.allCases.map { SettingsPickerOption($0, $0.rawValue) }
                )

                if model.intelligenceMode != .cloudAI {
                    SettingsDropdownPicker(
                        title: "本地小模型档位",
                        selection: $model.selectedLocalTier,
                        options: [
                            SettingsPickerOption("Qwen2.5-0.5B-4bit (8GB 机型上限 · 380 MB)", "Qwen2.5-0.5B-4bit (8GB 机型上限 · 380 MB)"),
                            SettingsPickerOption("Qwen2.5-1.5B-4bit (16GB+ 推荐 · 1.0 GB)", "Qwen2.5-1.5B-4bit (16GB+ 推荐 · 1.0 GB)"),
                            SettingsPickerOption("macOS 系统端侧模型 FoundationModels (零下载)", "macOS 系统端侧模型 FoundationModels (零下载)"),
                        ],
                        width: 340
                    )
                }

                if model.intelligenceMode != .localOnly {
                    SettingsDropdownPicker(
                        title: "已配置的云端 AI 模型",
                        selection: $model.selectedCloudModel,
                        options: [
                            SettingsPickerOption("DeepSeek · deepseek-chat", "DeepSeek · deepseek-chat"),
                            SettingsPickerOption("Google · gemini-2.5-flash", "Google · gemini-2.5-flash"),
                            SettingsPickerOption("OpenAI · gpt-4o-mini", "OpenAI · gpt-4o-mini"),
                        ],
                        width: 260
                    )

                    Toggle("云端分析前强制执行 L1 本地隐私脱敏（不上传原图）", isOn: $model.cloudPreMask)

                    SettingsDropdownPicker(
                        title: "云端后台每日上限",
                        selection: $model.dailyCloudCap,
                        options: [
                            SettingsPickerOption("30 次/天", "30 次/天"),
                            SettingsPickerOption("50 次/天", "50 次/天"),
                            SettingsPickerOption("100 次/天", "100 次/天"),
                        ],
                        width: 140
                    )
                }
            } header: {
                Text("分析引擎选择（本地 / 云端可自由切换）")
            } footer: {
                Text("混合模式下：平时空闲批量整理走本地模型，主动发起深度语义检索或步骤教程润色时走云端模型。")
            }

            Section {
                Toggle("电脑空闲时自动整理屏幕记忆与剪贴板", isOn: $model.idleAutoAnalyze)

                SettingsDropdownPicker(
                    title: "判定空闲时长",
                    selection: $model.idleMinutes,
                    options: [
                        SettingsPickerOption("3 分钟", "3 分钟"),
                        SettingsPickerOption("5 分钟", "5 分钟"),
                        SettingsPickerOption("仅锁屏时", "仅锁屏时"),
                    ],
                    width: 140
                )
                .disabled(!model.idleAutoAnalyze)

                Toggle("仅在插电（AC 电源）且温控正常时运行", isOn: $model.onlyWhenPluggedIn)
                    .disabled(!model.idleAutoAnalyze)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("空闲队列状态")
                            .font(.system(size: 13, weight: .medium))
                        Text("待分析：6 个屏幕记忆片段 · 4 条剪贴板记录 · 上次整理于 14:40（键鼠恢复活跃即刻让路）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("立即整理一次") {}
                        .buttonStyle(SettingsActionStyle(prominent: true))
                }
            } header: {
                Text("电脑空闲自动分析调度器")
            }
        }
    }

    // MARK: - 通用辅助

    private func sectionHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private func pillBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
}
