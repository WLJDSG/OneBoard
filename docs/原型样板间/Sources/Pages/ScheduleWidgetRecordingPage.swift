import SwiftUI

/// 1:1 还原日程月历待办 + Mac 状态 + 桌面小组件画廊（含模块三）+ 录屏后处理（含模块一）+ 抓包/翻译速览
struct ScheduleWidgetRecordingPrototypeView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // 第一行：日程与待办面板 + Mac 状态面板（统一采用 SettingsPalette.canvas 浮窗外壳 + SettingsPalette.surface 卡片）
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SettingsBadgeIcon(symbol: "calendar.badge.clock", color: .red, size: 22)
                            Text("日程与待办面板（960×590 结构）").font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Text("2026年12月 · 农历冬月十三").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        HStack(alignment: .top, spacing: 14) {
                            // 左侧紧凑月历与倒数日
                            VStack(alignment: .leading, spacing: 8) {
                                Text("一  二  三  四  五  六  日")
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text("    1   2  [3]  4   5   6\n 7  8   9  10  11  12  13\n14 15  16  17  18  19  20")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .lineSpacing(4)
                                Divider().opacity(0.45)
                                HStack {
                                    Text("发版倒数").font(.system(size: 11)).foregroundStyle(.secondary)
                                    Spacer()
                                    Text("5 天").font(.system(size: 12.5, weight: .bold)).foregroundStyle(SettingsPalette.accent)
                                }
                            }
                            .padding(10)
                            .frame(width: 190)
                            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SettingsPalette.border))

                            // 右侧可勾选待办
                            VStack(alignment: .leading, spacing: 6) {
                                Text("今日待办（与桌面小组件双向同步）").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                                ForEach($state.todos) { $todo in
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
                                            Text(todo.dueLabel).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.border))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SettingsPalette.border))
                    .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 4)
                    .frame(maxWidth: .infinity)
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SettingsBadgeIcon(symbol: "cpu.fill", color: .purple, size: 22)
                            Text("Mac 状态与多设备电量").font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Text("↓ 4.2 MB/s ↑ 380 KB/s").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            metricBox("CPU", "18%", .blue)
                            metricBox("内存", "14.2 / 24G", .purple)
                            metricBox("磁盘可用", "218 GB", .teal)
                        }
                        HStack(spacing: 6) {
                            batteryChip("MacBook", "82%", .blue)
                            batteryChip("iPhone", "94%", .green)
                            batteryChip("AirPods 左", "92%", .green)
                            batteryChip("AirPods 右", "88%", .green)
                            batteryChip("耳机仓", "76%", .teal)
                        }
                    }
                    .padding(14)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SettingsPalette.border))
                    .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 4)
                    .frame(width: 380)
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                }

                // 第二行：交互式桌面小组件 + 录屏首尾裁剪、GIF 导出与按键回显
                HStack(alignment: .top, spacing: 18) {
                    SettingsCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("今日待办 & 倒数日小组件")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text("macOS 15+ 直接勾选")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.green.opacity(0.12), in: Capsule())
                            }

                            HStack(alignment: .top, spacing: 14) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("12月10日 周四").font(.system(size: 12.5, weight: .semibold))
                                    Text("农历冬月初二").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("发版倒数").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                        Text("5 天").font(.system(size: 22, weight: .bold)).foregroundStyle(SettingsPalette.accent)
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SettingsPalette.border))
                                }
                                .frame(width: 114)

                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach($state.todos) { $todo in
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

                            Text("AppIntent 写入 App Group 队列 + 乐观更新快照 → 通知主应用落库 SQLite。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(16)
                    }
                    .frame(width: 420)

                    SettingsCard {
                        let hasCustomTrim = state.trimStart > 0.05 || state.trimEnd < 8.35
                        VStack(alignment: .leading, spacing: 10) {
                            // 顶部紧凑操作栏：未选区间显示「保存到桌面」，拖动选区后智能切换为「保存裁剪片段」
                            HStack(spacing: 8) {
                                HStack(spacing: 6) {
                                    Circle().fill(Color.red).frame(width: 7, height: 7)
                                    Text("录屏预览 · 08.4s")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                Spacer()
                                Button("导出 GIF") {}
                                    .buttonStyle(SettingsActionStyle())
                                if hasCustomTrim {
                                    Button("重置选区") {
                                        state.trimStart = 0
                                        state.trimEnd = 8.4
                                    }
                                    .buttonStyle(SettingsActionStyle())
                                }
                                Button(hasCustomTrim ? "保存裁剪片段" : "保存到桌面") {}
                                    .buttonStyle(SettingsActionStyle(prominent: true))
                                Button("复制") {}
                                    .buttonStyle(SettingsActionStyle())
                                Button {
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11.5))
                                }
                                .buttonStyle(SettingsActionStyle())
                            }

                            // 影院深色视频舞台
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(white: 0.08), Color(white: 0.13)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .frame(height: 152)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                                    )
                                    .overlay(
                                        VStack(spacing: 6) {
                                            Image(systemName: "play.circle.fill")
                                                .font(.system(size: 32))
                                                .foregroundStyle(.white.opacity(0.86))
                                            Text("H.264 MP4 · 支持拖动窗口空白处移动")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.white.opacity(0.55))
                                        }
                                    )
                                if state.showKeystrokeOverlay {
                                    Text("\(state.modifierPreset.rawValue) A")
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5)
                                        .background(.ultraThinMaterial, in: Capsule())
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22)))
                                        .padding(.bottom, 10)
                                }
                            }

                            // 紧凑胶片时间轴
                            VStack(spacing: 8) {
                                GeometryReader { geo in
                                    let width = max(1, geo.size.width)
                                    let duration = 8.4
                                    let startX = width * (state.trimStart / duration)
                                    let endX = width * (state.trimEnd / duration)
                                    let selectionWidth = max(24, endX - startX)
                                    ZStack(alignment: .leading) {
                                        HStack(spacing: 0) {
                                            ForEach(0..<12, id: \.self) { index in
                                                Rectangle()
                                                    .fill(LinearGradient(
                                                        colors: [Color(red: 0.18, green: 0.30, blue: 0.46), Color(red: 0.44, green: 0.32, blue: 0.24)],
                                                        startPoint: index % 2 == 0 ? .topLeading : .bottomLeading,
                                                        endPoint: index % 2 == 0 ? .bottomTrailing : .topTrailing
                                                    ))
                                                    .frame(width: width / 12, height: 50)
                                            }
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                                        Rectangle().fill(Color.black.opacity(0.58)).frame(width: startX)
                                        Rectangle().fill(Color.black.opacity(0.58))
                                            .frame(width: max(0, width - endX))
                                            .offset(x: endX)

                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(SettingsPalette.accent, lineWidth: 2)
                                            .frame(width: selectionWidth, height: 50)
                                            .offset(x: startX)
                                            .allowsHitTesting(false)

                                        trimHandle
                                            .offset(x: max(0, startX))
                                            .gesture(
                                                DragGesture()
                                                    .onChanged { value in
                                                        let seconds = max(0, min(state.trimEnd - 0.2,
                                                            state.trimStart + Double(value.translation.width / width) * duration))
                                                        state.trimStart = seconds
                                                    }
                                            )
                                        trimHandle
                                            .offset(x: max(0, startX + selectionWidth - 12))
                                            .gesture(
                                                DragGesture()
                                                    .onChanged { value in
                                                        let seconds = max(state.trimStart + 0.2, min(duration,
                                                            state.trimEnd + Double(value.translation.width / width) * duration))
                                                        state.trimEnd = seconds
                                                    }
                                            )
                                    }
                                }
                                .frame(height: 50)

                                // 单行播放与选区控制条（无右下角冗余按钮）
                                HStack(spacing: 10) {
                                    Button {} label: {
                                        Image(systemName: "pause.fill")
                                            .font(.system(size: 11, weight: .semibold))
                                            .frame(width: 24, height: 22)
                                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                    }
                                    .buttonStyle(.plain)

                                    Text(String(format: "0:%04.1f / 0:%04.1f", state.trimStart, state.trimEnd))
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)

                                    Text(String(format: "选区 %.1fs", state.trimEnd - state.trimStart))
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(hasCustomTrim ? SettingsPalette.accent : .secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background((hasCustomTrim ? SettingsPalette.accent : Color.secondary).opacity(0.12), in: Capsule())

                                    Spacer()

                                    Toggle("按键回显", isOn: $state.showKeystrokeOverlay)
                                        .toggleStyle(.switch)
                                        .controlSize(.small)
                                }
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            HStack(spacing: 8) {
                                Text("GIF 参数").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                                SettingsSegmentedPicker(
                                    selection: $state.gifFPS,
                                    options: [10, 15, 24].map { SettingsPickerOption($0, "\($0) fps") },
                                    compact: true
                                )
                                SettingsSegmentedPicker(
                                    selection: $state.gifWidth,
                                    options: ["原尺寸", "720px", "480px"].map { SettingsPickerOption($0, $0) },
                                    compact: true
                                )
                                Spacer()
                            }
                        }
                        .padding(16)
                    }
                    .frame(maxWidth: .infinity)
                }

                // 第三行：1:1 补全「截图标注 / 像素取色 / 贴图」+「独立翻译窗口」原型
                HStack(alignment: .top, spacing: 18) {
                    SettingsCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                SettingsBadgeIcon(symbol: "viewfinder", color: .blue, size: 22)
                                Text("截图标注 · 像素取色 · 置顶贴图").font(.system(size: 13.5, weight: .semibold))
                                Spacer()
                                Text("HEX #2575FC · (640, 320)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color.blue.opacity(0.12), in: Capsule())
                            }
                            HStack(spacing: 6) {
                                ForEach(["矩形", "箭头", "文字", "编号", "马赛克", "长截图"], id: \.self) { tool in
                                    Button(tool) { state.screenshotTool = tool }
                                        .buttonStyle(FeatureSelectionStyle(selected: state.screenshotTool == tool, horizontalPadding: 8))
                                }
                                Spacer()
                                Button("OCR") {}
                                Button("贴图") {}.buttonStyle(SettingsActionStyle(prominent: true))
                            }
                            Text("当前标注工具：\(state.screenshotTool) · 支持多屏独立捕获、⌘C 复制色值、Shift 切换 RGB/HEX、⌥H 重编辑历史截图。")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .padding(14)
                    }
                    .frame(maxWidth: .infinity)

                    SettingsCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                SettingsBadgeIcon(symbol: "character.bubble.fill", color: .teal, size: 22)
                                Text("独立翻译窗口").font(.system(size: 13.5, weight: .semibold))
                                Spacer()
                                SettingsSegmentedPicker(
                                    selection: $state.translationEngine,
                                    options: ["Apple", "Google", "AI 翻译"].map { SettingsPickerOption($0, $0) },
                                    compact: true
                                )
                            }
                            HStack(spacing: 10) {
                                Text(state.translationSource)
                                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                                Text(state.translationOutput)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .padding(14)
                    }
                    .frame(width: 520)
                }
            }
            .padding(22)
        }
        .scrollIndicators(.hidden)
    }

    private var trimHandle: some View {
        VStack(spacing: 1.5) {
            ForEach(0..<3, id: \.self) { _ in
                Capsule().fill(SettingsPalette.accent.opacity(0.9)).frame(width: 1.5, height: 12)
            }
        }
        .frame(width: 12, height: 62)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color.black.opacity(0.12), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .help("拖动设置区间")
    }

    private func metricBox(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(color)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
    }

    private func batteryChip(_ name: String, _ pct: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(pct).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(color)
            Text(name).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct NetworkCaptureMockDiffPrototypeView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        if state.captureSubTab == "抓包总览" {
            if state.captureLayout == "simple" {
                simpleCapture
            } else {
                captureWorkbench
            }
        } else {
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    SettingsBadgeIcon(symbol: "network", color: .cyan, size: 26)
                    Text("网络抓包 · 本地 Mock 与请求 Diff").font(.system(size: 16, weight: .semibold))
                    Spacer()
                }
                .padding(.horizontal, 22)
                .padding(.top, 14)

                HStack(alignment: .top, spacing: 16) {
                    localMockPanel
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    requestDiffPanel
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 18)
            }
        }
    }

    /// 简化版：没有侧栏，一行工具条 + 请求列表 + 详情，首次使用也有三步骤引导。
    private var simpleCapture: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: "network", color: .cyan, size: 26)
                Text("网络抓包").font(.system(size: 15, weight: .semibold))
                HStack(spacing: 6) {
                    Circle().fill(SettingsPalette.teal).frame(width: 6, height: 6)
                    Text("正在抓包").font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(SettingsPalette.teal)
                .padding(.horizontal, 9).padding(.vertical, 3.5)
                .background(SettingsPalette.teal.opacity(0.10), in: Capsule())
                Spacer()
                Button { } label: { Label("停止", systemImage: "stop.fill") }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                Menu {
                    Button("我的收藏") {}
                    Button("重放记录") {}
                    Button("历史会话") {}
                    Divider()
                    Button("规则与断点") {}
                    Button("本地 Mock 服务") {}
                    Button("设备与证书") {}
                    Button("连接与消息") {}
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(SettingsPalette.hover.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                FeaturePanelIconButton(icon: "slider.horizontal.3", title: "抓包设置") { }
            }
            .padding(.horizontal, 18).padding(.vertical, 10)

            Divider()

            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsPalette.teal)
                Text("已接管系统代理，网页和 App 的 HTTP(S) 请求会自动出现在下面。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("没抓到 App 流量？") {}
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsPalette.accent)
            }
            .padding(.horizontal, 18).padding(.vertical, 7)
            .background(SettingsPalette.accent.opacity(0.05))

            Divider()

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                    Text("搜索域名、路径…").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .frame(height: InterfaceMetrics.controlHeight)
                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius).stroke(SettingsPalette.border))

                SettingsSegmentedPicker(
                    selection: $state.captureFilter,
                    options: ["全部", "JSON", "异常", "慢请求"].map { SettingsPickerOption($0, $0) },
                    compact: true
                )
                FeaturePanelIconButton(icon: "line.3.horizontal.decrease", title: "更多筛选") { }
                Button("已选 1 条") {}
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: InterfaceMetrics.controlHeight)
                    .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
                Button("对比") {}
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SettingsPalette.accent)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)

            Divider()

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text("方法").frame(width: 52, alignment: .leading)
                    Text("状态").frame(width: 46, alignment: .leading)
                    Text("路径").frame(maxWidth: .infinity, alignment: .leading)
                    Text("域名").frame(width: 150, alignment: .leading)
                    Text("耗时").frame(width: 62, alignment: .trailing)
                    Text("大小").frame(width: 58, alignment: .trailing)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14).padding(.vertical, 5)

                ForEach(Array(captureRows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 0) {
                        Text(row.method)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(row.method == "POST" ? .orange : SettingsPalette.accent)
                            .frame(width: 52, alignment: .leading)
                        Text(row.status)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(row.status.hasPrefix("2") ? SettingsPalette.teal : .red)
                            .frame(width: 46, alignment: .leading)
                        Text(row.path)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(row.host)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(width: 150, alignment: .leading)
                        Text(row.duration)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 62, alignment: .trailing)
                        Text(row.size)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 26)
                    .background(index == 0 ? SettingsPalette.accent.opacity(0.10) : .clear)
                }
            }
            .padding(.bottom, 4)

            Divider()

            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            HStack {
                Text("正在记录 · 已捕获 25 条")
                Spacer()
                Text("25 条").monospacedDigit()
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16).padding(.vertical, 7)
        }
        .font(.system(size: 12))
        .foregroundStyle(SettingsPalette.ink)
        .background(SettingsPalette.canvas)
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
    }

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("GET").font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(SettingsPalette.accent)
                Text("https://www.google.com/")
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "star").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Text("编辑重放").font(.system(size: 11.5)).foregroundStyle(SettingsPalette.accent)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)

            HStack(spacing: 14) {
                ForEach(["概览", "请求", "响应", "消息"], id: \.self) { tab in
                    Text(tab)
                        .font(.system(size: 11.5, weight: tab == "响应" ? .semibold : .regular))
                        .foregroundStyle(tab == "响应" ? SettingsPalette.accent : .secondary)
                        .padding(.vertical, 4)
                        .overlay(alignment: .bottom) {
                            if tab == "响应" {
                                Rectangle().fill(SettingsPalette.accent).frame(height: 2)
                            }
                        }
                }
                Spacer()
                Text("文本").font(.system(size: 11)).foregroundStyle(.secondary)
                Text("JSON").font(.system(size: 11)).foregroundStyle(.secondary)
                Text("97 KB").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)

            Divider().padding(.top, 6)

            Text("""
            <!doctype html><html itemscope="" itemtype="http://schema.org/WebPage" lang="zh-CN">
            <head><meta content="text/html; charset=UTF-8" http-equiv="Content-Type">
            <title>Google</title>
            <style>body{font-family:Arial,sans-serif} .gb_1a{color:#202124}</style>
            </head>
            <body class="srp" onload="document.f&amp;&amp;document.f.q.focus();">
              <div id="viewport"><div id="searchform"><form action="/search" method="GET">
                <input name="q" value="" title="搜索" maxlength="2048" autocomplete="off">
              </form></div></div>
              <div id="res"><div class="g"><h3>OneBoard · 抓包工作台</h3>
                <cite>https://www.google.com/</cite>
                <span>HTTP/2 200 · content-type: text/html; charset=UTF-8</span>
              </div></div>
            </body></html>
            """)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 12)
            .padding(.top, 10)

            HStack {
                Text("响应体 97 KB · 这里显示前 6 KB，滚动查看全部")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("复制响应").font(.system(size: 10.5)).foregroundStyle(SettingsPalette.accent)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    private var captureRows: [(method: String, status: String, path: String, host: String, duration: String, size: String)] {
        [
            ("GET", "200", "/", "www.google.com", "883 ms", "97 KB"),
            ("GET", "200", "/images/branding/googlelogo/2x/googlelogo_color_272x92dp.png", "www.google.com", "141 ms", "2 KB"),
            ("GET", "200", "/images/nav_logo229.png", "www.google.com", "149 ms", "12 KB"),
            ("GET", "200", "/xjs/_/js/k=xjs.hp.965z_JPy_g/m=snbr,hb,d?cb=1219902236", "www.google.com", "149 ms", "0 KB"),
            ("POST", "500", "/api/v1/checkout", "api.oneboard.app", "312 ms", "412 B"),
        ]
    }

    /// 现状版：与 CaptureWorkbenchView 一比一（186pt 侧栏 + 工具入口 + 会话条）。
    private var captureWorkbench: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                SettingsBadgeIcon(symbol: "network", color: .cyan, size: 28)
                Text("网络抓包").font(.system(size: 15, weight: .semibold))
                HStack(spacing: 6) {
                    Circle().fill(Color.secondary.opacity(0.45)).frame(width: 6, height: 6)
                    Text("未开始").font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(SettingsPalette.muted)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Color.primary.opacity(0.07), in: Capsule())
                Spacer()
                Button { } label: { Label("开始抓包", systemImage: "play.fill") }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                FeaturePanelIconButton(icon: "sidebar.right", title: "展开 AI 助手") { }
                FeaturePanelIconButton(icon: "slider.horizontal.3", title: "抓包设置") { }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 11)

            Divider()

            HStack(spacing: 0) {
                captureSidebar.frame(width: 186)
                Divider()
                VStack(spacing: 0) {
                    captureSessionBar
                    Divider()
                    captureOnboarding
                }
            }

            Divider()

            HStack {
                Text("未开始").lineLimit(2)
                Spacer()
                Text("0 条").monospacedDigit()
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .font(.system(size: 12))
        .foregroundStyle(SettingsPalette.ink)
        .background(SettingsPalette.canvas)
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
    }

    private var captureSidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("工作区")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 6)
            captureNavRow("本次抓包", "tray.full", count: "0", selected: true)
            captureNavRow("我的收藏", "star", count: "0")
            captureNavRow("重放记录", "arrow.clockwise", count: "0")
            captureNavRow("历史会话", "clock.arrow.circlepath")
            Divider().padding(.vertical, 8)
            Text("工具")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 4)
            captureNavRow("规则与断点", "point.topleft.down.curvedto.point.bottomright.up")
            captureNavRow("本地 Mock 服务", "server.rack")
            captureNavRow("设备与证书", "lock.shield", dot: .orange)
            captureNavRow("连接与消息", "point.3.connected.trianglepath.dotted", count: "0")
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Image(systemName: "plus")
                Text("新建会话")
            }
            .font(.system(size: 12, weight: .medium))
            .frame(maxWidth: .infinity)
            .frame(height: InterfaceMetrics.controlHeight)
            .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
        }
        .padding(10)
    }

    private func captureNavRow(_ title: String, _ icon: String, count: String? = nil,
                               selected: Bool = false, dot: Color? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).frame(width: 16)
            Text(title)
            Spacer()
            if let dot {
                Circle().fill(dot).frame(width: 6, height: 6)
            } else if let count {
                Text(count).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 10)
        .frame(height: InterfaceMetrics.controlHeight)
        .foregroundStyle(selected ? SettingsPalette.accent : SettingsPalette.ink)
        .background(selected ? SettingsPalette.accent.opacity(0.12) : .clear,
                    in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
    }

    private var captureSessionBar: some View {
        HStack(spacing: 8) {
            Text("抓包 12月4日 14:32")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Text("0 / 0")
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.primary.opacity(0.055), in: Capsule())
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(SettingsPalette.hover.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Spacer(minLength: 4)
            Button("对比") { }
                .disabled(true)
            HStack(spacing: 4) {
                Text("批量操作")
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: InterfaceMetrics.controlHeight)
            .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
            .foregroundStyle(SettingsPalette.muted)
            Button { } label: { Label("AI 助手", systemImage: "sparkles") }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// 首次进入的引导：只说三步，把证书前置条件收在右下角一行。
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
                        Text("看清每个请求").font(.system(size: 19, weight: .semibold))
                        Text("抓包记录本机网页与 App 的 HTTP/HTTPS 流量，用来排查接口和数据。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 16) {
                    captureOnboardingStep(1, title: "开始抓包", detail: "点右上角「开始抓包」，OneBoard 会自动准备好代理。")
                    captureOnboardingStep(2, title: "操作要观察的网页或 App", detail: "产生的请求会实时出现在这里，可以按域名、状态码筛选。")
                    captureOnboardingStep(3, title: "点开任意一条", detail: "查看请求头、响应正文与耗时，还能复制 cURL 或编辑重放。")
                }

                HStack(spacing: 10) {
                    Button { } label: { Label("开始抓包", systemImage: "play.fill") }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    Button { } label: { Label("抓包设置", systemImage: "slider.horizontal.3") }
                    Spacer(minLength: 8)
                    Button { } label: {
                        Label("HTTPS 需要信任证书", systemImage: "checkmark.seal")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(SettingsPalette.accent)
                }
            }
            .frame(maxWidth: 540, alignment: .leading)
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SettingsPalette.surface)
    }

    private func captureOnboardingStep(_ index: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(index)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(SettingsPalette.accent)
                .frame(width: 22, height: 22)
                .background(SettingsPalette.accent.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var localMockPanel: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle().fill(state.mockServerRunning ? Color.green : Color.gray).frame(width: 9, height: 9)
                    Text(state.mockServerRunning ? "运行中 · localhost:\(state.mockPort)" : "已停止")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    if state.mockCORSEnabled {
                        Text("CORS 已开启")
                            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.teal)
                            .padding(.horizontal, 7).padding(.vertical, 2.5)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                    }
                    Spacer()
                    Button(state.mockServerRunning ? "停止" : "启动") { state.mockServerRunning.toggle() }
                }

                Text("基于原生 Network.framework 回环监听：无需开启 mitmproxy、不改系统代理、不依赖证书。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)

                VStack(spacing: 6) {
                    ForEach(Array(state.mockRoutes.enumerated()), id: \.offset) { idx, route in
                        Button {
                            state.mockSelectedRouteIndex = idx
                            state.mockStatusCode = route.status
                            state.mockLatencyMs = Double(route.delayMs)
                        } label: {
                            HStack(spacing: 8) {
                                Text(route.method).font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(route.method == "POST" ? .orange : .blue).frame(width: 40, alignment: .leading)
                                Text(route.path).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                                Spacer()
                                Text("\(route.status)").font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(route.status >= 400 ? .red : .green)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background((route.status >= 400 ? Color.red : Color.green).opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                                Text("\(route.delayMs)ms").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                                Text("命中 \(route.hits)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .background(state.mockSelectedRouteIndex == idx ? SettingsPalette.accent.opacity(0.10) : SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().opacity(0.45)

                HStack(spacing: 8) {
                    Text("状态码").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    ForEach([200, 401, 403, 500], id: \.self) { code in
                        Button("\(code)") {
                            state.mockStatusCode = code
                            state.mockRoutes[state.mockSelectedRouteIndex].status = code
                        }
                        .buttonStyle(FeatureSelectionStyle(selected: state.mockStatusCode == code, horizontalPadding: 8))
                    }
                    Spacer()
                    Text("延迟 \(Int(state.mockLatencyMs))ms").font(.system(size: 11.5, design: .monospaced))
                    Slider(value: $state.mockLatencyMs, in: 0...1500, step: 20)
                        .frame(width: 110)
                        .onChange(of: state.mockLatencyMs) { _, val in
                            state.mockRoutes[state.mockSelectedRouteIndex].delayMs = Int(val)
                        }
                }

                Text(state.mockRoutes[state.mockSelectedRouteIndex].body)
                    .font(.system(size: 11.5, design: .monospaced))
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(16)
        }
    }

    private var requestDiffPanel: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("任意两次请求对比 Diff").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    SettingsSegmentedPicker(
                        selection: $state.captureDiffTab,
                        options: ["响应体", "请求体", "Query", "Header"].map { SettingsPickerOption($0, $0) },
                        compact: true
                    )
                }

                HStack(spacing: 12) {
                    Toggle("仅看差异块", isOn: $state.captureDiffOnlyChanges)
                        .toggleStyle(.switch).controlSize(.small)
                    Toggle("忽略动态噪声（timestamp / traceId）", isOn: $state.captureDiffIgnoreNoise)
                        .toggleStyle(.switch).controlSize(.small)
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 4) {
                    if !state.captureDiffOnlyChanges {
                        diffCodeLine("  \"orderId\": \"ORD-9021\",", 0)
                    }
                    if !state.captureDiffIgnoreNoise {
                        diffCodeLine("- \"traceId\": \"tr_88a1c902\",", -1)
                        diffCodeLine("+ \"traceId\": \"tr_91f0d441\",", 1)
                    }
                    diffCodeLine("- \"amount\": 199.00,", -1)
                    diffCodeLine("+ \"amount\": 179.00,", 1)
                    diffCodeLine("- \"status\": \"pending\",", -1)
                    diffCodeLine("+ \"status\": \"paid\",", 1)
                    diffCodeLine("+ \"couponApplied\": \"VIP20\"", 1)
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))

                Text(state.captureDiffAIHint).font(.system(size: 11)).foregroundStyle(.secondary)

                HStack {
                    Button("复制 Unified Diff") {
                        state.captureDiffAIHint = "已复制格式化 Unified Diff 到剪贴板"
                    }
                    Spacer()
                    Button("AI 解释两次响应差异") {
                        state.captureDiffAIHint = "AI 结论：新增优惠券字段 couponApplied，实付金额 199.00 → 179.00，状态推进为 paid。"
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                }
            }
            .padding(16)
        }
    }

    private func diffCodeLine(_ text: String, _ kind: Int) -> some View {
        Text(text)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(kind < 0 ? .red : (kind > 0 ? .green : .primary))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                kind < 0 ? Color.red.opacity(0.11) : (kind > 0 ? Color.green.opacity(0.11) : .clear),
                in: RoundedRectangle(cornerRadius: 5)
            )
    }
}
