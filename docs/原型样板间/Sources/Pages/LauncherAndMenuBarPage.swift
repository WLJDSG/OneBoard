import SwiftUI

struct LauncherAndMenuBarPrototypeView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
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
                        Text("四指捏合手势 · 拼音模糊检索 · 文件夹展开")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65))
                    }
                    HStack(spacing: 14) {
                        launchpadIcon("Xcode", "hammer.fill", .blue)
                        launchpadIcon("Cursor", "terminal.fill", .indigo)
                        launchpadIcon("Chrome", "globe", .orange)
                        launchpadIcon("Figma", "paintbrush.fill", .purple)
                        launchpadIcon("微信", "message.fill", .green)
                        launchpadIcon("开发文件夹", "folder.fill", .cyan)
                    }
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

    private func launchpadIcon(_ name: String, _ icon: String, _ color: Color) -> some View {
        VStack(spacing: 5) {
            SettingsBadgeIcon(symbol: icon, color: color, size: 38)
            Text(name).font(.system(size: 11)).foregroundStyle(.white.opacity(0.88))
        }
        .frame(maxWidth: .infinity)
    }
}
