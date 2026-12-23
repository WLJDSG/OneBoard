import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

/// 右侧检查器「图层」面板：管理自由装饰贴纸图层、局部覆写清单与当前画布元素树。
struct LiveThemeCanvasLayersPane: View {
    @Binding var draft: OneBoardThemeDefinition
    @Binding var selectedStickerID: String?
    let liveCanvasTargets: [LiveCanvasTargetFrame]
    let selectedElementID: String?
    let onAddStickerKind: (OneBoardCanvasSticker.Kind) -> Void
    let onSelectOverrideElement: (String) -> Void
    let onSelectTarget: (LiveCanvasTargetFrame) -> Void
    let onConvertLegacyMascot: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                stickersSection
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
            .windowBackground, .sidebarContainer, .brandHeader, .sidebarGroupHeader, .sidebarSearch, .sidebarItem,
            .pageHeaderBar, .pageHeader, .sectionHeader, .settingsCard, .themeSwatchCard, .cardRow, .divider, .sectionFooter,
            .bodyText, .button, .dropdown, .segmented, .toggle, .input, .statusBadge, .icon,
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
                                ForEach(items.prefix(10), id: \.id) { target in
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
