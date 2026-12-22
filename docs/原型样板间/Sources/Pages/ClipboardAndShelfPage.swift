import UniformTypeIdentifiers
import SwiftUI

/// 剪贴板面板（顶部独立浮窗）：搜索与 OCR 图片卡。
/// 与 TopAcrylicClipboardView 同尺寸：文本模式 780×560，图片模式按像素自适应。
struct ClipboardAndShelfPrototypeView: View {
    @ObservedObject var state: PrototypeState

    private let filters = ["全部", "图片", "文本", "收藏"]

    var body: some View {
        VStack(spacing: 10) {
            Text("屏幕顶部独立浮窗 · 文本模式 780×560（图片模式按像素自适应，最大 920×640）")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            panel
                .shadow(color: .black.opacity(0.30), radius: 24, y: 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 24)
    }

    private var panel: some View {
        VStack(spacing: 0) {
            controlBar
            Divider().opacity(0.45)
            entryList
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(12)
        }
        .frame(width: 780, height: 560)
        .background(SettingsPalette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SettingsPalette.border))
    }

    private var controlBar: some View {
        HStack(spacing: 6) {
            ForEach(filters, id: \.self) { item in
                let selected = state.clipboardFilter == item
                Button { state.clipboardFilter = item } label: {
                    Text(item)
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? SettingsPalette.ink : Color.primary.opacity(0.84))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(selected ? Color.primary.opacity(0.14) : .clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Divider().frame(height: 12).padding(.horizontal, 2)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("搜索剪贴板", text: $state.clipboardSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .frame(width: 160)
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.07), in: Capsule())

            Spacer(minLength: 8)

            Image(systemName: "eye")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 22)
                .background(Color.primary.opacity(0.07), in: Capsule())
            HStack(spacing: 3) {
                Image(systemName: "trash").font(.system(size: 11))
                Text("清空").font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var entryList: some View {
        VStack(spacing: 6) {
            HStack {
                Text("今天").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("共 24 条").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            imageEntry

            textEntry("发布 {{版本号}} · 日期 {{date}}，双击填写变量后粘贴至原应用。", badge: "文本", tint: .blue, time: "3 分钟前 · Xcode")
            textEntry("ssh deploy@10.0.0.12 -p 2222", badge: "文本", tint: .blue, time: "12 分钟前 · 终端", selected: false)
            textEntry("https://docs.oneboard.app/guide/capture", badge: "链接", tint: .teal, time: "26 分钟前 · Safari")
        }
        .padding(4)
    }

    private var imageEntry: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("图片 · OCR 已索引")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.indigo)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(Color.indigo.opacity(0.12), in: Capsule())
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
                Button("贴图") { state.clipboardActionToast = "已以原图位图创建置顶贴图窗口" }
                Button("二次标注") { state.clipboardActionToast = "已载入截图标注画布继续编辑" }
                Button("复制文字") { state.clipboardActionToast = "已复制图中 OCR 文本" }
                Button("AI 解释报错") { state.clipboardActionToast = "已携带原图打开工具箱 · AI 解释报错" }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                Button {
                    state.clipboardActionToast = "已开启局域网扫码互传（5 分钟有效）"
                } label: {
                    Label("传给手机", systemImage: "qrcode")
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(SettingsPalette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SettingsPalette.accent.opacity(0.5)))
    }

    private func textEntry(_ text: String, badge: String, tint: Color, time: String, selected: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(badge)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(tint.opacity(0.12), in: Capsule())
            Text(text)
                .font(.system(size: 11.5))
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(time).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            Button {
                state.clipboardActionToast = "已将文本「\(text.prefix(18))…」加入局域网扫码互传"
            } label: {
                Image(systemName: "qrcode")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsPalette.accent)
            }
            .buttonStyle(.plain)
            .help("传给手机")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(selected ? SettingsPalette.accent.opacity(0.07) : SettingsPalette.surface,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border.opacity(0.7)))
    }

}

/// 刘海文件暂存区：与 NotchShelfView.swift 同结构，只是把真实状态换成原型数据。
struct NotchShelfPrototypeView: View {
    @ObservedObject var state: PrototypeState

    private let accent = Color(red: 0.43, green: 0.76, blue: 0.69)

    @State private var guideCount = 3
    @State private var editingGuide = false
    @State private var guideTitle = "操作步骤指南"
    @State private var usePDF = false

    private var showsGuide: Binding<Bool> {
        Binding(get: { state.showcaseOverlay == "stepGuide" },
                set: { state.showcaseOverlay = $0 ? "stepGuide" : "" })
    }

    var body: some View {
        VStack(spacing: 10) {
            SettingsSegmentedPicker(selection: showsGuide, options: [
                SettingsPickerOption(false, "文件暂存与互传"),
                SettingsPickerOption(true, "录制操作指南")
            ], compact: true)
            if showsGuide.wrappedValue {
                guideFlow
            } else {
                Text("屏幕顶部 · 鼠标停留 0.5 秒展开（下方同步预览 Mac 扫码互传浮窗与手机端 H5）")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                shelf
                    .shadow(color: .black.opacity(0.4), radius: 24, y: 12)
                HStack(alignment: .top, spacing: 18) {
                    lanDropMacSheetCard
                    lanDropMobileH5Card
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 10)
    }

    private var guideFlow: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("打开录屏", systemImage: "1.circle.fill")
                Spacer()
                Text("直接拖选录视频，或点右侧按钮开始记录步骤").foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            HStack(spacing: 14) {
                Label("拖选区域或点选窗口录制视频", systemImage: "rectangle.dashed")
                    .font(.system(size: 12))
                Divider().frame(height: 22).overlay(.white.opacity(0.15))
                Button {
                    editingGuide = false
                    guideCount = 0
                } label: {
                    Label("录制操作指南", systemImage: "list.number")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(accent, in: Capsule()).foregroundStyle(.black)
                }.buttonStyle(.plain)
                .help("每次点击截取所在屏幕，自动标注点击位置")
            }
            .foregroundStyle(.white)
            .padding(.leading, 18).padding(.trailing, 8).frame(height: 46)
            .background(Color(white: 0.13), in: Capsule())
            .frame(maxWidth: .infinity).frame(height: 84)
            .background(Color(white: 0.37), in: RoundedRectangle(cornerRadius: 12))
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

            if editingGuide {
                guideEditor
            } else {
                HStack {
                    Label("录制中", systemImage: "2.circle.fill")
                    Spacer()
                    Button("模拟一次点击") { guideCount += 1 }
                    Text("每次点击截取所在屏幕并标注位置").foregroundStyle(.secondary)
                }
                .font(.system(size: 12, weight: .medium))
                ZStack(alignment: .top) {
                    Color.clear.frame(height: 48)
                    Color.black.frame(width: 184, height: 32).clipShape(NotchShelfPrototypeShape())
                    HStack(spacing: 6) {
                        Circle().fill(.red).frame(width: 6, height: 6)
                        Text("指南 · \(guideCount) 步").monospacedDigit()
                        Divider().frame(height: 12).overlay(.white.opacity(0.3))
                        stopGuideButton(compact: true)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(.black, in: Capsule()).offset(x: 158, y: 4)
                }
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                Text("鼠标悬停展开").font(.system(size: 11)).foregroundStyle(.secondary)
                shelf
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                Label("停止后进入编辑器，可导出 Markdown + 图片或图文 PDF", systemImage: "3.circle.fill")
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .padding(20).frame(width: 680)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(SettingsPalette.border))
    }

    private func stopGuideButton(compact: Bool) -> some View {
        Button { editingGuide = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "stop.fill").font(.system(size: 10)).foregroundStyle(.red)
                Text(compact ? "停止" : "停止并编辑")
                    .font(.system(size: compact ? 11 : 12, weight: .semibold))
            }
            .padding(.horizontal, compact ? 0 : 12)
            .frame(height: compact ? 26 : 30)
            .background(.white.opacity(compact ? 0 : 0.12), in: Capsule())
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("正在录制操作指南").font(.system(size: 12.5, weight: .semibold))
            }
            Spacer(minLength: 0)
            Text("\(guideCount) 步").font(.system(size: 28, weight: .semibold)).monospacedDigit()
            Spacer(minLength: 0)
            HStack {
                Text("点击时自动截图").font(.system(size: 11)).foregroundStyle(.white.opacity(0.72))
                Spacer()
                stopGuideButton(compact: false)
            }
        }
        .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12), lineWidth: 0.8))
    }

    private var guideEditor: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("编辑与导出", systemImage: "3.circle.fill").font(.headline)
            HStack {
                TextField("指南标题", text: $guideTitle).textFieldStyle(.plain).font(.title3.bold())
                SettingsSegmentedPicker(selection: $usePDF, options: [
                    SettingsPickerOption(false, "Markdown + 图片"), SettingsPickerOption(true, "图文 PDF")
                ], compact: true)
                Text(usePDF ? "导出 PDF" : "导出 Markdown")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(SettingsPalette.accent, in: RoundedRectangle(cornerRadius: 8))
            }
            Text("已捕获 \(guideCount) 个步骤").foregroundStyle(.secondary)
            if guideCount > 0 {
                ForEach(0..<min(guideCount, 3), id: \.self) { index in
                    Label(["打开文件处理", "选择文件", "开始压缩"][index], systemImage: "\(index + 1).circle.fill")
                        .font(.system(size: 13, weight: .medium))
                }
            }
            Button("返回录制预览") { editingGuide = false }
        }
        .padding(.vertical, 14)
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.clear.frame(height: 36)

            HStack(alignment: .top, spacing: 14) {
                Group {
                    if showsGuide.wrappedValue { guideCard } else { idleClockCard }
                }
                .frame(width: 280, height: 158)
                rightColumn
                    .frame(maxWidth: .infinity, maxHeight: 158)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .frame(width: 640, height: 228)
        .foregroundStyle(.white)
        .background(Color(white: 0.045))
        .environment(\.colorScheme, .dark)
        .clipShape(NotchShelfPrototypeShape())
    }

    private var idleClockCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("04:07")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Spacer()
                Text("🍅 25:00")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
            }

            HStack(spacing: 6) {
                ForEach(["5m", "15m", "25m"], id: \.self) { mins in
                    let selected = mins == "25m"
                    Text(mins)
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(selected ? accent : .white.opacity(0.09), in: Capsule())
                }
            }

            Spacer(minLength: 0)

            HStack {
                Text("重置")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.08), in: Capsule())
                Spacer()
                Text("开始专注")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(accent, in: Capsule())
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.8))
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                zone(title: "拖入暂存", subtitle: "随时拖走", icon: "tray.and.arrow.down", accent: true)
                zone(title: "隔空投送", subtitle: "AirDrop", icon: "airplayaudio", accent: false)
            }

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    shelfChip("OneBoard 录屏演示.mp4", icon: "film")
                    shelfChip("产品截图.png", icon: "photo")
                }
            }
            .scrollIndicators(.hidden)
            .frame(height: 34)

            HStack(spacing: 6) {
                Label("文件处理", systemImage: "wand.and.stars")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(accent.opacity(0.9), in: Capsule())
                Button {
                    state.lanDropActive = true
                    state.lanDropActionFeedback = "已从刘海暂存区带入 2 个文件"
                } label: {
                    Label("传给手机", systemImage: "iphone.and.arrow.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.teal.opacity(0.85), in: Capsule())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
                Text("已压缩 2 项")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private func zone(title: String, subtitle: String, icon: String, accent isAccent: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(isAccent ? accent : .white.opacity(0.7))
            VStack(spacing: 2) {
                Text(title).font(.system(size: 11.5, weight: .semibold))
                Text(subtitle).font(.system(size: 10)).foregroundStyle(.white.opacity(0.62))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
        .background(
            isAccent ? accent.opacity(0.18) : .white.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.10)))
    }

    private func shelfChip(_ name: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .frame(width: 24, height: 24)
            Text(name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .frame(maxWidth: 88, alignment: .leading)
            Image(systemName: "xmark")
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 18, height: 24)
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private var lanDropCountdownText: String {
        let mins = state.lanDropRemainingSeconds / 60
        let secs = state.lanDropRemainingSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    private var lanDropMacSheetCard: some View {
        VStack(spacing: 0) {
            // 极简统一顶栏
            HStack(spacing: 8) {
                HStack(spacing: 5.5) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 9, height: 9)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 9, height: 9)
                    Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 9, height: 9)
                }
                .padding(.trailing, 4)

                Circle().fill(Color.green).frame(width: 6.5, height: 6.5)
                Text("扫码互传")
                    .font(.system(size: 12.5, weight: .semibold))

                Spacer(minLength: 4)

                Button {
                    state.lanDropRemainingSeconds += 300
                    state.lanDropActionFeedback = "已延长 5 分钟"
                } label: {
                    HStack(spacing: 4) {
                        Text(lanDropCountdownText)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text("+5m")
                            .fontWeight(.semibold)
                            .foregroundStyle(SettingsPalette.accent)
                    }
                    .font(.system(size: 10.5))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)

            Divider().opacity(0.35)

            // 500×268 平衡双栏
            HStack(spacing: 0) {
                // 左栏：柔和背景 + 悬浮白底二维码 + 克制地址胶囊
                VStack(spacing: 10) {
                    Spacer(minLength: 0)
                    qrMatrixView
                        .frame(width: 126, height: 126)
                        .padding(10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)

                    Button {
                        state.lanDropActionFeedback = "已复制局域网链接"
                    } label: {
                        HStack(spacing: 4) {
                            Text("192.168.1.23:54821")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.primary.opacity(0.82))
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
                .frame(width: 192)
                .frame(maxHeight: .infinity)
                .background(Color.primary.opacity(0.025))

                Divider().opacity(0.35)

                // 右栏：原生分段滑块 + 通透列表 + 固定底栏
                VStack(alignment: .leading, spacing: 10) {
                    // macOS 原生分段滑块
                    HStack(spacing: 2) {
                        lanDropSegmentButton("发往手机 3", id: "send")
                        lanDropSegmentButton("已接收 2", id: "received")
                    }
                    .padding(2)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 6) {
                            if state.lanDropActiveTab == "send" {
                                lanDropItemRow(
                                    icon: "doc.text.fill",
                                    tint: SettingsPalette.accent,
                                    title: "剪贴板文本",
                                    subtitle: "bash script/dev_app.sh --install",
                                    actionIcon: nil
                                ) {}
                                lanDropItemRow(
                                    icon: "film.fill",
                                    tint: .purple,
                                    title: "OneBoard 录屏演示.mp4",
                                    subtitle: "14.1 MB · 已就绪",
                                    actionIcon: nil
                                ) {}
                                lanDropItemRow(
                                    icon: "photo.fill",
                                    tint: .blue,
                                    title: "产品截图.png",
                                    subtitle: "1.1 MB · 已就绪",
                                    actionIcon: nil
                                ) {}
                            } else {
                                lanDropItemRow(
                                    icon: "photo.fill",
                                    tint: .green,
                                    title: "IMG_4821.HEIC",
                                    subtitle: "4.2 MB · 已入暂存区",
                                    actionIcon: "folder"
                                ) {
                                    state.lanDropActionFeedback = "已在 Finder 中显示"
                                }
                                lanDropItemRow(
                                    icon: "doc.on.clipboard.fill",
                                    tint: .teal,
                                    title: "测试机验证码 849201",
                                    subtitle: "已写入 Mac 剪贴板",
                                    actionIcon: "doc.on.doc"
                                ) {
                                    state.lanDropActionFeedback = "已复制"
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .hideAppKitScrollIndicators()

                    // 固定紧凑底栏（消除底部空白）
                    HStack(spacing: 6) {
                        Button {
                            state.lanDropActionFeedback = "选择文件添加到待发列表"
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(SettingsPalette.accent)
                                Text("拖入或选择文件发给手机")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            )
                        }
                        .buttonStyle(.plain)

                        Button {
                            state.lanDropActionFeedback = "打开接收目录"
                        } label: {
                            Image(systemName: "folder")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("打开接收目录")
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(width: 500, height: 268, alignment: .topLeading)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SettingsPalette.border))
        .shadow(color: .black.opacity(0.16), radius: 16, y: 8)
    }

    private func lanDropSegmentButton(_ title: String, id: String) -> some View {
        let selected = state.lanDropActiveTab == id
        return Button {
            state.lanDropActiveTab = id
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                    selected ? SettingsPalette.surface : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .shadow(color: selected ? .black.opacity(0.06) : .clear, radius: 2, y: 1)
        }
        .buttonStyle(.plain)
    }

    private func lanDropItemRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        actionIcon: String?,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let actionIcon {
                Button(action: action) {
                    Image(systemName: actionIcon)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var lanDropMobileH5Card: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "iphone")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.teal)
                Text("手机端 H5 互传页")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("192.168.1.23")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            // 来自 Mac
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("来自 Mac")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("打包 ZIP 下载")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(SettingsPalette.accent)
                }

                mobileFileRow("OneBoard 录屏演示.mp4", "14.1 MB")
                mobileFileRow("产品截图.png", "1.1 MB")

                HStack(spacing: 6) {
                    Text("bash script/dev_app.sh --install")
                        .font(.system(size: 10, design: .monospaced))
                        .lineLimit(1)
                    Spacer()
                    Text("一键复制")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(SettingsPalette.accent, in: Capsule())
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 7))
            }

            Divider().opacity(0.4)

            // 发给 Mac
            VStack(alignment: .leading, spacing: 6) {
                Text("发给 Mac（原图无损直传）")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Label("选择原图 / 文件", systemImage: "plus.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color.teal, in: RoundedRectangle(cornerRadius: 8))
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("IMG_4821.HEIC · 流式直写")
                            .font(.system(size: 10))
                        Spacer()
                        Text("68%")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.teal)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.1))
                            Capsule().fill(Color.teal).frame(width: geo.size.width * 0.68)
                        }
                    }
                    .frame(height: 5)
                }

                HStack(spacing: 6) {
                    Text("输入要发给 Mac 的文本…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text("发送")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SettingsPalette.accent)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(SettingsPalette.border.opacity(0.7)))
            }
        }
        .padding(14)
        .frame(width: 290, alignment: .topLeading)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SettingsPalette.border))
    }

    private func mobileFileRow(_ name: String, _ size: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(SettingsPalette.accent)
            Text(name)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
            Spacer()
            Text(size)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 7))
    }

    private var qrMatrixView: some View {
        Canvas { context, size in
            let grid = 15
            let cell = size.width / CGFloat(grid)
            let pattern: [[Int]] = [
                [1,1,1,1,1,1,1,0,1,0,1,1,1,1,1],
                [1,0,0,0,0,0,1,0,0,1,0,0,0,0,1],
                [1,0,1,1,1,0,1,0,1,1,1,0,1,0,1],
                [1,0,1,1,1,0,1,0,0,0,1,0,1,0,1],
                [1,0,1,1,1,0,1,0,1,0,1,0,1,0,1],
                [1,0,0,0,0,0,1,0,1,1,0,0,0,0,1],
                [1,1,1,1,1,1,1,0,1,0,1,1,1,1,1],
                [0,0,0,0,0,0,0,0,1,1,0,0,0,0,0],
                [1,0,1,1,0,1,1,1,0,1,1,0,1,1,0],
                [0,1,0,1,1,0,0,1,1,0,0,1,0,1,1],
                [1,1,1,0,1,0,1,0,1,1,1,0,1,0,1],
                [0,0,0,0,0,0,0,0,1,0,1,1,0,1,0],
                [1,1,1,1,1,1,1,0,0,1,1,0,1,1,1],
                [1,0,0,0,0,0,1,0,1,0,0,1,0,0,1],
                [1,0,1,1,1,0,1,0,1,1,1,0,1,1,0],
            ]
            for r in 0..<grid {
                for c in 0..<grid where pattern[r][c] == 1 {
                    let rect = CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell)
                    context.fill(Path(rect), with: .color(.black))
                }
            }
        }
    }
}

private struct NotchShelfPrototypeShape: Shape {
    func path(in rect: CGRect) -> Path {
        let shoulder: CGFloat = 12
        let corner: CGFloat = 24
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addCurve(to: CGPoint(x: right, y: rect.minY + shoulder),
                      control1: CGPoint(x: right, y: rect.minY), control2: CGPoint(x: right, y: rect.minY + 4))
        path.addLine(to: CGPoint(x: right, y: rect.maxY - corner))
        path.addQuadCurve(to: CGPoint(x: right - corner, y: rect.maxY), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: left + corner, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.maxY - corner), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: left, y: rect.minY + shoulder))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.minY),
                      control1: CGPoint(x: left, y: rect.minY + 4), control2: CGPoint(x: left, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// 独立文件处理插件。只操作样例，访达与面板共用同一组选中项。
private struct SpaceArchiveSample: View {
    @State var scene = 0
    private let files = ["项目资料", "项目进度表 (2).xlsx", "会议纪要.md", "效果图.png", "交付清单.pdf"]
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: ["doc.zipper", "folder.fill", "doc.richtext"][scene])
                    .foregroundStyle(scene == 0 ? Color.orange : .blue).font(.system(size: 17))
                Text(["压缩包内容", "项目资料", "Markdown"][scene]).font(.headline)
                Text(scene == 2 ? "2 KB" : "5 项").foregroundStyle(.secondary)
                Spacer()
                if scene == 0 {
                    HStack { Image(systemName: "magnifyingglass"); Text("搜索压缩包内容"); Spacer() }
                        .foregroundStyle(.secondary).padding(.horizontal, 9).frame(width: 195, height: 28)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                } else if scene == 1 {
                    ForEach(["eye.slash", "arrow.clockwise", "list.bullet", "square.grid.2x2"], id: \.self) { Image(systemName: $0).frame(width: 25) }
                } else { Picker("", selection: .constant(0)) { Text("预览").tag(0); Text("源码").tag(1) }.pickerStyle(.segmented).frame(width: 132) }
            }.padding(.horizontal, 20).frame(height: 54)
            Divider()
            HStack(spacing: 0) {
                if scene != 2 {
                    VStack(spacing: 0) {
                        HStack { Text("名称"); Spacer(); Text("大小") }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20).frame(height: 32)
                        Divider()
                        ForEach(files.indices, id: \.self) { i in
                            HStack(spacing: 10) {
                                Image(nsImage: NSWorkspace.shared.icon(for: i == 0 ? .folder : UTType(filenameExtension: (files[i] as NSString).pathExtension) ?? .data))
                                    .resizable().scaledToFit().frame(width: 22, height: 22)
                                Text(files[i]); Spacer()
                                Text(["—","128 KB","2 KB","3.4 MB","840 KB"][i]).foregroundStyle(.secondary).monospacedDigit()
                            }.padding(.horizontal,12).frame(height: 39).background(i == 2 ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7)).padding(.horizontal,8)
                        }
                        Spacer()
                    }.frame(maxWidth: .infinity)
                }
                if scene == 1 { Divider() }
                if scene != 0 {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("会议纪要").font(.title.bold())
                        Text("12 月 21 日   ·   项目组").foregroundStyle(.secondary)
                        Divider()
                        Text("本周工作").font(.title3.bold())
                        Text("1.  核对项目进度表\n\n2.  确认交付清单和时间安排")
                        Spacer()
                    }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.background(Color(nsColor: .textBackgroundColor))
            Divider()
            Text(["拖到桌面或访达即可解压", "已选中 1 项", "2 KB · 15 行"][scene]).font(.callout).foregroundStyle(.secondary).frame(height: 32)
        }.frame(width: 800, height: 440).background(Color(nsColor: .windowBackgroundColor))
    }
}

struct FileProcessingPrototypeView: View {
    @State private var spaceSample = false
    @State private var spaceScene = 0
    @ObservedObject var state: PrototypeState

    private typealias Item = (name: String, size: String, icon: String)
    @State private var files: [Item] = [
        ("项目文档", "文件夹", "folder.fill"),
        ("拍摄素材.7z", "84.2 MB", "doc.zipper"),
        ("设计稿.rar", "18.4 MB", "doc.zipper"),
    ]
    private let formats = ["ZIP", "7Z", "TAR", "TAR.GZ", "TAR.XZ", "TAR.BZ2", "TAR.ZST"]
    @State private var selected: Set<Int> = [1, 2]
    @State private var outputs: [Item] = [
        ("拍摄素材", "12 项", "folder.fill"),
        ("设计稿", "6 项", "folder.fill"),
    ]
    @State private var feedback = ""
    @State private var active: ProcessingSheet?
    @State private var demoPair = false
    @State private var draft = FileToolDraft()
    @State private var pairedDraft = FileToolDraft()
    @State private var withShelf = false

    // 样例预先标注类型，避免依赖图标或在原型中实现文件识别。
    private let archiveIndices: Set<Int> = [1, 2]
    private var archives: [Int] { selected.intersection(archiveIndices).sorted() }
    private var canPack: Bool { selected.count > archives.count }
    private var packName: String {
        guard selected.count == 1, let index = selected.first else { return "归档" }
        return (files[index].name as NSString).deletingPathExtension
    }
    private var extractTitle: String {
        archives.count == 1 ? "解压" : "解压 \(archives.count) 个压缩包"
    }

    var body: some View {
        VStack(spacing: 26) {
            HStack(spacing: 6) {
                Button("工作区") { spaceSample = false; active = nil; demoPair = false }
                Button("Space 预览") { spaceSample.toggle() }
                ForEach(ProcessingSheet.allCases) { kind in
                    Button(kind.title) { choose(kind) }
                }
                Button("并排查看") { spaceSample = false; active = .preview; demoPair = true; draft = .init(); pairedDraft = .init() }
            }
            .buttonStyle(SettingsActionStyle())
            if spaceSample {
                Picker("Space", selection: $spaceScene) { Text("压缩包").tag(0); Text("文件夹").tag(1); Text("文档").tag(2) }.pickerStyle(.segmented).frame(width: 260)
                SpaceArchiveSample(scene: spaceScene).id(spaceScene).prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            } else if let active {
                HStack(alignment: .center, spacing: 24) {
                    sample(active, $draft)
                    if demoPair { sample(active == .preview ? .rename : .extract, $pairedDraft) }
                }
            } else { workspace }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            let demo = state.showcaseOverlay
            if demo == "space" { spaceSample = true }
            else if demo == "pair" || demo == "packing" {
                choose(demo == "pair" ? .preview : .pack)
                demoPair = true
                pairedDraft = .init()
                draft.split = true
                draft.encrypted = true
            } else if let kind = ProcessingSheet(rawValue: demo) { choose(kind) }
        }
    }

    private func choose(_ kind: ProcessingSheet) {
        spaceSample = false
        demoPair = false
        draft = .init()
        draft.end = 23
        active = kind
    }

    private func sample(_ kind: ProcessingSheet, _ edit: Binding<FileToolDraft>) -> some View {
        let value = edit.wrappedValue
        let filenames = ["项目需求说明书.pdf", "界面设计稿.png", "上线检查清单.pdf"]
        let names = kind == .trim ? ["操作演示.mp4"] : (kind == .rename || kind == .pack ? filenames : ["产品交付资料.zip"])
        let items = ["原始设计稿/", "产品体验报告.pdf", "启动页.jpg", "功能演示.mp4"]
        let titles = filenames.enumerated().map { index, name -> String in
            let path = name as NSString
            let base = value.rule == 0 || value.find.isEmpty ? path.deletingPathExtension :
                path.deletingPathExtension.replacingOccurrences(of: value.find, with: value.replacement)
            return value.template.replacingOccurrences(of: "{name}", with: base)
                .replacingOccurrences(of: "{n}", with: String(format: "%03d", value.start + index))
                .replacingOccurrences(of: "{date}", with: "2026-12-20") + "." + path.pathExtension
        }
        let shown = state.showcaseOverlay == "single" ? Array(items[1...1]) : items
        return FileToolPanel(kind: kind, names: names, draft: edit, rows: kind == .rename ? titles : shown,
                             duration: 38, read: {}, submit: {
            switch kind {
            case .rename: outputs = titles.map { ($0, "副本", "doc") }
            case .preview, .extract: outputs = [(value.member.isEmpty ? "产品交付资料" : value.member, "已提取", "folder.fill")]
            case .pack: pack(value.format)
            case .trim: outputs = [("操作演示.mp4", "片段", "film")]
            }
            active = nil
        }, cancel: { active = nil })
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(SettingsPalette.border))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 8)
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private var workspace: some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("文件处理 · 独立插件", systemImage: "square.stack.3d.up.fill")
                    Spacer()
                    Toggle("同时启用文件暂存", isOn: $withShelf)
                        .toggleStyle(.switch).controlSize(.small)
                }
                .frame(width: 620)
                panel
            }
            VStack(alignment: .leading, spacing: 14) {
                Label("访达右键菜单", systemImage: "cursorarrow.click.2")
                    .frame(height: 20)
                finderPreview
            }
            .frame(width: 290)
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
        }
        .font(.system(size: 12, weight: .medium))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            switch state.showcaseOverlay {
            case "folder": select([0]); pack("ZIP")
            case "file": addVideo(); pack("ZIP")
            case "archive": select([1]); extract(archives)
            case "mixed": select([0, 1, 2])
            default: break
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 14) {
                fileStrip
                actionRow
                resultCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            footer
        }
        .frame(width: 620, height: 440)
        .background(SettingsPalette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SettingsPalette.border))
        .shadow(color: .black.opacity(0.14), radius: 20, y: 8)
    }

    private var header: some View {
        HStack(spacing: 9) {
            FileToolBadge(size: 28)
            Text("文件处理").font(.system(size: 14, weight: .semibold))
            Text("\(selected.count)/\(files.count)")
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.06), in: Capsule())
            Button(selected.count == files.count ? "取消全选" : "全选") {
                select(selected.count == files.count ? [] : Set(files.indices))
            }
            .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(SettingsPalette.accent)
            Spacer(minLength: 8)
            Text("收起").font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private func addVideo() {
        if files.count == 3 { files.append(("演示.mp4", "1.7 MB", "film")) }
        select([3])
    }

    private func select(_ indices: Set<Int>) {
        selected = indices
        feedback = ""
        active = nil
    }

    private func pack(_ format: String) {
        outputs = [("\(packName).\(format.lowercased())", "\(selected.count) 项", "archivebox.fill")]
        feedback = "已打包 \(selected.count) 项"
    }

    private func extract(_ indices: [Int]) {
        outputs = indices.map { index in
            ((files[index].name as NSString).deletingPathExtension, index == 1 ? "12 项" : "6 项", "folder.fill")
        }
        feedback = "已解压到 \(indices.count) 个同名文件夹"
    }

    private var fileStrip: some View {
        HStack(spacing: 8) {
            ForEach(files.indices, id: \.self) { index in
                let file = files[index]
                let checked = selected.contains(index)
                Button { select(selected.symmetricDifference([index])) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(checked ? SettingsPalette.accent : Color.secondary)
                        Image(systemName: file.icon)
                            .font(.system(size: 19))
                            .foregroundStyle(file.icon == "doc.zipper" ? Color.orange : .cyan)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            Text(file.size).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(checked ? SettingsPalette.accent.opacity(0.6) : SettingsPalette.border))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    let targets = checked ? selected : [index]
                    let packages = targets.intersection(archiveIndices).sorted()
                    if targets.count > packages.count {
                        Menu("压缩为…") {
                            ForEach(formats, id: \.self) { format in
                                Button(format) { select(targets); pack(format) }
                            }
                        }
                    }
                    if !packages.isEmpty {
                        Button("解压 \(packages.count) 个压缩包") { select(targets); extract(packages) }
                    }
                }
            }
            if files.count == 3 {
                Button { addVideo() } label: {
                    Image(systemName: "plus")
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 42)
                        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .help("添加示例文件「演示.mp4」")
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            if canPack || selected.isEmpty {
                Button { choose(.pack) } label: {
                    tile("doc.zipper", archives.isEmpty ? "压缩为…" : "压缩全部", .orange)
                }
                .disabled(selected.isEmpty)
            }
            if !archives.isEmpty {
                Button { choose(.extract) } label: {
                    tile("folder.badge.plus", extractTitle, .teal)
                }
                Button { choose(.preview) } label: {
                    tile("doc.text.magnifyingglass", "压缩包预览", .blue)
                }
            }
            if selected.contains(3) {
                Button { outputs = [("演示.mp4", "1.2 MB", "film")] } label: {
                    tile("arrow.down.right.and.arrow.up.left", "压缩体积", .blue)
                }
                Button { outputs = [("演示.m4a", "125 KB", "waveform")] } label: {
                    tile("waveform", "抽取音频", .purple)
                }
                Menu {
                    Button("转为 MP4") { outputs = [("演示_converted.mp4", "1.6 MB", "film")] }
                    Button("导出 GIF") { outputs = [("演示.gif", "2.4 MB", "photo")] }
                    Button("裁剪视频…") { choose(.trim) }
                } label: { tile("film", "视频处理", .indigo) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            }
            Button { choose(.rename) } label: { tile("pencil.line", "批量重命名", .indigo) }
            .disabled(selected.isEmpty)
            if selected.contains(3) {
                Button { outputs = [("演示_clean.mp4", "1.7 MB", "film")] } label: {
                    tile("eye.slash", "隐私清理", .teal)
                }
            }
        }
        .buttonStyle(.plain)
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private func tile(_ icon: String, _ title: String, _ tint: Color) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(tint).frame(height: 24)
            Text(title).font(.system(size: 12, weight: .medium))
        }
        .frame(maxWidth: .infinity).frame(height: 69)
        .background(tint.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.13)))
        .contentShape(Rectangle())
    }

    private var finderPreview: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("选中项目").foregroundStyle(.secondary)
            ForEach(files.indices, id: \.self) { i in
                Button { select([i]) } label: {
                    HStack {
                        Image(systemName: files[i].icon).frame(width: 20)
                        Text(files[i].name)
                        Spacer()
                        Text(files[i].size).font(.caption)
                    }
                    .padding(.horizontal, 10).frame(height: 30)
                    .foregroundStyle(selected.contains(i) ? (state.darkMode ? Color.black : .white) : SettingsPalette.ink)
                    .background(selected.contains(i) ? SettingsPalette.accent : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                if !state.contextMenuMasterEnabled || !state.contextMenuExtensionInstalled {
                    Text("未启用访达右键菜单").foregroundStyle(.secondary)
                } else {
                    previewCommands(nested: false)
                    if state.toolOrder.contains(where: { state.nestedTools.contains($0) && visibleCommand($0) }) {
                        Menu { previewCommands(nested: true) } label: {
                            Label("OneBoard", systemImage: "square.stack.3d.up")
                        }.menuStyle(.borderlessButton).padding(6)
                    }
                }
            }
            .labelStyle(PreviewLabelStyle(icons: true))
            .font(.system(size: 13))
            .padding(8)
            .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
            Spacer(minLength: 0)
            Text("点选右侧单项，或在左侧勾选多项试用菜单。")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(16)
        .frame(height: 440)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(SettingsPalette.border))
    }

    private struct PreviewLabelStyle: LabelStyle {
        let icons: Bool
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 8) {
                if icons { configuration.icon.frame(width: 16) }
                configuration.title
            }
        }
    }

    private func visibleCommand(_ key: String) -> Bool {
        switch key {
        case "link": state.contextMenuCopyPathEnabled
        case "doc.zipper": state.finderProcessingAvailable && state.contextMenuPackEnabled && canPack
        case "folder.badge.plus": state.finderProcessingAvailable && state.contextMenuExtractEnabled && !archives.isEmpty
        case "doc.text.magnifyingglass": state.finderProcessingAvailable && state.contextMenuArchivePreviewEnabled && !archives.isEmpty
        case "plus.square": state.contextMenuNewFileEnabled && (selected.isEmpty || selected == [0])
        default: false
        }
    }

    @ViewBuilder private func previewCommands(nested: Bool) -> some View {
        ForEach(state.toolOrder.filter { state.nestedTools.contains($0) == nested && visibleCommand($0) }, id: \.self) { key in
            previewCommand(key)
        }
    }

    @ViewBuilder private func previewCommand(_ key: String) -> some View {
        if key == "link" {
            Label(selected.count > 1 ? "复制 \(selected.count) 个路径" : "复制路径", systemImage: "link").padding(6)
        }
        if key == "doc.zipper" {
            Button { pack("ZIP") } label: {
                Label("压缩为「\(packName).zip」", systemImage: "doc.zipper")
            }
            .padding(6)
            Menu {
                ForEach(formats, id: \.self) { format in
                    Button(format) { pack(format) }
                }
            } label: { Label("其他压缩格式", systemImage: "slider.horizontal.3") }
            .menuStyle(.borderlessButton).fixedSize().padding(6)
        }
        if key == "folder.badge.plus" {
            Button { extract(archives) } label: {
                Label(archives.count == 1 ? "解压到「\((files[archives[0]].name as NSString).deletingPathExtension)」" : "分别解压到同名文件夹",
                      systemImage: "folder.badge.plus")
            }
            .padding(6)
        }
        if key == "doc.text.magnifyingglass" {
            Button { choose(.preview) } label: {
                Label("查看压缩包内容…", systemImage: "doc.text.magnifyingglass")
            }
            .padding(6)
        }
        if key == "plus.square" {
            Divider()
            Label("新建文件", systemImage: "plus.square").padding(6)
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("处理结果")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("\(outputs.count)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
                if withShelf && !outputs.isEmpty {
                    let needsZIP = outputs.contains { $0.icon == "folder.fill" }
                    Button {
                        state.lanDropActive = true
                        state.lanDropActionFeedback = needsZIP ? "已带入处理结果.zip" : "已带入处理结果 \(outputs.count) 项"
                        state.showcaseOverlay = ""
                        state.surface = .notchShelf
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "iphone.and.arrow.forward").font(.system(size: 10))
                            Text(needsZIP ? "打包传给手机" : "传给手机").font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(SettingsPalette.accent)
                    }
                    .buttonStyle(.plain)
                    Text("·").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                if !outputs.isEmpty {
                    Text("保存全部…").font(.system(size: 11)).foregroundStyle(SettingsPalette.accent)
                    Text("·").font(.system(size: 11)).foregroundStyle(.tertiary)
                    Button("清空") { outputs = []; feedback = "" }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.4)

            ForEach(Array(outputs.enumerated()), id: \.offset) { index, output in
                if index > 0 { Divider().opacity(0.3).padding(.leading, 42) }
                HStack(spacing: 9) {
                    Image(systemName: output.icon)
                        .font(.system(size: 12.5))
                        .foregroundStyle(SettingsPalette.accent)
                        .frame(width: 26, height: 26)
                        .background(
                            SettingsPalette.accent.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    Text(output.name).font(.system(size: 12)).lineLimit(1)
                    Text(output.size).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text("保存到…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsPalette.accent)
                    Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(.secondary)
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }

            Spacer(minLength: 0)
            Divider().opacity(0.3)

            HStack(spacing: 6) {
                Image(systemName: "hand.draw").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                Text("处理完成后，把结果拖到桌面或 Finder 即可")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(feedback.isEmpty ? "保留原文件，重名时自动编号" : feedback)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 20)
        .frame(height: 36)
    }
}

// Prototype fixtures have no backing archive. Never run the production extractor from the showroom.
enum FileEngine {
    static func exportMember(_ path: String, from source: URL, password: String, into root: URL) throws {
        throw CancellationError()
    }
}
