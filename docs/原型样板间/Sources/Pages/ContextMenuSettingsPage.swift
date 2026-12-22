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

    private func availableTools(_ scene: String) -> [String] {
        state.toolOrder.filter { key in
            switch key {
            case "plus.square": ["空白处","文件夹"].contains(scene)
            case "text.viewfinder": scene == "文件"
            case "book.closed": ["文件","文件夹"].contains(scene)
            case "doc.zipper": state.finderProcessingAvailable && ["文件","文件夹"].contains(scene)
            case "folder.badge.plus","doc.text.magnifyingglass": state.finderProcessingAvailable && scene == "压缩包"
            default: true
            }
        }
    }

    private func toolEnabled(_ key: String) -> Bool {
        switch key {
        case "terminal": state.contextMenuTerminalEnabled
        case "link": state.contextMenuCopyPathEnabled
        case "plus.square": state.contextMenuNewFileEnabled
        case "text.viewfinder": state.contextMenuOcrEnabled
        case "book.closed": state.contextMenuKnowledgeBaseEnabled
        case "doc.zipper": state.contextMenuPackEnabled
        case "folder.badge.plus": state.contextMenuExtractEnabled
        default: state.contextMenuArchivePreviewEnabled
        }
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

    private func fileGroup<Rows: View>(_ title: String, symbol: String, @ViewBuilder rows: () -> Rows) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: symbol).font(.system(size: 13.5, weight: .semibold))
                rows()
            }.font(.system(size: 13)).toggleStyle(WorkspaceSwitch()).padding(16)
        }
    }

    var filesAndFinderPage: some View {
        ScrollViewReader { proxy in
            fileContents
                .task(id: state.workspaceFocus) {
                    guard state.workspace, state.filePane == "文件工具" else { return }
                    let key = state.workspaceFocus
                    let target = key.contains("暂存") ? "暂存" : key.contains("预览") ? "预览" :
                        ["接收", "扫码", "互传"].contains(where: key.contains) ? "互传" : "模板"
                    await Task.yield()
                    proxy.scrollTo(target)
                }
        }
    }

    private var fileContents: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if state.workspace {
                    if state.available("finder-enhancements") {
                        WorkspaceSegments(labels: ["右键菜单", "文件工具"], selection: $state.filePane)
                    }
                    ZStack(alignment: .topLeading) {
                        FinderMenuEditorDemo(state: state) { contextMenuActions($0) }
                            .opacity(state.filePane == "右键菜单" ? 1 : 0)
                            .frame(height: state.filePane == "右键菜单" ? nil : 0).clipped()
                            .allowsHitTesting(state.filePane == "右键菜单")
                            .accessibilityHidden(state.filePane != "右键菜单")
                        if state.filePane == "文件工具" {
                            VStack(alignment: .leading, spacing: 14) {
                                if state.available("finder-enhancements") { contextMenuFileTypesCard.id("模板") }
                                if state.available("file-staging") {
                                    fileGroup("文件暂存", symbol: "tray") {
                                        Toggle("启用顶部文件暂存区", isOn: $state.stagingNotchEnabled)
                                        if state.stagingNotchEnabled {
                                            Divider()
                                            Toggle("拖到屏幕顶部时自动展开", isOn: $state.stagingDragExpand)
                                            Divider()
                                            Toggle("拖出后从暂存列表移除", isOn: $state.stagingAutoRemove)
                                        }
                                    }.id("暂存")
                                    fileGroup("设备互传", symbol: "qrcode") {
                                        Toggle("启用局域网扫码互传", isOn: $state.deviceTransfer)
                                        if state.deviceTransfer {
                                            Divider()
                                            HStack {
                                                Text("接收位置")
                                                Spacer()
                                                SettingsDropdownPicker(selection: $state.transferFolder,
                                                    options: ["下载", "桌面", "文件暂存"].map { SettingsPickerOption($0, $0) })
                                            }
                                            Divider()
                                            Toggle("接收前询问", isOn: $state.confirmTransfer)
                                        }
                                    }.id("互传")
                                }
                                fileGroup("快速预览", symbol: "eye") {
                                    Toggle("按空格键预览文件夹", isOn: $state.quickPreview)
                                    if state.quickPreview {
                                        Divider()
                                        HStack {
                                            Text("默认视图")
                                            Spacer()
                                            SettingsDropdownPicker(selection: $state.quickPreviewStyle,
                                                options: ["列表", "图标"].map { SettingsPickerOption($0, $0) })
                                        }
                                    }
                                    Divider()
                                    Toggle("预览 Markdown 与 JSON 文档", isOn: $state.previewDocuments)
                                }.id("预览")
                            }
                        }
                    }.prototypeStatus(.iterating("文件与访达"), highlightIterating: state.highlightIteratingOnly)
                } else if !state.filesFocusBottom {
                    if !state.contextMenuExtensionInstalled {
                        extensionNoticeBanner
                    }

                    FinderMenuEditorDemo(state: state) { contextMenuActions($0) }
                        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                    contextMenuFileTypesCard
                        .opacity(state.contextMenuMasterEnabled ? 1 : 0.48)
                        .disabled(!state.contextMenuMasterEnabled)
                }

                if !state.workspace { filesAndCleanupRow }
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

    private func contextMenuActions(_ scene: String) -> some View {
        let items = availableTools(scene)
        let count = state.contextMenuMasterEnabled ? items.filter(toolEnabled).count : 0
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("已开启 \(count) / \(items.count) 项")
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                Spacer(minLength: 8)
                Text("启用")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Toggle("", isOn: $state.contextMenuMasterEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 11)

            Divider().opacity(0.6)

            VStack(spacing: 0) {

            ForEach(items, id: \.self) { key in
                HStack(spacing: 3) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary).frame(width: 18, height: 28)
                        .draggable(key)
                    toolRow(key)
                }.dropDestination(for: String.self) { keys, _ in
                    guard let first = keys.first, let from = items.firstIndex(of: first), let to = items.firstIndex(of: key) else { return false }
                    var reordered = items
                    reordered.insert(reordered.remove(at: from), at: to)
                    var iterator = reordered.makeIterator()
                    state.toolOrder = state.toolOrder.map { items.contains($0) ? iterator.next() ?? $0 : $0 }
                    return true
                }
                if key != items.last { rowDivider }
            }.prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            }
            .opacity(state.contextMenuMasterEnabled ? 1 : 0.48)
            .disabled(!state.contextMenuMasterEnabled)
        }
    }

    @ViewBuilder private func toolRow(_ key: String) -> some View {
        switch key {
        case "plus.square":
            contextActionRow(key,
                symbol: "doc.badge.plus",
                color: .orange,
                title: "新建文件",
                isOn: $state.contextMenuNewFileEnabled
            ) {
                Text("已选 \(state.contextMenuEnabledFileTypes.count) 种")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        case "terminal":
            contextActionRow(key,
                symbol: "terminal.fill",
                color: .indigo,
                title: "打开当前目录终端",
                isOn: $state.contextMenuTerminalEnabled
            ) {
                compactMenuPicker(
                    selection: $state.contextMenuPreferredTerminal,
                    options: ["Terminal", "iTerm2", "Warp", "Ghostty"]
                )
            }
        case "link":
            contextActionRow(key,
                symbol: "doc.on.clipboard.fill",
                color: .blue,
                title: "复制路径",
                isOn: $state.contextMenuCopyPathEnabled
            ) {
                compactMenuPicker(
                    selection: $state.contextMenuCopyPathFormat,
                    options: ["原始路径", "Shell 转义"]
                )
            }
        case "text.viewfinder":
            contextActionRow(key,
                symbol: "text.viewfinder",
                color: .teal,
                title: "OCR 识别 / 翻译图片",
                isOn: $state.contextMenuOcrEnabled
            ) {
                compactMenuPicker(
                    selection: $state.contextMenuOcrMode,
                    options: ["识别文字", "识图并翻译"]
                )
            }
        case "book.closed":
            contextActionRow(key,
                symbol: "books.vertical.fill",
                color: .purple,
                title: "加入本地知识库",
                isOn: $state.contextMenuKnowledgeBaseEnabled
            ) {
                compactMenuPicker(
                    selection: knowledgeBaseIndexModeBinding,
                    options: ["立即索引", "仅加入"]
                )
            }
        case "doc.zipper":
                    archiveMenuRow("doc.zipper", "压缩", $state.contextMenuPackEnabled)
        case "folder.badge.plus":
                    archiveMenuRow("folder.badge.plus", "解压", $state.contextMenuExtractEnabled)
        case "doc.text.magnifyingglass":
                    archiveMenuRow("doc.text.magnifyingglass", "查看压缩包内容", $state.contextMenuArchivePreviewEnabled)
        default: EmptyView()
        }
    }

    private func archiveMenuRow(_ symbol: String, _ title: String, _ enabled: Binding<Bool>) -> some View {
        contextActionRow(symbol, symbol: symbol, color: symbol == "doc.zipper" ? .orange : symbol == "folder.badge.plus" ? .teal : .blue, title: title, isOn: enabled) { EmptyView() }
    }

    private func contextActionRow<Accessory: View>(
        _ key: String,
        symbol: String,
        color: Color,
        title: String,
        isOn: Binding<Bool>,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(spacing: 5) {
            SettingsBadgeIcon(symbol: symbol, color: color, size: 26)
                .opacity(isOn.wrappedValue ? 1 : 0.45)

            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(2)
            Spacer(minLength: 8)
            if isOn.wrappedValue { accessory() }
            let nested = state.nestedTools.contains(key)
            Button {
                if nested { state.nestedTools.remove(key) } else { state.nestedTools.insert(key) }
            } label: {
                Image(systemName: nested ? "arrow.turn.down.right" : "list.bullet.rectangle")
                    .foregroundStyle(.secondary).frame(width: 28, height: 28)
            }.buttonStyle(.plain).help(nested ? "收进子菜单" : "直接显示")
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }

    private var rowDivider: some View {
        Divider()
            .opacity(0.5)
            .padding(.leading, 52)
    }

    private func compactMenuPicker(selection: Binding<String>, options: [String]) -> some View {
        SettingsDropdownPicker(
            selection: selection,
            options: options.map { SettingsPickerOption($0, $0) },
            width: 104,
            compact: true
        )
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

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

    // MARK: - 底部：同构等高双卡（文件暂存与扫码互传 + 应用卸载残留清理）

    private var filesAndCleanupRow: some View {
        HStack(alignment: .top, spacing: 14) {
            // 左卡：文件暂存与扫码互传（无底栏，扫码互传移至标题栏右侧）
            SettingsCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        SettingsBadgeIcon(symbol: "tray.and.arrow.down.fill", color: .orange, size: 28)
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("文件暂存与扫码互传")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("屏幕顶部灵动岛中转与局域网互传")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Button {
                            state.surface = .fileProcessing
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "qrcode")
                                    .font(.system(size: 10.5))
                                Text("扫码互传")
                            }
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    Divider().opacity(0.5)

                    VStack(spacing: 0) {
                        compactCardToggleRow("启用顶部灵动岛文件暂存区", isOn: $state.stagingNotchEnabled)
                        Divider().opacity(0.4).padding(.horizontal, 16)
                        compactCardToggleRow("拖曳文件到屏幕顶部边缘自动展开", isOn: $state.stagingDragExpand)
                        Divider().opacity(0.4).padding(.horizontal, 16)
                        compactCardToggleRow("拖出文件后自动从暂存列表移除", isOn: $state.stagingAutoRemove)
                    }

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity)
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

            // 右卡：应用卸载残留清理（移除底栏说明，与左卡紧凑等高对齐）
            SettingsCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        SettingsBadgeIcon(symbol: "trash.circle.fill", color: .red, size: 28)
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("应用卸载残留清理")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("应用移入废纸篓时自动扫描关联残留")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(state.uninstallAutoDetect ? "监听中" : "已暂停")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(state.uninstallAutoDetect ? SettingsPalette.teal : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background((state.uninstallAutoDetect ? SettingsPalette.teal : Color.primary).opacity(0.08), in: Capsule())
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    Divider().opacity(0.5)

                    VStack(spacing: 0) {
                        compactCardToggleRow("移入废纸篓时自动检测残留", isOn: $state.uninstallAutoDetect)
                        Divider().opacity(0.4).padding(.horizontal, 16)
                        compactCardToggleRow("包含系统目录残留（需管理员授权）", isOn: $state.uninstallIncludeSystemDirs)
                    }

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity)
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func compactCardToggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(SettingsPalette.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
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

private struct MenuDemoRow: Identifiable { let id: String }

/// 样板间只编辑演示选项，不监听真实鼠标，也不改变 Finder 的设置。
@MainActor
private struct FinderMenuEditorDemo<Actions: View>: View {
    let actions: (String) -> Actions
    @State private var imageSample = true
    @State private var section: String
    @State private var groupedExtensions = true
    private var editingTools: Bool { section == "OneBoard 操作" }
    private var extensions: [String] { scene.hasSuffix("空白处") ? [] : ["用编辑器打开", "同步到云盘"] }
    private static var defaults: [String] { ["制作替身", "标签", "从 iPhone 或 iPad 导入", "快速操作", "服务"] }
    @State private var groups: [String: [String]] = [:]
    private var more: [String] {
        get { groups[scene] ?? Self.defaults }
        nonmutating set { groups[scene] = newValue }
    }
    private let variants = ["在新标签页中打开": "⌥  在新窗口中打开", "粘贴": "⇧⌥  精确粘贴", "制作副本": "⇧⌥  精确复制", "快速查看": "⌥  幻灯片放映", "显示简介": "⌥  显示检查器", "拷贝": "⌥  拷贝为路径名称", "压缩": "⌥  压缩…"]
    @State private var order: [String: [String]] = [:]
    private let alternates = ["在新窗口中打开", "精确粘贴", "精确复制"]
    @ObservedObject var state: PrototypeState
    @State private var enabled: Bool
    @State private var showingHidden = CommandLine.arguments.contains("--show-hidden")
    private let visibility = "显示隐藏文件"
    private let selectionVisibility = "所选项目可见性"
    private var visibilityTitle: String { showingHidden ? "不显示隐藏文件" : visibility }
    private var items: [String] { section == "第三方应用" ? ordered(extensions, external: true) : finderItems }
    private var finderItems: [String] {
        ordered(nativeItems.filter { !alternates.contains($0) } + (scene.hasSuffix("空白处") ? [] : [selectionVisibility]) + [visibility], external: false)
    }
    private func ordered(_ keys: [String], external: Bool) -> [String] {
        let sorted = order[scene + (external ? ".extensions" : "")] ?? []
        return keys.sorted { (sorted.firstIndex(of: $0) ?? 256) < (sorted.firstIndex(of: $1) ?? 256) }
    }
    @State private var query = ""
    @State private var scene: String
    @State private var trashScene = "废纸篓项目"
    @State private var hidden: [String: Set<String>]
    private let scenes = ["空白处", "文件", "文件夹", "压缩包"]

    init(state: PrototypeState, @ViewBuilder actions: @escaping (String) -> Actions) {
        self.actions = actions
        _section = State(initialValue: CommandLine.arguments.contains("--finder-tools") ? "OneBoard 操作" : "访达操作")
        self.state = state
        let archive = CommandLine.arguments.contains("--finder-archive")
        let folder = CommandLine.arguments.contains("--finder-folder")
        let file = CommandLine.arguments.contains("--finder-file")
        _hovered = State(initialValue: folder ? "制作副本" : nil)
        let sample = state.workspace || file || archive || folder || CommandLine.arguments.contains("--finder-blank")
        _enabled = State(initialValue: sample)
        _scene = State(initialValue: state.workspace ? state.finderScene : file ? "文件" : archive ? "压缩包" : (folder ? "文件夹" : "空白处"))
        _hidden = State(initialValue: sample ? [
            "空白处": ["整理", "整理方式", "查看显示选项", "使用群组", "从 iPhone 或 iPad 导入"],
            "文件": ["制作替身", "共享", "标签", "快速操作", "移除下载项", "现在下载", "保留下载"],
            "文件夹": ["制作替身"],
            "压缩包": ["制作替身", "压缩", "制作副本"]
        ] : [:])
    }

    private var nativeItems: [String] {
        if scene == "废纸篓空白处" { return ["清倒废纸篓", "显示", "排序方式", "查看显示选项"] }
        if scene == "废纸篓项目" { return ["放回原处", "立即删除", "显示简介", "快速查看", "拷贝"] }
        if scene == "空白处" {
            return ["新建文件夹", "粘贴", "显示简介", "显示", "使用群组", "排序方式", "整理", "整理方式", "查看显示选项", "从 iPhone 或 iPad 导入"]
        }
        if scene == "文件夹" {
            return ["在新标签页中打开", "在新窗口中打开", "现在下载", "移除下载项", "保留下载", "粘贴", "精确粘贴", "移到废纸篓",
                    "显示简介", "重命名", "压缩", "制作副本", "精确复制", "制作替身", "快速查看", "剪切", "拷贝",
                    "共享", "标签", "从 iPhone 或 iPad 导入", "快速操作", "服务"]
        }
        return ["打开", "打开方式", "移到废纸篓", "显示简介", "重命名",
                "压缩", "制作副本", "精确复制", "制作替身", "快速查看", "剪切", "拷贝", "共享", "标签", "快速操作", "服务"]
    }

    private func binding(_ key: String) -> Binding<Bool> {
        Binding(get: { hidden[scene]?.contains(key) != true }, set: {
            if $0 { hidden[scene]?.remove(key) } else { hidden[scene, default: []].insert(key) }
        })
    }

    private var tools: [(String, String)] {
        guard state.contextMenuMasterEnabled else { return [] }
        var result: [(String, String)] = []
        if state.contextMenuTerminalEnabled { result.append(("terminal", "在当前路径打开终端")) }
        if state.contextMenuCopyPathEnabled { result.append(("link", scene.hasSuffix("空白处") ? "复制当前目录路径" : "复制文件路径")) }
        if state.contextMenuNewFileEnabled && ["空白处", "文件夹"].contains(scene) { result.append(("plus.square", "新建文件")) }
        if state.finderProcessingAvailable && !scene.hasSuffix("空白处") && !scene.hasPrefix("废纸篓") {
            if scene == "压缩包" {
                if state.contextMenuExtractEnabled { result.append(("folder.badge.plus", "解压到同名文件夹")) }
                if state.contextMenuArchivePreviewEnabled { result.append(("doc.text.magnifyingglass", "查看压缩包内容…")) }
            } else if state.contextMenuPackEnabled {
                result += [("doc.zipper", "压缩为 ZIP"), ("slider.horizontal.3", "其他压缩格式…")]
            }
        }
        if scene == "文件" && imageSample && state.contextMenuOcrEnabled { result.append(("text.viewfinder", state.contextMenuOcrMode)) }
        if (scene == "文件夹" || (scene == "文件" && !imageSample)) && state.contextMenuKnowledgeBaseEnabled { result.append(("book.closed", "加入本地知识库")) }
        result = state.toolOrder.flatMap { key in result.filter { $0.0 == key || (key == "doc.zipper" && $0.0 == "slider.horizontal.3") } }
        let direct = result.filter { !state.nestedTools.contains($0.0 == "slider.horizontal.3" ? "doc.zipper" : $0.0) }
        return direct.count == result.count ? direct : direct + [("square.stack.3d.up", "OneBoard")]
    }

    var body: some View {
        SettingsCard {
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    Image(systemName: "cursorarrow.click.2").font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white).frame(width: 32, height: 32)
                        .background(SettingsPalette.accent.gradient, in: RoundedRectangle(cornerRadius: 9))
                    Text("自定义访达右键菜单").font(.system(size: 14, weight: .semibold))
                        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                    Spacer()
                    if state.workspace {
                        Toggle(isOn: $enabled) { EmptyView() }.toggleStyle(WorkspaceSwitch())
                            .frame(width: 36).accessibilityLabel("自定义访达右键菜单")
                    } else {
                        Toggle("自定义访达右键菜单", isOn: $enabled).toggleStyle(.switch).labelsHidden()
                    }
                }.padding(.horizontal, 16).padding(.vertical, 13)
                Divider()
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 10) {
                        if enabled {
                            SettingsSegmentedPicker(selection: $section, options: ["访达操作", "OneBoard 操作", "第三方应用"].map {
                                SettingsPickerOption($0, $0)
                            }, compact: true)
                            if section == "第三方应用" {
                                Toggle("收进子菜单", isOn: $groupedExtensions).toggleStyle(.switch).controlSize(.small)
                                Text("服务自动更新。缺少扩展操作时，按住 ⌘ 右键。").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if editingTools || !enabled {
                            actions(scene)
                        } else {
                            commandList
                                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                        }
                    }.frame(maxWidth: .infinity)
                    VStack(spacing: 12) {
                        if state.workspace {
                            SettingsSegmentedPicker(
                                selection: Binding(
                                    get: { scene.hasPrefix("废纸篓") ? "废纸篓" : scene },
                                    set: { scene = $0 == "废纸篓" ? trashScene : $0 }
                                ),
                                options: (scenes + ["废纸篓"]).map { SettingsPickerOption($0, $0) },
                                compact: true
                            ).accessibilityLabel("预览场景")
                        } else {
                            SettingsSegmentedPicker(selection: $scene, options: scenes.map { SettingsPickerOption($0, $0) }, compact: true)
                                .accessibilityElement(children: .contain)
                                .accessibilityLabel(editingTools || !enabled ? "预览场景" : "编辑场景")
                                .accessibilityIdentifier("finder.menu.scenePicker")
                                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        preview
                    }.frame(maxWidth: .infinity)
                }.padding(16)
                .onChange(of: section) { _, _ in viewingHidden = false; hovered = nil; query = "" }
                .onChange(of: state.finderScene) { _, value in if state.workspace { scene = value } }
                .onChange(of: scene) { _, value in if state.workspace { state.finderScene = value }; viewingHidden = false; hovered = nil; query = "" }

            }
        }
    }

    @State private var viewingHidden = CommandLine.arguments.contains("--finder-hidden")
    @State private var hovered: String?

    private var visible: [String] { items.filter { binding($0).wrappedValue } }
    private var removed: [String] { items.filter { !binding($0).wrappedValue } }

    private func filterButton(_ hidden: Bool, count: Int) -> some View {
        let selected = viewingHidden == hidden
        return Button {
            viewingHidden = hidden
            query = ""
            hovered = nil
        } label: {
            HStack(spacing: 5) {
                Text(hidden ? "已隐藏" : "已显示")
                Text(String(count)).monospacedDigit().font(.system(size: 11))
            }
            .foregroundStyle(selected ? SettingsPalette.accent : Color.secondary)
            .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
            .frame(height: 34)
            .overlay(alignment: .bottom) {
                if selected { Capsule().fill(SettingsPalette.accent).frame(height: 2) }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func toggleItem(_ item: String) {
        let restoring = !binding(item).wrappedValue
        binding(item).wrappedValue = restoring
        hovered = nil
        if restoring && removed.isEmpty { viewingHidden = false; query = "" }
    }

    private func workspaceCommands(_ shown: [String], excluded: [String]) -> some View {
        let divider = "已隐藏"
        let expanded = viewingHidden || !query.isEmpty
        let keys = shown + [divider] + (expanded ? excluded : [])
        return SettingsReorderList(items: keys.map { MenuDemoRow(id: $0) }, title: { $0.id }, onCommit: { ids in
            guard query.isEmpty, let split = ids.firstIndex(of: divider) else { return }
            let restored = Array(ids.prefix(split))
            let folded = expanded ? Array(ids.dropFirst(split + 1)) : Array(ids.dropFirst(split + 1)) + removed
            hidden[scene, default: []].subtract(items)
            hidden[scene, default: []].formUnion(folded)
            order[scene + (section == "第三方应用" ? ".extensions" : "")] = restored + folded
        }, rowSpacing: 0) { row, handle in
            let item = row.id
            if item == divider {
                Button { viewingHidden.toggle() } label: {
                    HStack {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        Text("已隐藏  " + String(excluded.count))
                        Spacer()
                    }.font(.system(size: 12, weight: .medium)).frame(height: 34).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(!query.isEmpty)
            } else {
                let active = binding(item).wrappedValue
                HStack(spacing: 7) {
                    if query.isEmpty { handle }
                    Text(item == visibility ? visibilityTitle : item).lineLimit(1)
                    Spacer(minLength: 3)
                    if active, let hint = variants[item] { Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    if active && section == "访达操作" {
                        let nested = more.contains(item)
                        Button {
                            if nested { more.removeAll { $0 == item } } else { more.append(item) }
                        } label: { Image(systemName: nested ? "arrow.turn.down.right" : "list.bullet.rectangle") }
                            .help(nested ? "移到主菜单" : "收进子菜单")
                    }
                    Button { toggleItem(item) } label: {
                        Image(systemName: active ? "eye" : "eye.slash").frame(width: 25, height: 28)
                    }.help(active ? "隐藏" : "恢复")
                }.buttonStyle(.plain).font(.system(size: 12.5)).frame(height: 30)
                    .overlay(alignment: .bottom) { Divider().opacity(0.4) }
            }
        }
    }

    private var commandList: some View {
        let entries = state.workspace ? visible : (viewingHidden ? removed : visible)
        return VStack(spacing: 0) {
            HStack(spacing: 17) {
                if state.workspace {
                    Text("已显示  " + String(visible.count)).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(height: 34)
                } else {
                    filterButton(false, count: visible.count)
                    filterButton(true, count: removed.count)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索操作", text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).accessibilityLabel("清空搜索")
                    }
                }.font(.system(size: 12)).frame(maxWidth: 94)
                Menu {
                    Button("恢复默认显示和顺序") {
                        hidden[scene]?.subtract(items)
                        order[scene + (section == "第三方应用" ? ".extensions" : "")] = nil
                        if section == "访达操作" { groups[scene] = nil }
                        viewingHidden = false
                        query = ""
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15)).foregroundStyle(.secondary)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多操作")
            }.overlay(alignment: .bottom) { Divider() }
            let matches = entries.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
            let excluded = removed.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
            if state.workspace {
                workspaceCommands(matches, excluded: excluded)
            } else {
            if matches.isEmpty {
                Text(query.isEmpty ? (viewingHidden ? "暂无隐藏操作" : "访达操作已全部隐藏") : "没有匹配的操作")
                    .foregroundStyle(.secondary).padding(.top, 24)
            }
            SettingsReorderList(items: matches.map { MenuDemoRow(id: $0) }, title: { $0.id }, onMove: { id, item in
                var keys = items
                guard let a = keys.firstIndex(of: id), let b = keys.firstIndex(of: item) else { return }
                keys.insert(keys.remove(at: a), at: b)
                if section == "访达操作" && more.contains(id) != more.contains(item) {
                    if more.contains(item) { more.append(id) } else { more.removeAll { $0 == id } }
                }
                order[scene + (section == "第三方应用" ? ".extensions" : "")] = keys
            }) { row, handle in
                let item = row.id
                let hot = hovered == item
                let action = viewingHidden ? "恢复" : "隐藏"
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        handle
                        Button { toggleItem(item) } label: {
                            HStack(spacing: 6) {
                                Text(item == visibility ? visibilityTitle : item).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                if let hint = variants[item], !hot && !viewingHidden {
                                    Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                if item == visibility && !hot && !viewingHidden { Text("⇧⌘.").foregroundStyle(.secondary) }
                                if hot || viewingHidden {
                                    Label(action, systemImage: viewingHidden ? "arrow.uturn.backward" : "eye.slash")
                                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(SettingsPalette.accent)
                                }
                            }.padding(.horizontal, 8).frame(height: 30)
                                .background(hot ? SettingsPalette.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).font(.system(size: 12.5))
                            .accessibilityLabel(Text(action + " " + item))
                            .onHover { inside in if inside { hovered = item } else if hot { hovered = nil } }
                        if !viewingHidden && section == "访达操作" {
                            let nested = more.contains(item)
                            let placement = nested ? "收进子菜单" : "直接显示"
                            Button {
                                if nested { more.removeAll { $0 == item } } else { more.append(item) }
                            } label: {
                                Image(systemName: nested ? "arrow.turn.down.right" : "list.bullet.rectangle")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.secondary)
                                    .frame(width: 28, height: 28).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(placement)
                                .accessibilityLabel(Text(item + "，" + placement))
                        }
                    }
                    Divider().opacity(0.38).padding(.horizontal, 8)
                }
            }
            }
        }.frame(maxWidth: .infinity)
    }


    private var preview: some View {
        VStack(spacing: 12) {
            HStack(spacing: 5) {
                if scene.hasPrefix("废纸篓") {
                    Label("废纸篓", systemImage: "trash")
                    Spacer()
                    SettingsSegmentedPicker(selection: $scene, options: [
                        SettingsPickerOption("废纸篓空白处", "空白处"),
                        SettingsPickerOption("废纸篓项目", "项目")
                    ], compact: true)
                    .accessibilityLabel("废纸篓右键位置")
                    .onAppear { trashScene = scene }
                    .onChange(of: scene) { _, value in
                        if value.hasPrefix("废纸篓") { trashScene = value }
                    }
                } else {
                    Image(systemName: enabled ? "icloud.fill" : "folder.fill").foregroundStyle(.blue)
                    Text((enabled ? "iCloud 云盘  /  " : "访达扩展  /  ") + (scene == "压缩包" ? "资料.zip" : scene))
                        .fontWeight(.medium)
                }
                if scene == "文件" {
                    Picker("预览场景", selection: $imageSample) { Text("照片.png").tag(true); Text("资料.pdf").tag(false) }
                        .labelsHidden().controlSize(.small).fixedSize()
                }
                if !scene.hasPrefix("废纸篓") { Spacer() }
            }.font(.system(size: 11.5))
            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            VStack(spacing: 1) {
                let shown = enabled ? finderItems.filter { binding($0).wrappedValue } : []
                let visible = shown.filter { !more.contains($0) && !alternates.contains($0) }
                ForEach(visible, id: \.self) { item in
                    if ["移到废纸篓", "显示简介", "共享"].contains(item), item != visible.first {
                        Divider().padding(.vertical, 4)
                    }
                    if item == selectionVisibility {
                        menuLine(item, symbol: "eye.square")
                    } else if item == visibility {
                        Button { showingHidden.toggle() } label: {
                            menuLine(visibilityTitle, symbol: showingHidden ? "eye.slash" : "eye").contentShape(Rectangle())
                        }.buttonStyle(.plain).help("预览切换后的菜单文字")
                    } else {
                        menuLine(item, symbol: ["清倒废纸篓": "trash", "放回原处": "arrow.uturn.backward", "立即删除": "trash.slash"][item] ?? "")
                            .background(hovered == item ? SettingsPalette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                if shown.contains(where: { more.contains($0) }) {
                    menuLine("更多访达操作", symbol: "")
                }
                let external = ordered(extensions, external: true).filter { binding($0).wrappedValue }
                if enabled && !external.isEmpty {
                    Divider().padding(.vertical, 4)
                    ForEach(groupedExtensions ? ["第三方应用"] : external, id: \.self) { menuLine($0, symbol: "") }
                }
                if !tools.isEmpty && !visible.isEmpty { Divider().padding(.vertical, 4) }
                ForEach(tools, id: \.1) { symbol, title in
                    menuLine(title, symbol: symbol)
                }
                if !enabled && tools.isEmpty { Text("暂无操作").foregroundStyle(.secondary) }
            }
            .padding(7)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.10)))
            .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)
            .padding(.horizontal, 9)
        }.padding(14).frame(maxWidth: .infinity)
            .background(SettingsPalette.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
    }

    private func menuLine(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol.isEmpty ? FinderMenuSymbols.symbol(title) : symbol)
                .frame(width: 16)
            Text(title)
            Spacer(minLength: 0)
            if ["打开方式", "标签", "快速操作", "服务", "显示", "排序方式", "整理方式", "从 iPhone 或 iPad 导入", "新建文件", "OneBoard", "所选项目可见性", "更多访达操作", "第三方应用"].contains(title) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
            }
        }.font(.system(size: 12.5)).padding(.horizontal, 6).frame(height: 21)
    }
}
