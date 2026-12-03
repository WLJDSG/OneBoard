import SwiftUI

/// 1:1 还原日程月历待办 + Mac 状态 + 桌面小组件画廊（含模块三）+ 录屏后处理（含模块一）+ 抓包/翻译速览
struct ScheduleWidgetRecordingPrototypeView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // 第一行：日程与待办面板 + Mac 状态面板（现有核心浮窗）
                HStack(alignment: .top, spacing: 18) {
                    SettingsCard {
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
                                        Text("v1.1 发版倒数").font(.system(size: 11)).foregroundStyle(.secondary)
                                        Spacer()
                                        Text("5 天").font(.system(size: 12.5, weight: .bold)).foregroundStyle(SettingsPalette.accent)
                                    }
                                }
                                .padding(10)
                                .frame(width: 190)
                                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))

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
                                            .padding(.vertical, 2)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .padding(14)
                    }
                    .frame(maxWidth: .infinity)

                    SettingsCard {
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
                            HStack(spacing: 8) {
                                batteryChip("MacBook", "82%", .blue)
                                batteryChip("iPhone", "94%", .green)
                                batteryChip("iPad", "19%", .orange)
                                batteryChip("AirPods", "100%", .green)
                            }
                        }
                        .padding(14)
                    }
                    .frame(width: 380)
                }

                // 第二行：模块三（交互式桌面小组件）+ 模块一（录屏首尾裁剪、GIF 导出与按键回显）
                HStack(alignment: .top, spacing: 18) {
                    SettingsCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("模块三：今日待办 & 倒数日小组件")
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
                    .newFeatureHighlight(state.highlightNewFeatures, badge: "模块三 · 小组件")

                    SettingsCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("模块一：录屏首尾轻剪辑、GIF 导出与按键回显")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Spacer()
                                Text("原生 ImageIO")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.blue.opacity(0.12), in: Capsule())
                            }

                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color(white: 0.11))
                                    .frame(height: 144)
                                    .overlay(
                                        VStack(spacing: 5) {
                                            Text("录屏预览画面（总长 08.4s · H.264 MP4）")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(.white.opacity(0.88))
                                            Text("复用 SecureInputMonitor：安全输入锁定时自动隐藏按键胶囊")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.white.opacity(0.55))
                                        }
                                    )
                                if state.showKeystrokeOverlay {
                                    Text("\(state.modifierPreset.rawValue) A")
                                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(Color.black.opacity(0.76), in: Capsule())
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25)))
                                        .padding(.bottom, 12)
                                }
                            }

                            // 真实可拖动的首尾裁剪滑块
                            HStack(spacing: 12) {
                                Text(String(format: "起点 %.1fs", state.trimStart))
                                    .font(.system(size: 11, design: .monospaced))
                                Slider(value: $state.trimStart, in: 0.0...4.0)
                                Text(String(format: "终点 %.1fs", state.trimEnd))
                                    .font(.system(size: 11, design: .monospaced))
                                Slider(value: $state.trimEnd, in: 4.5...8.4)
                            }

                            VStack(spacing: 10) {
                                HStack(spacing: 10) {
                                    Text("GIF 参数").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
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
                                HStack(spacing: 8) {
                                    Toggle("按键回显", isOn: $state.showKeystrokeOverlay)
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
                    .newFeatureHighlight(state.highlightNewFeatures, badge: "模块一 · 录屏后处理")
                }

                // 第三行：网络抓包工作台 & 独立翻译窗口速览（现有独立大模块入口）
                HStack(spacing: 18) {
                    SettingsCard {
                        HStack {
                            SettingsBadgeIcon(symbol: "antenna.radiowaves.left.and.right", color: .blue, size: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("网络抓包工作台（mitmproxy 12.2.3）").font(.system(size: 13, weight: .semibold))
                                Text("独立三栏原型已维护在 docs/方案设计/抓包工具页面/，含断点、重放、收藏与 AI 工程交付。")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(14)
                    }
                    SettingsCard {
                        HStack {
                            SettingsBadgeIcon(symbol: "character.bubble.fill", color: .teal, size: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("独立翻译 & 截图标注工作台").font(.system(size: 13, weight: .semibold))
                                Text("分屏捕获、窗口轮廓吸附、手动长截图、贴图、Apple/Google/AI 翻译。")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(14)
                    }
                }
            }
            .padding(22)
        }
        .scrollIndicators(.hidden)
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
