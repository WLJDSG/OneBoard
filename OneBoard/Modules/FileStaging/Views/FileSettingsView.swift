import AppKit
import OneBoardCore
import SwiftUI

/// 「文件与访达」设置页：整合访达右键菜单、新建文件类型（含桌面新建）、文件暂存区与应用卸载残留清理。
struct FileSettingsView: View {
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

    private enum KnowledgeBaseIndexMode: String, CaseIterable, Identifiable {
        case autoIndex
        case addOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .autoIndex: return L10n.tr("立即索引")
            case .addOnly: return L10n.tr("仅加入")
            }
        }
    }

    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    @ObservedObject private var stagingViewModel = FileStagingViewModel.shared
    @ObservedObject private var systemCapabilities = SystemCapabilityViewModel.shared
    @State private var settings = FinderContextMenuSettings.load()
    @State private var customExtension = ""
    @State private var customError: String?

    private var finderEnabled: Bool { pluginRegistry.isEnabled(OneBoardPluginID.finderEnhancements) }
    private var fileStagingEnabled: Bool { pluginRegistry.isEnabled(OneBoardPluginID.fileStaging) }
    private var appUninstallerEnabled: Bool { pluginRegistry.isEnabled(OneBoardPluginID.appUninstaller) }
    private var ocrOrTranslationEnabled: Bool {
        pluginRegistry.isEnabled(OneBoardPluginID.ocr) || pluginRegistry.isEnabled(OneBoardPluginID.translation)
    }
    private var knowledgeBaseEnabled: Bool { pluginRegistry.isEnabled(OneBoardPluginID.localIntelligence) }

    private var customEnabledExtensions: [String] {
        let builtin = Set(Self.builtinFileTypes.map(\.ext))
        return settings.enabledFileTypes.filter { !builtin.contains($0) }
    }

    private var enabledDesktopKinds: [FinderFileKind] {
        settings.enabledFileTypes.compactMap(FinderFileKind.init(rawValue:))
    }

    private var knowledgeBaseIndexModeBinding: Binding<KnowledgeBaseIndexMode> {
        Binding(
            get: { settings.knowledgeBaseAutoIndex ? .autoIndex : .addOnly },
            set: { settings.knowledgeBaseAutoIndex = ($0 == .autoIndex) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if finderEnabled {
                    if !systemCapabilities.finderExtensionEnabled {
                        extensionNoticeBanner
                    }

                    actionsCard

                    fileTypesCard
                        .opacity(settings.masterEnabled ? 1 : 0.48)
                        .disabled(!settings.masterEnabled)
                }

                if fileStagingEnabled || appUninstallerEnabled {
                    bottomStagingAndCleanupRow
                }
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
        .onAppear {
            settings = FinderContextMenuSettings.load()
            systemCapabilities.refresh()
        }
        .task {
            await stagingViewModel.reloadFiles()
        }
        .onChange(of: settings) { _, updated in
            updated.save()
        }
    }

    // MARK: - 按需访达扩展未开启提示条

    private var extensionNoticeBanner: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.orange)
                .frame(width: 7, height: 7)
            Text(L10n.tr("访达扩展未开启，右键菜单暂不可用"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SettingsPalette.ink)
            Spacer(minLength: 8)
            Button(L10n.tr("前往开启")) {
                PermissionManager.shared.openSystemCapability(.finderExtension)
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

    // MARK: - 第 1 卡：右键菜单项（标题栏内置总开关）

    private var actionsCard: some View {
        SettingsCard {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(L10n.tr("右键菜单项"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(L10n.format("已开启 %@ / 5 项", String(settings.enabledActionCount)))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                    Spacer(minLength: 8)
                    Text(L10n.tr("启用右键菜单"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Toggle("", isOn: $settings.masterEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)

                Divider().opacity(0.6)

                VStack(spacing: 0) {
                    // 1. 新建文件
                    actionRow(
                        symbol: "doc.badge.plus",
                        color: .orange,
                        title: L10n.tr("新建文件"),
                        scene: L10n.tr("空白处 / 文件夹"),
                        isOn: $settings.newFileEnabled
                    ) {
                        Text(L10n.format("已选 %@ 种", String(settings.enabledFileTypes.count)))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }

                    rowDivider

                    // 2. 打开当前目录终端
                    actionRow(
                        symbol: "terminal.fill",
                        color: .indigo,
                        title: L10n.tr("打开当前目录终端"),
                        scene: L10n.tr("空白处 / 选中项"),
                        isOn: $settings.terminalEnabled
                    ) {
                        terminalPicker
                    }

                    rowDivider

                    // 3. 复制路径
                    actionRow(
                        symbol: "doc.on.clipboard.fill",
                        color: .blue,
                        title: L10n.tr("复制路径"),
                        scene: L10n.tr("选中项 / 空白处"),
                        isOn: $settings.copyPathEnabled
                    ) {
                        compactEnumPicker(
                            selection: $settings.copyPathFormat,
                            allCases: FinderCopyPathFormat.allCases,
                            title: { L10n.tr($0.displayName) }
                        )
                    }

                    if ocrOrTranslationEnabled {
                        rowDivider

                        // 4. OCR 识别 / 翻译图片
                        actionRow(
                            symbol: "text.viewfinder",
                            color: .teal,
                            title: L10n.tr("OCR 识别 / 翻译图片"),
                            scene: L10n.tr("选中图片"),
                            isOn: $settings.ocrEnabled
                        ) {
                            compactEnumPicker(
                                selection: $settings.ocrMode,
                                allCases: FinderOCRMode.allCases,
                                title: { L10n.tr($0.displayName) }
                            )
                        }
                    }

                    if knowledgeBaseEnabled {
                        rowDivider

                        // 5. 加入本地知识库
                        actionRow(
                            symbol: "books.vertical.fill",
                            color: .purple,
                            title: L10n.tr("加入本地知识库"),
                            scene: L10n.tr("选中文档 / 目录"),
                            isOn: $settings.knowledgeBaseEnabled
                        ) {
                            compactEnumPicker(
                                selection: knowledgeBaseIndexModeBinding,
                                allCases: KnowledgeBaseIndexMode.allCases,
                                title: \.title
                            )
                        }
                    }
                }
                .opacity(settings.masterEnabled ? 1 : 0.48)
                .disabled(!settings.masterEnabled)
            }
        }
    }

    private func actionRow<Accessory: View>(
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
        .padding(.vertical, 9.5)
    }

    private var rowDivider: some View {
        Divider()
            .opacity(0.5)
            .padding(.leading, 52)
    }

    private var terminalPicker: some View {
        Menu {
            ForEach(FinderTerminalApp.allCases) { terminal in
                Button {
                    settings.preferredTerminal = terminal
                } label: {
                    if settings.preferredTerminal == terminal {
                        Label(terminal.displayName, systemImage: "checkmark")
                    } else {
                        Text(terminal.displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(settings.preferredTerminal.displayName)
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

    private func compactEnumPicker<Value: Hashable & Identifiable>(
        selection: Binding<Value>,
        allCases: [Value],
        title: @escaping (Value) -> String
    ) -> some View {
        HStack(spacing: 2) {
            ForEach(allCases) { option in
                let active = selection.wrappedValue == option
                Button {
                    selection.wrappedValue = option
                } label: {
                    Text(title(option))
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

    // MARK: - 第 2 卡：新建文件类型（右上角集成桌面新建）

    private var fileTypesCard: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

        return SettingsCard {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Text(L10n.tr("新建文件类型"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(L10n.format("已选 %@ 项", String(settings.enabledFileTypes.count)))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                    Spacer()
                    desktopNewFileMenu
                    Button(L10n.tr("恢复默认")) {
                        settings.enabledFileTypes = FinderContextMenuSettings.defaultFileTypes
                        customError = nil
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(settings.enabledFileTypes == FinderContextMenuSettings.defaultFileTypes)
                }

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Self.builtinFileTypes, id: \.ext) { item in
                        let selected = settings.enabledFileTypes.contains(item.ext)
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
                                Text(L10n.tr(item.label))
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
                    TextField(L10n.tr("自定义后缀，如 vue / sh / env"), text: $customExtension)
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

                    Button(L10n.tr("添加")) {
                        addCustomExtension()
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(normalizedCustomExtension.isEmpty)
                }

                if let customError {
                    Text(customError)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
            }
            .padding(16)
        }
        .opacity(settings.newFileEnabled ? 1 : 0.45)
        .disabled(!settings.newFileEnabled)
    }

    private var desktopNewFileMenu: some View {
        Menu {
            ForEach(enabledDesktopKinds, id: \.self) { kind in
                Button(kind.title) {
                    DesktopFileCreation.create(kind: kind)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 11, weight: .medium))
                Text(L10n.tr("在桌面新建"))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(enabledDesktopKinds.isEmpty ? SettingsPalette.muted : SettingsPalette.ink)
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
        .disabled(enabledDesktopKinds.isEmpty)
        .help(enabledDesktopKinds.isEmpty ? L10n.tr("请先在下方启用至少一种文件类型") : L10n.tr("按已启用类型在桌面创建新文件"))
    }

    // MARK: - 第 3 区：文件暂存区 + 应用卸载残留清理

    private var bottomStagingAndCleanupRow: some View {
        HStack(alignment: .top, spacing: 14) {
            if fileStagingEnabled {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            SettingsBadgeIcon(symbol: "tray.and.arrow.down.fill", color: .orange, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(L10n.tr("文件暂存区"))
                                        .font(.system(size: 13.5, weight: .semibold))
                                    Text(L10n.format("%@ 个文件", String(stagingViewModel.stagedFiles.count)))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.primary.opacity(0.055), in: Capsule())
                                }
                                Text(L10n.tr("把文件拖到刘海即可暂存"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if !stagingViewModel.stagedFiles.isEmpty {
                                Button(L10n.tr("清空")) {
                                    let files = stagingViewModel.stagedFiles
                                    Task {
                                        for file in files {
                                            await stagingViewModel.removeFile(file)
                                        }
                                    }
                                }
                                .buttonStyle(SettingsActionStyle())
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity)
            }

            if appUninstallerEnabled {
                AppUninstallerSettingsCard()
                    .frame(maxWidth: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 后缀增删逻辑

    private var normalizedCustomExtension: String {
        customExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
    }

    private func toggleFileExtension(_ ext: String) {
        if let idx = settings.enabledFileTypes.firstIndex(of: ext) {
            settings.enabledFileTypes.remove(at: idx)
        } else {
            settings.enabledFileTypes.append(ext)
        }
        customError = nil
    }

    private func addCustomExtension() {
        let ext = normalizedCustomExtension
        guard !ext.isEmpty else { return }
        guard FinderFileKind(rawValue: ext) != nil else {
            customError = L10n.tr("后缀最多 32 个字符，仅支持字母、数字及中间的点、短横线、下划线。")
            return
        }
        if !settings.enabledFileTypes.contains(ext) {
            settings.enabledFileTypes.append(ext)
        }
        customExtension = ""
        customError = nil
    }
}
