import SwiftUI

extension SettingsWindowPrototypeView {
    private static let defaultNewFileTypes = ["txt", "md", "docx", "xlsx", "json"]
    private static let builtinFileTypes: [(ext: String, label: String, color: Color)] = [
        ("txt", "文本", .blue),
        ("md", "Markdown", .indigo),
        ("docx", "Word", .blue),
        ("xlsx", "Excel", .green),
        ("rtf", "富文本", .teal),
        ("json", "JSON", .orange),
        ("yaml", "YAML", .purple),
        ("csv", "CSV", .mint),
        ("xml", "XML", .cyan),
        ("sql", "SQL", .pink),
        ("html", "HTML", .orange),
        ("js", "JS", .yellow),
        ("ts", "TS", .blue),
        ("py", "Python", .indigo),
        ("swift", "Swift", .orange),
    ]

    private var enabledContextActionCount: Int {
        guard state.contextMenuMasterEnabled else { return 0 }
        return [
            state.contextMenuNewFileEnabled,
            state.contextMenuTerminalEnabled,
            state.contextMenuCopyPathEnabled,
            state.contextMenuOcrEnabled,
            state.contextMenuKnowledgeBaseEnabled,
        ].filter { $0 }.count
    }

    private var customEnabledExtensions: [String] {
        let builtin = Set(Self.builtinFileTypes.map(\.ext))
        return state.contextMenuEnabledFileTypes.filter { !builtin.contains($0) }
    }

    private var knowledgeBaseIndexModeBinding: Binding<String> {
        Binding(
            get: { state.contextMenuKnowledgeBaseAutoIndex ? "立即索引" : "仅加入" },
            set: { state.contextMenuKnowledgeBaseAutoIndex = ($0 == "立即索引") }
        )
    }

    var filesAndFinderPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !state.contextMenuExtensionInstalled {
                    extensionNoticeBanner
                }

                contextMenuActionsCard

                contextMenuFileTypesCard
                    .opacity(state.contextMenuMasterEnabled ? 1 : 0.48)
                    .disabled(!state.contextMenuMasterEnabled)

                filesAndCleanupRow
            }
            .padding(.horizontal, 28)
            .padding(.top, 2)
            .padding(.bottom, 22)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
    }

    // MARK: - 按需访达扩展未开启提示条

    private var extensionNoticeBanner: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.orange)
                .frame(width: 7, height: 7)
            Text("访达扩展未开启，右键菜单暂不可用")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SettingsPalette.ink)
            Spacer(minLength: 8)
            Button("前往开启") {
                state.contextMenuExtensionInstalled = true
            }
            .buttonStyle(SettingsActionStyle(prominent: true))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
        )
    }

    // MARK: - 全宽：5 项核心功能开关（标题栏内置总开关）

    private var contextMenuActionsCard: some View {
        SettingsCard {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("右键菜单项")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("已开启 \(enabledContextActionCount) / 5 项")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                    Spacer(minLength: 8)
                    Text("启用右键菜单")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Toggle("", isOn: $state.contextMenuMasterEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)

                Divider().opacity(0.6)

                VStack(spacing: 0) {

                // 1. 新建文件
                contextActionRow(
                    symbol: "doc.badge.plus",
                    color: .orange,
                    title: "新建文件",
                    scene: "空白处 / 文件夹",
                    isOn: $state.contextMenuNewFileEnabled
                ) {
                    Text("已选 \(state.contextMenuEnabledFileTypes.count) 种")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                rowDivider

                // 2. 打开当前目录终端
                contextActionRow(
                    symbol: "terminal.fill",
                    color: .indigo,
                    title: "打开当前目录终端",
                    scene: "空白处 / 选中项",
                    isOn: $state.contextMenuTerminalEnabled
                ) {
                    compactMenuPicker(
                        selection: $state.contextMenuPreferredTerminal,
                        options: ["Terminal", "iTerm2", "Warp", "Ghostty"]
                    )
                }

                rowDivider

                // 3. 复制路径
                contextActionRow(
                    symbol: "doc.on.clipboard.fill",
                    color: .blue,
                    title: "复制路径",
                    scene: "选中项 / 空白处",
                    isOn: $state.contextMenuCopyPathEnabled
                ) {
                    compactSegmentPicker(
                        selection: $state.contextMenuCopyPathFormat,
                        options: ["原始路径", "Shell 转义"]
                    )
                }

                rowDivider

                // 4. OCR 识别 / 翻译图片
                contextActionRow(
                    symbol: "text.viewfinder",
                    color: .teal,
                    title: "OCR 识别 / 翻译图片",
                    scene: "选中图片",
                    isOn: $state.contextMenuOcrEnabled
                ) {
                    compactSegmentPicker(
                        selection: $state.contextMenuOcrMode,
                        options: ["识别文字", "识图并翻译"]
                    )
                }

                rowDivider

                // 5. 加入本地知识库
                contextActionRow(
                    symbol: "books.vertical.fill",
                    color: .purple,
                    title: "加入本地知识库",
                    scene: "选中文档 / 目录",
                    isOn: $state.contextMenuKnowledgeBaseEnabled
                ) {
                    compactSegmentPicker(
                        selection: knowledgeBaseIndexModeBinding,
                        options: ["立即索引", "仅加入"]
                    )
                }
                }
                .opacity(state.contextMenuMasterEnabled ? 1 : 0.48)
                .disabled(!state.contextMenuMasterEnabled)
            }
        }
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private func contextActionRow<Accessory: View>(
        symbol: String,
        color: Color,
        title: String,
        scene: String,
        isOn: Binding<Bool>,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(spacing: 10) {
            SettingsBadgeIcon(symbol: symbol, color: color, size: 26)
                .opacity(isOn.wrappedValue ? 1 : 0.45)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isOn.wrappedValue ? SettingsPalette.ink : .secondary)
                Text(scene)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if isOn.wrappedValue {
                accessory()
            }

            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var rowDivider: some View {
        Divider()
            .opacity(0.5)
            .padding(.leading, 52)
    }

    private func compactMenuPicker(selection: Binding<String>, options: [String]) -> some View {
        Menu {
            ForEach(options, id: \.self) { item in
                Button {
                    selection.wrappedValue = item
                } label: {
                    if selection.wrappedValue == item {
                        Label(item, systemImage: "checkmark")
                    } else {
                        Text(item)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selection.wrappedValue)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsPalette.ink)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(SettingsPalette.border, lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(SettingsPalette.ink)
        .fixedSize()
    }

    private func compactSegmentPicker(selection: Binding<String>, options: [String]) -> some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let active = selection.wrappedValue == option
                Button {
                    selection.wrappedValue = option
                } label: {
                    Text(option)
                        .font(.system(size: 11, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? SettingsPalette.ink : .secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            active ? SettingsPalette.surface : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(active ? SettingsPalette.border : Color.clear, lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - 全宽：新建文件类型配置（单行等高防折行）

    private var contextMenuFileTypesCard: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

        return SettingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("新建文件类型")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("已选 \(state.contextMenuEnabledFileTypes.count) 项")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                    Spacer()
                    desktopNewFileMenu
                    Button("恢复默认") {
                        state.contextMenuEnabledFileTypes = Self.defaultNewFileTypes
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(state.contextMenuEnabledFileTypes == Self.defaultNewFileTypes)
                }

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Self.builtinFileTypes, id: \.ext) { item in
                        let selected = state.contextMenuEnabledFileTypes.contains(item.ext)
                        Button {
                            toggleFileExtension(item.ext)
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(selected ? item.color : Color.secondary.opacity(0.35))
                                    .frame(width: 6, height: 6)
                                Text(".\(item.ext)")
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium, design: .monospaced))
                                    .foregroundStyle(selected ? SettingsPalette.ink : .secondary)
                                    .lineLimit(1)
                                Text(item.label)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(SettingsPalette.accent)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 34)
                            .background(
                                selected ? SettingsPalette.accent.opacity(0.09) : SettingsPalette.surface,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(
                                        selected ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border,
                                        lineWidth: 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !customEnabledExtensions.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(customEnabledExtensions, id: \.self) { ext in
                            HStack(spacing: 4) {
                                Text(".\(ext)")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                Button {
                                    toggleFileExtension(ext)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(SettingsPalette.accent.opacity(0.10), in: Capsule())
                        }
                        Spacer(minLength: 0)
                    }
                }

                HStack(spacing: 8) {
                    TextField("自定义后缀，如 vue / sh / env", text: $state.contextMenuCustomExtension)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(SettingsPalette.border, lineWidth: 1)
                        )
                        .onSubmit(addCustomExtension)

                    Button("添加") {
                        addCustomExtension()
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(normalizedCustomExtension.isEmpty)
                }
            }
            .padding(16)
        }
        .opacity(state.contextMenuNewFileEnabled ? 1 : 0.45)
        .disabled(!state.contextMenuNewFileEnabled)
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private var desktopNewFileMenu: some View {
        Menu {
            ForEach(state.contextMenuEnabledFileTypes, id: \.self) { ext in
                Button("新建 .\(ext) 文件") {}
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 11, weight: .medium))
                Text("在桌面新建")
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(SettingsPalette.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(SettingsPalette.border, lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(SettingsPalette.ink)
        .fixedSize()
        .disabled(state.contextMenuEnabledFileTypes.isEmpty)
    }

    // MARK: - 底部：文件暂存区 + 应用卸载残留清理

    private var filesAndCleanupRow: some View {
        HStack(alignment: .top, spacing: 14) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        SettingsBadgeIcon(symbol: "tray.and.arrow.down.fill", color: .orange, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("文件暂存区")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Text("\(state.stagedFileCount) 个文件")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.055), in: Capsule())
                            }
                            Text("把文件拖到刘海即可暂存")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if state.stagedFileCount > 0 {
                            Button("清空") {
                                state.stagedFileCount = 0
                            }
                            .buttonStyle(SettingsActionStyle())
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity)
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

            SettingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        SettingsBadgeIcon(symbol: "trash.slash.fill", color: .red, size: 28)
                        Text("应用卸载残留清理")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                    }
                    Divider().opacity(0.5)
                    HStack {
                        Text("移入废纸篓时自动检测残留")
                            .font(.system(size: 12.5))
                        Spacer()
                        Toggle("", isOn: $state.uninstallAutoDetect)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    HStack {
                        Text("包含系统目录残留（需管理员授权）")
                            .font(.system(size: 12.5))
                        Spacer()
                        Toggle("", isOn: $state.uninstallIncludeSystemDirs)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity)
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var normalizedCustomExtension: String {
        state.contextMenuCustomExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
    }

    private func toggleFileExtension(_ ext: String) {
        if let idx = state.contextMenuEnabledFileTypes.firstIndex(of: ext) {
            state.contextMenuEnabledFileTypes.remove(at: idx)
        } else {
            state.contextMenuEnabledFileTypes.append(ext)
        }
    }

    private func addCustomExtension() {
        let ext = normalizedCustomExtension
        guard !ext.isEmpty else { return }
        if !state.contextMenuEnabledFileTypes.contains(ext) {
            state.contextMenuEnabledFileTypes.append(ext)
        }
        state.contextMenuCustomExtension = ""
    }
}
