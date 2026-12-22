import AppKit
import OneBoardCore
import SwiftUI

enum FileSettingsDestination {
    case menu, trash, tools

    static func match(_ query: String, finder: Bool, staging: Bool) -> Self? {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return nil }
        func matches(_ title: String) -> Bool { title.localizedCaseInsensitiveContains(term) }
        if finder {
            if matches(L10n.tr("废纸篓")) { return .trash }
            if matches(L10n.tr("自定义访达右键菜单")) { return .menu }
            if matches(L10n.tr("新建文件类型")) { return .tools }
        }
        if (finder || staging) && matches(L10n.tr("文件工具")) { return .tools }
        if staging && [L10n.tr("设备互传"), L10n.tr("启用局域网扫码互传"),
                       L10n.tr("扫码互传"), L10n.tr("接收位置"), L10n.tr("接收前询问")].contains(where: matches) {
            return .tools
        }
        return nil
    }
}

/// 「文件与访达」设置页：整合访达右键菜单、新建文件类型（含桌面新建）、文件暂存区与设备互传。
struct FileSettingsView: View {
    var search = ""
    @ObservedObject private var menuRuntime = FinderMenuRuntime.shared
    @State private var tools = false
    @State private var trash = false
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

    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    @ObservedObject private var systemCapabilities = SystemCapabilityViewModel.shared
    @State private var settings = FinderContextMenuSettings.load()
    @State private var customExtension = ""
    @State private var customError: String?

    private var finderEnabled: Bool { pluginRegistry.isActive(OneBoardPluginID.finderEnhancements) }
    private var fileStagingEnabled: Bool { pluginRegistry.isActive(OneBoardPluginID.fileStaging) }
    private var customEnabledExtensions: [String] {
        let builtin = Set(Self.builtinFileTypes.map(\.ext))
        return settings.enabledFileTypes.filter { !builtin.contains($0) }
    }

    private var enabledDesktopKinds: [FinderFileKind] {
        settings.enabledFileTypes.compactMap(FinderFileKind.init(rawValue:))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if finderEnabled {
                    SettingsSegmentedPicker(selection: $tools, options: [
                        SettingsPickerOption(false, L10n.tr("右键菜单")),
                        SettingsPickerOption(true, L10n.tr("文件工具"))
                    ])
                    if !tools && !systemCapabilities.finderExtensionEnabled && !FinderMenuPolicy.load().enabled {
                        extensionNoticeBanner
                    }
                    Group {
                        if menuRuntime.external {
                            PluginSlotHostView(pluginID: OneBoardPluginID.finderEnhancements,
                                               slot: trash ? "finder.menu.trash" : "finder.menu")
                        } else {
                            FinderMenuSettings(settings: $settings, trash: $trash)
                        }
                    }
                        .frame(height: tools ? 0 : nil).clipped().opacity(tools ? 0 : 1)
                        .allowsHitTesting(!tools).accessibilityHidden(tools)
                }
                if tools || !finderEnabled {
                    if finderEnabled {
                        fileTypesCard.opacity(settings.masterEnabled ? 1 : 0.48).disabled(!settings.masterEnabled)
                    }
                    if fileStagingEnabled { bottomStagingAndCleanupRow }
                }
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
        .onChange(of: search, initial: true) { _, value in
            guard !value.isEmpty else { return }
            let destination = FileSettingsDestination.match(value, finder: finderEnabled, staging: fileStagingEnabled)
            tools = destination == .tools
            trash = destination == .trash
        }
        .onAppear {
            settings = FinderContextMenuSettings.load()
            systemCapabilities.refresh()
        }
        .onChange(of: settings) { _, updated in
            if updated != FinderContextMenuSettings.load() {
                updated.save()
                NotificationCenter.default.post(name: FinderMenuSettings.changed, object: nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: FinderMenuSettings.changed)) { _ in
            settings = .load()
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
        VStack(spacing: 16) {
            if fileStagingEnabled {
                PluginSlotHostView(pluginID: OneBoardPluginID.fileStaging, slot: "settings.files.staging")
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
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
