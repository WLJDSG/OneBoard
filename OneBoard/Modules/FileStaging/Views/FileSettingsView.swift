import SwiftUI

/// 文件暂存入口与 Finder 文件类型配置。
struct FileSettingsView: View {
    private static let defaultEnabledTypes = ["txt", "docx", "xlsx"]

    @ObservedObject private var stagingViewModel = FileStagingViewModel.shared
    @State private var enabledTypes = FileSettingsView.defaultEnabledTypes
    @State private var customExtension = ""
    @State private var customColorName = "blue"
    @State private var error: String?
    @State private var desktopMenuHovered = false
    @FocusState private var isCustomExtensionFocused: Bool

    private let quickCustomExtensions = ["vue", "log", "env", "sh", "toml", "conf"]

    private var enabledKinds: [FinderFileKind] {
        enabledTypes.compactMap(FinderFileKind.init(rawValue:))
    }

    private var builtinSet: Set<String> {
        Set(FinderFileKind.allCases.map(\.rawValue))
    }

    private let groups: [(title: String, extensions: [String])] = [
        ("文档与表格", ["docx", "xlsx", "txt", "md", "rtf"]),
        ("数据与配置", ["json", "yaml", "csv", "xml", "sql"]),
        ("网页与代码", ["html", "js", "ts", "py", "swift"])
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                topQuickCards
                finderTypesCard
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            enabledTypes = UserDefaults(suiteName: Constants.appGroupIdentifier)?.stringArray(forKey: Constants.UserDefaultsKeys.enabledFileTypes) ?? Self.defaultEnabledTypes
        }
        .task {
            await stagingViewModel.reloadFiles()
        }
        .onChange(of: enabledTypes) { _, value in
            UserDefaults(suiteName: Constants.appGroupIdentifier)?.set(value, forKey: Constants.UserDefaultsKeys.enabledFileTypes)
        }
    }

    private var topQuickCards: some View {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 10) {
                        SettingsBadgeIcon(symbol: "tray.and.arrow.down.fill", color: .orange, size: 32)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(L10n.tr("文件暂存区"))
                                    .font(.system(size: 14, weight: .semibold))
                                Text(L10n.format("%@ 个文件", String(stagingViewModel.stagedFiles.count)))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.05), in: Capsule())
                            }
                            Text(L10n.tr("拖文件到刘海或悬停刘海快速暂存"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 8) {
                        Button(L10n.tr("打开暂存区")) {
                            stagingViewModel.showFloatingShelf()
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))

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
                        Spacer(minLength: 0)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            SettingsCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 10) {
                        SettingsBadgeIcon(symbol: "doc.badge.plus", color: .blue, size: 32)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.tr("桌面新建文件"))
                                .font(.system(size: 14, weight: .semibold))
                            Text(L10n.tr("支持本地与 iCloud 桌面直接创建"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 8) {
                        Menu {
                            ForEach(enabledKinds, id: \.self) { kind in
                                Button(kind.title) { DesktopFileCreation.create(kind: kind) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(L10n.tr("在桌面新建文件"))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12)
                            .frame(minHeight: InterfaceMetrics.controlHeight)
                            .foregroundStyle(enabledKinds.isEmpty ? SettingsPalette.muted : SettingsPalette.ink)
                            .background(
                                desktopMenuHovered && !enabledKinds.isEmpty ? SettingsPalette.hover : SettingsPalette.surface,
                                in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                                    .strokeBorder(
                                        desktopMenuHovered && !enabledKinds.isEmpty ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border,
                                        lineWidth: 1
                                    )
                            )
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .disabled(enabledKinds.isEmpty)
                        .onHover { desktopMenuHovered = $0 }
                        .help(enabledKinds.isEmpty ? L10n.tr("请先在下方启用至少一种文件类型") : L10n.tr("按已启用类型在桌面创建新文件"))

                        Spacer(minLength: 0)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private var finderTypesCard: some View {
        let gridColumns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return SettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text(L10n.tr("Finder 右键新建文件类型"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(L10n.format("已启用 %@ 项", String(enabledKinds.count)))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                    Spacer()
                    Button(L10n.tr("恢复默认")) {
                        enabledTypes = Self.defaultEnabledTypes
                        error = nil
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(enabledTypes == Self.defaultEnabledTypes)
                }

                enabledPreviewStrip

                VStack(alignment: .leading, spacing: 12) {
                    ForEach(groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(L10n.tr(group.title))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: gridColumns, spacing: 8) {
                                ForEach(group.extensions, id: \.self) { ext in
                                    if let kind = FinderFileKind(rawValue: ext) {
                                        FinderFileTypeTile(
                                            kind: kind,
                                            displayName: shortName(for: kind),
                                            badgeColor: badgeColor(for: ext),
                                            selected: enabledTypes.contains(kind.rawValue)
                                        ) {
                                            toggle(kind.rawValue)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Divider().opacity(0.45)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(".")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                        TextField(L10n.tr("输入自定义后缀，如 vue、log、conf（回车添加）"), text: $customExtension)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .focused($isCustomExtensionFocused)
                            .onSubmit { addExtension() }

                        HStack(spacing: 4) {
                            ForEach(["blue", "green", "cyan", "orange", "pink", "purple"], id: \.self) { colorName in
                                let dotColor: Color = {
                                    switch colorName {
                                    case "blue": return .blue
                                    case "green": return .green
                                    case "cyan": return .cyan
                                    case "orange": return .orange
                                    case "pink": return .pink
                                    default: return .purple
                                    }
                                }()
                                Button {
                                    customColorName = colorName
                                } label: {
                                    Circle()
                                        .fill(dotColor)
                                        .frame(width: 12, height: 12)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.primary.opacity(customColorName == colorName ? 0.85 : 0), lineWidth: 1.5)
                                                .padding(-2)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        let canAdd = !customExtension.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        Button(action: addExtension) {
                            Text(L10n.tr("添加"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(SettingsPalette.onAccent)
                                .padding(.horizontal, 12)
                                .frame(height: 26)
                                .background(SettingsPalette.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .opacity(canAdd ? 1 : 0.4)
                        }
                        .buttonStyle(.plain)
                        .disabled(!canAdd)
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 5)
                    .frame(height: 36)
                    .background(SettingsPalette.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                            .strokeBorder(isCustomExtensionFocused ? SettingsPalette.accent.opacity(0.55) : SettingsPalette.border, lineWidth: 1)
                    )

                    FlowChipLayout(spacing: 6) {
                        Text(L10n.tr("常用推荐："))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 3)

                        ForEach(quickCustomExtensions, id: \.self) { ext in
                            let added = enabledTypes.contains(ext)
                            Button {
                                toggle(ext)
                                error = nil
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: added ? "checkmark" : "plus")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text(".\(ext)")
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                }
                                .foregroundStyle(added ? SettingsPalette.accent : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    added ? SettingsPalette.accent.opacity(0.1) : .clear,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(added ? SettingsPalette.accent.opacity(0.4) : SettingsPalette.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(OneBoardColors.warning)
                    }
                }
            }
            .padding(18)
        }
    }

    private var enabledPreviewStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("已启用（右键菜单显示顺序，点击 × 移除）"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            if enabledKinds.isEmpty {
                Text(L10n.tr("暂未启用任何类型，请在下方点击卡片或添加自定义后缀"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 2)
            } else {
                FlowChipLayout(spacing: 6) {
                    ForEach(enabledKinds, id: \.self) { kind in
                        let isCustom = !builtinSet.contains(kind.rawValue)
                        Button {
                            enabledTypes.removeAll { $0 == kind.rawValue }
                        } label: {
                            HStack(spacing: 5) {
                                Text(kind.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                if isCustom {
                                    Text(L10n.tr("自定义"))
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(SettingsPalette.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(SettingsPalette.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help(L10n.format("移除 %@", kind.title))
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.accent.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func toggle(_ rawValue: String) {
        if enabledTypes.contains(rawValue) {
            enabledTypes.removeAll { $0 == rawValue }
        } else {
            enabledTypes.append(rawValue)
        }
    }

    private func shortName(for kind: FinderFileKind) -> String {
        let names = [
            "txt": "文本文档",
            "md": "Markdown",
            "rtf": "富文本",
            "xml": "XML",
            "json": "JSON",
            "csv": "CSV 表格",
            "html": "HTML",
            "docx": "Word 文档",
            "xlsx": "Excel 表格"
        ]
        return names[kind.rawValue] ?? kind.rawValue.uppercased()
    }

    private func badgeColor(for ext: String) -> Color {
        FileExtensionBadgeIcon.color(for: ext)
    }

    private func addExtension() {
        var raw = customExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix(".") { raw.removeFirst() }
        guard let kind = FinderFileKind(rawValue: raw) else {
            error = L10n.tr("后缀最多 32 个字符，仅支持字母、数字及中间的点、短横线、下划线。")
            return
        }
        let defaults = UserDefaults(suiteName: Constants.appGroupIdentifier)
        var colors = (defaults?.dictionary(forKey: "finder_custom_file_colors") as? [String: String]) ?? [:]
        colors[kind.rawValue.lowercased()] = customColorName
        defaults?.set(colors, forKey: "finder_custom_file_colors")
        if !enabledTypes.contains(kind.rawValue) { enabledTypes.append(kind.rawValue) }
        customExtension = ""
        error = nil
    }
}

private struct FinderFileTypeTile: View {
    let kind: FinderFileKind
    let displayName: String
    let badgeColor: Color
    let selected: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(".\(kind.rawValue)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(badgeColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                Text(displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(selected ? SettingsPalette.accent : Color.secondary.opacity(0.35))
            }
            .padding(.horizontal, 10)
            .frame(height: 42)
            .background(
                selected ? SettingsPalette.accent.opacity(0.08) : SettingsPalette.surface,
                in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                    .strokeBorder(
                        selected
                            ? SettingsPalette.accent.opacity(0.45)
                            : (hovered ? SettingsPalette.accent.opacity(0.28) : SettingsPalette.border),
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}

private struct FlowChipLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : currentX, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
