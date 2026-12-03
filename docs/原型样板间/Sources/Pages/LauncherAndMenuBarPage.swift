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
                        .newFeatureHighlight(state.highlightNewFeatures, badge: "模块七")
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
                            TextField("输入 cb / tr / ask / cron / ulid …", text: $state.paletteQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: 15, weight: .medium))
                            Spacer()
                            HStack(spacing: 4) {
                                quickPresetBtn("cb ECONNREFUSED", "cb")
                                quickPresetBtn("cron 0 9 * * 1-5", "cron")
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
                .newFeatureHighlight(state.highlightNewFeatures, badge: "模块四 · 全局统一入口")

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
        if lower.hasPrefix("ask ") || lower.hasPrefix("? ") {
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
                paletteRow("doc.text.fill", .blue, "功能演进与体验增强方案.md", "Spotlight 本机文件搜索 · ⌘Y 预览 · ⌘⇧C 复制路径", "本机文件", selected: false)
            }
        }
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
