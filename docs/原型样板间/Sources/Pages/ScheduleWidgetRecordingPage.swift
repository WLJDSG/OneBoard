import SwiftUI

/// 1:1 还原日程月历待办 + Mac 状态 + 桌面小组件画廊（含模块三）+ 录屏后处理（含模块一）+ 抓包/翻译速览
struct ScheduleWidgetRecordingPrototypeView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        if ["weather", "weatherDetail", "weatherCity", "weatherAutomatic", "weatherLoading"].contains(state.showcaseOverlay) {
            CalendarWeatherPreview(state: state)
        } else if state.showcaseOverlay == "widgets" {
            DesktopWidgetsPage(state: state)
        } else if state.showcaseOverlay == "annotations" {
            AnnotationControlsPreview(state: state)
        } else if state.showcaseOverlay == "screenshot" {
            ScreenshotInteractionsPreview(state: state)
        } else {
            dashboard
        }
    }

    private var dashboard: some View {
        ScrollView {
            VStack(spacing: 18) {
                // 第一行：日程与待办面板 + Mac 状态面板（统一采用 SettingsPalette.canvas 浮窗外壳 + SettingsPalette.surface 卡片）
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SettingsBadgeIcon(symbol: "calendar.badge.clock", color: .red, size: 22)
                            Text("日程与待办面板（960×590 结构）").font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Button("7 天天气") { state.showcaseOverlay = "weather" }
                                .controlSize(.small)
                                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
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
                        Button {
                            state.showcaseOverlay = "widgets"
                        } label: {
                            Label("查看供应商额度与设备电量小组件", systemImage: "rectangle.grid.1x2")
                        }
                        .controlSize(.small)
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
                                Button("标注") { state.showcaseOverlay = "annotations" }
                                Button("识图") { state.showcaseOverlay = "screenshot" }
                                Button("贴图") { state.showcaseOverlay = "screenshot" }
                                    .buttonStyle(SettingsActionStyle(prominent: true))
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
        .hideAppKitScrollIndicators()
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

private struct ScreenshotInteractionsPreview: View {
    @ObservedObject var state: PrototypeState
    @State private var hasShadow = true
    @State private var editingPin = false
    @State private var pinCrop: CGRect?
    @State private var pinClosed = false
    @State private var hoveredHandle: Int?
    @State private var showExampleSelection = true
    @State private var pinAction = ""
    private let handles: [NSCursor.FrameResizePosition] = [
        .topLeft, .top, .topRight, .left, .right, .bottomLeft, .bottom, .bottomRight,
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                SettingsBadgeIcon(symbol: "viewfinder", color: .blue, size: 28)
                Text("截图与贴图").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button("调整标注") { state.showcaseOverlay = "annotations" }
                Button("返回总览") { state.showcaseOverlay = "" }
            }
            HStack(alignment: .top, spacing: 16) {
                stage("调整选区", "把指针移到边缘或角点，沿箭头方向拖动。") {
                    selection
                }
                stage("置顶图片", "右键点贴图，选「重新编辑」，在已截图片内重新框选。") {
                    pinned
                }
                stage("原位识图", "直接在图上拖选文字，按 ⌘C 复制。") {
                    VStack(spacing: 14) {
                        note(selectable: true)
                            .overlay(Rectangle().strokeBorder(Color.blue, lineWidth: 2))
                        toolbar(recognizing: true)
                    }
                }
            }
        }
        .padding(26)
    }

    private func stage<Content: View>(_ title: String, _ hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 16, weight: .semibold))
            content()
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: 390, maxHeight: 450)
                .background(Color.primary.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
            Text(hint).font(.system(size: 13)).foregroundStyle(.secondary)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .topLeading)
        }
        .padding(16)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(SettingsPalette.border))
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private func note(selectable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("团队日历", systemImage: "calendar").font(.system(size: 12, weight: .medium))
                .foregroundStyle(SettingsPalette.accent)
            Text("产品评审").font(.system(size: 23, weight: .bold))
            Text("12 月 24 日 · 周四").font(.system(size: 14, weight: .medium))
            Divider()
            Label("14:00 – 15:00", systemImage: "clock")
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse")
                Text("三楼 · 松林会议室")
                    .background(selectable && showExampleSelection ? Color.blue.opacity(0.27) : .clear)
                if selectable && showExampleSelection {
                    Image(nsImage: NSCursor.iBeam.image).frame(height: 16)
                }
            }
        }
        .font(.system(size: 14))
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.canvas)
        .textSelection(.enabled)
        .onHover { inside in
            if inside && selectable { showExampleSelection = false }
        }
    }

    private var selection: some View {
        VStack(spacing: 14) {
            note()
                .overlay(Rectangle().strokeBorder(Color.blue, lineWidth: 2))
                .overlay {
                    GeometryReader { bounds in
                        ForEach(handles.indices, id: \.self) { index in
                            let row = index < 3 ? 0 : (index < 5 ? 1 : 2)
                            let column = index < 4 ? index % 3 : (index + 1) % 3
                            let cursor = NSCursor.frameResize(position: handles[index], directions: .all)
                            ZStack {
                                Circle().fill(.white).frame(width: 9, height: 9)
                                    .overlay(Circle().strokeBorder(Color.blue, lineWidth: 1.5))
                                if hoveredHandle == nil && index == 7 {
                                    Image(nsImage: cursor.image).allowsHitTesting(false)
                                }
                            }
                            .frame(width: column == 1 ? bounds.size.width - 22 : 22,
                                   height: row == 1 ? bounds.size.height - 22 : 22)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside {
                                    hoveredHandle = index
                                    cursor.set()
                                } else if hoveredHandle == index {
                                    hoveredHandle = nil
                                    NSCursor.arrow.set()
                                }
                            }
                            .position(x: CGFloat(column) * bounds.size.width / 2, y: CGFloat(row) * bounds.size.height / 2)
                        }
                    }
                }
            toolbar(recognizing: false)
        }
    }

    private func toolbar(recognizing: Bool) -> some View {
        HStack(spacing: 13) {
            Image(systemName: "rectangle")
            Image(systemName: "arrow.up.right")
            Image(systemName: "textformat")
            Divider().frame(height: 17)
            Image(systemName: "pin")
            Image(systemName: "text.viewfinder")
                .foregroundStyle(recognizing ? Color.blue : .primary)
                .padding(5)
                .background(recognizing ? Color.blue.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 5))
            Image(systemName: "checkmark").foregroundStyle(Color.blue)
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 12).frame(height: 38)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(SettingsPalette.border))
    }

    private var pinCropEditor: some View {
        note()
            .allowsHitTesting(false)
            .overlay {
                GeometryReader { proxy in
                    let bounds = CGRect(origin: .zero, size: proxy.size)
                    let crop = (pinCrop ?? bounds).intersection(bounds)
                    ZStack {
                        Path { path in
                            path.addRect(bounds)
                            if !crop.isEmpty { path.addRect(crop) }
                        }
                        .fill(Color.black.opacity(0.38), style: FillStyle(eoFill: true))
                        if !crop.isEmpty {
                            Rectangle().strokeBorder(Color.blue, lineWidth: 2)
                                .frame(width: crop.width, height: crop.height)
                                .position(x: crop.midX, y: crop.midY)
                        }
                    }
                    .contentShape(Rectangle())
                    .onHover { inside in (inside ? NSCursor.crosshair : NSCursor.arrow).set() }
                    .gesture(DragGesture(minimumDistance: 3).onChanged { drag in
                        let rect = CGRect(origin: drag.startLocation, size: drag.translation).standardized
                        let clipped = rect.intersection(bounds)
                        if clipped.width >= 4 && clipped.height >= 4 { pinCrop = clipped }
                    })
                }
            }
            .clipped()
    }

    @ViewBuilder private var pinned: some View {
        if pinClosed {
            Button("重新展示贴图") { pinClosed = false }
        } else if editingPin {
            VStack(spacing: 14) {
                pinCropEditor
                HStack {
                    Button("重置选区") { pinCrop = nil }
                    Button("返回贴图") { editingPin = false }
                }
            }
        } else {
            ZStack(alignment: .bottomTrailing) {
                note()
                    .shadow(color: .black.opacity(hasShadow ? 0.22 : 0), radius: 9, y: 4)
                    .padding(.bottom, 134)
                    .contextMenu { pinActions }
                VStack(alignment: .leading, spacing: 0) { pinActions }
                    .buttonStyle(.plain)
                    .font(.system(size: 13))
                    .padding(5)
                    .frame(width: 152)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(SettingsPalette.border))
                    .padding(.trailing, 12)
            }
            .overlay(alignment: .bottomLeading) {
                Text(pinAction).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var pinActions: some View {
        pinActionRow("复制图片") { pinAction = "复制图片" }
        pinActionRow("另存为…") { pinAction = "另存为…" }
        Divider().padding(.vertical, 4)
        pinActionRow("窗口阴影", checked: hasShadow) { hasShadow.toggle() }
        pinActionRow("重新编辑") {
            pinCrop = nil
            editingPin = true
        }
        Divider().padding(.vertical, 4)
        pinActionRow("关闭") { pinClosed = true }
    }

    private func pinActionRow(_ title: String, checked: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).opacity(checked ? 1 : 0)
                Text(title)
                Spacer()
            }
            .padding(.horizontal, 7)
            .frame(height: 25)
            .contentShape(Rectangle())
        }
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

private struct AnnotationControlsPreview: View {
    @ObservedObject var state: PrototypeState
    @State private var text = "改到周四"
    @State private var useEllipse = true
    @State private var activeMark = 3
    @State private var sizes: [CGFloat] = [3, 2, 28, 8]
    @State private var fontSize = 19.0
    @State private var initialFont: CGFloat?
    @FocusState private var typing: Bool
    @State private var box = CGRect(x: 22, y: 99, width: 164, height: 42)
    @State private var dragStart: CGRect?
    @State private var offset: CGSize = .zero
    @GestureState private var translation: CGSize = .zero

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                SettingsBadgeIcon(symbol: "rectangle.and.pencil.and.ellipsis", color: .blue, size: 28)
                Text("调整标注").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button("返回截图与贴图") { state.showcaseOverlay = "screenshot" }
            }
            HStack(alignment: .top, spacing: 18) {
                example("矩形与画圈", "点边线附近选中，拖边线移动，拖控制点缩放。") {
                    let outline = useEllipse ? AnyShape(Ellipse()) : AnyShape(Rectangle())
                    outline.stroke(Color.red, lineWidth: 2)
                        .frame(width: box.width, height: box.height)
                        .contentShape(outline.stroke(style: StrokeStyle(lineWidth: 28)))
                        .position(x: box.midX, y: box.midY)
                        .gesture(adjust(nil, nil))
                    ForEach(0..<9, id: \.self) { i in
                        if i != 4 {
                            let col = i % 3, row = i / 3
                            Circle().fill(.white).frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Color.blue, lineWidth: 1.5))
                                .frame(width: 20, height: 20).contentShape(Rectangle())
                                .position(x: box.minX + CGFloat(col) * box.width / 2, y: box.minY + CGFloat(row) * box.height / 2)
                                .gesture(adjust(col, row))
                        }
                    }
                }
                example("调整文字", "拖动文字换位置，拖控制点调字号，双击改字。") {
                    Text(text).font(.system(size: fontSize, weight: .medium)).foregroundStyle(.red)
                        .padding(.horizontal, 6).padding(.vertical, 5)
                        .onTapGesture(count: 2) { typing = true }
                        .gesture(DragGesture(coordinateSpace: .global).updating($translation) { value, shift, _ in shift = value.translation }
                            .onEnded { offset.width += $0.translation.width; offset.height += $0.translation.height })
                        .overlay {
                            GeometryReader { proxy in
                                ForEach(0..<9, id: \.self) { i in
                                    if i != 4 {
                                        let col = CGFloat(i % 3), row = CGFloat(i / 3)
                                        Circle().fill(.white).frame(width: 8, height: 8)
                                            .overlay(Circle().stroke(.blue, lineWidth: 1.5))
                                            .frame(width: 14, height: 14).contentShape(Rectangle())
                                            .position(x: col * proxy.size.width / 2, y: row * proxy.size.height / 2)
                                            .gesture(scaleText(col, row))
                                    }
                                }
                            }
                        }
                        .offset(x: 44 + offset.width + translation.width, y: 160 + offset.height + translation.height)
                }
                example("原位输入", "文字从左向右输入。按回车完成，按 Esc 取消。") {
                    HStack(spacing: 1) {
                        TextField("", text: $text).textFieldStyle(.plain).fixedSize().focused($typing)
                        if !typing { Rectangle().fill(.red).frame(width: 1.5, height: fontSize) }
                    }
                    .font(.system(size: fontSize, weight: .medium)).foregroundStyle(.red)
                    .padding(.horizontal, 6).padding(.vertical, 5)
                    .offset(x: 44, y: 160)
                }
            }
            HStack(spacing: 24) {
                ForEach(0..<4, id: \.self) { index in
                    Button { activeMark = index } label: {
                        mark(index)
                            .frame(width: 102, height: 36)
                            .contentShape(Rectangle())
                    }
                }
                Divider().frame(height: 28)
                Text(["线宽", "线宽", "编号", "颗粒"][activeMark])
                Button("−") { adjustStyle(-1) }
                Text("\(Int(sizes[activeMark]))").monospacedDigit()
                Button("+") { adjustStyle(1) }
                Spacer()
                Text("点线条附近，调整样式").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).padding(18)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12))
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
        }.padding(26)
    }

    private func adjustStyle(_ direction: CGFloat) {
        let step: CGFloat = activeMark < 2 ? 1 : 2
        sizes[activeMark] = min([12, 12, 48, 24][activeMark],
                                max([1, 1, 20, 4][activeMark], sizes[activeMark] + direction * step))
    }

    private func mark(_ index: Int) -> some View {
        let size = sizes[index]
        return ZStack {
            if index < 2 {
                Path { path in
                    path.move(to: CGPoint(x: 8, y: 27))
                    path.addLine(to: CGPoint(x: 94, y: 9))
                    if index == 0 {
                        path.addLine(to: CGPoint(x: 82, y: 6))
                        path.move(to: CGPoint(x: 94, y: 9))
                        path.addLine(to: CGPoint(x: 85, y: 17))
                    }
                }.stroke(.red, lineWidth: size)
            } else if index == 2 {
                Circle().fill(.red).frame(width: size, height: size)
                    .overlay(Text("1").font(.system(size: size * 0.52, weight: .bold)).foregroundStyle(.white))
            } else {
                Canvas { context, bounds in
                    for x in 0...Int(bounds.width / size) {
                        for y in 0...Int(bounds.height / size) {
                            let tile = CGRect(x: CGFloat(x) * size, y: CGFloat(y) * size, width: size, height: size)
                            context.fill(Path(tile), with: .color(.gray.opacity(0.3 + Double((x * 3 + y) % 5) * 0.16)))
                        }
                    }
                }.clipped()
            }
        }
        .overlay {
            if index == activeMark {
                if index < 2 {
                    handle.position(x: 8, y: 27)
                    handle.position(x: 94, y: 9)
                } else {
                    let width = index == 2 ? size : 102
                    let height = index == 2 ? size : 36
                    Rectangle().strokeBorder(.blue, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .frame(width: width, height: height)
                        .overlay { ForEach(0..<9, id: \.self) { i in
                            if i != 4 {
                                handle.position(x: CGFloat(i % 3) * width / 2, y: CGFloat(i / 3) * height / 2)
                            }
                        } }
                }
            }
        }
    }

    private var handle: some View {
        Circle().fill(.white).frame(width: 9, height: 9).overlay(Circle().strokeBorder(.blue, lineWidth: 1.4))
    }

    private func scaleText(_ col: CGFloat, _ row: CGFloat) -> some Gesture {
        DragGesture(coordinateSpace: .global).onChanged { drag in
            let start = initialFont ?? fontSize
            initialFont = start
            let delta = (col - 1) * drag.translation.width / 5 + (row - 1) * drag.translation.height / 2
            fontSize = max(15, min(25, (start + delta).rounded()))
        }.onEnded { _ in initialFont = nil }
    }

    private func adjust(_ col: Int?, _ row: Int?) -> some Gesture {
        DragGesture(coordinateSpace: .global).onChanged { drag in
            let start = dragStart ?? box
            dragStart = start
            let dx = drag.translation.width, dy = drag.translation.height
            guard let col, let row else { box = start.offsetBy(dx: dx, dy: dy); return }
            let x = col == 0 ? min(start.minX + dx, start.maxX - 14) : start.minX
            let y = row == 0 ? min(start.minY + dy, start.maxY - 14) : start.minY
            box = CGRect(x: x, y: y, width: max(14, start.maxX - x + (col == 2 ? dx : 0)), height: max(14, start.maxY - y + (row == 2 ? dy : 0)))
        }.onEnded { _ in dragStart = nil }
    }

    private func example<Content: View>(_ title: String, _ hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.system(size: 16, weight: .semibold))
            VStack(spacing: 18) {
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 18) {
                        Label("团队日历", systemImage: "calendar").font(.system(size: 13, weight: .medium)).foregroundStyle(.blue)
                        Text("产品评审").font(.system(size: 23, weight: .bold))
                        Text("12 月 23 日 · 周三").font(.system(size: 16, weight: .medium))
                    }.padding(32).frame(maxWidth: .infinity, alignment: .topLeading).frame(height: 238, alignment: .topLeading)
                    content()
                }.frame(height: 238).background(SettingsPalette.canvas).clipped()
                HStack(spacing: 13) {
                    if title == "矩形与画圈" {
                        Button { useEllipse.toggle() } label: {
                            Image(systemName: useEllipse ? "circle" : "rectangle").foregroundStyle(.blue)
                        }.help("切换矩形与圆形")
                    } else {
                        Image(systemName: "textformat").foregroundStyle(.blue)
                    }
                    Circle().fill(.red).frame(width: 15, height: 15)
                    Divider().frame(height: 17)
                    if title == "矩形与画圈" { Text("线宽    −    2    +") }
                    else {
                        Text("字号")
                        Button("−") { fontSize = max(15, fontSize - 1) }
                        Text("\(Int(fontSize))").monospacedDigit()
                        Button("+") { fontSize = min(25, fontSize + 1) }
                    }
                }.font(.system(size: 14, weight: .medium)).buttonStyle(.plain).padding(.horizontal, 12).frame(height: 38)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 9))
            }.padding(20).frame(maxWidth: .infinity, minHeight: 380)
                .background(Color.primary.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
            Text(hint).font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(3)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
        }.padding(16).background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 14))
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }
}

@MainActor
private struct CalendarWeatherSkeleton: View {
    static let height: CGFloat = 114

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 13) {
                Capsule().frame(width: 98, height: 13)
                RoundedRectangle(cornerRadius: 8).frame(width: 119, height: 32)
                Capsule().frame(width: 83, height: 10)
            }
            Spacer()
            Circle().frame(width: 43, height: 43).padding(.trailing, 24).padding(.top, 4)
        }
        .foregroundStyle(.white.opacity(0.42))
        .padding(14).frame(maxWidth: .infinity).frame(height: Self.height)
        .background(LinearGradient(colors: [Color(red: 0.27, green: 0.41, blue: 0.60),
                                            Color(red: 0.56, green: 0.72, blue: 0.83)],
                                   startPoint: .bottomLeading, endPoint: .topTrailing),
                    in: RoundedRectangle(cornerRadius: 15))
        .accessibilityHidden(true)
    }
}

@MainActor
private struct CalendarWeatherPreview: View {
    @ObservedObject var state: PrototypeState
    private var expanded: Bool { state.showcaseOverlay == "weatherDetail" }
    @AppStorage("prototype.weather.favorites") private var favorites = "杭州|上海|深圳|北京"
    @AppStorage("prototype.weather.selection") private var lastPlace = "杭州"
    @State private var previewPlace: String?
    private var selection: String { previewPlace ?? lastPlace }
    private var saved: [String] { favorites.split(separator: "|").map(String.init) }
    private var automatic: Bool { selection == "当前位置" }
    private var city: String? { selection.isEmpty ? nil : automatic ? "宁波" : selection }
    @State private var choosingCity = false
    @State private var agendaPosition = ScrollPosition(edge: .top)
    @State private var country = "中国"
    @State private var region = "浙江省"
    @State private var locality = "宁波"
    private let places = [
        "中国": ["浙江省": ["杭州", "宁波", "温州", "绍兴"], "广东省": ["广州", "深圳", "珠海"], "江苏省": ["南京", "苏州"], "北京市": ["北京"], "上海市": ["上海"]],
        "日本": ["东京都": ["东京"], "大阪府": ["大阪", "堺"], "北海道": ["札幌", "函馆"]],
        "美国": ["加利福尼亚州": ["旧金山", "洛杉矶"], "纽约州": ["纽约", "布法罗"]],
        "新加坡": ["新加坡": ["新加坡"]]
    ]
    @State private var firstHour: Int? = 9
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected = 10
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    private let lunar = "廿二 廿三 廿四 廿五 廿六 廿七 廿八 大雪 三十 冬月 初二 初三 初四 初五 初六 初七 初八 初九 初十 十一 十二 十三 冬至 十五 十六 十七 十八 十九 二十 廿一 廿二 廿三 元旦 廿五 廿六 廿七 廿八 廿九 三十 腊月 初二 初三".components(separatedBy: " ")
    private let samples: [(symbol: String, label: String, high: Int, low: Int, rain: Int)] = [
        ("sun.max.fill", "晴", 16, 7, 5), ("cloud.sun.fill", "多云", 15, 8, 20),
        ("cloud.rain.fill", "小雨", 12, 6, 80), ("cloud.drizzle.fill", "小雨", 10, 5, 65),
        ("cloud.fill", "阴", 11, 4, 30), ("cloud.sun.fill", "多云", 13, 5, 15),
        ("sun.max.fill", "晴", 15, 6, 5)
    ]
    private var days: [(symbol: String, label: String, high: Int, low: Int, rain: Int)] {
        let shift = ["杭州": 0, "上海": 1, "深圳": 6, "北京": -10, "宁波": 2][city ?? ""] ?? 3
        return samples.indices.map { index in
            let value = samples[(index + abs(shift)) % samples.count]
            return (value.symbol, value.label, value.high + shift, value.low + shift, value.rain)
        }
    }

    private let events = [10: "项目周会", 11: "设计评审", 12: "周末徒步", 14: "产品例会", 16: "客户回访"]
    private var weekday: String { "周" + weekdays[selected % 7] }
    private var accent: Color { SettingsPalette.accent }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("返回日程概览") { state.showcaseOverlay = "" }
                Spacer()
                Text("天气与日程均为示例数据").foregroundStyle(.secondary)
            }.font(.caption).frame(width: 960)
            HStack(spacing: 0) {
                VStack(spacing: 8) {
                    HStack(spacing: 16) {
                        Text("2026年12月").font(.system(size: 20, weight: .semibold))
                        Button("今天") { selected = 10 }
                        Spacer()
                        Text("09:41").monospacedDigit().foregroundStyle(.secondary)
                    }.frame(height: 44)
                    HStack(spacing: 4) {
                        Text("周").frame(width: 22)
                        ForEach(weekdays, id: \.self) { Text($0).frame(maxWidth: .infinity) }
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(height: 30)
                    Divider()
                    ForEach(0..<6, id: \.self) { row in
                        HStack(spacing: 4) {
                            Text("\(row == 5 ? 1 : 49 + row)").font(.caption).foregroundStyle(.tertiary).frame(width: 22)
                            ForEach(0..<7, id: \.self) { col in
                                cell(row * 7 + col)
                            }
                        }
                    }
                }.padding(.horizontal, 20).padding(.vertical, 13).background(SettingsPalette.surface)
                Divider().padding(.vertical, 16)
                agenda.frame(width: 320).padding(.horizontal, 20).padding(.vertical, 13)
            }
            .frame(width: 960, height: 590)
            .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 18))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(SettingsPalette.border))
            .shadow(color: .black.opacity(0.10), radius: 12, y: 5)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            choosingCity = state.showcaseOverlay == "weatherCity"
            if state.showcaseOverlay == "weatherAutomatic" { previewPlace = "当前位置" }
            else if CommandLine.arguments.contains("--render") { previewPlace = "杭州" }
        }
        .onChange(of: selected) { _, date in
            firstHour = 9
            if !(10...16).contains(date) { state.showcaseOverlay = "weather" }
        }
    }

    private func switchPlace(_ name: String) {
        choosingCity = false
        previewPlace = nil
        lastPlace = name
        if name.isEmpty { state.showcaseOverlay = "weather" }
    }

    private func cityTab(_ name: String) -> some View {
        let active = selection == name
        return Button { switchPlace(name) } label: {
            Group {
                if name == "当前位置" {
                    Image(systemName: active ? "location.fill" : "location")
                } else {
                    Text(name)
                }
            }
            .font(.system(size: 12, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? accent : Color.secondary)
            .padding(.horizontal, 10).frame(height: 27)
            .background(active ? accent.opacity(0.12) : .clear, in: Capsule())
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(name).help(name == "当前位置" ? "自动定位当前城市" : name)
    }

    private var locationBar: some View {
        HStack(spacing: 4) {
            cityTab("当前位置")
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(saved, id: \.self) { name in
                            cityTab(name).id(name)
                                .contextMenu {
                                    Button("移除" + name) {
                                        let remaining = saved.filter { $0 != name }
                                        favorites = remaining.joined(separator: "|")
                                        if selection == name { switchPlace(remaining.first ?? "") }
                                    }
                                }
                        }
                    }
                }.hideAppKitScrollIndicators()
                .onChange(of: selection, initial: true) { _, name in
                    if saved.contains(name) { proxy.scrollTo(name, anchor: .center) }
                }
            }
            Button { choosingCity.toggle() } label: {
                HStack(spacing: 3) {
                    Image(systemName: choosingCity ? "xmark" : "mappin.and.ellipse")
                    Text(choosingCity ? "取消" : "选择城市")
                }.font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                    .contentTransition(.opacity)
                    .frame(width: 76, height: 26).background(SettingsPalette.surface, in: Capsule())
            }.buttonStyle(.plain).help(choosingCity ? "取消添加" : "添加地点")
        }.frame(height: 28)
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private func placeRow(_ title: String, selection: Binding<String>, options: [String]) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Menu {
                ForEach(options, id: \.self) { name in
                    Button { selection.wrappedValue = name } label: {
                        if name == selection.wrappedValue { Label(name, systemImage: "checkmark") }
                        else { Text(name) }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Spacer()
                    Text(selection.wrappedValue).fontWeight(.medium)
                }.frame(width: 175, height: 31).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        }.frame(height: 34)
    }

    private var cityChooser: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("添加地点").font(.system(size: 14, weight: .semibold))
            VStack(spacing: 1) {
                placeRow("国家或地区", selection: Binding(get: { country }, set: { value in
                    guard country != value else { return }
                    country = value
                    region = places[value]?.keys.sorted().first ?? ""
                    locality = places[value]?[region]?.first ?? ""
                }), options: ["中国", "日本", "美国", "新加坡"])
                if (places[country]?.count ?? 0) > 1 {
                    Divider()
                    placeRow("省 / 州", selection: Binding(get: { region }, set: { value in
                        guard region != value else { return }
                        region = value
                        locality = places[country]?[value]?.first ?? ""
                    }), options: places[country]?.keys.sorted() ?? [])
                }
                Divider()
                placeRow("城市", selection: $locality, options: places[country]?[region] ?? [])
            }
            Button {
                if !saved.contains(locality) { favorites = (saved + [locality]).joined(separator: "|") }
                switchPlace(locality)
            } label: {
                Text((saved.contains(locality) ? "切换到" : "添加并切换到") + locality)
                    .fontWeight(.medium).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background(accent, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain)
        }.padding(14).background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 14))
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private func cell(_ index: Int) -> some View {
        let current = (1...31).contains(index)
        let day = index == 0 ? 30 : index > 31 ? index - 31 : index
        return Button { selected = index } label: {
            VStack(spacing: 3) {
                Text("\(day)").font(.system(size: 18, weight: current ? .medium : .regular, design: .rounded))
                    .foregroundStyle(index == 10 ? accent : current ? Color.primary : Color.secondary)
                    .overlay(alignment: .trailing) {
                        if events[index] != nil {
                            Circle().fill(accent).frame(width: 4, height: 4).offset(x: 8, y: -5)
                        }
                    }
                Text(lunar[index]).font(.system(size: 11)).foregroundStyle(.secondary)
                if state.showcaseOverlay == "weatherLoading" && (10...16).contains(index) {
                    Capsule().fill(.secondary.opacity(0.18)).frame(width: 46, height: 7).frame(height: 13)
                } else if city != nil && (10...16).contains(index) {
                    let day = days[index - 10]
                    HStack(spacing: 3) {
                        weatherIcon(day.symbol).font(.system(size: 12))
                        Text("\(day.high)°").fontWeight(.medium)
                        Text("\(day.low)°").foregroundStyle(.secondary)
                    }.font(.system(size: 10)).monospacedDigit()
                        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(selected == index ? accent.opacity(0.11) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!current)
    }

    private func weatherIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.palette)
            .foregroundStyle(symbol == "sun.max.fill" ? Color.orange : Color.gray,
                             symbol == "cloud.sun.fill" ? Color.orange : Color.blue)
    }

    private func hourColumn(_ hour: Int) -> some View {
        let day = days[selected - 10]
        let daylight = (7...16).contains(hour)
        let curve = [25, 20, 15, 10, 5, 0, 0, 5, 20, 40, 55, 70, 85, 95, 100, 95, 85, 75, 60, 50, 45, 40, 35, 30]
        let temperature = day.low + ((day.high - day.low) * curve[hour] + 50) / 100
        let symbol = daylight ? day.symbol : day.symbol.replacingOccurrences(of: "sun.max", with: "moon.stars")
            .replacingOccurrences(of: "cloud.sun", with: "cloud.moon")
        return VStack(spacing: 7) {
            Text(String(format: "%02d时", hour)).font(.caption).foregroundStyle(.secondary)
            weatherIcon(symbol).font(.system(size: 17)).frame(height: 20)
            Text("\(temperature)°").font(.system(size: 14, weight: .semibold, design: .rounded))
            Text("\(max(0, day.rain - abs(14 - hour) * 2))%").font(.caption).foregroundStyle(.blue)
        }.frame(maxWidth: .infinity)
    }

    private func metric(_ icon: String, _ title: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 16)
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Text(value).fontWeight(.medium)
        }.frame(maxWidth: .infinity)
    }

    private var details: some View {
        let i = selected - 10
        let day = days[i]
        return VStack(spacing: 12) {
            HStack {
                Text("逐小时预报").fontWeight(.semibold)
                Spacer()
                Button { firstHour = max(0, (firstHour ?? 0) - 6) } label: {
                    Image(systemName: "chevron.left").frame(width: 24, height: 22)
                }.disabled(firstHour == 0).accessibilityLabel("上一时段")
                Button { firstHour = min(18, (firstHour ?? 0) + 6) } label: {
                    Image(systemName: "chevron.right").frame(width: 24, height: 22)
                }.disabled(firstHour == 18).accessibilityLabel("下一时段")
            }.buttonStyle(.plain)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { hour in
                        hourColumn(hour).containerRelativeFrame(.horizontal, count: 6, spacing: 0).id(hour)
                    }
                }.scrollTargetLayout()
            }
            .defaultScrollAnchor(UnitPoint(x: CGFloat(firstHour ?? 0) / 18, y: 0), for: .initialOffset)
            .scrollPosition(id: $firstHour, anchor: .leading)
            .hideAppKitScrollIndicators()
            Divider()
            HStack(spacing: 20) {
                metric("humidity.fill", "平均湿度", "\([52, 61, 88, 84, 65, 58, 48][i])%", .blue)
                metric("wind", "风力", ["北风", "东风", "东北风", "北风", "北风", "西风", "西风"][i] + "\(2 + i % 2)级", .teal)
            }
            HStack(spacing: 20) {
                metric("sun.max.fill", "紫外线", day.rain > 25 ? "1" : "4", .orange)
                metric("cloud.rain.fill", "降水量", ["0", "0", "6.2", "2.5", "0", "0", "0"][i] + " mm", .blue)
            }
            HStack(spacing: 20) {
                metric("sunrise.fill", "日出", "06:\(45 + i)", .orange)
                metric("sunset.fill", "日落", "17:0\(1 + i / 3)", .pink)
            }
        }.padding(12).background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 14))
            .monospacedDigit()
    }

    private func sky(_ sunny: Bool) -> some View {
        ZStack {
            LinearGradient(colors: sunny
                ? [Color(red: 0.14, green: 0.32, blue: 0.65), Color(red: 0.32, green: 0.63, blue: 0.9), Color(red: 0.99, green: 0.81, blue: 0.62)]
                : [Color(red: 0.21, green: 0.31, blue: 0.48), Color(red: 0.52, green: 0.66, blue: 0.76)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            if sunny {
                Circle().fill(Color(red: 1, green: 0.94, blue: 0.73)).frame(width: 35)
                    .shadow(color: .yellow.opacity(0.52), radius: 16).offset(x: 95, y: -18)
            }
            Canvas { context, size in
                for k in 0..<3 {
                    var ridge = Path()
                    ridge.move(to: CGPoint(x: 0, y: size.height))
                    for x in stride(from: 0, through: Int(size.width) + 2, by: 2) {
                        let u = Double(x) / size.width
                        let h = 0.62 + 0.115 * Double(k) + 0.085 * sin(9*u + Double(k)*2) + 0.025 * cos(23*u + Double(k))
                        ridge.addLine(to: CGPoint(x: Double(x), y: h * size.height))
                    }
                    ridge.addLine(to: CGPoint(x: size.width, y: size.height))
                    ridge.closeSubpath()
                    context.fill(ridge, with: .color(Color(red: 0.08, green: 0.23, blue: 0.44).opacity(0.25 + Double(k)*0.13)))
                }
            }
            LinearGradient(colors: [.black.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
        }
    }

    private var summary: some View {
        let day = days[selected - 10]
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                state.showcaseOverlay = expanded ? "weather" : "weatherDetail"
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    if automatic { Image(systemName: "location.fill").font(.caption) }
                    Text(city ?? "").font(.system(size: 15, weight: .semibold))
                    Text("·  " + day.label).font(.system(size: 13))
                    Spacer()
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(day.high)°").font(.system(size: 36, weight: .medium, design: .rounded))
                    Text("/  \(day.low)°").font(.system(size: 20, design: .rounded)).opacity(0.85)
                    Spacer()
                }
                HStack {
                    Label("降水概率 \(day.rain)%", systemImage: "drop.fill")
                    Spacer()
                    Text(expanded ? "收起" : "详情")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }.font(.caption.weight(.medium))
            }.padding(14).frame(height: CalendarWeatherSkeleton.height).foregroundStyle(.white)
                .background(sky(day.label == "晴"))
                .overlay(alignment: .topTrailing) {
                    if day.label != "晴" {
                        Image(systemName: day.symbol).symbolRenderingMode(.palette)
                            .foregroundStyle(.white, day.label == "多云" ? .yellow : .cyan)
                            .font(.system(size: 37)).padding(.trailing, 38).padding(.top, 21)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 15))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var agenda: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("12月\(selected)日").font(.system(size: 16, weight: .semibold))
                    Text(weekday).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    ForEach(["当前位置"] + saved, id: \.self) { name in
                        Button(name) { switchPlace(name) }
                    }
                    Divider()
                    Menu("来源") {
                        Link("Open-Meteo", destination: URL(string:"https://open-meteo.com/")!)
                        Link("GeoNames", destination: URL(string:"https://www.geonames.org/")!)
                        Link("CC BY 4.0", destination: URL(string:"https://creativecommons.org/licenses/by/4.0/")!)
                    }
                    if city != nil { Button("关闭天气") { switchPlace("") } }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 22)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("天气地点")
            }.frame(height: 36)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    locationBar
                    ZStack(alignment: .top) {
                        if choosingCity {
                            cityChooser
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
                        } else {
                            VStack(spacing: 8) {
                                if city != nil && (10...16).contains(selected) {
                                    if state.showcaseOverlay == "weatherLoading" {
                                        CalendarWeatherSkeleton()
                                    } else {
                                        summary.prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                                    }
                                    if expanded {
                                        details.prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                                    }
                                }
                                HStack(spacing: 8) {
                                    stat("今天到期", "2", accent)
                                    stat("已逾期", "0", .orange)
                                    stat("未安排", "3", .secondary)
                                }
                            }
                            .transition(.opacity)
                        }
                    }
                    Divider()
                    Text("日程").fontWeight(.semibold)
                    if let event = events[selected] {
                        HStack {
                            Capsule().fill(accent).frame(width: 3, height: 32)
                            Text(event)
                            Spacer()
                            Text("10:00 – 11:00").foregroundStyle(.secondary)
                        }.padding(10).background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                    } else { Text("暂无内容").foregroundStyle(.secondary) }
                    todos
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollPosition($agendaPosition)
            .hideAppKitScrollIndicators()
            .onChange(of: choosingCity) { _, _ in agendaPosition.scrollTo(edge: .top) }
            .onChange(of: selected) { _, _ in agendaPosition.scrollTo(edge: .top) }
            .onChange(of: selection) { _, _ in agendaPosition.scrollTo(edge: .top) }
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            if !choosingCity {
                Label("添加待办", systemImage: "plus.circle.fill").fontWeight(.medium)
                    .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).background(accent, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .font(.system(size: 12))
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: choosingCity)
    }

    private func stat(_ label: String, _ count: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(count).font(.system(size: 16, weight: .semibold)).foregroundStyle(color)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 9))
    }

    private var todos: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("待办").fontWeight(.semibold)
            if selected == 10 {
                Label("整理会议纪要", systemImage: "circle")
                Label("确认周末出行安排", systemImage: "circle")
            } else { Text("暂无待办").foregroundStyle(.secondary) }
        }
    }
}
