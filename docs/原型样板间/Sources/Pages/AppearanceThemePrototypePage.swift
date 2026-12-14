import AppKit
import SwiftUI

private struct ProtoThemePreset: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let lightCanvas: Color
    let lightSurface: Color
    let lightAccent: Color
    let darkCanvas: Color
    let darkSurface: Color
    let darkAccent: Color
    let defaultDensity: String
    let defaultCorner: String
    let defaultMaterial: String

    static let all: [ProtoThemePreset] = [
        .init(
            id: "oneboard.default",
            name: "默认中性",
            subtitle: "浅蓝与深青绿，克制通透",
            lightCanvas: Color(white: 0.96),
            lightSurface: .white,
            lightAccent: Color(red: 0.22, green: 0.36, blue: 0.88),
            darkCanvas: Color(white: 0.14),
            darkSurface: Color(white: 0.18),
            darkAccent: Color(red: 0.43, green: 0.76, blue: 0.69),
            defaultDensity: "standard",
            defaultCorner: "standard",
            defaultMaterial: "solid"
        ),
        .init(
            id: "oneboard.graphite",
            name: "石墨极客",
            subtitle: "高对比冷灰，信息紧凑锐利",
            lightCanvas: Color(red: 0.94, green: 0.95, blue: 0.96),
            lightSurface: Color(red: 0.99, green: 0.99, blue: 1.0),
            lightAccent: Color(red: 0.08, green: 0.48, blue: 0.68),
            darkCanvas: Color(red: 0.10, green: 0.11, blue: 0.13),
            darkSurface: Color(red: 0.15, green: 0.16, blue: 0.19),
            darkAccent: Color(red: 0.35, green: 0.78, blue: 0.92),
            defaultDensity: "compact",
            defaultCorner: "sharp",
            defaultMaterial: "solid"
        ),
        .init(
            id: "oneboard.warm-paper",
            name: "暖纸护眼",
            subtitle: "柔和暖米纸感，长时间阅读舒适",
            lightCanvas: Color(red: 0.96, green: 0.94, blue: 0.90),
            lightSurface: Color(red: 0.99, green: 0.98, blue: 0.95),
            lightAccent: Color(red: 0.74, green: 0.38, blue: 0.18),
            darkCanvas: Color(red: 0.15, green: 0.13, blue: 0.12),
            darkSurface: Color(red: 0.20, green: 0.18, blue: 0.16),
            darkAccent: Color(red: 0.89, green: 0.59, blue: 0.36),
            defaultDensity: "comfortable",
            defaultCorner: "standard",
            defaultMaterial: "solid"
        ),
        .init(
            id: "oneboard.ocean-glass",
            name: "海洋磨砂",
            subtitle: "半透毛玻璃基底，轻盈圆润",
            lightCanvas: Color(red: 0.92, green: 0.95, blue: 0.98),
            lightSurface: Color.white.opacity(0.85),
            lightAccent: Color(red: 0.09, green: 0.45, blue: 0.85),
            darkCanvas: Color(red: 0.10, green: 0.14, blue: 0.19),
            darkSurface: Color(red: 0.14, green: 0.19, blue: 0.25),
            darkAccent: Color(red: 0.38, green: 0.75, blue: 0.95),
            defaultDensity: "standard",
            defaultCorner: "rounded",
            defaultMaterial: "translucent"
        ),
    ]
}

struct AppearanceThemePrototypePage: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        SettingsForm {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("外观模式")
                        .font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 10) {
                        appearanceButton("跟随系统", icon: "desktopcomputer", isDarkTarget: nil)
                        appearanceButton("浅色", icon: "sun.max", isDarkTarget: false)
                        appearanceButton("深色", icon: "moon", isDarkTarget: true)
                    }
                }
            }
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

            Section {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(ProtoThemePreset.all) { preset in
                            themeCard(preset)
                        }
                    }

                    Divider().opacity(0.45)

                    HStack(spacing: 8) {
                        Button("导入主题 (.json)…") {
                            state.pluginToastMessage = "已选择导入 theme.json 主题包"
                        }
                        Button("导出当前主题…") {
                            state.pluginToastMessage = "已导出 \(state.selectedThemeID).json"
                        }
                        Button("打开主题目录") {
                            state.pluginToastMessage = "打开 ~/Library/Application Support/OneBoard/Themes"
                        }
                        Spacer()
                        Text("支持本地 theme.json 热重载")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("主题预设与主题包")
            }
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

            Section {
                SettingsSegmentedPicker(
                    title: "界面密度",
                    selection: $state.styleDensity,
                    options: [
                        SettingsPickerOption("compact", "紧凑"),
                        SettingsPickerOption("standard", "标准"),
                        SettingsPickerOption("comfortable", "舒展"),
                    ]
                )
                SettingsSegmentedPicker(
                    title: "圆角风格",
                    selection: $state.styleCorner,
                    options: [
                        SettingsPickerOption("sharp", "利落"),
                        SettingsPickerOption("standard", "默认"),
                        SettingsPickerOption("rounded", "圆润"),
                    ]
                )
                SettingsSegmentedPicker(
                    title: "背景材质",
                    selection: $state.styleMaterial,
                    options: [
                        SettingsPickerOption("solid", "纯色中性"),
                        SettingsPickerOption("translucent", "磨砂半透"),
                    ]
                )
                SettingsSegmentedPicker(
                    title: "侧栏图标",
                    selection: $state.styleSidebarIcon,
                    options: [
                        SettingsPickerOption("colorfulBadge", "彩色徽章"),
                        SettingsPickerOption("monochrome", "单色图标"),
                    ]
                )
                HStack {
                    Spacer()
                    Button("还原主题默认样式") {
                        if let preset = ProtoThemePreset.all.first(where: { $0.id == state.selectedThemeID }) {
                            state.styleDensity = preset.defaultDensity
                            state.styleCorner = preset.defaultCorner
                            state.styleMaterial = preset.defaultMaterial
                            state.styleSidebarIcon = "colorfulBadge"
                            state.pluginToastMessage = "已还原为「\(preset.name)」默认样式"
                        }
                    }
                }
            } header: {
                Text("样式微调")
            }
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

            Section {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("侧边栏分组与顺序")
                            .font(.system(size: 13, weight: .medium))
                        Text(state.hiddenSidebarTabs.isEmpty
                             ? "当前显示全部页面，可在整理模式中拖拽排序或跨组移动。"
                             : "已隐藏 \(state.hiddenSidebarTabs.count) 个非核心页面。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(state.sidebarEditing ? "退出整理模式" : "整理侧边栏") {
                        state.sidebarEditing.toggle()
                    }
                    .buttonStyle(SettingsActionStyle(prominent: state.sidebarEditing))

                    Button("恢复默认布局") {
                        state.resetSidebarLayout()
                    }
                }
            } header: {
                Text("侧边栏布局")
            }
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
        }
    }

    private func appearanceButton(_ title: String, icon: String, isDarkTarget: Bool?) -> some View {
        let isSelected: Bool = {
            if let isDarkTarget {
                return state.darkMode == isDarkTarget
            }
            return false
        }()
        return Button {
            if let isDarkTarget {
                state.darkMode = isDarkTarget
                NSApp.windows.first?.appearance = NSAppearance(named: isDarkTarget ? .darkAqua : .aqua)
            }
        } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(SettingsActionStyle(prominent: isSelected))
    }

    private func themeCard(_ preset: ProtoThemePreset) -> some View {
        let selected = state.selectedThemeID == preset.id
        return Button {
            state.selectedThemeID = preset.id
            state.styleDensity = preset.defaultDensity
            state.styleCorner = preset.defaultCorner
            state.styleMaterial = preset.defaultMaterial
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    // 浅色/深色双联缩略预览条
                    themeSwatchPreview(canvas: preset.lightCanvas, surface: preset.lightSurface, accent: preset.lightAccent)
                    themeSwatchPreview(canvas: preset.darkCanvas, surface: preset.darkSurface, accent: preset.darkAccent)
                }
                HStack(alignment: .center, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(preset.subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(SettingsPalette.accent)
                    }
                }
            }
            .padding(10)
            .background(
                selected ? SettingsPalette.accent.opacity(0.08) : SettingsPalette.hover.opacity(0.55),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? SettingsPalette.accent : SettingsPalette.border, lineWidth: selected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func themeSwatchPreview(canvas: Color, surface: Color, accent: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(surface)
                .frame(width: 18, height: 22)
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(accent)
                    .frame(width: 22, height: 5)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(surface.opacity(0.9))
                    .frame(height: 8)
            }
            Spacer(minLength: 0)
        }
        .padding(5)
        .frame(maxWidth: .infinity)
        .background(canvas, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
        )
    }
}

/// 演示：第三方 JS 插件通过 manifest.json `settingsPages.fields` 自动生成的原生设置页。
struct SamplePluginSchemaPrototypePage: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        SettingsForm {
            Section {
                HStack(spacing: 10) {
                    SettingsBadgeIcon(symbol: "wand.and.stars", color: .teal, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("文本格式化助手")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("JS 插件 · Schema 自动渲染")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(SettingsPalette.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(SettingsPalette.accent.opacity(0.1), in: Capsule())
                        }
                        Text("由 manifest.json 的 settingsPages.fields 自动生成，配置写入 pluginConfig。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

            Section {
                Toggle("粘贴时自动格式化", isOn: $state.samplePluginAutoFormat)
                SettingsDropdownPicker(
                    title: "缩进风格",
                    selection: $state.samplePluginIndentStyle,
                    options: [
                        SettingsPickerOption("2 个空格", "2 个空格"),
                        SettingsPickerOption("4 个空格", "4 个空格"),
                        SettingsPickerOption("Tab 制表符", "Tab 制表符"),
                    ]
                )
                HStack {
                    Text("单次处理最大行数")
                        .font(.system(size: 13))
                    Spacer()
                    Stepper(value: $state.samplePluginMaxLines, in: 50...1000, step: 50) {
                        Text("\(Int(state.samplePluginMaxLines)) 行")
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("输出前缀") {
                    TextField("前缀", text: $state.samplePluginCustomPrefix)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                }
            } header: {
                Text("格式化规则")
            }
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("立即测试当前规则")
                            .font(.system(size: 13, weight: .medium))
                        Text("触发 JS 插件中的 onAction(\"testFormat\") 回调")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("运行测试") {
                        state.pluginToastMessage = "已触发 JS 插件动作 testFormat"
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                }
            } header: {
                Text("调试与操作")
            }
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
        }
    }
}
