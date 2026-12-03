import SwiftUI

struct TextToolsWorkbenchPrototypeView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                WorkspaceSidebarBrand()
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        sectionHeader("AI 文本")
                        toolItem(.polish)
                        toolItem(.summarize)
                        toolItem(.explainError)

                        sectionHeader("开发工具")
                        toolItem(.jwt)
                        toolItem(.json)
                        toolItem(.timestamp)
                        toolItem(.crypto)

                        sectionHeader("新增高频工具")
                        VStack(alignment: .leading, spacing: 3) {
                            toolItem(.diff)
                            toolItem(.regex)
                            toolItem(.cron)
                            toolItem(.uuidUlid)
                            toolItem(.qrGen)
                            toolItem(.qrScan)
                        }
                        .padding(4)
                        .newFeatureHighlight(state.highlightNewFeatures, badge: "模块六")

                        sectionHeader("网络")
                        toolItem(.ip)
                    }
                }
                .scrollIndicators(.hidden)
            }
            .padding(14)
            .padding(.top, 10)
            .frame(width: 214)
            .featureCardStyle()
            .padding(.leading, 18)
            .padding(.vertical, 16)

            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    SettingsBadgeIcon(symbol: state.selectedTextTool.icon, color: state.selectedTextTool.color, size: 28)
                    Text(state.selectedTextTool.rawValue)
                        .font(.system(size: 20, weight: .semibold))
                    if state.selectedTextTool.isNewModule {
                        Text("模块六 · 新增")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(SettingsPalette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
                    }
                    Spacer()
                    if state.selectedTextTool == .uuidUlid {
                        Button("重新生成批量 ID") { state.regenerateIdentifiers() }
                            .buttonStyle(SettingsActionStyle(prominent: true))
                    } else if state.selectedTextTool == .qrScan {
                        Button("框选屏幕扫码") {}
                            .buttonStyle(SettingsActionStyle(prominent: true))
                    }
                }

                toolBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
    }

    private func toolItem(_ tool: ProtoTextTool) -> some View {
        WorkspaceNavigationItem(
            title: tool.rawValue,
            icon: tool.icon,
            iconColor: tool.color,
            selected: state.selectedTextTool == tool
        ) {
            state.selectedTextTool = tool
        }
    }

    @ViewBuilder
    private var toolBody: some View {
        switch state.selectedTextTool {
        case .diff:
            diffWorkbench
        case .regex:
            regexWorkbench
        case .cron:
            cronWorkbench
        case .uuidUlid:
            uuidUlidWorkbench
        case .qrGen:
            qrGenWorkbench
        case .qrScan:
            qrScanWorkbench
        default:
            existingToolOverview
        }
    }

    private var diffWorkbench: some View {
        VStack(spacing: 12) {
            HStack {
                SettingsSegmentedPicker(
                    selection: $state.diffUnified,
                    options: [
                        SettingsPickerOption(false, "左右分栏"),
                        SettingsPickerOption(true, "统一补丁视图"),
                    ],
                    compact: true
                )
                Spacer()
                Text("基于 Swift CollectionDifference 实时按行对比")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .featureCardStyle()

            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("原始文本（可直接编辑）").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $state.diffLeft)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(6)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(10)
                .featureCardStyle()

                VStack(alignment: .leading, spacing: 6) {
                    Text("修改后文本（可直接编辑）").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $state.diffRight)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(6)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(10)
                .featureCardStyle()
            }
            .frame(height: 150)

            VStack(alignment: .leading, spacing: 6) {
                Text("实时差异结果").font(.system(size: 12, weight: .semibold))
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(computeDiffLines().enumerated()), id: \.offset) { _, line in
                            Text(line.text)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(line.kind < 0 ? .red : (line.kind > 0 ? .green : .primary))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    line.kind < 0 ? Color.red.opacity(0.10) : (line.kind > 0 ? Color.green.opacity(0.10) : .clear),
                                    in: RoundedRectangle(cornerRadius: 5)
                                )
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    private func computeDiffLines() -> [(kind: Int, text: String)] {
        let oldLines = state.diffLeft.components(separatedBy: "\n")
        let newLines = state.diffRight.components(separatedBy: "\n")
        let diff = newLines.difference(from: oldLines)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var out: [(Int, String)] = []
        for (i, line) in oldLines.enumerated() where removed.contains(i) {
            out.append((-1, "- \(line)"))
        }
        for (i, line) in newLines.enumerated() {
            out.append((inserted.contains(i) ? 1 : 0, (inserted.contains(i) ? "+ " : "  ") + line))
        }
        return out
    }

    private var regexWorkbench: some View {
        let matches = evaluateRegexMatches()
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("正则表达式（可直接修改实时测试）").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                TextField("输入正则", text: $state.regexPattern)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                Text("测试文本").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                TextField("输入测试文本", text: $state.regexSample)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
            }
            .padding(14)
            .featureCardStyle()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("实时命中结果（共 \(matches.count) 处）").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("后台异步执行 + 超时保护").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if matches.isEmpty {
                    Text("无匹配项或正则表达式语法无效").font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(matches.enumerated()), id: \.offset) { idx, item in
                        HStack {
                            Text("#\(idx + 1)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(SettingsPalette.accent)
                            Text(item).font(.system(size: 12.5, design: .monospaced))
                            Spacer()
                        }
                        .padding(8)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    private func evaluateRegexMatches() -> [String] {
        guard let regex = try? NSRegularExpression(pattern: state.regexPattern) else { return [] }
        let ns = state.regexSample as NSString
        return regex.matches(in: state.regexSample, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range)
        }
    }

    private var cronWorkbench: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("5/6 段 Cron 表达式", text: $state.cronExpression)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                    Button("工作日 09:00") { state.cronExpression = "0 9 * * 1-5" }
                    Button("每 15 分钟") { state.cronExpression = "*/15 * * * *" }
                    Button("每天零点") { state.cronExpression = "0 0 * * *" }
                }
                Text("语义解析：\(describeCron(state.cronExpression))")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
            }
            .padding(14)
            .featureCardStyle()

            VStack(alignment: .leading, spacing: 8) {
                Text("未来触发时间预览（本地时区）").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Text("1. 2026-12-04 09:00:00（周五）\n2. 2026-12-07 09:00:00（周一）\n3. 2026-12-08 09:00:00（周二）\n4. 2026-12-09 09:00:00（周三）\n5. 2026-12-10 09:00:00（周四）")
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineSpacing(5)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    private func describeCron(_ expr: String) -> String {
        switch expr.trimmingCharacters(in: .whitespaces) {
        case "0 9 * * 1-5": return "每个工作日上午 09:00 执行"
        case "*/15 * * * *": return "每隔 15 分钟执行一次"
        case "0 0 * * *": return "每天 00:00 执行一次"
        default: return "自定义 5/6 段定时表达式（已识别 \(expr.split(separator: " ").count) 段）"
        }
    }

    private var uuidUlidWorkbench: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(state.generatedIDs, id: \.self) { row in
                HStack {
                    Text(row).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button("复制") {}
                }
                .padding(12)
                .featureCardStyle()
            }
            Spacer()
        }
    }

    private var qrGenWorkbench: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("二维码内容").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                TextField("输入网址或文本", text: $state.qrContent).textFieldStyle(.roundedBorder)
                SettingsSegmentedPicker(
                    title: "纠错级别",
                    selection: $state.qrCorrection,
                    options: ["L", "M", "Q", "H"].map { SettingsPickerOption($0, $0) },
                    compact: true
                )
                HStack {
                    Button("复制二维码图片") {}.buttonStyle(SettingsActionStyle(prominent: true))
                    Button("保存 PNG") {}
                }
                Spacer()
            }
            .padding(16)
            .featureCardStyle()

            VStack(spacing: 10) {
                Image(systemName: "qrcode").font(.system(size: 112)).foregroundStyle(SettingsPalette.ink)
                Text("CoreImage 矢量无锯齿渲染").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(width: 240, height: 240)
            .featureCardStyle()
        }
    }

    private var qrScanWorkbench: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button("框选屏幕扫码（复用截图选区）") {}.buttonStyle(SettingsActionStyle(prominent: true))
                Button("粘贴剪贴板图片") {}
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Vision 条码识别结果").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                HStack {
                    Text("oneboard://release/1.1.0")
                        .font(.system(size: 13, design: .monospaced))
                    Spacer()
                    Button("打开链接") {}
                    Button("复制") {}
                }
                .padding(10)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .featureCardStyle()
        }
    }

    private var existingToolOverview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("现有 \(state.selectedTextTool.rawValue) 工作区保持原有左右双栏与独立内存草稿机制不变。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            HSplitView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("输入区").font(.system(size: 12, weight: .semibold))
                    Text("支持快捷键读取原应用选文，草稿按工具隔离保留在内存。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).featureCardStyle()

                VStack(alignment: .leading, spacing: 6) {
                    Text("结果区").font(.system(size: 12, weight: .semibold))
                    Text("支持放大阅读、一键复制、用作输入与编码反向转换。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).featureCardStyle()
            }
        }
    }
}
