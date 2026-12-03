import SwiftUI

/// 剪贴板面板（顶部独立浮窗）：搜索、OCR 图片卡与变量模板。
/// 与 TopAcrylicClipboardView 同尺寸：文本模式 780×560，图片模式按像素自适应。
struct ClipboardAndShelfPrototypeView: View {
    @ObservedObject var state: PrototypeState

    private let filters = ["全部", "图片", "文本", "收藏", "模板"]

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
            HStack(alignment: .top, spacing: 12) {
                entryList
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                templateCard
                    .frame(width: 248)
            }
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
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(selected ? SettingsPalette.accent.opacity(0.07) : SettingsPalette.surface,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border.opacity(0.7)))
    }

    private var templateCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("变量模板")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                Spacer()
                Text("永久保留").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Text("发布 {{版本号}} · 日期 {{date}}\n双击填写变量并粘贴至原应用")
                .font(.system(size: 12, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8))
            Divider().opacity(0.45)
            Text("反馈：\(state.clipboardActionToast)")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsPalette.border))
    }
}

/// 刘海文件暂存区：与 NotchShelfView.swift 同结构，只是把真实状态换成原型数据。
struct NotchShelfPrototypeView: View {
    @ObservedObject var state: PrototypeState

    private let accent = Color(red: 0.43, green: 0.76, blue: 0.69)

    var body: some View {
        VStack(spacing: 12) {
            Text("屏幕顶部 · 鼠标停留 0.5 秒展开")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            shelf
                .shadow(color: .black.opacity(0.4), radius: 24, y: 12)

            Text("批处理已移到独立「文件处理」窗口，刘海只负责快速拖入与拖走")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 24)
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.clear.frame(height: 36)

            HStack(alignment: .top, spacing: 14) {
                idleClockCard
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
                Spacer(minLength: 4)
                Text("已压缩 2 项，省 84%")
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

/// 独立“文件处理”窗口：选文件 → 选动作 → 结果拖出。
/// 文件处理窗口：A = 动作在前（文件条 + 一排动作），B = 左文件右动作。
/// 文件处理窗口（620×440）：与 FileProcessingView 同构——文件横条、五个动作图标、结果列表。
struct FileProcessingPrototypeView: View {
    @ObservedObject var state: PrototypeState

    private let files: [(name: String, size: String, icon: String)] = [
        ("产品截图.png", "6.8 MB", "photo"),
        ("录屏演示.mp4", "84.2 MB", "film"),
        ("报销合同.pdf", "18.4 MB", "doc.richtext"),
    ]

    private let outputs: [(name: String, size: String, icon: String)] = [
        ("产品截图.heic", "1.1 MB", "photo"),
        ("录屏演示.mp4", "14.1 MB", "film"),
    ]

    private let actions: [(icon: String, title: String, tint: Color)] = [
        ("arrow.down.right.and.arrow.up.left", "压缩体积", .blue),
        ("waveform", "抽取音频", .purple),
        ("doc.on.doc", "合并 PDF", .indigo),
        ("archivebox", "打包 ZIP", .orange),
        ("eye.slash", "清除 EXIF", .teal),
    ]

    var body: some View {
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
        .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 9) {
            SettingsBadgeIcon(symbol: "wand.and.stars", color: .orange, size: 26)
            Text("文件处理").font(.system(size: 14, weight: .semibold))
            Text("3/3")
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.06), in: Capsule())
            Text("取消全选").font(.system(size: 11.5)).foregroundStyle(SettingsPalette.accent)
            Spacer(minLength: 8)
            Text("收起").font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var fileStrip: some View {
        HStack(spacing: 8) {
            ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(SettingsPalette.accent)
                    Image(systemName: file.icon)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(file.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(file.size).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(width: 172, alignment: .leading)
                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(SettingsPalette.accent.opacity(0.4))
                )
            }

            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 42)
                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(SettingsPalette.border)
                )
            Spacer(minLength: 0)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 6) {
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                VStack(spacing: 7) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(action.tint.opacity(0.13))
                        Image(systemName: action.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(action.tint)
                    }
                    .frame(width: 40, height: 40)
                    Text(action.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsPalette.ink)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(SettingsPalette.border)
                )
            }
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("处理结果")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("2")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
                Text("保存全部…").font(.system(size: 11)).foregroundStyle(SettingsPalette.accent)
                Text("·").font(.system(size: 11)).foregroundStyle(.tertiary)
                Text("清空").font(.system(size: 11)).foregroundStyle(.secondary)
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
            Text("所有处理都不会改动原文件")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.horizontal, 20)
        .frame(height: 36)
    }
}
