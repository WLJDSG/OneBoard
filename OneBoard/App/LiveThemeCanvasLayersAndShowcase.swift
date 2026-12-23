import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

/// 右侧检查器「图层」面板：管理自由装饰贴纸图层、复用样式类、组件类/页面覆写、局部覆写清单与画布元素树。
struct LiveThemeCanvasLayersPane: View {
    @Binding var draft: OneBoardThemeDefinition
    @Binding var selectedStickerID: String?
    let liveCanvasTargets: [LiveCanvasTargetFrame]
    let selectedElementID: String?
    let onAddStickerKind: (OneBoardCanvasSticker.Kind) -> Void
    let onSelectOverrideElement: (String) -> Void
    let onSelectRoleOverride: (String) -> Void
    let onSelectPageRoleOverride: (String, String) -> Void
    let onEditStyleClass: (String) -> Void
    let onSelectTarget: (LiveCanvasTargetFrame) -> Void
    let onConvertLegacyMascot: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                stickersSection
                styleClassesSection
                roleAndPageOverridesSection
                overridesSection
                canvasTreeSection
            }
            .padding(12)
        }
        .hideAppKitScrollIndicators()
    }

    private var stickersSection: some View {
        InspectorCollapsibleSection(L10n.tr("自由装饰图层"), defaultExpanded: true) {
            HStack(spacing: 5) {
                addStickerChip(title: L10n.tr("图片"), icon: "photo", kind: .image)
                addStickerChip(title: "Emoji", icon: "face.smiling", kind: .emoji)
                addStickerChip(title: L10n.tr("符号"), icon: "sparkles", kind: .sfSymbol)
                addStickerChip(title: L10n.tr("文字"), icon: "textformat", kind: .text)
            }

            if draft.background.mascotRelativePath != nil && draft.stickers.isEmpty {
                HStack(spacing: 8) {
                    Text(L10n.tr("检测到旧版角落挂件"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.tr("转为自由图层"), action: onConvertLegacyMascot)
                        .controlSize(.mini)
                }
                .padding(7)
                .background(SettingsPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            if draft.stickers.isEmpty {
                Text(L10n.tr("暂无自由贴纸图层，点击上方按钮添加后可直接在画布拖拽定位、缩放与旋转。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(Array(draft.stickers.enumerated()), id: \.element.id) { index, sticker in
                        let isSelected = selectedStickerID == sticker.id
                        HStack(spacing: 6) {
                            Image(systemName: stickerIcon(sticker.kind))
                                .font(.system(size: 11))
                                .foregroundStyle(isSelected ? SettingsPalette.accent : .secondary)
                                .frame(width: 16)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(sticker.name)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                                Text(sticker.layer == .aboveContent ? L10n.tr("前景透传") : L10n.tr("底层背景"))
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()

                            Button {
                                guard index > 0 else { return }
                                draft.stickers.swapAt(index, index - 1)
                            } label: {
                                Image(systemName: "arrow.up").font(.system(size: 9.5))
                            }
                            .buttonStyle(.plain)
                            .disabled(index == 0)
                            .opacity(index == 0 ? 0.3 : 0.8)

                            Button {
                                guard index < draft.stickers.count - 1 else { return }
                                draft.stickers.swapAt(index, index + 1)
                            } label: {
                                Image(systemName: "arrow.down").font(.system(size: 9.5))
                            }
                            .buttonStyle(.plain)
                            .disabled(index >= draft.stickers.count - 1)
                            .opacity(index >= draft.stickers.count - 1 ? 0.3 : 0.8)

                            Button {
                                draft.stickers[index].isVisible.toggle()
                            } label: {
                                Image(systemName: sticker.isVisible ? "eye" : "eye.slash")
                                    .font(.system(size: 10))
                                    .foregroundStyle(sticker.isVisible ? .secondary : .tertiary)
                            }
                            .buttonStyle(.plain)

                            Button {
                                draft.stickers[index].isLocked.toggle()
                            } label: {
                                Image(systemName: sticker.isLocked ? "lock.fill" : "lock.open")
                                    .font(.system(size: 10))
                                    .foregroundStyle(sticker.isLocked ? Color.orange : .secondary)
                            }
                            .buttonStyle(.plain)

                            Button {
                                let removedID = sticker.id
                                draft.stickers.remove(at: index)
                                if selectedStickerID == removedID {
                                    selectedStickerID = nil
                                }
                            } label: {
                                Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(.red.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            isSelected ? SettingsPalette.accent.opacity(0.14) : SettingsPalette.hover.opacity(0.45),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedStickerID = sticker.id
                        }
                    }
                }
            }
        }
    }

    private var styleClassesSection: some View {
        let sorted = draft.styleClasses.values.sorted(by: { $0.name < $1.name })
        return InspectorCollapsibleSection(L10n.format("复用样式类 (%@)", String(sorted.count)), defaultExpanded: !sorted.isEmpty) {
            if sorted.isEmpty {
                Text(L10n.tr("暂无命名样式类。在属性面板将调好的样式「存为样式类」，即可跨页一键复用。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(sorted) { sc in
                        let boundCount = draft.elementClassBindings.values.filter { $0 == sc.id }.count
                        HStack(spacing: 6) {
                            Image(systemName: "tag.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.purple)
                            Text(sc.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Spacer()
                            Text(L10n.format("%@ 处绑定", String(boundCount)))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                            Button {
                                draft.styleClasses.removeValue(forKey: sc.id)
                                draft.elementClassBindings = draft.elementClassBindings.filter { $0.value != sc.id }
                            } label: {
                                Image(systemName: "trash").font(.system(size: 9.5)).foregroundStyle(.red.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onEditStyleClass(sc.id)
                        }
                    }
                }
            }
        }
    }

    private var roleAndPageOverridesSection: some View {
        let roles = draft.roleOverrides.filter { !$0.value.isEmpty }.sorted(by: { $0.key < $1.key })
        var pageItems: [(pageID: String, role: String, ov: OneBoardElementStyleOverride)] = []
        for pageID in draft.pageOverrides.keys.sorted() {
            if let map = draft.pageOverrides[pageID] {
                for role in map.keys.sorted() {
                    if let ov = map[role], !ov.isEmpty {
                        pageItems.append((pageID, role, ov))
                    }
                }
            }
        }
        let totalCount = roles.count + pageItems.count
        return InspectorCollapsibleSection(L10n.format("组件类与页面覆写 (%@)", String(totalCount)), defaultExpanded: totalCount > 0) {
            if totalCount == 0 {
                Text(L10n.tr("暂无同类组件或页面级覆写。在画布切换作用域至「同类组件」或「仅当前页」即可批量调整。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(roles, id: \.key) { role, ov in
                        HStack(spacing: 6) {
                            Circle().fill(Color.teal).frame(width: 6, height: 6)
                            Text(LiveCanvasElementKind(rawValue: role)?.localizedTitle ?? role)
                                .font(.system(size: 11, weight: .medium))
                            Text(L10n.tr("全局同类"))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.teal)
                            Spacer()
                            Text(L10n.format("%@ 项", String(ov.propertyCount)))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                            Button {
                                draft.roleOverrides.removeValue(forKey: role)
                            } label: {
                                Image(systemName: "arrow.counterclockwise").font(.system(size: 9.5)).foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture { onSelectRoleOverride(role) }
                    }
                    ForEach(Array(pageItems.enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 6) {
                            Circle().fill(Color.orange).frame(width: 6, height: 6)
                            Text("\(item.pageID) · \(LiveCanvasElementKind(rawValue: item.role)?.localizedTitle ?? item.role)")
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                            Spacer()
                            Text(L10n.format("%@ 项", String(item.ov.propertyCount)))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                            Button {
                                draft.pageOverrides[item.pageID]?.removeValue(forKey: item.role)
                                if draft.pageOverrides[item.pageID]?.isEmpty == true {
                                    draft.pageOverrides.removeValue(forKey: item.pageID)
                                }
                            } label: {
                                Image(systemName: "arrow.counterclockwise").font(.system(size: 9.5)).foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture { onSelectPageRoleOverride(item.pageID, item.role) }
                    }
                }
            }
        }
    }

    private var overridesSection: some View {
        let nonEmpty = draft.elementOverrides.filter { !$0.value.isEmpty }.sorted(by: { $0.key < $1.key })
        return InspectorCollapsibleSection(L10n.format("局部覆写 (%@)", String(nonEmpty.count)), defaultExpanded: true) {
            if nonEmpty.isEmpty {
                Text(L10n.tr("暂无单元素覆写。在画布点选任意元素并切换至「仅此元素」即可单独定制。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Spacer()
                    Button(L10n.tr("全部还原继承")) {
                        draft.elementOverrides.removeAll()
                    }
                    .controlSize(.mini)
                }

                VStack(spacing: 4) {
                    ForEach(nonEmpty, id: \.key) { elementID, ov in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.indigo)
                                .frame(width: 6, height: 6)
                            Text(elementID)
                                .font(.system(size: 10.5, design: .monospaced))
                                .lineLimit(1)
                            Spacer()
                            Text(L10n.format("%@ 项", String(ov.propertyCount)))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                            Button {
                                draft.elementOverrides.removeValue(forKey: elementID)
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            selectedElementID == elementID ? Color.indigo.opacity(0.14) : SettingsPalette.hover.opacity(0.45),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedStickerID = nil
                            onSelectOverrideElement(elementID)
                        }
                    }
                }
            }
        }
    }

    private var canvasTreeSection: some View {
        let grouped = Dictionary(grouping: liveCanvasTargets.filter { $0.kind != .sticker }) { $0.kind }
        let orderedKinds: [LiveCanvasElementKind] = [
            .windowBackground, .pluginSlot, .sidebarContainer, .brandHeader, .sidebarGroupHeader, .sidebarSearch, .sidebarItem,
            .pageHeaderBar, .pageHeader, .sectionHeader, .settingsCard, .subCard, .themeSwatchCard, .swatchPreview, .cardRow, .divider, .sectionFooter,
            .cardTitle, .cardSubtitle, .bodyText, .primaryButton, .secondaryButton, .button, .iconButton, .dropdown, .segmented, .toggle, .input, .statusBadge, .icon,
        ]
        return InspectorCollapsibleSection(L10n.tr("画布元素树"), defaultExpanded: false) {
            if grouped.isEmpty {
                Text(L10n.tr("切换到「选择」模式后，此处会列出当前页面全部可点选节点。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(orderedKinds, id: \.self) { kind in
                        if let items = grouped[kind], !items.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(kind.localizedTitle) (\(items.count))")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                ForEach(items, id: \.id) { target in
                                    let isSelected = selectedElementID == target.id
                                    Button {
                                        selectedStickerID = nil
                                        onSelectTarget(target)
                                    } label: {
                                        HStack(spacing: 6) {
                                            Text(target.label)
                                                .font(.system(size: 11))
                                                .lineLimit(1)
                                            Spacer()
                                            Text("\(Int(target.rect.width.rounded()))×\(Int(target.rect.height.rounded()))")
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundStyle(.tertiary)
                                        }
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3.5)
                                        .background(
                                            isSelected ? SettingsPalette.accent.opacity(0.14) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func addStickerChip(title: String, icon: String, kind: OneBoardCanvasSticker.Kind) -> some View {
        Button {
            onAddStickerKind(kind)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(SettingsPalette.hover.opacity(0.65), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func stickerIcon(_ kind: OneBoardCanvasSticker.Kind) -> String {
        switch kind {
        case .image: return "photo"
        case .emoji: return "face.smiling"
        case .sfSymbol: return "sparkles"
        case .text: return "textformat"
        }
    }
}

/// 一屏集中展示全部可精调控件、排版层级、图标矩阵与语义状态色的「组件样本墙」。
struct LiveThemeCanvasShowcaseView: View {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var sampleSegment = 0
    @State private var sampleDropdown = "standard"
    @State private var sampleToggleA = true
    @State private var sampleToggleB = false
    @State private var sampleInput = "OneBoard 主题样本"

    var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle

        SettingsForm(pageID: "showcase") {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("页眉标题示例 · 视觉层次预览"))
                        .font(OneBoardFontResolver.font(size: 20 * style.fontScale * style.pageTitleScale, weight: style.headingWeightBold ? .bold : .semibold, style: style))
                        .foregroundStyle(SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                        .liveCanvasTarget(id: "showcase:pageHeader", kind: .pageHeader, label: L10n.tr("页眉标题"))
                    Text(L10n.tr("这是正文排版样本，用于实时检验自定义字体、字重、字间距与行高在浅色和深色外观下的阅读舒适度。"))
                        .font(OneBoardFontResolver.font(size: 13 * style.fontScale, weight: style.bodyFontWeight.swiftUIWeight, style: style))
                        .tracking(CGFloat(style.letterSpacing))
                        .lineSpacing(CGFloat(style.lineSpacing))
                        .foregroundStyle(SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                    Text(L10n.tr("辅助说明文字示例 · 次要对比度与缩放"))
                        .font(OneBoardFontResolver.font(size: 11 * style.fontScale * style.captionScale, weight: style.bodyFontWeight.swiftUIWeight, style: style))
                        .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                        .liveCanvasTarget(id: "showcase:caption", kind: .sectionFooter, label: L10n.tr("辅助说明"))
                }
                HStack(spacing: 8) {
                    statusPill(L10n.tr("成功状态"), color: SettingsPalette.success, id: "status:success")
                    statusPill(L10n.tr("警告提示"), color: SettingsPalette.warning, id: "status:warning")
                    statusPill(L10n.tr("危险操作"), color: SettingsPalette.destructive, id: "status:destructive")
                    Spacer()
                }
            } header: {
                Text(L10n.tr("排版层级与语义状态色"))
            } footer: {
                Text(L10n.tr("点击上方任意文本或状态徽章即可跳转到对应检查器属性。"))
            }

            Section {
                HStack(spacing: 10) {
                    Button(L10n.tr("主要操作")) {}
                        .buttonStyle(SettingsActionStyle(prominent: true, elementID: "showcase:primaryButton"))
                    Button(L10n.tr("次要操作")) {}
                        .buttonStyle(SettingsActionStyle(prominent: false, elementID: "showcase:secondaryButton"))
                    Spacer()
                }
                LabeledContent(L10n.tr("分段选择器")) {
                    SettingsSegmentedPicker(
                        selection: $sampleSegment,
                        options: [
                            SettingsPickerOption(0, L10n.tr("选项一")),
                            SettingsPickerOption(1, L10n.tr("选项二")),
                            SettingsPickerOption(2, L10n.tr("选项三")),
                        ],
                        compact: true
                    )
                }
                LabeledContent(L10n.tr("下拉选择框")) {
                    SettingsDropdownPicker(
                        selection: $sampleDropdown,
                        options: [
                            SettingsPickerOption("standard", L10n.tr("标准模式")),
                            SettingsPickerOption("compact", L10n.tr("紧凑模式")),
                            SettingsPickerOption("pro", L10n.tr("专业模式")),
                        ],
                        width: 150,
                        compact: true
                    )
                }
                LabeledContent(L10n.tr("文本输入框")) {
                    TextField(L10n.tr("输入示例内容…"), text: $sampleInput)
                        .textFieldStyle(.plain)
                        .font(OneBoardFontResolver.font(size: 12 * style.fontScale, style: style))
                        .padding(.horizontal, 10)
                        .frame(width: 190, height: CGFloat(style.inputHeight))
                        .background(
                            SettingsPalette.resolvedInputBackground(colorScheme: colorScheme),
                            in: RoundedRectangle(cornerRadius: CGFloat(style.inputCornerRadius ?? Double(InterfaceMetrics.controlRadius)), style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: CGFloat(style.inputCornerRadius ?? Double(InterfaceMetrics.controlRadius)), style: .continuous)
                                .strokeBorder(SettingsPalette.resolvedInputBorder(colorScheme: colorScheme), lineWidth: 1)
                        )
                        .liveCanvasTarget(id: "showcase:input", kind: .input, label: L10n.tr("输入框"))
                }
                Toggle(L10n.tr("开启开关示例"), isOn: $sampleToggleA)
                Toggle(L10n.tr("关闭开关示例"), isOn: $sampleToggleB)
            } header: {
                Text(L10n.tr("按钮与交互控件"))
            }

            Section {
                HStack(spacing: 12) {
                    SettingsCard(elementID: "showcase:subCard", canvasLabel: L10n.tr("内嵌子卡片"), kind: .subCard) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(SettingsPalette.accent.opacity(0.22))
                                    .frame(width: 28, height: 22)
                                    .liveCanvasTarget(id: "showcase:swatchPreview", kind: .swatchPreview, label: L10n.tr("色块预览"))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(L10n.tr("主题预设子卡"))
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .liveCanvasTarget(id: "showcase:cardTitle", kind: .cardTitle, label: L10n.tr("卡片标题"))
                                    Text(L10n.tr("嵌套子卡与说明文字对照"))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .liveCanvasTarget(id: "showcase:cardSubtitle", kind: .cardSubtitle, label: L10n.tr("说明文字"))
                                }
                                Spacer()
                                FeaturePanelIconButton(icon: "square.and.arrow.up", title: L10n.tr("导出")) {}
                            }
                        }
                        .padding(10)
                    }
                    SettingsCard(elementID: "showcase:themeSwatch", canvasLabel: L10n.tr("主题预设卡片"), kind: .themeSwatchCard) {
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(LinearGradient(colors: [SettingsPalette.accent.opacity(0.35), SettingsPalette.accent.opacity(0.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(height: 22)
                                .liveCanvasTarget(id: "showcase:swatchPreview2", kind: .swatchPreview, label: L10n.tr("色块预览"))
                            Text(L10n.tr("预设卡片样本"))
                                .font(.system(size: 12, weight: .semibold))
                                .liveCanvasTarget(id: "showcase:swatchTitle", kind: .cardTitle, label: L10n.tr("卡片标题"))
                        }
                        .padding(10)
                    }
                }
            } header: {
                Text(L10n.tr("嵌套卡片与预设子卡对照"))
            }

            Section {
                VStack(spacing: 0) {
                    FeaturePanelHeader(title: L10n.tr("浮窗工具面板"), subtitle: L10n.tr("统一预览工具面板页眉、图标按钮与空状态"), icon: "sparkles") {
                        OneBoardPinButton(isPinned: false) {}
                        OneBoardCloseButton {}
                    }
                    Divider().opacity(0.45)
                    FeatureEmptyState(title: L10n.tr("空状态标题示例"), subtitle: L10n.tr("用于检验浮窗与列表空态的字体对比度"), icon: "tray")
                }
            } header: {
                Text(L10n.tr("工具浮窗外壳对照"))
            }

            Section {
                HStack(spacing: 14) {
                    OneBoardCustomIconView(targetID: "showcase:icon1", defaultSymbol: "paintbrush.fill", defaultColor: .blue, size: 32)
                    OneBoardCustomIconView(targetID: "showcase:icon2", defaultSymbol: "sparkles", defaultColor: .purple, size: 32)
                    OneBoardCustomIconView(targetID: "showcase:icon3", defaultSymbol: "bolt.fill", defaultColor: .orange, size: 32)
                    OneBoardCustomIconView(targetID: "showcase:icon4", defaultSymbol: "leaf.fill", defaultColor: .green, size: 32)
                    OneBoardCustomIconView(targetID: "showcase:icon5", defaultSymbol: "flame.fill", defaultColor: .red, size: 32)
                    OneBoardCustomIconView(targetID: "showcase:icon6", defaultSymbol: "moon.stars.fill", defaultColor: .indigo, size: 32)
                    Spacer()
                }
            } header: {
                Text(L10n.tr("图标形状与阴影矩阵"))
            }
        }
    }

    private func statusPill(_ title: String, color: Color, id: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.32), lineWidth: 1))
        .liveCanvasTarget(id: id, kind: .statusBadge, label: title)
    }
}
