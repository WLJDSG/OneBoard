import SwiftUI

struct QuickLookShowcasePrototypeView: View {
    @ObservedObject var state: PrototypeState
    @State private var docViewMode: String = "预览"
    @State private var selectedEntryName: String = "CHANGELOG.md"
    @State private var folderSortMode: String = "按大小"

    private let folderEntries: [(name: String, isDir: Bool, sizeText: String, sizeRatio: Double, itemsText: String, icon: String, color: Color)] = [
        ("OneBoard", true, "1.18 GB", 0.64, "348 项", "folder.fill", .blue),
        ("Plugins", true, "468 MB", 0.25, "14 个插件", "folder.fill", .blue),
        (".build-work", true, "182 MB", 0.10, "已保护截断 > 180 MB", "folder.fill", .orange),
        ("docs", true, "12.4 MB", 0.02, "28 项", "folder.fill", .blue),
        ("CHANGELOG.md", false, "18.6 KB", 0.01, "Markdown 文档", "doc.richtext", .indigo),
        ("Package.swift", false, "4.2 KB", 0.01, "Swift 源码", "swift", .orange),
        ("config.json", false, "2.1 KB", 0.01, "JSON 配置", "curlybraces", .teal),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    SettingsBadgeIcon(symbol: "doc.richtext", color: .indigo, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("QuickLook 增强 · 格式化文档渲染 & 文件夹空间占用")
                            .font(.system(size: 16, weight: .semibold))
                        Text("在访达选中文档或文件夹按 Space 直接触发，无需打开编辑器即可查看渲染效果与直接子目录大小")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        formatTag("Markdown")
                        formatTag("JSON / YAML")
                        formatTag("CSV / TSV")
                        formatTag("HTML")
                        formatTag("Code")
                    }
                }
                .padding(.horizontal, 4)

                HStack(alignment: .top, spacing: 16) {
                    singleDocumentQuickLookCard
                    folderQuickLookCard
                }
                .frame(height: 620)
            }
            .padding(22)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
    }

    private func formatTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(SettingsPalette.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(SettingsPalette.border))
    }

    // MARK: - 左半区：单文件 Space 格式化文档预览

    private var singleDocumentQuickLookCard: some View {
        VStack(spacing: 0) {
            // macOS QuickLook 顶部工具栏
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle().fill(Color.red.opacity(0.85)).frame(width: 9, height: 9)
                    Circle().fill(Color.yellow.opacity(0.85)).frame(width: 9, height: 9)
                    Circle().fill(Color.green.opacity(0.85)).frame(width: 9, height: 9)
                }
                Image(systemName: "doc.richtext")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                Text("README.md")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("Markdown · 4.2 KB · 86 行")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                SettingsSegmentedPicker(
                    selection: $docViewMode,
                    options: [
                        SettingsPickerOption("预览", "预览"),
                        SettingsPickerOption("源码", "源码"),
                    ],
                    compact: true
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(SettingsPalette.surface)

            Divider().opacity(0.5)

            ScrollView {
                if docViewMode == "预览" {
                    renderedMarkdownPreview
                } else {
                    rawMarkdownSourcePreview
                }
            }
            .scrollIndicators(.hidden)
            .hideAppKitScrollIndicators()
            .background(SettingsPalette.canvas.opacity(0.55))
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(SettingsPalette.border, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.06), radius: 12, x: 0, y: 4)
        .frame(maxWidth: .infinity)
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private var renderedMarkdownPreview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("OneBoard 效率工作台")
                .font(.system(size: 19, weight: .bold))
            Text("面向 macOS 的模块化原生效率套件，支持剪贴板、截图标注、快捷搜索、文件暂存与本地知识库。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .lineSpacing(3)

            Divider().opacity(0.4)

            Text("本次更新清单")
                .font(.system(size: 14, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                markdownTaskRow("QuickLook 渲染 Markdown、JSON、CSV 与代码", done: true)
                markdownTaskRow("异步流式统计文件夹及直接子目录大小", done: true)
                markdownTaskRow("跳过符号链接并避免触发 iCloud 下载", done: true)
            }

            // GFM 表格渲染示意
            VStack(spacing: 0) {
                HStack {
                    Text("格式类型").font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    Text("渲染能力").font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    Text("安全限制").font(.system(size: 11, weight: .semibold)).frame(width: 90, alignment: .leading)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(SettingsPalette.accent.opacity(0.08))

                Divider().opacity(0.4)
                tableRow("Markdown / HTML", "GFM 表格 · 代码高亮 · 本地图片", "纯离线沙盒")
                Divider().opacity(0.3)
                tableRow("JSON / YAML / XML", "缩进美化 · 类型着色 · 节点折叠", "≤ 2 MB 限额")
                Divider().opacity(0.3)
                tableRow("CSV / TSV", "固定表头 · 斑马纹 · 行列计数", "自动编码探测")
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsPalette.border))

            // 代码块高亮示意
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("swift").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
                    Spacer()
                    Text("离线语法高亮").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Text("""
                let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles]
                let values = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
                """)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.9))
                .lineSpacing(3)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func markdownTaskRow(_ text: String, done: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: done ? "checkmark.square.fill" : "square")
                .font(.system(size: 12))
                .foregroundStyle(done ? SettingsPalette.accent : .secondary)
            Text(text)
                .font(.system(size: 12))
        }
    }

    private func tableRow(_ c1: String, _ c2: String, _ c3: String) -> some View {
        HStack {
            Text(c1).font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
            Text(c2).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            Text(c3).font(.system(size: 10.5)).foregroundStyle(SettingsPalette.teal).frame(width: 90, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var rawMarkdownSourcePreview: some View {
        let lines = [
            "1  # OneBoard 效率工作台",
            "2",
            "3  面向 macOS 的模块化原生效率套件。",
            "4",
            "5  ## 本次更新清单",
            "6  - [x] QuickLook 渲染 Markdown、JSON、CSV 与代码",
            "7  - [x] 异步流式统计文件夹及直接子目录大小",
            "8  - [x] 跳过符号链接并避免触发 iCloud 下载",
            "9",
            "10 | 格式类型 | 渲染能力 | 安全限制 |",
            "11 | --- | --- | --- |",
            "12 | Markdown | GFM 表格与高亮 | 纯离线沙盒 |",
        ]
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.88))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 右半区：文件夹占用大小 + 右侧联动渲染

    private var folderQuickLookCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.blue)
                Text("OneBoard")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("总计 1.84 GB · 7 项")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SettingsPalette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(SettingsPalette.accent.opacity(0.10), in: Capsule())
                Spacer()
                SettingsSegmentedPicker(
                    selection: $folderSortMode,
                    options: [
                        SettingsPickerOption("按大小", "按大小"),
                        SettingsPickerOption("按名称", "名称"),
                    ],
                    compact: true
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(SettingsPalette.surface)

            Divider().opacity(0.5)

            HStack(spacing: 0) {
                // 左侧目录与大小列
                VStack(spacing: 0) {
                    HStack {
                        Text("名称").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Text("占用大小").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(SettingsPalette.canvas.opacity(0.7))

                    Divider().opacity(0.4)

                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(folderEntries, id: \.name) { entry in
                                let selected = selectedEntryName == entry.name
                                Button {
                                    selectedEntryName = entry.name
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: entry.icon)
                                            .font(.system(size: 13))
                                            .foregroundStyle(entry.color)
                                            .frame(width: 16)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(entry.name)
                                                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            if entry.isDir {
                                                GeometryReader { geo in
                                                    Capsule()
                                                        .fill(entry.color.opacity(0.35))
                                                        .frame(width: max(8, geo.size.width * entry.sizeRatio), height: 3)
                                                }
                                                .frame(height: 3)
                                            } else {
                                                Text(entry.itemsText)
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(.tertiary)
                                            }
                                        }
                                        Spacer(minLength: 6)
                                        Text(entry.sizeText)
                                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                                            .foregroundStyle(entry.sizeText.contains(">") ? .orange : .secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        selected ? SettingsPalette.accent.opacity(0.12) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(6)
                    }
                    .scrollIndicators(.hidden)
                    .hideAppKitScrollIndicators()

                    Divider().opacity(0.4)

                    HStack(spacing: 6) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                        Text("已跳过软链接与 iCloud 未下载项 · 超 5 万项可点继续")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                }
                .frame(width: 285)
                .background(SettingsPalette.surface.opacity(0.6))

                Divider().opacity(0.5)

                // 右侧选中项预览区
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(selectedEntryName)
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text("右侧面板直出渲染")
                            .font(.system(size: 10.5))
                            .foregroundStyle(SettingsPalette.teal)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(SettingsPalette.teal.opacity(0.10), in: Capsule())
                    }
                    Divider().opacity(0.4)
                    if selectedEntryName == "CHANGELOG.md" {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("## v1.0.21 更新记录")
                                .font(.system(size: 13.5, weight: .bold))
                            markdownTaskRow("新增 QuickLook Markdown/JSON/CSV 离线渲染", done: true)
                            markdownTaskRow("支持文件夹及直接子目录空间占用实时汇总", done: true)
                            markdownTaskRow("统一 15 个插件图标配色与双阶段权限引导", done: true)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("目录占用汇总")
                                .font(.system(size: 13, weight: .semibold))
                            Text("已缓存本次目录体积计算结果，双击进入子目录时秒出并继续统计下级子文件夹。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                        }
                    }
                    Spacer()
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(SettingsPalette.canvas.opacity(0.55))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(SettingsPalette.border, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.06), radius: 12, x: 0, y: 4)
        .frame(maxWidth: .infinity)
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }
}
