import SwiftUI
import UniformTypeIdentifiers

struct LauncherAndMenuBarPrototypeView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        if state.showcaseOverlay.hasPrefix("launchpad") {
            LaunchpadWorkspace(state: state)
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
        } else {
            overview
        }
    }

    private var overview: some View {
        HStack(alignment: .top, spacing: 18) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("主菜单栏浮窗").font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text("速启 \(state.modifierPreset.rawValue)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(SettingsPalette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
                    }

                    if state.secureInputLocked {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.shield.fill").foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("全局快捷键已暂停").font(.system(size: 11.5, weight: .semibold))
                                Text("\(state.secureInputAppName) 正在使用安全输入")
                                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        menuTile("截图", "\(state.modifierPreset.rawValue)A", "viewfinder", .blue)
                        menuTile("剪贴板", "\(state.modifierPreset.rawValue)V", "doc.on.clipboard.fill", .indigo)
                        menuTile("录屏", "\(state.modifierPreset.rawValue)R", "record.circle.fill", .red)
                        menuTile("快捷搜索", state.replaceSpotlightEnabled ? "⌘Space" : "\(state.modifierPreset.rawValue)Space", "magnifyingglass", .teal)
                    }

                    Divider().opacity(0.45)
                    VStack(alignment: .leading, spacing: 8) {
                        menuListRow("wrench.and.screwdriver.fill", "工具箱", "本地开发 / AI 文本")
                        menuListRow("antenna.radiowaves.left.and.right", "网络抓包", "mitmproxy 工作台")
                        menuListRow("doc.badge.plus", "在桌面新建文件", "Markdown / 自定义")
                        menuListRow("network", "网关切换", state.selectedGateway)
                        menuListRow("sparkles", "AI 模型", state.selectedAIProfile)
                        menuListRow("gearshape.fill", "设置…", "⌘,")
                    }
                }
                .padding(16)
            }
            .frame(width: 310)

            VStack(spacing: 16) {
                SettingsCard {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(SettingsPalette.accent)
                            TextField("输入 tab / sh / cb / clip / drop / ask …", text: $state.paletteQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: 14, weight: .medium))
                            Spacer(minLength: 6)
                            HStack(spacing: 4) {
                                quickPresetBtn("tab ", "tab")
                                quickPresetBtn("sh 找出当前目录大于100M的文件并删除", "sh")
                                quickPresetBtn("cb ECONNREFUSED", "cb")
                                quickPresetBtn("clip", "clip")
                                quickPresetBtn("drop", "drop")
                                quickPresetBtn("tr Secure Event Input blocks hotkeys", "tr")
                                quickPresetBtn("ask Swift 如何零权限检测安全输入？", "ask")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        Divider().opacity(0.45)

                        paletteResultsView
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("全屏启动台（Launchpad）").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        Spacer()
                        Button("展开启动台 ↗") { state.showcaseOverlay = "launchpad" }
                            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                    }
                    PrototypeAppGrid()
                        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.10, green: 0.11, blue: 0.14), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.12)))
            }
            .frame(maxWidth: .infinity)
        }
        .padding(24)
    }

    @ViewBuilder
    private var paletteResultsView: some View {
        let q = state.paletteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = q.lowercased()
        if lower.hasPrefix("tab") || lower.hasPrefix("t ") || q.hasPrefix("标签") {
            browserTabResultsView
        } else if lower.hasPrefix("drop") || q.hasPrefix("传手机") {
            paletteRow(
                "qrcode",
                .teal,
                "开启局域网扫码互传桥",
                "自动带入当前剪贴板 / 暂存区，支持纯接收模式 · 5 分钟阅后即焚",
                "扫码互传",
                selected: true
            )
        } else if lower.hasPrefix("clip") || q.hasPrefix("归档") {
            paletteRow(
                "globe",
                .teal,
                "离线归档当前浏览器网页",
                "去噪转 Markdown + 配图本地化 → 写入归档目录并进入「回想」",
                "网页归档",
                selected: true
            )
        } else if lower.hasPrefix("sh ") || lower.hasPrefix("cmd ") || lower == "sh" {
            VStack(alignment: .leading, spacing: 10) {
                // 本地模板匹配 + 内联占位符参数
                HStack(spacing: 10) {
                    SettingsBadgeIcon(symbol: "terminal.fill", color: .indigo, size: 24)
                    Text("本地模板 · lsof 查看端口占用").font(.system(size: 12.5, weight: .semibold))
                    Text("lsof -i :\(state.shellPortParam)")
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
                    TextField("端口", text: $state.shellPortParam)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 68)
                    Spacer()
                    Text("本地秒出").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .padding(10)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))

                // AI 生成命令 + 静态高危正则兜底卡片
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("AI 终端命令建议（macOS zsh）")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(SettingsPalette.accent)
                        Spacer()
                        Text("高危 · 静态规则命中 -delete")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.red, in: Capsule())
                    }

                    HStack(spacing: 6) {
                        Text("find . -type f -size +100M")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        Text("-delete")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                        Spacer()
                    }
                    .padding(10)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 3) {
                        Text("• -type f：仅匹配普通文件，避免误伤目录")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        Text("• -size +100M：匹配体积严格大于 100 MB 的文件")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill").foregroundStyle(.green)
                        Text("安全预览替代：find . -type f -size +100M -print")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.green)
                        Spacer()
                    }
                    .padding(8)
                    .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))

                    HStack(spacing: 8) {
                        Button("↩ 复制命令") { state.shellActionFeedback = "已复制命令到剪贴板" }
                        Button("⌘↩ 粘贴到终端（不自动执行）") {
                            state.shellActionFeedback = "已粘贴到活跃终端（未发送回车，待你确认执行）"
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        Button("⌘S 收藏模板") { state.shellActionFeedback = "已收藏到本机常用终端命令库（同步纳入 iCloud 快照）" }
                        Spacer()
                    }
                    Text(state.shellActionFeedback)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(12)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.red.opacity(0.30)))
            }
            .padding(14)
        } else if lower.hasPrefix("ask ") || lower.hasPrefix("? ") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("AI 快速问答 · 复用工具箱默认模型")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SettingsPalette.accent)
                    Spacer()
                    Text("回车复制 · ⌘↩ 转工具箱").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Text("调用 Carbon 的 IsSecureEventInputEnabled() 即可零权限检测；如需定位锁定应用，可读取 IOKit IOConsoleUsers 中的 kCGSSessionSecureInputPID。输入变更或关闭面板自动取消请求。")
                    .font(.system(size: 13))
                    .lineSpacing(4)
            }
            .padding(16)
        } else if lower.hasPrefix("tr ") || q.hasPrefix("翻译 ") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("内联翻译 · 默认 AI 引擎").font(.system(size: 11, weight: .semibold)).foregroundStyle(.teal)
                    Spacer()
                    Text("回车复制 · ⌘↩ 打开翻译窗口").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Text("安全输入模式会在系统层屏蔽所有第三方应用的全局快捷键。")
                    .font(.system(size: 14, weight: .medium))
            }
            .padding(16)
        } else if lower.hasPrefix("cb") {
            VStack(spacing: 0) {
                paletteRow("photo.fill", .indigo, "[图片 OCR] Error: connect ECONNREFUSED 127.0.0.1:5432", "终端截图 · 命中图中 OCR 文本 · ⌘Y Quick Look 预览", "图片 OCR", selected: true)
                Divider().opacity(0.35).padding(.horizontal, 16)
                paletteRow("doc.on.clipboard.fill", .blue, "lsof -i :5432", "剪贴板文本 · 10 分钟前 · 回车粘贴到原应用", "剪贴板", selected: false)
            }
        } else if lower.hasPrefix("cron") {
            paletteRow("clock.arrow.2.circlepath", .orange, "每个工作日上午 09:00 执行", "下次触发：2026-12-04 09:00 · 回车复制", "Cron", selected: true)
        } else {
            VStack(spacing: 0) {
                paletteRow("number.square.fill", .teal, "即时生成 ULID / UUID v7", "内联工具（支持 ulid / cron / md5 / sha256 / color）", "内联", selected: true)
                Divider().opacity(0.35).padding(.horizontal, 16)
                paletteRow("safari.fill", .blue, "Swift 6 Concurrency 迁移指南", "swift.org · Safari 窗口 1 · 标签页混合召回（最多 3 条）", "标签页", selected: false)
                Divider().opacity(0.35).padding(.horizontal, 16)
                paletteRow("doc.text.fill", .blue, "功能演进与体验增强方案.md", "Spotlight 本机文件搜索 · ⌘Y 预览 · ⌘⇧C 复制路径", "本机文件", selected: false)
            }
        }
    }

    private var browserTabResultsView: some View {
        let tabs: [(id: String, icon: String, color: Color, title: String, domain: String, windowLabel: String)] = [
            ("tab-1", "safari.fill", .blue, "Swift 6 Concurrency 迁移指南", "swift.org/migration", "Safari 窗口 1"),
            ("tab-2", "globe", .orange, "OneBoard PR #42 · Feature Review", "github.com/WLJDSG/OneBoard", "Chrome 窗口 1"),
            ("tab-3", "sparkle.magnifyingglass", .purple, "OneBoard 视觉规范 v1.0.18", "figma.com/file/oneboard", "Arc · Space 工作"),
            ("tab-4", "network", .teal, "macOS NWListener Streaming", "developer.apple.com", "Edge 窗口 2"),
        ]
        return VStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                if index > 0 { Divider().opacity(0.35).padding(.horizontal, 16) }
                let selected = state.selectedBrowserTabID == tab.id
                HStack(spacing: 10) {
                    SettingsBadgeIcon(symbol: tab.icon, color: tab.color, size: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tab.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text("\(tab.domain) · \(tab.windowLabel)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if selected {
                        HStack(spacing: 4) {
                            tabActionPill("↵ 切换") { state.browserTabActionFeedback = "已激活 \(tab.windowLabel) · \(tab.title)" }
                            tabActionPill("⌘C 复制") { state.browserTabActionFeedback = "已复制 https://\(tab.domain)" }
                            tabActionPill("⌘W 关闭") { state.browserTabActionFeedback = "已关闭标签页并从缓存移除" }
                            tabActionPill("⌘⇧S 归档") { state.browserTabActionFeedback = "已送入「网页去噪离线归档」" }
                        }
                    } else {
                        Text("标签页")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(tab.color)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(tab.color.opacity(0.12), in: Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(selected ? SettingsPalette.accent.opacity(0.08) : .clear)
                .contentShape(Rectangle())
                .onTapGesture {
                    state.selectedBrowserTabID = tab.id
                }
            }

            Divider().opacity(0.4)
            HStack(spacing: 8) {
                Text("已扫描 4 个运行中浏览器 · 28 个标签页（仅查运行中，绝不冷启动）")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if !state.browserTabActionFeedback.isEmpty {
                    Text(state.browserTabActionFeedback)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(SettingsPalette.accent)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(SettingsPalette.canvas.opacity(0.5))
        }
    }

    private func tabActionPill(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(SettingsPalette.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
    }

    private func quickPresetBtn(_ query: String, _ label: String) -> some View {
        Button(label) { state.paletteQuery = query }
            .buttonStyle(FeatureSelectionStyle(selected: state.paletteQuery.lowercased().hasPrefix(label), horizontalPadding: 8))
    }

    private func paletteRow(_ icon: String, _ color: Color, _ title: String, _ sub: String, _ badge: String, selected: Bool) -> some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: icon, color: color, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(badge)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(color.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(selected ? SettingsPalette.accent.opacity(0.08) : .clear)
    }

    private func menuTile(_ title: String, _ hk: String, _ icon: String, _ color: Color) -> some View {
        VStack(spacing: 5) {
            SettingsBadgeIcon(symbol: icon, color: color, size: 24)
            Text(title).font(.system(size: 12, weight: .medium))
            Text(hk).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SettingsPalette.border))
    }

    private func menuListRow(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack {
            Image(systemName: icon).frame(width: 18).foregroundStyle(SettingsPalette.accent)
            Text(title).font(.system(size: 12.5))
            Spacer()
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

}

private struct PrototypeAppGrid: View {
    private let apps: [(String, String, Color)] = [
        ("Xcode", "hammer.fill", .blue), ("Cursor", "terminal.fill", .indigo),
        ("Chrome", "globe", .orange), ("Figma", "paintbrush.fill", .purple),
        ("微信", "message.fill", .green), ("开发文件夹", "folder.fill", .cyan),
        ("日历", "calendar", .red), ("时钟", "clock", .gray),
        ("笔记", "note.text", .orange), ("图书", "book", .blue)
    ]
    @State private var pages = [Array(0..<6), Array(6..<10)]
    @State private var page = 0
    @State private var folders: Set<Int> = [5]
    @State private var selection: Set<Int> = [0, 1, 2]
    @State private var marquee: CGRect?
    @State private var gap = 0
    @State private var merge: Int?
    @State private var dragging: Int?
    @State private var offset = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            let stride = proxy.size.width / 6
            let tiles = pages[page]
            let remaining = tiles.filter { !selection.contains($0) }
            ZStack(alignment: .topLeading) {
                ForEach(tiles, id: \.self) { id in
                    let app = folders.contains(id) ? apps[5] : apps[id]
                    let moving = dragging == id
                    let compact = remaining.firstIndex(of: id)
                    let slot = dragging == nil || compact == nil ? (tiles.firstIndex(of: id) ?? 0)
                        : ((compact ?? 0) + ((compact ?? 0) >= gap ? 1 : 0))
                    let carried = dragging != nil && selection.contains(id)
                    let companions = tiles.filter { selection.contains($0) && $0 != dragging }
                    let rank = companions.firstIndex(of: id) ?? 0
                    let side: CGFloat = rank == 0 ? -1 : 1
                    let stacked = id == (dragging ?? 1) && selection.contains(id) && selection.count > 1
                    VStack(spacing: 5) {
                        ZStack {
                            if stacked && dragging == nil {
                                SettingsBadgeIcon(symbol: "hammer.fill", color: .blue, size: 34).rotationEffect(.degrees(-13)).offset(x: -13, y: -4)
                                SettingsBadgeIcon(symbol: "globe", color: .orange, size: 34).rotationEffect(.degrees(13)).offset(x: 12, y: -3)
                            }
                            SettingsBadgeIcon(symbol: app.1, color: app.2, size: 38)
                            if stacked {
                                Text(String(selection.count)).font(.caption.bold()).foregroundStyle(.white).padding(4).background(.red, in: Circle()).offset(x: 23, y: -18)
                            }
                        }
                        Text(app.0).font(.system(size: 11)).foregroundStyle(.white.opacity(0.88)).opacity(carried && !moving ? 0 : 1)
                    }
                    .frame(width: 76, height: 70)
                    .background(selection.contains(id) && !carried ? Color.blue.opacity(0.32) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(merge == id ? 0.85 : 0), lineWidth: 2))
                    .opacity(carried && !moving && rank > 1 ? 0 : 1)
                    .rotationEffect(.degrees(carried && !moving ? side * 13 : 0))
                    .position(x: (CGFloat(carried ? tiles.firstIndex(of: dragging ?? id) ?? slot : slot) + 0.5) * stride
                              + (carried && !moving ? side * 13 : 0), y: carried && !moving ? 36 : 40)
                    .offset(carried ? offset : .zero)
                    .animation(.smooth(duration: 0.18), value: dragging)
                    .animation(carried ? nil : .smooth(duration: 0.18), value: slot)
                    .zIndex(moving ? 2 : carried ? 1 : 0)
                }
                if let marquee {
                    Rectangle().fill(.blue.opacity(0.18)).overlay(Rectangle().stroke(.blue))
                        .frame(width: marquee.width, height: marquee.height)
                        .position(x: marquee.midX, y: marquee.midY)
                }
            }
            .frame(width: proxy.size.width, height: 80)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4).onChanged { value in
                let start = value.startLocation
                if dragging == nil && marquee == nil {
                    let i = Int(start.x / stride)
                    if tiles.indices.contains(i), abs(start.x - (CGFloat(i) + 0.5) * stride) < 38 {
                        gap = min(i, tiles.count - (selection.contains(tiles[i]) ? selection.count : 1))
                        dragging = tiles[i]
                        if !selection.contains(tiles[i]) { selection = [tiles[i]] }
                    } else {
                        marquee = .zero
                    }
                }
                if marquee != nil {
                    let rect = CGRect(origin: start, size: value.translation).standardized
                    marquee = rect
                    selection = Set(tiles.enumerated().compactMap { i, id in
                        let x = (CGFloat(i) + 0.5) * stride
                        return !folders.contains(id) && rect.intersects(CGRect(x: x - 38, y: 5, width: 76, height: 70)) ? id : nil
                    })
                } else {
                    offset = CGSize(width: value.translation.width, height: 0)
                    let x = value.location.x / stride
                    let slot = Int(floor(x))
                    let index = slot > gap ? slot - 1 : slot
                    if slot != gap, remaining.indices.contains(index),
                       !folders.contains(dragging ?? -1), abs(x - CGFloat(slot) - 0.5) * stride < 19 {
                        merge = remaining[index]
                    } else {
                        merge = nil
                        gap = max(0, min(remaining.count, Int(x.rounded()) - (x > CGFloat(gap) + 0.5 ? 1 : 0)))
                    }
                }
            }.onEnded { value in
                if let dragging {
                    let group = tiles.filter { selection.contains($0) }
                    var rest = tiles.filter { !selection.contains($0) }
                    if let merge, !folders.contains(dragging) {
                        folders.insert(merge)
                        selection = []
                    } else {
                        rest.insert(contentsOf: group, at: min(gap, rest.count))
                    }
                    merge = nil
                    pages[page] = rest
                }
                offset = .zero
                dragging = nil
                marquee = nil
            })
        }
        .frame(height: 80)
        .clipped()
        HStack(spacing: 6) {
            ForEach(pages.indices, id: \.self) { index in
                Button { page = index; selection = [] } label: {
                    Circle().fill(.white.opacity(page == index ? 1 : 0.4)).frame(width: 7, height: 7)
                }.buttonStyle(.plain)
            }
        }.frame(maxWidth: .infinity)
    }
}

private struct LaunchpadWorkspace: View {
    @ObservedObject var state: PrototypeState
    @State private var query = ""
    private enum FileKind: String, CaseIterable {
        case all = "全部", folder = "文件夹", file = "文件", document = "文稿"
        case image = "图片", video = "视频", audio = "音频", archive = "压缩包"

        func includes(_ kind: FileKind) -> Bool {
            self == .all || self == kind || (self == .file && kind != .folder)
        }
    }
    @State private var filter = FileKind.all

    init(state: PrototypeState) {
        self.state = state
        let video = state.showcaseOverlay == "launchpad-search-video"
        _query = State(initialValue: state.showcaseOverlay == "launchpad-wifi" ? "wx" : video || state.showcaseOverlay == "launchpad-search" ? "gemini" : "")
        _filter = State(initialValue: video ? .video : .all)
    }
    @State private var sort = "自定义"
    @State private var descending = false
    @State private var list = false
    @State private var gridColumns = 6
    @State private var gridRows = 4
    private var dense: Bool { gridColumns >= 8 || gridRows >= 6 }
    @State private var wallpaper = "暮色"
    @State private var numbering = true
    @State private var grouping = false
    @State private var generating = false
    @State private var hovered: String?
    @State private var regroupAll = false
    @State private var previewReady = false
    @State private var demoModel = "gpt-6.3-astra"
    @State private var selectedSource = 1
    @State private var activeSource = 1
    @State private var modelsOpen = false
    private let sources = ["DeepSeek", "OpenAI · 工作", "OpenAI · 个人", "WorkBuddy"]
    private let modelNames = [
        ["deepseek-flash", "deepseek-v4-pro"],
        ["gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-terra", "gpt-6.1-sol", "gpt-6-astra", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-luna"],
        ["gpt-6.2-astra", "gpt-6.2-sol"],
        ["auto", "hy4std", "hy4flash", "minimax-m4", "glm-5.4"]
    ]
    @State private var grouped = false
    @State private var note = ""
    @State private var dissolved = Set<String>()
    @State private var rename = ""
    @State private var alias = ""
    @State private var names: [String: String] = [:]

    @State private var editing = false
    @State private var selection = 0
    private let appPaths = ["Safari", "Mail", "Calendar", "Photos", "Notes", "Maps", "Xcode", "Utilities/Terminal", "Gemini", "Preview", "Music", "Messages", "OneBoard", "WeChat", "System Settings", "Utilities/Screenshot", "Calculator"]
    private let apps = ["Safari 浏览器", "邮件", "日历", "照片", "备忘录", "地图", "Xcode", "终端", "Gemini", "预览", "音乐", "信息", "OneBoard", "微信", "系统设置", "截图", "计算器", "实用工具"]
    private let groups = ["浏览与沟通", "工作效率", "图像与影音", "开发与系统"]
    private let members = [
        ["Safari 浏览器", "邮件", "信息", "微信"],
        ["日历", "备忘录", "地图", "计算器", "Gemini"],
        ["照片", "预览", "截图", "音乐"],
        ["Xcode", "终端", "OneBoard", "系统设置"]
    ]
    private let files: [(name: String, kind: FileKind)] = [
        ("wx 项目", .folder), ("app.wxss", .file), ("index.wxml", .file),
        ("Gemini 素材", .folder), ("Gemini 使用指南.pdf", .document), ("Gemini 首页.png", .image),
        ("Gemini 演示.mov", .video), ("Gemini 访谈.m4a", .audio), ("Gemini 归档.zip", .archive),
        ("截图 12-18.png", .image), ("截图标注.pdf", .document), ("截图素材", .folder),
        ("截图说明.md", .document), ("截图 12-16.png", .image), ("截图归档.zip", .archive)
    ]
    private let actions = ["截图", "区域截图", "长截图", "截图标注", "截图翻译", "截图设置"]
    private var results: [String] {
        if !query.isEmpty {
            if query.lowercased() == "wx" { return ["微信", "Wi-Fi"] }
            let all = apps + actions.dropFirst() + ["Wi-Fi"] + ["录屏", "剪贴板", "文件暂存"]
            return all.filter { (names[$0] ?? $0).localizedCaseInsensitiveContains(query) }
        }
        var items = grouped ? groups + ["实用工具"] : apps
        items = items.flatMap { item -> [String] in
            guard dissolved.contains(item) else { return [item] }
            if let i = groups.firstIndex(of: item) { return members[i] }
            return ["活动监视器", "磁盘工具"]
        }
        switch sort {
        case "名称": return items.sorted { (names[$0] ?? $0).localizedStandardCompare(names[$1] ?? $1) == (descending ? .orderedDescending : .orderedAscending) }
        case "安装时间": return descending ? Array(items.reversed()) : items
        case "最近使用": return items.sorted {
            let a = rank($0), b = rank($1)
            return a == 99 || b == 99 || descending ? a < b : a > b
        }
        default: return items
        }
    }
    private func rank(_ item: String) -> Int {
        ["OneBoard", "微信", "Safari 浏览器", "Xcode", "终端"].firstIndex(of: item) ?? 99
    }
    private var matchingFiles: [(name: String, kind: FileKind)] {
        files.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var filteredFiles: [String] {
        matchingFiles.filter { filter.includes($0.kind) }.map(\.name)
    }

    private var targets: [String] {
        results + (query.isEmpty ? [] : filteredFiles)
    }

    private func openItem(_ item: String) {
        note = "模拟打开  ·  " + (names[item] ?? item)
    }

    private func clear() {
        query = ""
        filter = .all
        editing = false
        selection = 0
        note = ""
    }

    private func route(_ event: NSEvent) -> Bool {
        guard !grouping, rename.isEmpty else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if numbering, flags == [.command] || (flags.isEmpty && !editing),
           let n = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(n), results.count >= n {
            if !event.isARepeat { openItem(results[n - 1]) }
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 53:
            if query.isEmpty && !editing { state.showcaseOverlay = "" } else { clear() }
        case 36, 76:
            if targets.indices.contains(selection) { openItem(targets[selection]) }
        case 125:
            if editing { editing = false } else { selection = min(selection + 1, max(0, targets.count - 1)) }
        case 126: selection = max(0, selection - 1)
        default: return false
        }
        return true
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium)).opacity(0.8)
            LaunchpadInput(query: $query, editing: $editing, enabled: !grouping && rename.isEmpty, route: route)
                .frame(height: 25)
            if !query.isEmpty {
                Button { clear() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 17)).opacity(0.65) }
            }
        }
        .padding(.horizontal, 18).frame(width: 480, height: 48)
        .background(.white.opacity(0.115), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(editing ? 0.55 : 0.24)))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 5)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) {
            Menu { controls } label: { Image(systemName: "ellipsis.circle").font(.system(size: 22)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(10)
        }
    }

    private var categories: some View {
        HStack(spacing: 4) {
            Text("本机文件").font(.system(size: 14, weight: .semibold))
            Rectangle().fill(.white.opacity(0.28)).frame(width: 1, height: 14).padding(.horizontal, 12)
            ForEach(FileKind.allCases, id: \.self) { kind in
                let active = filter == kind
                Button {
                    filter = kind
                    if selection >= results.count { selection = 0 }
                    note = ""
                } label: {
                    Text(kind.rawValue).font(.system(size: 13, weight: active ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(active ? 1 : 0.78))
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(.white.opacity(active ? 0.17 : 0), in: Capsule())
                        .contentShape(Capsule())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .help(kind == .file ? "所有文件，不含文件夹" : kind.rawValue)
            }
        }
        .fixedSize()
        .padding(.vertical, 26)
    }

    private var columns: Int { list ? 3 : grouped && query.isEmpty ? min(gridColumns, max(results.count, 1)) : gridColumns }

    private func screenshotThumbnail(dark: Bool) -> some View {
        HStack(spacing: 2) {
            Rectangle().fill(.gray.opacity(0.22)).frame(width: 7)
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: "sparkle").font(.system(size: 6)).foregroundStyle(.blue)
                Capsule().fill(.gray.opacity(0.5)).frame(width: 14, height: 1)
                Capsule().fill(.gray.opacity(0.4)).frame(width: 10, height: 1)
                Capsule().fill(.blue.opacity(0.5)).frame(width: 19, height: 3)
            }
            Spacer(minLength: 0)
        }.frame(width: 35, height: 24)
            .background(dark ? Color(white: 0.12) : .white)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.3)))
    }

    private func fileTile(_ item: String, index: Int) -> some View {
        let ext = (item as NSString).pathExtension
        let side: CGFloat = list ? 36 : dense ? 68 : 88
        let layout = list ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 8))
        return Button { openItem(item) } label: {
            layout {
                Group {
                    if ext == "png" {
                        screenshotThumbnail(dark: item.contains("login"))
                            .scaleEffect((side - 6) / 35).shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                    } else {
                        Image(nsImage: NSWorkspace.shared.icon(for: ext.isEmpty ? .folder : UTType(filenameExtension: ext) ?? .data))
                            .resizable().scaledToFit()
                    }
                }.frame(width: side, height: side)
                    .background(.white.opacity(selection == index ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 18))
                Text(item).font(.system(size: 14, weight: .medium))
                    .lineLimit(list ? 1 : 2).truncationMode(.middle).multilineTextAlignment(.center)
                    .frame(height: list ? 20 : 38, alignment: .top)
                if list { Spacer() }
            }.frame(maxWidth: .infinity).padding(8).contentShape(Rectangle())
        }.help(item).contextMenu { Button("在访达中显示") { note = "访达 · " + item } }
    }

    private var fileGrid: some View {
        let items = filteredFiles
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: list ? 24 : 0), count: columns), spacing: list ? 3 : 36) {
            ForEach(Array(items.enumerated()), id: \.element) { index, file in
                fileTile(file, index: index + results.count).id(file)
            }
        }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !results.isEmpty {
                        if list && query.isEmpty {
                            if sort == "名称" { alphabetDirectory } else { tiles(results) }
                        } else {
                            tiles(results)
                        }
                    }
                    if !query.isEmpty && !matchingFiles.isEmpty {
                        GeometryReader { proxy in
                            let cellWidth = proxy.size.width / CGFloat(columns)
                            let iconSize: CGFloat = dense ? 68 : 88
                            categories.padding(.leading, list ? 8 : max(0, (cellWidth - iconSize) / 2))
                        }.frame(height: 80)
                        if filteredFiles.isEmpty {
                            VStack(spacing: 12) {
                                Text("没有匹配的" + filter.rawValue).opacity(0.75)
                                Button("查看全部") { filter = .all }
                            }.frame(maxWidth: .infinity, minHeight: 110)
                        } else {
                            fileGrid
                        }
                    } else if results.isEmpty {
                        Text("没有匹配结果").opacity(0.7).frame(maxWidth: .infinity, minHeight: 180)
                    }
                }.padding(4).frame(maxWidth: 1060, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }.hideAppKitScrollIndicators()
                .onChange(of: selection) { _, i in
                    if targets.indices.contains(i) { proxy.scrollTo(targets[i]) }
                }
        }
    }

    private var hints: some View {
        HStack(spacing: 24) {
            if !note.isEmpty { Text(note) }
            else {
                if numbering && !results.isEmpty {
                    hint(editing ? "⌘ 1–9" : "1–9", "打开应用")
                }
                if query.isEmpty { hint("A", "直接输入搜索") }
                else { hint("↑ ↓", "选择"); hint("↩", "打开") }
                hint("esc", query.isEmpty ? "退出" : "清空")
            }
        }.font(.system(size: 12)).foregroundStyle(.white.opacity(0.78)).frame(height: 26)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 7) {
            Text(key).font(.system(size: 11, weight: .medium)).padding(.horizontal, 6).frame(height: 19)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.17)))
            Text(label)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            content.padding(.top, list ? 32 : 60)
            hints.padding(.top, 12)
        }
        .padding(.horizontal, 38).padding(.top, 44).padding(.bottom, 28)
        .foregroundStyle(.white).buttonStyle(.plain).environment(\.colorScheme, .dark)
        .background { PrototypeGlow(theme: wallpaper).allowsHitTesting(false) }
        .contentShape(Rectangle()).contextMenu { controls }
        .onAppear {
            if state.showcaseOverlay == "launchpad-result" {
                grouped = true
                numbering = false
                wallpaper = "海湾"
            }
            previewReady = state.showcaseOverlay == "launchpad-groups"
            modelsOpen = state.showcaseOverlay == "launchpad-models"
            generating = state.showcaseOverlay == "launchpad-loading"
            grouping = generating || previewReady || modelsOpen || state.showcaseOverlay == "launchpad-ai"
            if state.showcaseOverlay == "launchpad-bay" { wallpaper = "海湾" }
            if state.showcaseOverlay == "launchpad-night" { wallpaper = "深空" }
            list = state.showcaseOverlay.hasPrefix("launchpad-list")
            if list { sort = "名称"; selection = 1; wallpaper = "深空" }
        }
        .onChange(of: query) { _, text in
            if text.isEmpty { filter = .all }
            note = ""
            selection = 0
        }
        .overlay {
            if grouping {
                if generating { loadingPanel } else { groupPreview }
            }
        }
        .onChange(of: grouping) { _, open in if !open { modelsOpen = false; generating = false } }
        .alert("重命名", isPresented: Binding(get: { !rename.isEmpty }, set: { if !$0 { rename = "" } })) {
            TextField("启动台显示名称", text: $alias)
            Button("取消", role: .cancel) {}
            Button("保存") { names[rename] = alias }.disabled(alias.isEmpty)
        }
    }

    @ViewBuilder private var controls: some View {
        Menu("排序方式") {
            Button { withAnimation(.timingCurve(0.22, 0.78, 0.22, 1, duration: 0.4)) { sort = "自定义" } } label: {
                if sort == "自定义" { Label("自定义", systemImage: "checkmark") } else { Text("自定义") }
            }
            ForEach(["名称", "安装时间", "最近使用"], id: \.self) { mode in
                Divider()
                ForEach([false, true], id: \.self) { reverse in
                    let label = mode + (reverse ? " · 降序" : " · 升序")
                    Button { withAnimation(.timingCurve(0.22, 0.78, 0.22, 1, duration: 0.4)) { sort = mode; descending = reverse } } label: {
                        if sort == mode && descending == reverse { Label(label, systemImage: "checkmark") }
                        else { Text(label) }
                    }
                }
            }
        }
        Button("AI 排版…") { previewReady = false; grouping = true }
        Divider()
        Menu("显示方式") {
            Toggle("图标网格", isOn: Binding(get: { !list }, set: { _ in list = false }))
            Toggle("应用列表", isOn: Binding(get: { list }, set: { _ in list = true }))
            Divider()
            ForEach(6...8, id: \.self) { c in
                let title = ["宽松", "标准", "紧凑"][c - 6] + "  \(c) × \(c - 2)"
                Toggle(title, isOn: Binding(get: { gridColumns == c && gridRows == c - 2 },
                                            set: { _ in gridColumns = c; gridRows = c - 2; list = false }))
            }
            Menu("自定义行列") {
                Picker("列数", selection: $gridColumns) {
                    ForEach(5...10, id: \.self) { Text("\($0) 列") }
                }
                Picker("行数", selection: $gridRows) {
                    ForEach(4...7, id: \.self) { Text("\($0) 行") }
                }
            }
            Divider()
            Toggle("显示数字编号", isOn: $numbering)
        }
        Menu("外观与壁纸") {
            Picker("壁纸", selection: $wallpaper) {
                ForEach(["暮色", "海湾", "深空"], id: \.self) { Text($0) }
            }.pickerStyle(.inline)
            Button("选择图片…") { note = "预览自定义壁纸"; wallpaper = "海湾" }
        }
    }

    private var alphabetDirectory: some View {
        let ascending = [["B", "D", "G", "J"], ["O", "R", "S", "W"], ["X", "Y", "Z"]]
        let sections = descending ? ascending.reversed().map { Array($0.reversed()) } : ascending
        let letters = ["S","Y","R","Z","B","D","X","Z","G","Y","Y","X","O","W","S","J","J","S"]
        let pairs = Dictionary(uniqueKeysWithValues: zip(apps, letters))
        let sorted = sections.flatMap { $0 }.flatMap { letter in results.filter { pairs[$0] == letter } }
        return HStack(alignment: .top, spacing: 58) {
            ForEach(sections.indices, id: \.self) { column in
                VStack(alignment: .leading, spacing: 15) {
                    ForEach(sections[column], id: \.self) { letter in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 12) {
                                Text(letter).font(.system(size: 15, weight: .semibold))
                                Rectangle().fill(.white.opacity(0.19)).frame(height: 1)
                            }.foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 11).padding(.bottom, 3)
                            ForEach(sorted.filter { pairs[$0] == letter }, id: \.self) { item in
                                directoryRow(item, index: sorted.firstIndex(of: item) ?? 99)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity)
            }
        }.padding(.top, 8)
    }

    private func directoryRow(_ item: String, index: Int) -> some View {
        Button { openItem(item) } label: {
            HStack(spacing: 13) {
                icon(item, folder: item == "实用工具")
                Text(names[item] ?? item).font(.system(size: 16, weight: .medium)).lineLimit(1)
                Spacer()
                if numbering && index < 9 { keycap(index).opacity(0.8) }
            }.padding(.horizontal, 10).padding(.vertical, 3)
                .contentShape(Rectangle()).background(.white.opacity(index == selection || hovered == item ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 11))
        }.onHover { hovered = $0 ? item : nil }.id(item)
    }

    private func tiles(_ items: [String]) -> some View {
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: list ? 24 : 0), count: columns), spacing: list ? 3 : 36) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                let folder = groups.contains(item) || item == "实用工具"
                let layout = list ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 8))
                let active = index == selection && (!query.isEmpty || selection != 0)
                Button { openItem(item) } label: {
                    layout {
                        icon(item, folder: folder)
                            .background(.white.opacity(active && !list ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 19))
                            .overlay(alignment: .topTrailing) {
                                if !list && numbering && index < 9 {
                                    keycap(index).offset(x: 4, y: 0)
                                }
                            }
                        Text(names[item] ?? item).lineLimit(1).font(.system(size: 15, weight: .medium))
                        if list {
                            Spacer()
                            if numbering && index < 9 { keycap(index) }
                        }
                    }.frame(maxWidth: .infinity).padding(.horizontal, list ? 12 : 8).padding(.vertical, list ? 7 : 8)
                        .contentShape(Rectangle())
                        .background(.white.opacity(list && (active || hovered == item) ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(list && active ? 0.23 : 0)))
                }.contextMenu {
                    if folder {
                        Button("解散文件夹") { dissolved.insert(item) }
                    } else if apps.contains(item) {
                        Button("在访达中显示") { note = "访达 · " + item }
                        Button("添加到程序坞") { note = "添加到程序坞 · " + item }
                        Button("显示简介") { note = "简介 · " + item }
                        Button("重命名…") { rename = item; alias = names[item] ?? item }
                        if ["微信", "Gemini", "Xcode"].contains(item) {
                            Divider()
                            Button("卸载应用…", role: .destructive) { note = "预览卸载 · " + item }
                        }
                    }
                }.onHover { hovered = $0 ? item : nil }.id(item)
            }
        }
    }

    private func keycap(_ index: Int) -> some View {
        Text((editing ? "⌘ " : "") + String(index + 1)).font(.system(size: 12, weight: .medium).monospacedDigit())
            .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22)
            .background(Color(white: 0.12).opacity(0.52), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.32)))
    }

    private func appPath(_ index: Int) -> String {
        let prefix = index == 0 ? "/System/Cryptexes/App/System/Applications/" :
            ([6, 8, 12, 13].contains(index) ? "/Applications/" : "/System/Applications/")
        return prefix + appPaths[index] + ".app"
    }

    @ViewBuilder private func icon(_ item: String, folder: Bool, preview: Bool = false) -> some View {
        let size: CGFloat = preview ? 52 : list ? 38 : dense ? 68 : 88
        if item == "Wi-Fi" {
            let side = size * 0.81
            Image(systemName: "wifi").font(.system(size: side * 0.48, weight: .semibold))
                .foregroundStyle(.white).frame(width: side, height: side)
                .background(LinearGradient(colors: [Color(red: 0.22, green: 0.78, blue: 1), Color(red: 0.02, green: 0.36, blue: 0.97)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: side * 0.23))
                .overlay(RoundedRectangle(cornerRadius: side * 0.23).strokeBorder(.white.opacity(0.23)))
                .shadow(color: .black.opacity(0.18), radius: 2, y: 2)
                .frame(width: size, height: size)
        } else if let index = apps.firstIndex(of: item), appPaths.indices.contains(index) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: appPath(index)))
                .resizable().scaledToFit().frame(width: size, height: size)
        } else if folder {
            let paths = groups.firstIndex(of: item).map { i in
                members[i].compactMap { name -> String? in
                    guard let index = apps.firstIndex(of: name) else { return nil }
                    return appPath(index)
                }
            } ?? ["Activity Monitor", "Disk Utility"].map { "/System/Applications/Utilities/" + $0 + ".app" }
            let columns = paths.count > 4 ? 3 : 2
            let side = size * 0.83 / CGFloat(columns)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: 0), count: columns), spacing: 0) {
                ForEach(paths, id: \.self) { path in
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: side, height: side)
                }
            }.frame(width: size, height: size)
                .background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: size * 0.24))
                .overlay(RoundedRectangle(cornerRadius: size * 0.24).stroke(.white.opacity(0.35)))
        } else {
            let actionIcons = ["viewfinder", "crop", "arrow.down.to.line", "pencil.tip.crop.circle", "character.bubble", "gearshape.fill"]
            let glyph = actions.firstIndex(of: item).map { actionIcons[$0] } ?? "command"
            Image(systemName: glyph).font(.system(size: size * 0.45, weight: .medium))
                .frame(width: size, height: size).background(.indigo.gradient, in: RoundedRectangle(cornerRadius: size * 0.23))
        }
    }

    private var modelCascade: some View {
        VStack(spacing: 1) {
            ForEach(sources.indices, id: \.self) { index in
                Button { activeSource = index } label: {
                    HStack(spacing: 9) {
                        AIVendorBrandIcon(brand: .from(presetID: nil, title: sources[index]), size: 17)
                        Text(sources[index])
                        Spacer()
                        Text(String(modelNames[index].count)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption)
                    }.padding(.horizontal, 9).frame(height: 29)
                        .background(activeSource == index ? Color.blue : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.onHover { if $0 { activeSource = index } }
            }
        }.frame(width: 190).modelPanel()
        .overlay(alignment: .topLeading) {
            VStack(spacing: 1) {
                ForEach(modelNames[activeSource], id: \.self) { name in
                    let selected = activeSource == selectedSource && name == demoModel
                    Button {
                        selectedSource = activeSource
                        demoModel = name
                        modelsOpen = false
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "checkmark").opacity(selected ? 1 : 0)
                            Text(name)
                            Spacer()
                        }.padding(.horizontal, 8).frame(height: 27)
                            .background(selected ? Color.blue.opacity(0.85) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                }
            }.frame(width: 174).modelPanel().offset(x: 203, y: CGFloat(activeSource * 30))
        }.buttonStyle(.plain).font(.system(size: 13))
    }

    private var loadingPanel: some View {
        ZStack {
            Color.black.opacity(0.46)
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.system(size: 21))
                    .frame(width: 42, height: 42).background(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 5) {
                    Text("正在整理 17 个应用").font(.system(size: 16, weight: .semibold))
                    Text("完成后可预览分组").foregroundStyle(.secondary)
                }
                Spacer()
                ProgressView().controlSize(.small).tint(.white)
                Button("取消") { generating = false }.buttonStyle(.bordered)
            }.padding(20).frame(width: 380)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 19))
                .overlay(RoundedRectangle(cornerRadius: 19).stroke(.white.opacity(0.16)))
                .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
        }.environment(\.colorScheme, .dark).foregroundStyle(.white)
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            .task {
                guard state.showcaseOverlay != "launchpad-loading" else { return }
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                previewReady = true
                generating = false
            }
    }

    private var groupPreview: some View {
        ZStack {
            Color.black.opacity(0.36).onTapGesture { grouping = false }
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 13) {
                    Image(systemName: "sparkles").font(.system(size: 23))
                        .frame(width: 44, height: 44).background(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(previewReady ? "分组预览" : "AI 排版").font(.system(size: 19, weight: .semibold))
                        Text(previewReady ? (regroupAll ? "应用后将替换已有文件夹" : "17 个应用全部归入 4 个文件夹，保留已有文件夹") : (regroupAll ? "按功能整理所有可见应用" : "按功能整理全部 17 个未分组应用")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { grouping = false } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }
                }
                if previewReady {
                    VStack(spacing: 0) {
                        ForEach(groups.indices, id: \.self) { i in
                            if i > 0 { Divider() }
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(groups[i]).font(.headline)
                                    Text("\(members[i].count) 个应用").font(.caption).foregroundStyle(.secondary)
                                }.frame(width: 96, alignment: .leading)
                                ForEach(members[i], id: \.self) { app in
                                    VStack(spacing: 3) {
                                        icon(app, folder: false, preview: true)
                                        Text(app).font(.system(size: 11)).lineLimit(1)
                                    }.frame(width: 82)
                                }
                                Spacer(minLength: 0)
                            }.padding(.vertical, 9)
                        }
                    }.padding(.horizontal, 18).background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
                        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                } else {
                    HStack {
                        Text("使用模型")
                        Spacer()
                        Button {
                            activeSource = selectedSource
                            modelsOpen.toggle()
                        } label: {
                            HStack(spacing: 8) {
                                Text(sources[selectedSource]).foregroundStyle(.secondary)
                                Text(demoModel).fontWeight(.medium)
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }.padding(.horizontal, 10).frame(height: 28)
                                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain)
                        .overlay(alignment: .topTrailing) {
                            if modelsOpen { modelCascade.offset(y: 32) }
                        }
                        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                    }.padding(12).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12)).zIndex(2)
                    Toggle("重新整理全部应用", isOn: $regroupAll).toggleStyle(.switch).controlSize(.small)
                    Text(regroupAll ? "将所有可见应用的名称发送给所选模型。应用分组后会替换已有文件夹。" : "生成预览时会将未分组的应用名称发送给所选模型。确认后才会调整布局。").foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 12) {
                    if !previewReady { Button("模型设置…") { grouping = false; note = "打开模型设置" }.foregroundStyle(.cyan) }
                    Spacer()
                    Button(previewReady ? "返回" : "取消") { if previewReady { previewReady = false } else { grouping = false } }.buttonStyle(.bordered)
                    Button(previewReady ? "应用分组" : "生成预览") {
                        if !previewReady { modelsOpen = false; generating = true; return }
                        grouped = true; grouping = false; query = ""; dissolved = []; note = "已应用示例分组"
                    }.buttonStyle(.borderedProminent)
                }.controlSize(.large)
            }.padding(24).frame(width: previewReady ? 670 : 436).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.18)))
                .shadow(color: .black.opacity(0.25), radius: 25, y: 10)
        }.environment(\.colorScheme, .dark).foregroundStyle(.white)
    }

}

private struct LaunchpadInput: NSViewRepresentable {
    @Binding var query: String
    @Binding var editing: Bool
    var enabled: Bool
    var route: (NSEvent) -> Bool

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 18)
        field.textColor = .white
        field.placeholderAttributedString = NSAttributedString(string: "搜索应用、功能或文件", attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.65)])
        field.delegate = field
        field.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak field] event in
            guard let field, let window = field.window, window.isKeyWindow, event.window === window,
                  window.attachedSheet == nil, let config = field.config, config.enabled,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return event }
            if config.route(event) { return nil }
            guard field.currentEditor() == nil, !(window.firstResponder is NSTextView),
                  event.modifierFlags.intersection([.control, .command, .option]).isEmpty,
                  let char = event.characters?.first, char.isLetter || char.isNumber || char.isPunctuation else { return event }
            field.acceptInput = true
            guard window.makeFirstResponder(field), let editor = field.currentEditor() else { return event }
            config.editing = true
            editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
            editor.keyDown(with: event)
            return nil
        }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.config = self
        if !editing && field.currentEditor() != nil {
            field.acceptInput = false
            field.window?.makeFirstResponder(nil)
        }
        if field.stringValue != query && (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = query
        }
    }

    static func dismantleNSView(_ field: Field, coordinator: ()) {
        if let monitor = field.monitor { NSEvent.removeMonitor(monitor) }
        field.config = nil
    }

    final class Field: NSTextField, NSTextFieldDelegate {
        var config: LaunchpadInput?
        var monitor: Any?
        var acceptInput = false
        override var acceptsFirstResponder: Bool { acceptInput }
        override func mouseDown(with event: NSEvent) {
            acceptInput = true
            config?.editing = true
            super.mouseDown(with: event)
        }
        func controlTextDidChange(_ obj: Notification) { config?.query = stringValue }
        func controlTextDidEndEditing(_ obj: Notification) {
            acceptInput = false
            if config?.editing == true { config?.editing = false }
        }
    }
}

private struct PrototypeGlow: NSViewRepresentable {
    let theme: String
    func makeNSView(context: Context) -> GlowView { GlowView() }
    func updateNSView(_ view: GlowView, context: Context) { view.theme = theme }
    final class GlowView: NSView {
        var theme = "" { didSet { if oldValue != theme { needsLayout = true } } }
        override func layout() {
            super.layout()
            wantsLayer = true
            let layer = self.layer as? CAGradientLayer ?? CAGradientLayer()
            if self.layer !== layer { self.layer = layer }
            layer.frame = bounds
            layer.masksToBounds = true
            LaunchpadLight.apply(theme == "暮色" ? "dusk" : theme == "海湾" ? "bay" : "night", to: layer, animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }
}


private extension View {
    func modelPanel() -> some View {
        padding(5).background(Color(red: 0.16, green: 0.17, blue: 0.23).opacity(0.98), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(.white.opacity(0.22)))
            .shadow(color: .black.opacity(0.36), radius: 14, y: 6)
    }
}
