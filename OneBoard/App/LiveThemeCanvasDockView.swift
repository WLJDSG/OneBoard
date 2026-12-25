import AppKit
import OneBoardCore
import OneBoardDesignSystem
import SwiftUI
import UniformTypeIdentifiers

enum LiveCanvasDockTab: String, CaseIterable, Identifiable {
    case properties = "属性"
    case layers = "图层"
    case css = "CSS 代码"
    var id: String { rawValue }
}

enum LiveCanvasNode: String, CaseIterable, Identifiable {
    case background = "background"
    case sidebar = "sidebar"
    case card = "card"
    case controls = "controls"
    case typography = "typography"
    case icon = "icon"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .background: return L10n.tr("背景")
        case .sidebar: return L10n.tr("侧栏")
        case .card: return L10n.tr("卡片")
        case .controls: return L10n.tr("控件")
        case .typography: return L10n.tr("字体")
        case .icon: return L10n.tr("图标")
        }
    }

    var symbol: String {
        switch self {
        case .background: return "macwindow"
        case .sidebar: return "sidebar.left"
        case .card: return "rectangle.on.rectangle"
        case .controls: return "slider.horizontal.3"
        case .typography: return "textformat"
        case .icon: return "app.badge"
        }
    }

    var scopeHint: String {
        switch self {
        case .background: return L10n.tr("配置纯色、2–4 色渐变、浅深壁纸、背景纹理与全局语义状态色。")
        case .sidebar: return L10n.tr("调整侧栏位置、尺寸、悬浮边距、圆角、导航项样式与品牌标题。")
        case .card: return L10n.tr("像素级控制卡片圆角、边框、渐变、内高光、顶部彩条、角标、阴影与留白。")
        case .controls: return L10n.tr("独立精调按钮、次按钮、下拉框、分段器、输入框与开关的配色与尺寸。")
        case .typography: return L10n.tr("支持本机自定义字体、字重、字间距、行高、四级排版缩放与主副文字色。")
        case .icon: return L10n.tr("统一设置图标形态、圆角比例、阴影与配色，或逐项替换为自定义图标。")
        }
    }
}

/// 停靠在真实画布右侧的可调宽三栏检查器（属性 / 图层 / CSS 代码）。
struct LiveThemeCanvasDockView: View {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @ObservedObject var history: LiveCanvasHistoryStack
    let allPageDescriptors: [SettingsPageDescriptor]
    let liveCanvasTargets: [LiveCanvasTargetFrame]
    let activePageID: String
    let activePageTitle: String
    @Binding var selectedNode: LiveCanvasNode
    @Binding var selectedTarget: LiveCanvasTargetFrame?
    @Binding var selectedTargetIDs: Set<String>
    @Binding var selectedStickerID: String?
    @Binding var editScope: LiveCanvasEditScope
    @Binding var copiedStyleOverride: OneBoardElementStyleOverride?
    @Binding var editingStyleClassID: String?
    let onAddStickerKind: (OneBoardCanvasSticker.Kind) -> Void
    let onSelectAllSameKind: () -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onClose: () -> Void

    @State private var dockTab: LiveCanvasDockTab = .properties
    @State private var quickMode = false
    @State private var dockWidth: CGFloat = 368
    @State private var dragStartDockWidth: CGFloat?
    @State private var draft: OneBoardThemeDefinition = OneBoardThemePresets.defaultNeutral
    @State private var lastRecordedDraft: OneBoardThemeDefinition = OneBoardThemePresets.defaultNeutral
    @State private var editingDarkPalette = false
    @State private var cssText: String = ""
    @State private var diagnostics: [OneBoardCSSDiagnostic] = []
    @State private var suppressCSSSync = false
    @State private var suppressHistoryRecord = false
    @State private var cssDebounceTask: Task<Void, Never>?
    @State private var activeIconTarget: IconTargetItem?
    @State private var showFontPicker = false
    @State private var statusBanner: String?
    @State private var statusIsError = false
    @State private var focusSectionID: String?
    @State private var newStyleClassName: String = ""
    @State private var showNewStyleClassField = false
    @Environment(\.colorScheme) private var colorScheme

    private struct IconTargetItem: Identifiable, Hashable {
        let id: String
        let title: String
        let defaultSymbol: String
        let defaultColor: Color
    }

    var body: some View {
        HStack(spacing: 0) {
            // 左缘拖拽调宽分隔条
            ZStack {
                SettingsPalette.resolved(\.border, colorScheme: colorScheme, fallback: .separatorColor)
                    .frame(width: 1)
                Color.clear.frame(width: 7)
            }
            .contentShape(Rectangle())
            .modifier(CursorHoverModifier(cursor: .resizeLeftRight))
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if dragStartDockWidth == nil { dragStartDockWidth = dockWidth }
                        let base = dragStartDockWidth ?? dockWidth
                        dockWidth = min(460, max(320, base - value.translation.width))
                    }
                    .onEnded { _ in
                        dragStartDockWidth = nil
                    }
            )

            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.45)

                SettingsSegmentedPicker(
                    selection: $quickMode,
                    options: [
                        SettingsPickerOption(true, L10n.tr("快速换肤")),
                        SettingsPickerOption(false, L10n.tr("精细画布")),
                    ],
                    compact: true
                )
                .padding(.horizontal, 12)
                .padding(.top, 8)

                if quickMode {
                    Divider().opacity(0.45).padding(.top, 8)
                    quickModePane
                } else {
                SettingsSegmentedPicker(
                    selection: $dockTab,
                    options: LiveCanvasDockTab.allCases.map { SettingsPickerOption($0, L10n.tr($0.rawValue)) },
                    compact: true
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Divider().opacity(0.45)

                switch dockTab {
                case .properties:
                    propertiesPane
                case .layers:
                    LiveThemeCanvasLayersPane(
                        draft: $draft,
                        selectedStickerID: $selectedStickerID,
                        liveCanvasTargets: liveCanvasTargets,
                        selectedElementID: selectedTarget?.id,
                        onAddStickerKind: onAddStickerKind,
                        onSelectOverrideElement: { elementID in
                            let match = liveCanvasTargets.first(where: { $0.id == elementID })
                            selectedTarget = match ?? LiveCanvasTargetFrame(id: elementID, kind: inferredKind(for: elementID), label: elementID, rect: .zero)
                            selectedTargetIDs = [elementID]
                            editingStyleClassID = nil
                            editScope = .element
                            dockTab = .properties
                        },
                        onSelectRoleOverride: { role in
                            let kind = LiveCanvasElementKind(rawValue: role) ?? .settingsCard
                            selectedTarget = LiveCanvasTargetFrame(id: "role:\(role)", kind: kind, label: kind.localizedTitle, rect: .zero)
                            selectedTargetIDs = []
                            editingStyleClassID = nil
                            editScope = .role
                            dockTab = .properties
                        },
                        onSelectPageRoleOverride: { pageID, role in
                            let kind = LiveCanvasElementKind(rawValue: role) ?? .settingsCard
                            selectedTarget = LiveCanvasTargetFrame(id: "page:\(pageID):\(role)", kind: kind, label: "\(pageID) · \(kind.localizedTitle)", rect: .zero, pageID: pageID)
                            selectedTargetIDs = []
                            editingStyleClassID = nil
                            editScope = .page
                            dockTab = .properties
                        },
                        onEditStyleClass: { classID in
                            editingStyleClassID = classID
                            selectedStickerID = nil
                            dockTab = .properties
                        },
                        onSelectTarget: { target in
                            selectedTarget = target
                            selectedTargetIDs = [target.id]
                            editingStyleClassID = nil
                            selectedNode = mappedNode(for: target.kind)
                            focusSectionID = mappedSectionID(for: target.kind)
                            dockTab = .properties
                        },
                        onConvertLegacyMascot: convertLegacyMascotToSticker
                    )
                case .css:
                    cssEditorPane
                }
                }

                Divider().opacity(0.45)
                footerBar
            }
        }
        .frame(width: dockWidth)
        .background(SettingsPalette.resolved(\.surface, colorScheme: colorScheme, fallback: .windowBackgroundColor))
        .onAppear {
            let base = themeManager.effectiveTheme
            draft = base
            lastRecordedDraft = base
            history.reset()
            themeManager.beginEditingDraft(basedOn: base)
            cssText = OneBoardCSSCompiler.serialize(base)
            editingDarkPalette = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        .onChange(of: themeManager.draftTheme) { _, externalDraft in
            if let externalDraft, externalDraft != draft {
                suppressHistoryRecord = true
                draft = externalDraft
                lastRecordedDraft = externalDraft
                if !suppressCSSSync {
                    cssText = OneBoardCSSCompiler.serialize(externalDraft)
                }
                suppressHistoryRecord = false
            }
        }
        .onChange(of: draft) { _, newValue in
            if !suppressHistoryRecord {
                history.recordChange(from: lastRecordedDraft, to: newValue)
            }
            lastRecordedDraft = newValue
            themeManager.updateDraft(newValue)
            if !suppressCSSSync {
                cssText = OneBoardCSSCompiler.serialize(newValue)
                diagnostics = []
            }
        }
        .onChange(of: selectedTarget?.id) { _, _ in
            if let target = selectedTarget {
                focusSectionID = mappedSectionID(for: target.kind)
            }
        }
        .onChange(of: selectedStickerID) { _, id in
            if id != nil && dockTab == .css {
                dockTab = .properties
            }
        }
        .popover(item: $activeIconTarget) { target in
            DockIconPickerPopover(
                title: target.title,
                currentSpec: draft.customIcons[target.id],
                onSelectSymbol: { symbol, colorHex in
                    draft.customIcons[target.id] = OneBoardCustomIconSpec(kind: .sfSymbol, value: symbol, colorHex: colorHex)
                    activeIconTarget = nil
                },
                onSelectEmoji: { emoji, colorHex in
                    draft.customIcons[target.id] = OneBoardCustomIconSpec(kind: .emoji, value: emoji, colorHex: colorHex)
                    activeIconTarget = nil
                },
                onUpdateColor: { colorHex in
                    if var existing = draft.customIcons[target.id] {
                        existing.colorHex = colorHex
                        draft.customIcons[target.id] = existing
                    } else {
                        draft.customIcons[target.id] = OneBoardCustomIconSpec(kind: .sfSymbol, value: target.defaultSymbol, colorHex: colorHex)
                    }
                },
                onPickImage: { pickCustomIconImage(for: target.id) },
                onReset: {
                    draft.customIcons.removeValue(forKey: target.id)
                    activeIconTarget = nil
                }
            )
        }
    }

    // MARK: - 顶部栏

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Color(red: 0.05, green: 0.60, blue: 1.0)).frame(width: 7, height: 7)
                Text(L10n.tr("主题画布"))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                HStack(spacing: 4) {
                    Button(action: onUndo) {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .disabled(!history.canUndo)
                    .opacity(history.canUndo ? 0.9 : 0.3)
                    .help(L10n.tr("撤销 (⌘Z)"))

                    Button(action: onRedo) {
                        Image(systemName: "arrow.uturn.forward").font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .disabled(!history.canRedo)
                    .opacity(history.canRedo ? 0.9 : 0.3)
                    .help(L10n.tr("重做 (⌘⇧Z)"))
                }
                .padding(.trailing, 4)

                SettingsSegmentedPicker(
                    selection: $editingDarkPalette,
                    options: [
                        SettingsPickerOption(false, L10n.tr("浅色")),
                        SettingsPickerOption(true, L10n.tr("深色")),
                    ],
                    compact: true
                )
                .onChange(of: editingDarkPalette) { _, isDark in
                    NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                }
            }

            TextField(L10n.tr("主题名称"), text: $draft.name)
                .textFieldStyle(.roundedBorder)
        }
        .padding(12)
    }

    // MARK: - 属性面板

    private var propertiesPane: some View {
        VStack(spacing: 0) {
            if selectedStickerID == nil,
               editingStyleClassID == nil,
               let target = selectedTarget {
                selectedTargetHeaderBar(target: target)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                Divider().opacity(0.45)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let stickerID = selectedStickerID,
                           let idx = draft.stickers.firstIndex(where: { $0.id == stickerID }) {
                            stickerInspectorPane(index: idx)
                        } else if let classID = editingStyleClassID, draft.styleClasses[classID] != nil {
                            styleClassEditorPane(classID: classID)
                        } else if let target = selectedTarget, target.kind == .windowBackground {
                            backgroundNodeSection
                        } else if editScope != .global, let target = selectedTarget {
                            scopedOverridePane(for: target, scope: editScope)
                        } else {
                            nodeSelectorSection

                            switch selectedNode {
                            case .background:
                                backgroundNodeSection
                            case .sidebar:
                                sidebarNodeSection
                            case .card:
                                cardNodeSection
                            case .controls:
                                controlsNodeSection
                            case .typography:
                                typographyNodeSection
                            case .icon:
                                iconNodeSection
                            }
                        }
                    }
                    .padding(12)
                }
                .hideAppKitScrollIndicators()
                .onChange(of: focusSectionID) { _, newID in
                    if let newID {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            proxy.scrollTo(newID, anchor: .top)
                        }
                    }
                }
            }
        }
    }

    private func selectedTargetHeaderBar(target: LiveCanvasTargetFrame) -> some View {
        let isGlobalOnly = (target.kind == .windowBackground)
        let resolvedPage = target.pageID.isEmpty ? activePageID : target.pageID
        let roleKey = target.kind.rawValue
        let hasElemOverride = draft.elementOverrides[target.id].map { !$0.isEmpty } ?? false
        let hasRoleOverride = draft.roleOverrides[roleKey].map { !$0.isEmpty } ?? false
        let hasPageOverride = draft.pageOverrides[resolvedPage]?[roleKey].map { !$0.isEmpty } ?? false
        let hasActiveOverride = !isGlobalOnly && (
            (editScope == .role && hasRoleOverride)
            || (editScope == .page && hasPageOverride)
            || (editScope == .element && hasElemOverride)
        )
        let activeBadgeColor = isGlobalOnly ? LiveCanvasEditScope.global.badgeColor : editScope.badgeColor
        let sameKindCount = liveCanvasTargets.filter { $0.kind == target.kind }.count
        let scopeHint: String = {
            if isGlobalOnly {
                return L10n.tr("窗口背景由 L1 全局背景令牌控制")
            }
            switch editScope {
            case .global:
                return L10n.tr("L1 全局令牌：修改将影响全应用（宿主 + 全部插件）")
            case .role:
                return L10n.format("L2 同类组件：将同步影响全应用所有「%@」", target.kind.localizedTitle)
            case .page:
                return L10n.format("L3 页面级：仅影响「%@」中的全部「%@」", activePageTitle, target.kind.localizedTitle)
            case .element:
                if selectedTargetIDs.count > 1 {
                    return L10n.format("L4 批量编辑：同时修改已选中的 %@ 个元素", String(selectedTargetIDs.count))
                }
                return L10n.tr("L4 单元素：仅影响当前选中的单个节点")
            }
        }()

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: hasActiveOverride ? "scope" : "dot.scope")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(activeBadgeColor)
                Text(selectedTargetIDs.count > 1
                     ? L10n.format("已选 %@ 项 · %@", String(selectedTargetIDs.count), target.kind.localizedTitle)
                     : target.label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                if selectedTargetIDs.count <= 1 && target.label != target.kind.localizedTitle {
                    Text(target.kind.localizedTitle)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(activeBadgeColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(activeBadgeColor.opacity(0.12), in: Capsule())
                        .lineLimit(1)
                }
                if hasActiveOverride {
                    Text(L10n.tr("已覆写"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(activeBadgeColor, in: Capsule())
                }
                Spacer()
                Button {
                    selectedTarget = nil
                    selectedTargetIDs = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }

            if !isGlobalOnly {
                SettingsSegmentedPicker(
                    selection: $editScope,
                    options: LiveCanvasEditScope.allCases.map { SettingsPickerOption($0, L10n.tr($0.rawValue)) },
                    compact: true
                )
            }

            Text(scopeHint)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if !isGlobalOnly {
                HStack(spacing: 6) {
                    Button {
                        let current = currentOverrideValue(for: target, scope: editScope)
                        copiedStyleOverride = current.isEmpty ? nil : current
                        showStatus(current.isEmpty ? L10n.tr("当前元素暂无可复制覆写") : L10n.tr("已复制样式 (⌥⌘C)"), isError: false)
                    } label: {
                        Label(L10n.tr("复制样式"), systemImage: "doc.on.doc")
                            .font(.system(size: 10))
                    }
                    .controlSize(.mini)

                    Button {
                        guard let copied = copiedStyleOverride else { return }
                        setOverrideValue(copied, for: target, scope: editScope)
                        showStatus(L10n.tr("已粘贴样式 (⌥⌘V)"), isError: false)
                    } label: {
                        Label(L10n.tr("粘贴样式"), systemImage: "doc.on.clipboard")
                            .font(.system(size: 10))
                    }
                    .controlSize(.mini)
                    .disabled(copiedStyleOverride == nil)

                    if sameKindCount > 1 {
                        Button {
                            onSelectAllSameKind()
                        } label: {
                            Text(L10n.format("全选同类 (%@)", String(sameKindCount)))
                                .font(.system(size: 10))
                        }
                        .controlSize(.mini)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(9)
        .background(
            activeBadgeColor.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func currentOverrideValue(for target: LiveCanvasTargetFrame, scope: LiveCanvasEditScope) -> OneBoardElementStyleOverride {
        let resolvedPage = target.pageID.isEmpty ? activePageID : target.pageID
        let roleKey = target.kind.rawValue
        switch scope {
        case .global:
            return draft.elementOverrides[target.id] ?? OneBoardElementStyleOverride()
        case .role:
            return draft.roleOverrides[roleKey] ?? OneBoardElementStyleOverride()
        case .page:
            return draft.pageOverrides[resolvedPage]?[roleKey] ?? OneBoardElementStyleOverride()
        case .element:
            return draft.elementOverrides[target.id] ?? OneBoardElementStyleOverride()
        }
    }

    private func setOverrideValue(_ next: OneBoardElementStyleOverride, for target: LiveCanvasTargetFrame, scope: LiveCanvasEditScope) {
        let resolvedPage = target.pageID.isEmpty ? activePageID : target.pageID
        let roleKey = target.kind.rawValue
        switch scope {
        case .global:
            break
        case .role:
            if next.isEmpty { draft.roleOverrides.removeValue(forKey: roleKey) }
            else { draft.roleOverrides[roleKey] = next }
        case .page:
            var map = draft.pageOverrides[resolvedPage] ?? [:]
            if next.isEmpty { map.removeValue(forKey: roleKey) }
            else { map[roleKey] = next }
            if map.isEmpty { draft.pageOverrides.removeValue(forKey: resolvedPage) }
            else { draft.pageOverrides[resolvedPage] = map }
        case .element:
            let ids = selectedTargetIDs.isEmpty ? Set([target.id]) : selectedTargetIDs
            for id in ids {
                if next.isEmpty { draft.elementOverrides.removeValue(forKey: id) }
                else { draft.elementOverrides[id] = next }
            }
        }
    }

    // MARK: - 命名样式类编辑面板

    private func styleClassEditorPane(classID: String) -> some View {
        let scBinding = Binding<OneBoardThemeStyleClass>(
            get: { draft.styleClasses[classID] ?? OneBoardThemeStyleClass(id: classID, name: classID) },
            set: { draft.styleClasses[classID] = $0 }
        )
        let boundCount = draft.elementClassBindings.values.filter { $0 == classID }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "tag.fill").foregroundStyle(Color.purple)
                Text(L10n.tr("编辑复用样式类")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(L10n.format("%@ 处绑定", String(boundCount))).font(.system(size: 10)).foregroundStyle(.secondary)
                Button(L10n.tr("返回")) { editingStyleClassID = nil }.controlSize(.mini)
            }
            .padding(8)
            .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack {
                Text(L10n.tr("样式类名称")).font(.system(size: 11.5))
                Spacer()
                TextField("", text: scBinding.name).textFieldStyle(.roundedBorder).frame(width: 160)
            }

            overrideFieldsSections(binding: scBinding.override, capabilities: .all, kind: nil)
        }
    }

    // MARK: - 4 级作用域通用覆写面板

    private func scopedOverridePane(for target: LiveCanvasTargetFrame, scope: LiveCanvasEditScope) -> some View {
        let binding = Binding<OneBoardElementStyleOverride>(
            get: { currentOverrideValue(for: target, scope: scope) },
            set: { setOverrideValue($0, for: target, scope: scope) }
        )
        let current = binding.wrappedValue
        let boundClassID = draft.elementClassBindings[target.id]

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if scope == .element || scope == .page {
                    Button(L10n.tr("推广至同类")) {
                        let roleKey = target.kind.rawValue
                        let existing = draft.roleOverrides[roleKey]
                        draft.roleOverrides[roleKey] = current.merged(over: existing)
                        setOverrideValue(OneBoardElementStyleOverride(), for: target, scope: scope)
                        editScope = .role
                        showStatus(L10n.format("已推广至全应用所有「%@」", target.kind.localizedTitle), isError: false)
                    }
                    .controlSize(.small)
                    .disabled(current.isEmpty)
                } else {
                    Button(L10n.tr("同步到全局")) {
                        promoteOverrideToGlobal(current, kind: target.kind)
                    }
                    .controlSize(.small)
                    .disabled(current.isEmpty)
                }

                Spacer()

                Button(L10n.tr("还原继承")) {
                    setOverrideValue(OneBoardElementStyleOverride(), for: target, scope: scope)
                }
                .controlSize(.small)
                .disabled(current.isEmpty)
            }

            overrideFieldsSections(
                binding: binding,
                capabilities: target.kind.inspectorCapabilities,
                kind: target.kind
            )
            .id("overrideFields:\(target.id):\(scope.rawValue)")

            if scope == .element {
                InspectorCollapsibleSection(
                    L10n.tr("复用样式类 (Style Class)"),
                    defaultExpanded: boundClassID != nil
                ) {
                    let allClasses = draft.styleClasses.values.sorted(by: { $0.name < $1.name })
                    HStack(spacing: 6) {
                        Menu {
                            Button(L10n.tr("无（不绑定样式类）")) {
                                let ids = selectedTargetIDs.isEmpty ? Set([target.id]) : selectedTargetIDs
                                for id in ids { draft.elementClassBindings.removeValue(forKey: id) }
                            }
                            if !allClasses.isEmpty {
                                Divider()
                                ForEach(allClasses) { sc in
                                    Button {
                                        let ids = selectedTargetIDs.isEmpty ? Set([target.id]) : selectedTargetIDs
                                        for id in ids { draft.elementClassBindings[id] = sc.id }
                                    } label: {
                                        Label(sc.name, systemImage: boundClassID == sc.id ? "checkmark" : "tag")
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "tag")
                                Text(boundClassID.flatMap { draft.styleClasses[$0]?.name } ?? L10n.tr("绑定已有样式类…"))
                                    .lineLimit(1)
                            }
                            .font(.system(size: 11))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if let boundClassID, draft.styleClasses[boundClassID] != nil {
                            Button(L10n.tr("编辑")) { editingStyleClassID = boundClassID }
                                .controlSize(.mini)
                        }
                        Button(L10n.tr("存为样式类")) {
                            showNewStyleClassField.toggle()
                            if newStyleClassName.isEmpty {
                                newStyleClassName = "\(target.kind.localizedTitle)样式"
                            }
                        }
                        .controlSize(.mini)
                    }

                    if showNewStyleClassField {
                        HStack(spacing: 6) {
                            TextField(L10n.tr("输入样式类名称"), text: $newStyleClassName)
                                .textFieldStyle(.roundedBorder)
                            Button(L10n.tr("创建并绑定")) {
                                let name = newStyleClassName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty else { return }
                                let classID = "cls-\(String(UUID().uuidString.prefix(6)).lowercased())"
                                draft.styleClasses[classID] = OneBoardThemeStyleClass(id: classID, name: name, override: current)
                                let ids = selectedTargetIDs.isEmpty ? Set([target.id]) : selectedTargetIDs
                                for id in ids {
                                    draft.elementClassBindings[id] = classID
                                    draft.elementOverrides.removeValue(forKey: id)
                                }
                                showNewStyleClassField = false
                                newStyleClassName = ""
                                showStatus(L10n.format("已创建并绑定样式类「%@」", name), isError: false)
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .id("styleClass:\(target.id):\(boundClassID ?? "")")
            }
        }
    }

    @ViewBuilder
    private func overrideFieldsSections(
        binding: Binding<OneBoardElementStyleOverride>,
        capabilities: LiveCanvasElementCapabilities,
        kind: LiveCanvasElementKind?
    ) -> some View {
        let current = binding.wrappedValue
        let isPureText = capabilities.contains(.textColor)
            && !capabilities.contains(.backgroundFill)
            && !capabilities.contains(.borderColor)
            && !capabilities.contains(.accentColor)
        let isButton = kind == .primaryButton || kind == .secondaryButton || kind == .button
        let isCardOrContainer = kind == .settingsCard || kind == .subCard || kind == .themeSwatchCard
            || kind == .pageHeaderBar || kind == .pluginSlot || kind == .sidebarContainer

        if isPureText {
            InspectorCollapsibleSection(L10n.tr("文字与排版"), defaultExpanded: true) {
                OptionalPrecisionColorRow(
                    label: L10n.tr("文字颜色"),
                    hex: binding.textColorHex,
                    fallbackHex: editingDarkPalette ? "#F3F4F6" : "#111827"
                )
                if capabilities.contains(.fontScale) {
                    fontScaleSlider(current: current, binding: binding)
                }
                if capabilities.contains(.opacity) {
                    opacitySlider(current: current, binding: binding)
                }
                if capabilities.contains(.hideable) {
                    hideToggle(binding: binding)
                }
            }
        } else if kind == .divider {
            InspectorCollapsibleSection(L10n.tr("线条样式"), defaultExpanded: true) {
                OptionalPrecisionColorRow(
                    label: L10n.tr("线条颜色"),
                    hex: binding.borderColorHex,
                    fallbackHex: editingDarkPalette ? draft.dark.border : draft.light.border
                )
                PrecisionSliderRow(
                    title: L10n.tr("线条粗细"),
                    value: Binding(get: { current.borderWidth ?? 1.0 }, set: { var n = current; n.borderWidth = $0; binding.wrappedValue = n }),
                    range: 0.5...4.0,
                    step: 0.5,
                    defaultValue: 1.0,
                    format: { String(format: "%.1fpx", $0) }
                )
                if capabilities.contains(.opacity) {
                    opacitySlider(current: current, binding: binding)
                }
                if capabilities.contains(.hideable) {
                    hideToggle(binding: binding)
                }
            }
        } else if kind == .toggle {
            InspectorCollapsibleSection(L10n.tr("开关样式"), defaultExpanded: true) {
                OptionalPrecisionColorRow(
                    label: L10n.tr("开启强调色"),
                    hex: binding.accentHex,
                    fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent
                )
                if capabilities.contains(.opacity) {
                    opacitySlider(current: current, binding: binding)
                }
                if capabilities.contains(.hideable) {
                    hideToggle(binding: binding)
                }
            }
        } else if kind == .icon {
            InspectorCollapsibleSection(L10n.tr("图标样式"), defaultExpanded: true) {
                OptionalPrecisionColorRow(
                    label: L10n.tr("图标颜色"),
                    hex: binding.accentHex,
                    fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent
                )
                OptionalPrecisionColorRow(
                    label: L10n.tr("符号颜色"),
                    hex: binding.textColorHex,
                    fallbackHex: editingDarkPalette ? "#F3F4F6" : "#FFFFFF"
                )
                PrecisionSliderRow(
                    title: L10n.tr("尺寸缩放"),
                    value: Binding(get: { current.fontScale ?? 1.0 }, set: { var n = current; n.fontScale = $0; binding.wrappedValue = n }),
                    range: 0.75...1.5,
                    step: 0.05,
                    defaultValue: 1.0,
                    format: { "\(Int(($0 * 100).rounded()))%" },
                    displayScale: 100
                )
                opacitySlider(current: current, binding: binding)
                hideToggle(binding: binding)
            }
            InspectorCollapsibleSection(L10n.tr("底板与阴影（徽章图标）"), defaultExpanded: false) {
                OptionalPrecisionColorRow(
                    label: L10n.tr("底板底色"),
                    hex: binding.backgroundHex,
                    fallbackHex: editingDarkPalette ? draft.dark.surface : draft.light.surface
                )
                OptionalPrecisionColorRow(
                    label: L10n.tr("渐变尾色"),
                    hex: binding.backgroundEndHex,
                    fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent
                )
                cornerRadiusSlider(current: current, binding: binding)
                OptionalPrecisionColorRow(
                    label: L10n.tr("边框颜色"),
                    hex: binding.borderColorHex,
                    fallbackHex: editingDarkPalette ? draft.dark.border : draft.light.border
                )
                borderWidthSlider(current: current, binding: binding)
                shadowSliders(current: current, binding: binding)
            }
        } else if isButton {
            InspectorCollapsibleSection(L10n.tr("按钮文字"), defaultExpanded: true) {
                OptionalPrecisionColorRow(
                    label: L10n.tr("文字颜色"),
                    hex: binding.textColorHex,
                    fallbackHex: editingDarkPalette ? "#F3F4F6" : "#111827"
                )
                fontScaleSlider(current: current, binding: binding)
            }
            InspectorCollapsibleSection(L10n.tr("填充、边框与圆角"), defaultExpanded: true) {
                OptionalPrecisionColorRow(
                    label: L10n.tr("独立底色"),
                    hex: binding.backgroundHex,
                    fallbackHex: editingDarkPalette ? draft.dark.surface : draft.light.surface
                )
                OptionalPrecisionColorRow(
                    label: L10n.tr("渐变尾色"),
                    hex: binding.backgroundEndHex,
                    fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent
                )
                OptionalPrecisionColorRow(
                    label: L10n.tr("强调色"),
                    hex: binding.accentHex,
                    fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent
                )
                cornerRadiusSlider(current: current, binding: binding)
                OptionalPrecisionColorRow(
                    label: L10n.tr("边框颜色"),
                    hex: binding.borderColorHex,
                    fallbackHex: editingDarkPalette ? draft.dark.border : draft.light.border
                )
                borderWidthSlider(current: current, binding: binding)
                opacitySlider(current: current, binding: binding)
            }
            InspectorCollapsibleSection(L10n.tr("间距与阴影"), defaultExpanded: false) {
                paddingScaleSlider(current: current, binding: binding)
                shadowSliders(current: current, binding: binding)
                hideToggle(binding: binding)
            }
        } else {
            let showTypographyFirstSection = !isCardOrContainer && (
                capabilities.contains(.textColor)
                    || capabilities.contains(.fontScale)
                    || capabilities.contains(.accentColor)
            )
            let showBoxSection = !capabilities.isDisjoint(with: [
                .backgroundFill, .gradientEnd, .blur, .cornerRadius, .borderColor, .borderWidth
            ])
            let showCardTextColorInDecoration = isCardOrContainer && capabilities.contains(.textColor)
            let showSpacingDecorationSection = showCardTextColorInDecoration || !capabilities.isDisjoint(with: [
                .paddingScale, .topAccent, .cornerBadge, .shadow, .hideable
            ])

            if showTypographyFirstSection {
                InspectorCollapsibleSection(L10n.tr("文字与交互色"), defaultExpanded: true) {
                    if capabilities.contains(.textColor) {
                        OptionalPrecisionColorRow(
                            label: L10n.tr("文字颜色"),
                            hex: binding.textColorHex,
                            fallbackHex: editingDarkPalette ? "#F3F4F6" : "#111827"
                        )
                    }
                    if capabilities.contains(.accentColor) {
                        OptionalPrecisionColorRow(
                            label: L10n.tr("强调色"),
                            hex: binding.accentHex,
                            fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent
                        )
                    }
                    if capabilities.contains(.fontScale) {
                        fontScaleSlider(current: current, binding: binding)
                    }
                }
            }

            if showBoxSection {
                InspectorCollapsibleSection(L10n.tr("填充、边框与圆角"), defaultExpanded: true) {
                    if capabilities.contains(.backgroundFill) {
                        OptionalPrecisionColorRow(
                            label: L10n.tr("独立底色"),
                            hex: binding.backgroundHex,
                            fallbackHex: editingDarkPalette ? draft.dark.surface : draft.light.surface
                        )
                    }
                    if capabilities.contains(.gradientEnd) {
                        OptionalPrecisionColorRow(
                            label: L10n.tr("渐变尾色"),
                            hex: binding.backgroundEndHex,
                            fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent
                        )
                    }
                    if capabilities.contains(.opacity) {
                        opacitySlider(current: current, binding: binding)
                    }
                    if capabilities.contains(.blur) {
                        PrecisionSliderRow(
                            title: L10n.tr("背景模糊度"),
                            value: Binding(get: { current.blur ?? 0.0 }, set: { var n = current; n.blur = $0; binding.wrappedValue = n }),
                            range: 0...24,
                            step: 1,
                            defaultValue: 0,
                            format: { "\(Int($0.rounded()))px" }
                        )
                    }
                    if capabilities.contains(.cornerRadius) {
                        cornerRadiusSlider(current: current, binding: binding)
                    }
                    if capabilities.contains(.borderColor) {
                        OptionalPrecisionColorRow(
                            label: L10n.tr("边框颜色"),
                            hex: binding.borderColorHex,
                            fallbackHex: editingDarkPalette ? draft.dark.border : draft.light.border
                        )
                    }
                    if capabilities.contains(.borderWidth) {
                        borderWidthSlider(current: current, binding: binding)
                    }
                }
            }

            if showSpacingDecorationSection {
                InspectorCollapsibleSection(
                    L10n.tr("间距、阴影与装饰"),
                    defaultExpanded: kind == nil || kind == .settingsCard || kind == .subCard || kind == .themeSwatchCard
                ) {
                    if showCardTextColorInDecoration {
                        OptionalPrecisionColorRow(
                            label: L10n.tr("文字颜色"),
                            hex: binding.textColorHex,
                            fallbackHex: editingDarkPalette ? "#F3F4F6" : "#111827"
                        )
                    }
                    if !showTypographyFirstSection && capabilities.contains(.accentColor) {
                        OptionalPrecisionColorRow(
                            label: L10n.tr("强调色"),
                            hex: binding.accentHex,
                            fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent
                        )
                    }
                    if !showTypographyFirstSection && capabilities.contains(.fontScale) {
                        fontScaleSlider(current: current, binding: binding)
                    }
                    if !showBoxSection && capabilities.contains(.opacity) {
                        opacitySlider(current: current, binding: binding)
                    }
                    if capabilities.contains(.paddingScale) {
                        paddingScaleSlider(current: current, binding: binding)
                    }
                    if capabilities.contains(.topAccent) {
                        OptionalPrecisionColorRow(
                            label: L10n.tr("顶部彩条色"),
                            hex: binding.topAccentHex,
                            fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent,
                            supportsOpacity: false
                        )
                    }
                    if capabilities.contains(.cornerBadge) {
                        HStack {
                            Text(L10n.tr("右上角标")).font(.system(size: 11.5))
                            Spacer()
                            TextField(L10n.tr("例如 NEW / ✨"), text: Binding(
                                get: { current.cornerBadge ?? "" },
                                set: { var n = current; n.cornerBadge = $0.isEmpty ? nil : $0; binding.wrappedValue = n }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                        }
                    }
                    if capabilities.contains(.shadow) {
                        shadowSliders(current: current, binding: binding)
                    }
                    if capabilities.contains(.hideable) {
                        hideToggle(binding: binding)
                    }
                }
            }
        }
    }

    private func fontScaleSlider(current: OneBoardElementStyleOverride, binding: Binding<OneBoardElementStyleOverride>) -> some View {
        PrecisionSliderRow(
            title: L10n.tr("字号缩放"),
            value: Binding(get: { current.fontScale ?? 1.0 }, set: { var n = current; n.fontScale = $0; binding.wrappedValue = n }),
            range: 0.75...1.5,
            step: 0.05,
            defaultValue: 1.0,
            format: { "\(Int(($0 * 100).rounded()))%" },
            displayScale: 100
        )
    }

    private func opacitySlider(current: OneBoardElementStyleOverride, binding: Binding<OneBoardElementStyleOverride>) -> some View {
        PrecisionSliderRow(
            title: L10n.tr("不透明度"),
            value: Binding(get: { current.opacity ?? 1.0 }, set: { var n = current; n.opacity = $0; binding.wrappedValue = n }),
            range: 0.1...1.0,
            step: 0.05,
            defaultValue: 1.0,
            format: { "\(Int(($0 * 100).rounded()))%" },
            displayScale: 100
        )
    }

    private func cornerRadiusSlider(current: OneBoardElementStyleOverride, binding: Binding<OneBoardElementStyleOverride>) -> some View {
        PrecisionSliderRow(
            title: L10n.tr("独立圆角"),
            value: Binding(get: { current.cornerRadius ?? Double(InterfaceMetrics.cardRadius) }, set: { var n = current; n.cornerRadius = $0; binding.wrappedValue = n }),
            range: 0...32,
            step: 1,
            defaultValue: Double(InterfaceMetrics.cardRadius),
            format: { "\(Int($0.rounded()))px" }
        )
    }

    private func borderWidthSlider(current: OneBoardElementStyleOverride, binding: Binding<OneBoardElementStyleOverride>) -> some View {
        PrecisionSliderRow(
            title: L10n.tr("边框粗细"),
            value: Binding(get: { current.borderWidth ?? draft.style.cardBorderWidth }, set: { var n = current; n.borderWidth = $0; binding.wrappedValue = n }),
            range: 0...3.0,
            step: 0.5,
            defaultValue: draft.style.cardBorderWidth,
            format: { String(format: "%.1fpx", $0) }
        )
    }

    private func paddingScaleSlider(current: OneBoardElementStyleOverride, binding: Binding<OneBoardElementStyleOverride>) -> some View {
        PrecisionSliderRow(
            title: L10n.tr("内边距缩放"),
            value: Binding(get: { current.paddingScale ?? 1.0 }, set: { var n = current; n.paddingScale = $0; binding.wrappedValue = n }),
            range: 0.6...1.6,
            step: 0.05,
            defaultValue: 1.0,
            format: { "\(Int(($0 * 100).rounded()))%" },
            displayScale: 100
        )
    }

    @ViewBuilder
    private func shadowSliders(current: OneBoardElementStyleOverride, binding: Binding<OneBoardElementStyleOverride>) -> some View {
        PrecisionSliderRow(
            title: L10n.tr("阴影强度"),
            value: Binding(get: { current.shadowOpacity ?? draft.style.cardShadowOpacity }, set: { var n = current; n.shadowOpacity = $0; binding.wrappedValue = n }),
            range: 0...0.45,
            step: 0.02,
            defaultValue: draft.style.cardShadowOpacity,
            format: { "\(Int(($0 * 100).rounded()))%" },
            displayScale: 100
        )
        PrecisionSliderRow(
            title: L10n.tr("阴影扩散"),
            value: Binding(get: { current.shadowRadius ?? draft.style.cardShadowRadius }, set: { var n = current; n.shadowRadius = $0; binding.wrappedValue = n }),
            range: 0...28,
            step: 1,
            defaultValue: draft.style.cardShadowRadius,
            format: { "\(Int($0.rounded()))px" }
        )
    }

    private func hideToggle(binding: Binding<OneBoardElementStyleOverride>) -> some View {
        Toggle(L10n.tr("隐藏此元素"), isOn: binding.isHidden)
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 11.5))
    }

    // MARK: - 自由贴纸精调面板

    private func stickerInspectorPane(index: Int) -> some View {
        let sticker = $draft.stickers[index]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "sparkles.rectangle.stack")
                    .foregroundStyle(Color(red: 0.05, green: 0.60, blue: 1.0))
                Text(L10n.tr("自由贴纸图层"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(L10n.tr("返回")) { selectedStickerID = nil }.controlSize(.mini)
            }
            .padding(8)
            .background(Color(red: 0.05, green: 0.60, blue: 1.0).opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            InspectorCollapsibleSection(L10n.tr("内容与层级"), defaultExpanded: true) {
                HStack {
                    Text(L10n.tr("图层名称")).font(.system(size: 11.5))
                    Spacer()
                    TextField("", text: sticker.name).textFieldStyle(.roundedBorder).frame(width: 140)
                }
                if draft.stickers[index].kind != .image {
                    HStack {
                        Text(L10n.tr("内容值")).font(.system(size: 11.5))
                        Spacer()
                        TextField("", text: sticker.value).textFieldStyle(.roundedBorder).frame(width: 140)
                    }
                }
                SettingsSegmentedPicker(
                    title: L10n.tr("图层位置"),
                    selection: sticker.layer,
                    options: OneBoardCanvasSticker.Layer.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                HStack(spacing: 8) {
                    Toggle(L10n.tr("显示"), isOn: sticker.isVisible).toggleStyle(.switch).controlSize(.small).font(.system(size: 11.5))
                    Toggle(L10n.tr("锁定"), isOn: sticker.isLocked).toggleStyle(.switch).controlSize(.small).font(.system(size: 11.5))
                }
            }

            InspectorCollapsibleSection(L10n.tr("位置、尺寸与旋转"), defaultExpanded: true) {
                let anchorBinding = Binding<OneBoardCanvasSticker.Anchor>(
                    get: { sticker.anchor.wrappedValue ?? .ratio },
                    set: { sticker.anchor.wrappedValue = $0 }
                )
                let safeInsetBinding = Binding<Double>(
                    get: { sticker.safeInset.wrappedValue ?? 64 },
                    set: { sticker.safeInset.wrappedValue = $0 }
                )
                let xBinding = Binding<Double>(
                    get: { sticker.xRatio.wrappedValue },
                    set: {
                        sticker.anchor.wrappedValue = .ratio
                        sticker.xRatio.wrappedValue = $0
                    }
                )
                let yBinding = Binding<Double>(
                    get: { sticker.yRatio.wrappedValue },
                    set: {
                        sticker.anchor.wrappedValue = .ratio
                        sticker.yRatio.wrappedValue = $0
                    }
                )
                SettingsSegmentedPicker(
                    selection: anchorBinding,
                    options: [
                        SettingsPickerOption(.ratio, L10n.tr("自由")),
                        SettingsPickerOption(.topLeft, L10n.tr("左上")),
                        SettingsPickerOption(.topRight, L10n.tr("右上")),
                        SettingsPickerOption(.bottomLeft, L10n.tr("左下")),
                        SettingsPickerOption(.bottomRight, L10n.tr("右下")),
                    ],
                    compact: true
                )
                if anchorBinding.wrappedValue != .ratio {
                    PrecisionSliderRow(title: L10n.tr("边距避让"), value: safeInsetBinding, range: 0...160, step: 4, defaultValue: 64, format: { "\(Int($0.rounded()))px" })
                }
                PrecisionSliderRow(title: "X", value: xBinding, range: 0...1, step: 0.01, defaultValue: 0.85, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: "Y", value: yBinding, range: 0...1, step: 0.01, defaultValue: 0.82, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("宽度"), value: sticker.width, range: 24...360, step: 2, defaultValue: 120, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(title: L10n.tr("旋转角度"), value: sticker.rotation, range: -180...180, step: 1, defaultValue: 0, format: { "\(Int($0.rounded()))°" })
                PrecisionSliderRow(title: L10n.tr("不透明度"), value: sticker.opacity, range: 0.05...1.0, step: 0.05, defaultValue: 0.95, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                HStack(spacing: 8) {
                    Toggle(L10n.tr("水平翻转"), isOn: sticker.flipHorizontal).toggleStyle(.switch).controlSize(.small).font(.system(size: 11.5))
                    Toggle(L10n.tr("垂直翻转"), isOn: sticker.flipVertical).toggleStyle(.switch).controlSize(.small).font(.system(size: 11.5))
                }
            }

            InspectorCollapsibleSection(L10n.tr("配色与阴影"), defaultExpanded: false) {
                OptionalPrecisionColorRow(label: L10n.tr("前景色"), hex: sticker.colorHex, fallbackHex: editingDarkPalette ? "#FFFFFF" : "#111827")
                OptionalPrecisionColorRow(label: L10n.tr("底色填充"), hex: sticker.backgroundHex, fallbackHex: editingDarkPalette ? "#2E2E2ECC" : "#FFFFFFCC")
                PrecisionSliderRow(title: L10n.tr("底框圆角"), value: sticker.cornerRadius, range: 0...40, step: 1, defaultValue: 0, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(title: L10n.tr("投影半径"), value: sticker.shadowRadius, range: 0...24, step: 1, defaultValue: 0, format: { "\(Int($0.rounded()))px" })
            }
        }
    }

    // MARK: - 6 分区节点选择器

    private var nodeSelectorSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                ForEach(LiveCanvasNode.allCases) { node in
                    let isSelected = selectedNode == node
                    Button {
                        selectedNode = node
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: node.symbol)
                                .font(.system(size: 11.5, weight: .medium))
                            Text(node.title)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .background(
                            isSelected ? SettingsPalette.accent : SettingsPalette.hover.opacity(0.65),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(selectedNode.scopeHint)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    // MARK: - 1. 背景、多色渐变、壁纸、纹理与语义状态色

    private var backgroundNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorCollapsibleSection(L10n.tr("背景与底色"), sectionID: "bg.base", activeFocusID: focusSectionID, defaultExpanded: true) {
                SettingsDropdownPicker(
                    title: L10n.tr("背景类型"),
                    selection: $draft.background.kind,
                    options: OneBoardBackgroundKind.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    width: 130,
                    compact: true
                )

                PrecisionColorRow(label: L10n.tr("画布底色"), hex: paletteBinding(\.canvas))

                if draft.background.kind == .gradient {
                    SettingsSegmentedPicker(
                        title: L10n.tr("渐变模式"),
                        selection: $draft.background.gradientMode,
                        options: OneBoardGradientMode.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        compact: true
                    )
                    PrecisionColorRow(
                        label: L10n.tr("起始色"),
                        hex: Binding(
                            get: { editingDarkPalette ? (draft.background.darkGradientStartHex ?? draft.dark.canvas) : (draft.background.lightGradientStartHex ?? draft.light.canvas) },
                            set: { if editingDarkPalette { draft.background.darkGradientStartHex = $0 } else { draft.background.lightGradientStartHex = $0 } }
                        )
                    )
                    OptionalPrecisionColorRow(
                        label: L10n.tr("过渡色 1"),
                        hex: editingDarkPalette ? $draft.background.darkGradientMidHex : $draft.background.lightGradientMidHex,
                        fallbackHex: editingDarkPalette ? "#243044" : "#DCEBFF",
                        supportsOpacity: false
                    )
                    OptionalPrecisionColorRow(
                        label: L10n.tr("过渡色 2"),
                        hex: editingDarkPalette ? $draft.background.darkGradientExtraHex : $draft.background.lightGradientExtraHex,
                        fallbackHex: editingDarkPalette ? "#2E2540" : "#F0E2FB",
                        supportsOpacity: false
                    )
                    PrecisionColorRow(
                        label: L10n.tr("结束色"),
                        hex: Binding(
                            get: { editingDarkPalette ? (draft.background.darkGradientEndHex ?? draft.dark.surface) : (draft.background.lightGradientEndHex ?? draft.light.surface) },
                            set: { if editingDarkPalette { draft.background.darkGradientEndHex = $0 } else { draft.background.lightGradientEndHex = $0 } }
                        )
                    )
                    if draft.background.gradientMode == .linear {
                        PrecisionSliderRow(
                            title: L10n.tr("渐变角度"),
                            value: $draft.background.gradientAngle,
                            range: 0...360,
                            step: 5,
                            defaultValue: 135,
                            format: { "\(Int($0.rounded()))°" }
                        )
                    }
                } else if draft.background.kind == .wallpaper {
                    HStack(spacing: 6) {
                        Button(L10n.tr("浅色壁纸…")) { pickWallpaperImage(dark: false) }.controlSize(.small)
                        Button(L10n.tr("深色壁纸…")) { pickWallpaperImage(dark: true) }.controlSize(.small)
                        if draft.background.wallpaperRelativePath != nil || draft.background.darkWallpaperRelativePath != nil {
                            Button(L10n.tr("清除")) {
                                draft.background.wallpaperRelativePath = nil
                                draft.background.darkWallpaperRelativePath = nil
                            }.controlSize(.small)
                        }
                    }
                    SettingsSegmentedPicker(
                        title: L10n.tr("填充模式"),
                        selection: $draft.background.wallpaperContentMode,
                        options: OneBoardWallpaperContentMode.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        compact: true
                    )
                    PrecisionSliderRow(title: L10n.tr("缩放比例"), value: $draft.background.wallpaperScale, range: 0.5...2.5, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                    PrecisionSliderRow(title: L10n.tr("横向偏移"), value: $draft.background.wallpaperOffsetX, range: -0.5...0.5, step: 0.02, defaultValue: 0.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                    PrecisionSliderRow(title: L10n.tr("纵向偏移"), value: $draft.background.wallpaperOffsetY, range: -0.5...0.5, step: 0.02, defaultValue: 0.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                    PrecisionSliderRow(title: L10n.tr("亮度调节"), value: $draft.background.wallpaperBrightness, range: -0.4...0.4, step: 0.02, defaultValue: 0.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                    PrecisionSliderRow(title: L10n.tr("饱和度"), value: $draft.background.wallpaperSaturation, range: 0...2.0, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                    PrecisionSliderRow(title: L10n.tr("壁纸模糊"), value: $draft.background.wallpaperBlur, range: 0...40, step: 1, defaultValue: 16, format: { "\(Int($0.rounded()))px" })
                    PrecisionSliderRow(title: L10n.tr("蒙层浓度"), value: $draft.background.wallpaperDimOpacity, range: 0...0.85, step: 0.05, defaultValue: 0.22, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                }

                accentPaletteGeneratorSection
            }
            .id("bg.base")

            InspectorCollapsibleSection(L10n.tr("背景纹理叠加"), sectionID: "bg.pattern", activeFocusID: focusSectionID, defaultExpanded: false) {
                SettingsSegmentedPicker(
                    title: L10n.tr("纹理类型"),
                    selection: $draft.background.patternKind,
                    options: OneBoardBackgroundPattern.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                if draft.background.patternKind != .none {
                    PrecisionSliderRow(title: L10n.tr("纹理浓度"), value: $draft.background.patternOpacity, range: 0...0.45, step: 0.01, defaultValue: 0.08, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                    PrecisionSliderRow(title: L10n.tr("纹理间距"), value: $draft.background.patternSpacing, range: 8...48, step: 2, defaultValue: 20, format: { "\(Int($0.rounded()))px" })
                    OptionalPrecisionColorRow(label: L10n.tr("纹理颜色"), hex: $draft.background.patternColorHex, fallbackHex: editingDarkPalette ? "#FFFFFF" : "#000000", supportsOpacity: false)
                }
            }
            .id("bg.pattern")

            InspectorCollapsibleSection(L10n.tr("全局语义状态色"), sectionID: "bg.status", activeFocusID: focusSectionID, defaultExpanded: false) {
                OptionalPrecisionColorRow(label: L10n.tr("成功色"), hex: optionalPaletteBinding(\.success), fallbackHex: "#22C55E", supportsOpacity: false)
                OptionalPrecisionColorRow(label: L10n.tr("警告色"), hex: optionalPaletteBinding(\.warning), fallbackHex: "#F59E0B", supportsOpacity: false)
                OptionalPrecisionColorRow(label: L10n.tr("危险色"), hex: optionalPaletteBinding(\.destructive), fallbackHex: "#EF4444", supportsOpacity: false)
            }
            .id("bg.status")

            InspectorCollapsibleSection(L10n.tr("装饰贴图与自由图层"), sectionID: "bg.stickers", activeFocusID: focusSectionID, defaultExpanded: false) {
                HStack(spacing: 6) {
                    Button(L10n.tr("添加自由贴纸…")) { onAddStickerKind(.image) }.controlSize(.small)
                    Button(L10n.tr("管理图层")) { dockTab = .layers }.controlSize(.small)
                    Spacer()
                }
                if draft.background.mascotRelativePath != nil {
                    HStack {
                        Text(L10n.tr("旧版角落挂件已保留兼容")).font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.tr("升级为自由图层"), action: convertLegacyMascotToSticker).controlSize(.mini)
                    }
                }
            }
            .id("bg.stickers")
        }
    }

    // MARK: - 2. 侧栏精调

    private var sidebarNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorCollapsibleSection(L10n.tr("位置、尺寸与容器"), sectionID: "sidebar.layout", activeFocusID: focusSectionID, defaultExpanded: true) {
                SettingsSegmentedPicker(
                    title: L10n.tr("侧栏位置"),
                    selection: $draft.layout.sidebarPosition,
                    options: OneBoardSidebarPosition.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                if draft.layout.sidebarPosition != .top {
                    PrecisionSliderRow(title: L10n.tr("侧栏宽度"), value: $draft.layout.sidebarWidth, range: 180...280, step: 2, defaultValue: 214, format: { "\(Int($0.rounded()))px" })
                }
                PrecisionSliderRow(title: L10n.tr("悬浮外边距"), value: $draft.sidebar.outerMargin, range: 0...28, step: 1, defaultValue: 16, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(title: L10n.tr("内部留白"), value: $draft.sidebar.innerPadding, range: 6...24, step: 1, defaultValue: 14, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(
                    title: L10n.tr("侧栏圆角"),
                    value: Binding(get: { draft.sidebar.cornerRadius ?? Double(InterfaceMetrics.cardRadius) }, set: { draft.sidebar.cornerRadius = $0 }),
                    range: 0...28,
                    step: 1,
                    defaultValue: Double(InterfaceMetrics.cardRadius),
                    format: { "\(Int($0.rounded()))px" }
                )
                PrecisionSliderRow(title: L10n.tr("边框粗细"), value: $draft.sidebar.borderWidth, range: 0...2.5, step: 0.5, defaultValue: 1.0, format: { String(format: "%.1fpx", $0) })
                OptionalPrecisionColorRow(
                    label: L10n.tr("边框颜色"),
                    hex: editingDarkPalette ? $draft.sidebar.darkBorderHex : $draft.sidebar.lightBorderHex,
                    fallbackHex: editingDarkPalette ? "#FFFFFF24" : "#FFFFFF47"
                )
            }
            .id("sidebar.layout")

            InspectorCollapsibleSection(L10n.tr("导航项与品牌标题"), sectionID: "sidebar.items", activeFocusID: focusSectionID, defaultExpanded: false) {
                PrecisionSliderRow(title: L10n.tr("项圆角"), value: $draft.sidebar.itemCornerRadius, range: 4...20, step: 1, defaultValue: 12, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(title: L10n.tr("项垂直留白"), value: $draft.sidebar.itemVerticalPadding, range: 4...14, step: 1, defaultValue: 8, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(title: L10n.tr("项间距"), value: $draft.sidebar.itemSpacing, range: 0...12, step: 1, defaultValue: 2, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(title: L10n.tr("图标尺寸"), value: $draft.sidebar.itemIconSize, range: 16...28, step: 1, defaultValue: 22, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(title: L10n.tr("导航字号"), value: $draft.sidebar.itemFontSize, range: 11...16, step: 0.5, defaultValue: 13, format: { String(format: "%.1fpx", $0) })
                Divider().opacity(0.35)
                Toggle(L10n.tr("显示品牌标题区"), isOn: $draft.sidebar.showBrandHeader).toggleStyle(.switch).controlSize(.small).font(.system(size: 11.5))
                HStack {
                    Text(L10n.tr("自定义品牌文案")).font(.system(size: 11.5))
                    Spacer()
                    TextField("OneBoard", text: Binding(
                        get: { draft.sidebar.brandTitle ?? "" },
                        set: { draft.sidebar.brandTitle = $0.isEmpty ? nil : $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                }
                PrecisionSliderRow(title: L10n.tr("品牌图标尺寸"), value: $draft.sidebar.brandIconSize, range: 28...56, step: 2, defaultValue: 42, format: { "\(Int($0.rounded()))px" })
            }
            .id("sidebar.items")

            InspectorCollapsibleSection(L10n.tr("独立侧栏外观"), sectionID: "sidebar.style", activeFocusID: focusSectionID, defaultExpanded: true) {
                Toggle(L10n.tr("启用独立侧栏配色"), isOn: $draft.sidebar.useIndependentStyle)
                    .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))

                if draft.sidebar.useIndependentStyle {
                    PrecisionColorRow(
                        label: L10n.tr("侧栏底色"),
                        hex: Binding(
                            get: { editingDarkPalette ? (draft.sidebar.darkBackgroundHex ?? draft.dark.accent) : (draft.sidebar.lightBackgroundHex ?? draft.light.accent) },
                            set: { if editingDarkPalette { draft.sidebar.darkBackgroundHex = $0 } else { draft.sidebar.lightBackgroundHex = $0 } }
                        )
                    )
                    OptionalPrecisionColorRow(
                        label: L10n.tr("渐变尾色"),
                        hex: editingDarkPalette ? $draft.sidebar.darkGradientEndHex : $draft.sidebar.lightGradientEndHex,
                        fallbackHex: editingDarkPalette ? "#0E4F78" : "#007CC2",
                        supportsOpacity: false
                    )
                    PrecisionColorRow(
                        label: L10n.tr("侧栏文字色"),
                        hex: Binding(
                            get: { editingDarkPalette ? (draft.sidebar.darkTextHex ?? "#FFFFFF") : (draft.sidebar.lightTextHex ?? "#FFFFFF") },
                            set: { if editingDarkPalette { draft.sidebar.darkTextHex = $0 } else { draft.sidebar.lightTextHex = $0 } }
                        )
                    )
                    SettingsDropdownPicker(
                        title: L10n.tr("选中条风格"),
                        selection: $draft.sidebar.activeItemStyle,
                        options: OneBoardSidebarActiveStyle.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 120,
                        compact: true
                    )
                    PrecisionColorRow(
                        label: L10n.tr("选中强调色"),
                        hex: Binding(
                            get: { editingDarkPalette ? (draft.sidebar.darkActiveAccentHex ?? draft.dark.accent) : (draft.sidebar.lightActiveAccentHex ?? draft.light.accent) },
                            set: { if editingDarkPalette { draft.sidebar.darkActiveAccentHex = $0 } else { draft.sidebar.lightActiveAccentHex = $0 } }
                        )
                    )
                    PrecisionSliderRow(title: L10n.tr("底色透明度"), value: $draft.sidebar.opacity, range: 0.2...1.0, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                    PrecisionSliderRow(title: L10n.tr("背景模糊度"), value: $draft.sidebar.blur, range: 0...24, step: 2, defaultValue: 0, format: { "\(Int($0.rounded()))px" })
                    PrecisionSliderRow(title: L10n.tr("阴影强度"), value: $draft.sidebar.shadowOpacity, range: 0...0.45, step: 0.02, defaultValue: 0.18, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                    PrecisionSliderRow(title: L10n.tr("阴影扩散"), value: $draft.sidebar.shadowRadius, range: 0...28, step: 2, defaultValue: 14, format: { "\(Int($0.rounded()))px" })
                }
            }
            .id("sidebar.style")
        }
    }

    // MARK: - 3. 卡片像素级精调

    private var cardNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            liveCardPreview

            InspectorCollapsibleSection(L10n.tr("基础外观与材质"), sectionID: "card.base", activeFocusID: focusSectionID, defaultExpanded: true) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(OneBoardCardStyle.allCases) { style in
                        let isSelected = draft.style.cardStyle == style
                        Button { draft.style.cardStyle = style } label: {
                            HStack(spacing: 6) {
                                Image(systemName: cardStyleIcon(style)).font(.system(size: 11.5))
                                Text(style.localizedTitle).font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                Spacer()
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? SettingsPalette.accent : Color.primary)
                            .background(isSelected ? SettingsPalette.accent.opacity(0.14) : SettingsPalette.hover.opacity(0.55), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                PrecisionSliderRow(
                    title: L10n.tr("卡片圆角"),
                    value: Binding(get: { draft.style.cardCornerRadius ?? Double(draft.style.cornerStyle.cardRadius) }, set: { draft.style.cardCornerRadius = $0 }),
                    range: 0...28,
                    step: 1,
                    defaultValue: Double(draft.style.cornerStyle.cardRadius),
                    format: { "\(Int($0.rounded()))px" }
                )
                PrecisionSliderRow(title: L10n.tr("边框粗细"), value: $draft.style.cardBorderWidth, range: 0...3.0, step: 0.5, defaultValue: 1.0, format: { String(format: "%.1fpx", $0) })
                PrecisionSliderRow(title: L10n.tr("底色透明度"), value: $draft.style.cardOpacity, range: 0.2...1.0, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("背景模糊度"), value: $draft.style.cardBlur, range: 0...24, step: 2, defaultValue: 0, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(title: L10n.tr("顶部内高光"), value: $draft.style.cardInnerHighlightOpacity, range: 0...0.6, step: 0.04, defaultValue: 0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionColorRow(label: L10n.tr("卡片底色"), hex: paletteBinding(\.surface))
                OptionalPrecisionColorRow(label: L10n.tr("卡片渐变尾色"), hex: $draft.style.cardGradientEndHex, fallbackHex: editingDarkPalette ? draft.dark.hover : draft.light.canvas)
                OptionalPrecisionColorRow(label: L10n.tr("独立边框色"), hex: $draft.style.cardBorderColorHex, fallbackHex: editingDarkPalette ? draft.dark.border : draft.light.border)
            }
            .id("card.base")

            InspectorCollapsibleSection(L10n.tr("彩条、角标与阴影"), sectionID: "card.decor", activeFocusID: focusSectionID, defaultExpanded: false) {
                OptionalPrecisionColorRow(label: L10n.tr("顶部彩条色"), hex: $draft.style.cardTopAccentHex, fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent, supportsOpacity: false)
                if draft.style.cardTopAccentHex != nil {
                    PrecisionSliderRow(title: L10n.tr("彩条高度"), value: $draft.style.cardTopAccentHeight, range: 2...8, step: 0.5, defaultValue: 3.0, format: { String(format: "%.1fpx", $0) })
                }
                HStack {
                    Text(L10n.tr("右上角标文字")).font(.system(size: 11.5))
                    Spacer()
                    TextField(L10n.tr("留空不显示"), text: Binding(
                        get: { draft.style.cardCornerBadge ?? "" },
                        set: { draft.style.cardCornerBadge = $0.isEmpty ? nil : $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                }
                PrecisionSliderRow(title: L10n.tr("阴影强度"), value: $draft.style.cardShadowOpacity, range: 0...0.45, step: 0.02, defaultValue: 0.08, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("阴影扩散"), value: $draft.style.cardShadowRadius, range: 0...28, step: 2, defaultValue: 12, format: { "\(Int($0.rounded()))px" })
                PrecisionColorRow(label: L10n.tr("阴影颜色"), hex: Binding(get: { draft.style.cardShadowHex ?? "#0D2947" }, set: { draft.style.cardShadowHex = $0 }))
            }
            .id("card.decor")

            InspectorCollapsibleSection(L10n.tr("排布、留白与分割线"), sectionID: "card.spacing", activeFocusID: focusSectionID, defaultExpanded: false) {
                SettingsSegmentedPicker(
                    title: L10n.tr("内容布局"),
                    selection: $draft.layout.contentLayout,
                    options: OneBoardContentLayout.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                SettingsSegmentedPicker(
                    title: L10n.tr("界面密度"),
                    selection: $draft.style.density,
                    options: OneBoardInterfaceDensity.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                PrecisionSliderRow(title: L10n.tr("行水平内边距"), value: $draft.style.cardRowHorizontalPadding, range: 10...32, step: 1, defaultValue: 20, format: { "\(Int($0.rounded()))px" })
                PrecisionSliderRow(title: L10n.tr("行垂直留白缩放"), value: $draft.style.cardRowVerticalPaddingScale, range: 0.6...1.6, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("分割线透明度"), value: $draft.style.cardDividerOpacity, range: 0...1.0, step: 0.05, defaultValue: 0.45, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("卡片间距"), value: $draft.style.cardSpacingScale, range: 0.6...1.5, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
            }
            .id("card.spacing")
        }
    }

    private var liveCardPreview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SettingsPalette.resolved(\.canvas, colorScheme: colorScheme, fallback: .underPageBackgroundColor))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L10n.tr("示例设置卡片")).font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Text(L10n.tr("200 条")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Divider().opacity(draft.style.cardDividerOpacity)
                HStack {
                    Text(L10n.tr("保留时长")).font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Text(L10n.tr("30 天")).font(.system(size: 11))
                }
            }
            .padding(12)
            .featureCardStyle()
            .padding(12)
        }
        .frame(height: 94)
    }

    // MARK: - 4. 控件精调

    private var controlsNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(L10n.tr("保存主题")) {}.buttonStyle(SettingsActionStyle(prominent: true)).allowsHitTesting(false)
                Button(L10n.tr("次要操作")) {}.buttonStyle(SettingsActionStyle(prominent: false)).allowsHitTesting(false)
                Spacer()
                Toggle("", isOn: .constant(true))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .scaleEffect(CGFloat(draft.style.toggleScale))
                    .tint(Color(nsColor: OneBoardThemeColorParser.nsColor(
                        fromHex: draft.style.toggleAccentHex ?? (editingDarkPalette ? draft.dark.accent : draft.light.accent),
                        fallback: .systemBlue
                    )))
                    .allowsHitTesting(false)
            }
            .padding(10)
            .background(SettingsPalette.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            InspectorCollapsibleSection(L10n.tr("主按钮与次按钮"), sectionID: "controls.button", activeFocusID: focusSectionID, defaultExpanded: true) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(OneBoardButtonStyle.allCases) { style in
                        let isSelected = draft.style.buttonStyle == style
                        Button { draft.style.buttonStyle = style } label: {
                            HStack {
                                Text(style.localizedTitle).font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                Spacer()
                                if isSelected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? SettingsPalette.accent : Color.primary)
                            .background(isSelected ? SettingsPalette.accent.opacity(0.14) : SettingsPalette.hover.opacity(0.55), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                SettingsSegmentedPicker(
                    title: L10n.tr("按钮形状"),
                    selection: $draft.style.buttonShape,
                    options: OneBoardButtonShape.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                .onChange(of: draft.style.buttonShape) { _, newShape in
                    if newShape == .pill { draft.style.buttonStyle = .pill }
                    else if draft.style.buttonStyle == .pill { draft.style.buttonStyle = .filled }
                }
                PrecisionSliderRow(
                    title: L10n.tr("像素圆角"),
                    value: Binding(get: { draft.style.buttonCornerRadius ?? Double(draft.style.buttonShape.cornerRadius) }, set: { draft.style.buttonCornerRadius = $0 }),
                    range: 0...24,
                    step: 1,
                    defaultValue: Double(draft.style.buttonShape.cornerRadius),
                    format: { "\(Int($0.rounded()))px" }
                )
                SettingsSegmentedPicker(
                    title: L10n.tr("按钮大小"),
                    selection: $draft.style.buttonSize,
                    options: OneBoardButtonSize.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                PrecisionSliderRow(title: L10n.tr("边框粗细"), value: $draft.style.buttonBorderWidth, range: 0...2.5, step: 0.5, defaultValue: 1.0, format: { String(format: "%.1fpx", $0) })
                PrecisionSliderRow(title: L10n.tr("按钮阴影"), value: $draft.style.buttonShadowOpacity, range: 0...0.35, step: 0.02, defaultValue: 0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("字号微调"), value: $draft.style.buttonFontSizeOffset, range: -2...4, step: 0.5, defaultValue: 0, format: { String(format: "%+.1fpt", $0) })
                Toggle(L10n.tr("按钮文字加粗"), isOn: $draft.style.buttonFontWeightBold).toggleStyle(.switch).controlSize(.small).font(.system(size: 11.5))
                PrecisionColorRow(label: L10n.tr("主强调色"), hex: paletteBinding(\.accent))
                PrecisionColorRow(label: L10n.tr("按钮文字色"), hex: paletteBinding(\.onAccent))
                OptionalPrecisionColorRow(label: L10n.tr("次按钮底色"), hex: $draft.style.secondaryButtonBgHex, fallbackHex: editingDarkPalette ? draft.dark.hover : draft.light.hover)
                OptionalPrecisionColorRow(label: L10n.tr("次按钮边框"), hex: $draft.style.secondaryButtonBorderHex, fallbackHex: editingDarkPalette ? draft.dark.border : draft.light.border)
            }
            .id("controls.button")

            InspectorCollapsibleSection(L10n.tr("下拉框与分段器"), sectionID: "controls.picker", activeFocusID: focusSectionID, defaultExpanded: false) {
                OptionalPrecisionColorRow(label: L10n.tr("下拉底色"), hex: $draft.style.dropdownBgHex, fallbackHex: editingDarkPalette ? draft.dark.surface : draft.light.surface)
                OptionalPrecisionColorRow(label: L10n.tr("下拉边框"), hex: $draft.style.dropdownBorderHex, fallbackHex: editingDarkPalette ? draft.dark.border : draft.light.border)
                PrecisionSliderRow(
                    title: L10n.tr("下拉圆角"),
                    value: Binding(get: { draft.style.dropdownCornerRadius ?? Double(InterfaceMetrics.controlRadius) }, set: { draft.style.dropdownCornerRadius = $0 }),
                    range: 0...20, step: 1, defaultValue: Double(InterfaceMetrics.controlRadius), format: { "\(Int($0.rounded()))px" }
                )
                Divider().opacity(0.35)
                OptionalPrecisionColorRow(label: L10n.tr("分段强调色"), hex: $draft.style.segmentedAccentHex, fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent)
                OptionalPrecisionColorRow(label: L10n.tr("分段底槽色"), hex: $draft.style.segmentedTrackBgHex, fallbackHex: editingDarkPalette ? draft.dark.hover : draft.light.hover)
                OptionalPrecisionColorRow(label: L10n.tr("分段选中文字"), hex: $draft.style.segmentedSelectedTextHex, fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent, supportsOpacity: false)
                PrecisionSliderRow(
                    title: L10n.tr("分段圆角"),
                    value: Binding(get: { draft.style.segmentedCornerRadius ?? Double(InterfaceMetrics.controlRadius) }, set: { draft.style.segmentedCornerRadius = $0 }),
                    range: 0...20, step: 1, defaultValue: Double(InterfaceMetrics.controlRadius), format: { "\(Int($0.rounded()))px" }
                )
            }
            .id("controls.picker")

            InspectorCollapsibleSection(L10n.tr("输入框与开关"), sectionID: "controls.input", activeFocusID: focusSectionID, defaultExpanded: false) {
                OptionalPrecisionColorRow(label: L10n.tr("输入框底色"), hex: $draft.style.inputBgHex, fallbackHex: editingDarkPalette ? draft.dark.hover : draft.light.hover)
                OptionalPrecisionColorRow(label: L10n.tr("输入框边框"), hex: $draft.style.inputBorderHex, fallbackHex: editingDarkPalette ? draft.dark.border : draft.light.border)
                OptionalPrecisionColorRow(label: L10n.tr("输入框聚焦框"), hex: $draft.style.inputFocusBorderHex, fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent)
                PrecisionSliderRow(
                    title: L10n.tr("输入框圆角"),
                    value: Binding(get: { draft.style.inputCornerRadius ?? Double(InterfaceMetrics.controlRadius) }, set: { draft.style.inputCornerRadius = $0 }),
                    range: 0...20, step: 1, defaultValue: Double(InterfaceMetrics.controlRadius), format: { "\(Int($0.rounded()))px" }
                )
                PrecisionSliderRow(title: L10n.tr("输入框高度"), value: $draft.style.inputHeight, range: 24...38, step: 1, defaultValue: 30, format: { "\(Int($0.rounded()))px" })
                Divider().opacity(0.35)
                OptionalPrecisionColorRow(label: L10n.tr("开关颜色"), hex: $draft.style.toggleAccentHex, fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent, supportsOpacity: false)
                PrecisionSliderRow(title: L10n.tr("开关缩放"), value: $draft.style.toggleScale, range: 0.8...1.2, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                accentPaletteGeneratorSection
            }
            .id("controls.input")
        }
    }

    // MARK: - 5. 字体与排版精调

    private var typographyNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("页眉标题预览"))
                    .font(OneBoardFontResolver.font(size: 15 * draft.style.fontScale * draft.style.pageTitleScale, weight: draft.style.headingWeightBold ? .bold : .semibold, style: draft.style))
                    .foregroundStyle(SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                Text(L10n.tr("分组标题"))
                    .font(OneBoardFontResolver.font(size: 12 * draft.style.fontScale * draft.style.sectionHeaderScale, weight: draft.style.headingWeightBold ? .bold : .semibold, style: draft.style))
                    .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                Text(L10n.tr("Aa Bb Cc · 正文示例"))
                    .font(OneBoardFontResolver.font(size: 12 * draft.style.fontScale, weight: draft.style.bodyFontWeight.swiftUIWeight, style: draft.style))
                    .tracking(CGFloat(draft.style.letterSpacing))
                    .foregroundStyle(SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                Text(L10n.tr("辅助说明文字示例"))
                    .font(OneBoardFontResolver.font(size: 11 * draft.style.fontScale * draft.style.captionScale, weight: draft.style.bodyFontWeight.swiftUIWeight, style: draft.style))
                    .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            InspectorCollapsibleSection(L10n.tr("字体家族与风格"), sectionID: "type.font", activeFocusID: focusSectionID, defaultExpanded: true) {
                HStack {
                    Text(L10n.tr("本机自定义字体")).font(.system(size: 11.5))
                    Spacer()
                    Button(draft.style.customFontFamily ?? L10n.tr("选择字体…")) {
                        showFontPicker = true
                    }
                    .controlSize(.small)
                    .popover(isPresented: $showFontPicker) {
                        FontFamilyPickerPopover(selectedFamily: $draft.style.customFontFamily) {
                            showFontPicker = false
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(OneBoardFontDesign.allCases) { design in
                        let isSelected = draft.style.fontDesign == design && draft.style.customFontFamily == nil
                        Button {
                            draft.style.customFontFamily = nil
                            draft.style.fontDesign = design
                        } label: {
                            HStack {
                                Text(design.localizedTitle).font(.system(size: 11.5, weight: isSelected ? .semibold : .medium, design: design.swiftUIDesign))
                                Spacer()
                                if isSelected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? SettingsPalette.accent : Color.primary)
                            .background(isSelected ? SettingsPalette.accent.opacity(0.14) : SettingsPalette.hover.opacity(0.55), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                SettingsSegmentedPicker(
                    title: L10n.tr("正文字重"),
                    selection: $draft.style.bodyFontWeight,
                    options: OneBoardFontWeightOption.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                PrecisionSliderRow(title: L10n.tr("字号缩放"), value: $draft.style.fontScale, range: 0.90...1.15, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("字间距"), value: $draft.style.letterSpacing, range: -0.5...2.5, step: 0.1, defaultValue: 0.0, format: { String(format: "%.1fpt", $0) })
                PrecisionSliderRow(title: L10n.tr("行高间距"), value: $draft.style.lineSpacing, range: 0...10, step: 0.5, defaultValue: 2.0, format: { String(format: "%.1fpt", $0) })
            }
            .id("type.font")

            InspectorCollapsibleSection(L10n.tr("四级排版层级"), sectionID: "type.scale", activeFocusID: focusSectionID, defaultExpanded: false) {
                Toggle(L10n.tr("标题加粗"), isOn: $draft.style.headingWeightBold).toggleStyle(.switch).controlSize(.small).font(.system(size: 11.5))
                PrecisionSliderRow(title: L10n.tr("页眉标题缩放"), value: $draft.style.pageTitleScale, range: 0.85...1.30, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("分组标题缩放"), value: $draft.style.sectionHeaderScale, range: 0.85...1.30, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("辅助说明缩放"), value: $draft.style.captionScale, range: 0.85...1.25, step: 0.05, defaultValue: 1.0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
            }
            .id("type.scale")

            InspectorCollapsibleSection(L10n.tr("主副文字颜色"), sectionID: "type.color", activeFocusID: focusSectionID, defaultExpanded: false) {
                OptionalPrecisionColorRow(label: L10n.tr("主文字色"), hex: optionalPaletteBinding(\.textPrimary), fallbackHex: editingDarkPalette ? "#F3F4F6" : "#111827", supportsOpacity: false)
                OptionalPrecisionColorRow(label: L10n.tr("次要文字色"), hex: optionalPaletteBinding(\.textSecondary), fallbackHex: editingDarkPalette ? "#9CA3AF" : "#6B7280", supportsOpacity: false)
            }
            .id("type.color")
        }
    }

    // MARK: - 6. 图标工坊

    private var iconNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorCollapsibleSection(L10n.tr("全局图标形态与配色"), sectionID: "icon.style", activeFocusID: focusSectionID, defaultExpanded: true) {
                SettingsSegmentedPicker(
                    title: L10n.tr("图标形态"),
                    selection: $draft.style.iconShape,
                    options: OneBoardIconShape.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                SettingsDropdownPicker(
                    title: L10n.tr("图标配色"),
                    selection: $draft.style.iconTintMode,
                    options: OneBoardIconTintMode.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    width: 130,
                    compact: true
                )
                PrecisionSliderRow(title: L10n.tr("圆角比例"), value: $draft.style.iconCornerRatio, range: 0...0.5, step: 0.02, defaultValue: 0.27, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                PrecisionSliderRow(title: L10n.tr("图标阴影"), value: $draft.style.iconShadowOpacity, range: 0...0.4, step: 0.02, defaultValue: 0, format: { "\(Int(($0 * 100).rounded()))%" }, displayScale: 100)
                if !draft.customIcons.isEmpty {
                    HStack {
                        Spacer()
                        Button(L10n.tr("全部还原")) { draft.customIcons.removeAll() }.controlSize(.small)
                    }
                }
            }
            .id("icon.style")

            InspectorCollapsibleSection(L10n.tr("逐项替换入口图标"), sectionID: "icon.list", activeFocusID: focusSectionID, defaultExpanded: true) {
                let iconTargets: [IconTargetItem] = [
                    IconTargetItem(id: "app.menubar", title: L10n.tr("菜单栏主图标"), defaultSymbol: "square.stack.3d.up", defaultColor: SettingsPalette.accent),
                    IconTargetItem(id: "app.menubar.calendar", title: L10n.tr("菜单栏日历图标"), defaultSymbol: "calendar", defaultColor: .red),
                    IconTargetItem(id: "app.menubar.macStatus", title: L10n.tr("菜单栏状态图标"), defaultSymbol: "gauge.with.dots.needle.bottom.50percent", defaultColor: .teal),
                    IconTargetItem(id: "app.menubar.network", title: L10n.tr("菜单栏网速图标"), defaultSymbol: "arrow.up.arrow.down", defaultColor: .cyan),
                    IconTargetItem(id: "app.brand", title: L10n.tr("左上角品牌图标"), defaultSymbol: "square.stack.3d.up.fill", defaultColor: SettingsPalette.accent),
                    IconTargetItem(id: "menuTool.capture", title: L10n.tr("浮窗 · 网络抓包"), defaultSymbol: "globe", defaultColor: .cyan),
                    IconTargetItem(id: "menuTool.tools", title: L10n.tr("浮窗 · 工具箱"), defaultSymbol: "curlybraces", defaultColor: .gray),
                    IconTargetItem(id: "menuTool.clipboard", title: L10n.tr("浮窗 · 剪贴板"), defaultSymbol: "doc.on.clipboard.fill", defaultColor: .indigo),
                    IconTargetItem(id: "menuTool.todo", title: L10n.tr("浮窗 · 待办列表"), defaultSymbol: "checklist", defaultColor: .green),
                    IconTargetItem(id: "menuTool.files", title: L10n.tr("浮窗 · 文件处理"), defaultSymbol: "square.stack.3d.up.fill", defaultColor: .blue),
                    IconTargetItem(id: "menuTool.apps", title: L10n.tr("浮窗 · 应用管理"), defaultSymbol: "square.grid.2x2.fill", defaultColor: .teal),
                    IconTargetItem(id: "menuTool.newFile", title: L10n.tr("浮窗 · 在桌面新建文件"), defaultSymbol: "doc.badge.plus", defaultColor: .orange),
                    IconTargetItem(id: "menuTool.history", title: L10n.tr("浮窗 · 截图历史"), defaultSymbol: "clock.arrow.circlepath", defaultColor: .blue),
                    IconTargetItem(id: "menuTool.search", title: L10n.tr("浮窗 · 快捷搜索"), defaultSymbol: "magnifyingglass", defaultColor: .indigo),
                    IconTargetItem(id: "menuTool.launchpad", title: L10n.tr("浮窗 · 启动台"), defaultSymbol: "square.grid.3x3.fill", defaultColor: .purple),
                    IconTargetItem(id: "menuTool.gateway", title: L10n.tr("浮窗 · 网关切换"), defaultSymbol: "network", defaultColor: .cyan),
                    IconTargetItem(id: "menuTool.more", title: L10n.tr("浮窗 · 更多工具"), defaultSymbol: "ellipsis.circle", defaultColor: .gray),
                    IconTargetItem(id: "menuTool.settings", title: L10n.tr("浮窗 · 设置"), defaultSymbol: "gearshape", defaultColor: .gray),
                ] + allPageDescriptors.map {
                    IconTargetItem(id: $0.id, title: $0.title, defaultSymbol: $0.systemImage, defaultColor: .indigo)
                }
                ForEach(iconTargets) { item in
                    Button { activeIconTarget = item } label: {
                        HStack(spacing: 8) {
                            OneBoardCustomIconView(targetID: item.id, defaultSymbol: item.defaultSymbol, defaultColor: item.defaultColor, size: 20)
                            Text(item.title).font(.system(size: 11.5)).lineLimit(1)
                            Spacer()
                            Text(draft.customIcons[item.id] != nil ? L10n.tr("已自定义") : L10n.tr("默认"))
                                .font(.system(size: 10))
                                .foregroundStyle(draft.customIcons[item.id] != nil ? SettingsPalette.accent : .secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(SettingsPalette.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .id("icon.list")
        }
    }

    private var accentPaletteGeneratorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("主色一键派生"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(["#009FE8", "#385CE0", "#10A37F", "#E63946", "#7C3AED", "#DB2777"], id: \.self) { hex in
                    Button { applyGeneratedPalette(from: hex) } label: {
                        Circle()
                            .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue)))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                ColorPicker("", selection: accentColorBinding, supportsOpacity: false).labelsHidden()
                Button(L10n.tr("派生色板")) {
                    let hex = editingDarkPalette ? draft.dark.accent : draft.light.accent
                    applyGeneratedPalette(from: hex)
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - CSS 编辑器

    private var cssEditorPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("style.css").font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                Spacer()
                Button(L10n.tr("复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cssText, forType: .string)
                    showStatus(L10n.tr("已复制 CSS"), isError: false)
                }
                .controlSize(.small)
                Button(L10n.tr("导入 .css")) { importCSSAction() }.controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.45)

            TextEditor(text: $cssText)
                .font(.system(size: 11.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .onChange(of: cssText) { _, newCSS in
                    cssDebounceTask?.cancel()
                    cssDebounceTask = Task {
                        try? await Task.sleep(for: .milliseconds(160))
                        guard !Task.isCancelled else { return }
                        let parsed = OneBoardCSSCompiler.parse(newCSS, onto: draft)
                        diagnostics = parsed.diagnostics
                        suppressCSSSync = true
                        draft = parsed.theme
                        suppressCSSSync = false
                    }
                }

            Divider().opacity(0.45)

            HStack(spacing: 6) {
                Image(systemName: diagnostics.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(diagnostics.isEmpty ? Color.green : Color.orange)
                Text(diagnostics.isEmpty
                     ? L10n.tr("CSS 语法正常，已实时应用")
                     : L10n.format("第 %@ 行：%@", String(diagnostics[0].line), diagnostics[0].message))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    // MARK: - 底部栏

    private var footerBar: some View {
        VStack(spacing: 8) {
            if let statusBanner {
                Text(statusBanner)
                    .font(.system(size: 11))
                    .foregroundStyle(statusIsError ? Color.red : SettingsPalette.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                Button(L10n.tr("导出分享包…")) { exportPackageAction() }.controlSize(.small)
                Spacer()
                Button(L10n.tr("取消")) {
                    themeManager.cancelDraft()
                    AppAppearance.applySaved()
                    onClose()
                }
                .controlSize(.small)
                if !themeManager.isBuiltinTheme(draft.id) {
                    Button(L10n.tr("另存为")) { saveAction(createCopy: true) }.controlSize(.small)
                }
                Button(L10n.tr("保存主题")) {
                    saveAction(createCopy: themeManager.isBuiltinTheme(draft.id))
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .controlSize(.small)
            }
        }
        .padding(12)
    }

    // MARK: - 辅助方法

    private func promoteOverrideToGlobal(_ ov: OneBoardElementStyleOverride, kind: LiveCanvasElementKind) {
        switch kind {
        case .settingsCard:
            if let r = ov.cornerRadius { draft.style.cardCornerRadius = r }
            if let bw = ov.borderWidth { draft.style.cardBorderWidth = bw }
            if let bc = ov.borderColorHex { draft.style.cardBorderColorHex = bc }
            if let op = ov.opacity { draft.style.cardOpacity = op }
            if let bl = ov.blur { draft.style.cardBlur = bl }
            if let bg = ov.backgroundHex {
                if editingDarkPalette { draft.dark.surface = bg } else { draft.light.surface = bg }
            }
            if let end = ov.backgroundEndHex { draft.style.cardGradientEndHex = end }
            if let ta = ov.topAccentHex { draft.style.cardTopAccentHex = ta }
            if let badge = ov.cornerBadge { draft.style.cardCornerBadge = badge }
            if let so = ov.shadowOpacity { draft.style.cardShadowOpacity = so }
            if let sr = ov.shadowRadius { draft.style.cardShadowRadius = sr }
        case .button, .primaryButton, .secondaryButton, .iconButton, .control:
            if let r = ov.cornerRadius { draft.style.buttonCornerRadius = r }
            if let bw = ov.borderWidth { draft.style.buttonBorderWidth = bw }
            if let so = ov.shadowOpacity { draft.style.buttonShadowOpacity = so }
            if let ac = ov.accentHex ?? ov.backgroundHex {
                if editingDarkPalette { draft.dark.accent = ac } else { draft.light.accent = ac }
            }
            if let tx = ov.textColorHex {
                if editingDarkPalette { draft.dark.onAccent = tx } else { draft.light.onAccent = tx }
            }
        case .sidebarContainer:
            if let r = ov.cornerRadius { draft.sidebar.cornerRadius = r }
            if let op = ov.opacity { draft.sidebar.opacity = op }
            if let bl = ov.blur { draft.sidebar.blur = bl }
            if let bg = ov.backgroundHex {
                draft.sidebar.useIndependentStyle = true
                if editingDarkPalette { draft.sidebar.darkBackgroundHex = bg } else { draft.sidebar.lightBackgroundHex = bg }
            }
        default:
            break
        }
        if let id = selectedTarget?.id {
            draft.elementOverrides.removeValue(forKey: id)
        }
        editScope = .global
        showStatus(L10n.tr("已同步至全局同类样式"), isError: false)
    }

    private func convertLegacyMascotToSticker() {
        guard let rel = draft.background.mascotRelativePath else { return }
        let x: Double = (draft.background.mascotPlacement == .bottomLeft) ? 0.14 : 0.86
        let y: Double = (draft.background.mascotPlacement == .topRight) ? 0.18 : 0.82
        let sticker = OneBoardCanvasSticker(
            name: L10n.tr("角落挂件"),
            kind: .image,
            value: rel,
            xRatio: x,
            yRatio: y,
            width: draft.background.mascotSize,
            opacity: draft.background.mascotOpacity,
            layer: .aboveContent
        )
        draft.stickers.append(sticker)
        draft.background.mascotRelativePath = nil
        selectedStickerID = sticker.id
        dockTab = .properties
    }

    private func mappedNode(for kind: LiveCanvasElementKind) -> LiveCanvasNode {
        switch kind {
        case .windowBackground, .pluginSlot, .statusBadge: return .background
        case .sidebarContainer, .sidebarItem, .sidebarGroupHeader, .brandHeader: return .sidebar
        case .settingsCard, .subCard, .cardRow, .divider, .themeSwatchCard, .swatchPreview: return .card
        case .sidebarSearch, .button, .primaryButton, .secondaryButton, .iconButton, .dropdown, .toggle, .input, .segmented, .control: return .controls
        case .pageHeaderBar, .pageHeader, .sectionHeader, .sectionFooter, .bodyText, .cardTitle, .cardSubtitle: return .typography
        case .icon, .sticker: return .icon
        }
    }

    private func mappedSectionID(for kind: LiveCanvasElementKind) -> String? {
        switch kind {
        case .windowBackground, .pluginSlot: return "bg.base"
        case .statusBadge: return "bg.status"
        case .sidebarContainer: return "sidebar.layout"
        case .sidebarItem, .sidebarGroupHeader, .brandHeader: return "sidebar.items"
        case .sidebarSearch, .input: return "controls.input"
        case .settingsCard, .subCard, .themeSwatchCard, .swatchPreview: return "card.base"
        case .cardRow, .divider: return "card.spacing"
        case .button, .primaryButton, .secondaryButton, .iconButton, .control: return "controls.button"
        case .dropdown, .segmented: return "controls.picker"
        case .toggle: return "controls.input"
        case .pageHeaderBar, .pageHeader, .sectionHeader, .sectionFooter, .bodyText, .cardTitle, .cardSubtitle: return "type.scale"
        case .icon: return "icon.style"
        case .sticker: return nil
        }
    }

    private func inferredKind(for elementID: String) -> LiveCanvasElementKind {
        if elementID.hasPrefix("pluginSlot:") { return .pluginSlot }
        if elementID.hasPrefix("subCard:") || elementID.contains(":subCard") { return .subCard }
        if elementID.contains(":swatch") { return .swatchPreview }
        if elementID.hasPrefix("pageHeader:icon:")
            || elementID.hasPrefix("sidebar:brand:icon")
            || elementID.hasPrefix("topbar:brand:icon")
            || elementID.hasPrefix("sidebar:icon:")
            || elementID.hasPrefix("topbar:icon:")
            || elementID.hasPrefix("sidebar:search:icon")
            || elementID.hasSuffix(":chevron") { return .icon }
        if elementID == "sidebar:brand:title" { return .cardTitle }
        if elementID.hasPrefix("sidebar:item:title:") || elementID.hasPrefix("topbar:item:title:") { return .bodyText }
        if elementID == "pageHeader:moreButton" { return .iconButton }
        if elementID.contains(":title") { return .cardTitle }
        if elementID.contains(":subtitle") || elementID.contains(":detail") { return .cardSubtitle }
        if elementID.hasPrefix("iconBtn:") || elementID.hasPrefix("pluginIconBtn:") || elementID.contains(":export") || elementID.contains(":delete") { return .iconButton }
        if elementID.contains("primaryButton") || elementID.contains("primaryBtn") { return .primaryButton }
        if elementID.contains("secondaryButton") || elementID.contains("secondaryBtn") { return .secondaryButton }
        if elementID.hasPrefix("card:") || elementID.hasPrefix("pluginCard:") { return .settingsCard }
        if elementID.hasPrefix("cardRow:") { return .cardRow }
        if elementID.hasPrefix("divider:") || elementID == "sidebar:divider" { return .divider }
        if elementID.hasPrefix("themeStudio:preset:") { return .themeSwatchCard }
        if elementID.hasPrefix("sidebar:brand") { return .brandHeader }
        if elementID.hasPrefix("sidebar:group:") { return .sidebarGroupHeader }
        if elementID.hasPrefix("sidebar:item:") || elementID.hasPrefix("topbar:item:") { return .sidebarItem }
        if elementID.hasPrefix("sidebar:search") { return .sidebarSearch }
        if elementID.hasPrefix("sidebar:") || elementID.hasPrefix("topbar:") { return .sidebarContainer }
        if elementID.hasPrefix("pageHeader:bar:") || elementID.hasPrefix("panelHeader:") { return .pageHeaderBar }
        if elementID.hasPrefix("sectionHeader:") { return .sectionHeader }
        if elementID.hasPrefix("sectionFooter:") { return .sectionFooter }
        if elementID.hasPrefix("pageHeader:") { return .pageHeader }
        if elementID.hasPrefix("label:") || elementID.hasPrefix("pluginLabel:") { return .bodyText }
        if elementID.hasPrefix("control:dropdown") || elementID.hasPrefix("pluginDropdown:") { return .dropdown }
        if elementID.hasPrefix("control:segmented") || elementID.hasPrefix("pluginSegmented:") { return .segmented }
        if elementID.hasPrefix("control:toggle") || elementID.hasPrefix("pluginToggle:") { return .toggle }
        if elementID.hasPrefix("icon:") || elementID.hasPrefix("pluginIcon:") { return .icon }
        if elementID.hasPrefix("status:") { return .statusBadge }
        return .button
    }

    private func cardStyleIcon(_ style: OneBoardCardStyle) -> String {
        switch style {
        case .bordered: return "square"
        case .flat: return "rectangle.fill"
        case .elevated: return "square.on.square"
        case .glass: return "sparkles.rectangle.stack"
        }
    }

    private var quickModePane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("主题主色")).font(.system(size: 12, weight: .semibold))
                    HStack {
                        ColorPicker("", selection: accentColorBinding, supportsOpacity: false).labelsHidden()
                        Text(editingDarkPalette ? L10n.tr("当前编辑暗色主色") : L10n.tr("当前编辑浅色主色"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(editingDarkPalette ? L10n.tr("切到浅色") : L10n.tr("切到暗色")) {
                            editingDarkPalette.toggle()
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                }
                .padding(12)
                .background(SettingsPalette.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("字体")).font(.system(size: 12, weight: .semibold))
                    HStack {
                        Button(draft.style.customFontFamily ?? L10n.tr("选择字体…")) {
                            showFontPicker = true
                        }
                        .buttonStyle(SettingsActionStyle())
                        .popover(isPresented: $showFontPicker) {
                            FontFamilyPickerPopover(selectedFamily: $draft.style.customFontFamily) {
                                showFontPicker = false
                            }
                        }
                        Spacer()
                        Button(L10n.tr("恢复默认")) {
                            draft.style.customFontFamily = nil
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11))
                    }
                }
                .padding(12)
                .background(SettingsPalette.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("卡片质感")).font(.system(size: 12, weight: .semibold))
                    PrecisionSliderRow(
                        title: L10n.tr("底色透明度"),
                        value: $draft.style.cardOpacity,
                        range: 0.2...1.0,
                        step: 0.05,
                        defaultValue: 1.0,
                        format: { "\(Int(($0 * 100).rounded()))%" },
                        displayScale: 100
                    )
                }
                .padding(12)
                .background(SettingsPalette.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.tr("图标与菜单弹窗")).font(.system(size: 12, weight: .semibold))
                    HStack(spacing: 8) {
                        Button(L10n.tr("替换菜单栏图标")) {
                            quickMode = false
                            dockTab = .properties
                            selectedNode = .icon
                        }
                        .buttonStyle(SettingsActionStyle())
                        Button(L10n.tr("预览菜单弹窗")) {
                            MenuBarManager.shared.showMainMenuPanel()
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                }
                .padding(12)
                .background(SettingsPalette.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(12)
        }
    }

    private var accentColorBinding: Binding<Color> {
        Binding(
            get: {
                let hex = editingDarkPalette ? draft.dark.accent : draft.light.accent
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
            },
            set: { newColor in
                let hex = OneBoardThemeColorParser.hexString(from: NSColor(newColor))
                if editingDarkPalette { draft.dark.accent = hex }
                else { draft.light.accent = hex }
            }
        )
    }

    private func paletteBinding(_ keyPath: WritableKeyPath<OneBoardThemePaletteTokens, String>) -> Binding<String> {
        Binding(
            get: { editingDarkPalette ? draft.dark[keyPath: keyPath] : draft.light[keyPath: keyPath] },
            set: { val in
                if editingDarkPalette { draft.dark[keyPath: keyPath] = val }
                else { draft.light[keyPath: keyPath] = val }
            }
        )
    }

    private func optionalPaletteBinding(_ keyPath: WritableKeyPath<OneBoardThemePaletteTokens, String?>) -> Binding<String?> {
        Binding(
            get: { editingDarkPalette ? draft.dark[keyPath: keyPath] : draft.light[keyPath: keyPath] },
            set: { val in
                if editingDarkPalette { draft.dark[keyPath: keyPath] = val }
                else { draft.light[keyPath: keyPath] = val }
            }
        )
    }

    private func applyGeneratedPalette(from hex: String) {
        let generated = OneBoardPaletteGenerator.generate(fromAccentHex: hex)
        draft.light = generated.light
        draft.dark = generated.dark
        draft.background.lightGradientStartHex = generated.background.lightGradientStartHex
        draft.background.lightGradientEndHex = generated.background.lightGradientEndHex
        draft.background.darkGradientStartHex = generated.background.darkGradientStartHex
        draft.background.darkGradientEndHex = generated.background.darkGradientEndHex
    }

    private func pickWallpaperImage(dark: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.title = dark ? L10n.tr("选择深色背景壁纸") : L10n.tr("选择浅色背景壁纸")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let rel = dark ? try themeManager.stageDraftDarkWallpaper(from: url) : try themeManager.stageDraftWallpaper(from: url)
            draft.background.kind = .wallpaper
            if dark { draft.background.darkWallpaperRelativePath = rel }
            else { draft.background.wallpaperRelativePath = rel }
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func pickCustomIconImage(for targetID: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .svg, .image]
        panel.allowsMultipleSelection = false
        panel.title = L10n.tr("选择自定义图标图片")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let rel = try themeManager.stageDraftIconImage(from: url, targetID: targetID)
            draft.customIcons[targetID] = OneBoardCustomIconSpec(kind: .image, value: rel)
            activeIconTarget = nil
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func importCSSAction() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "css") ?? .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        cssText = text
    }

    private func exportPackageAction() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip, .json, UTType(filenameExtension: "css") ?? .plainText]
        panel.nameFieldStringValue = "\(draft.id).obtheme.zip"
        panel.title = L10n.tr("导出主题分享包 (.obtheme.zip)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try themeManager.exportThemePackage(themeID: nil, to: url)
            showStatus(L10n.tr("主题分享包已导出"), isError: false)
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func saveAction(createCopy: Bool) {
        do {
            _ = try themeManager.saveDraft(name: draft.name, createCopy: createCopy)
            AppAppearance.applySaved()
            onClose()
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func showStatus(_ message: String, isError: Bool) {
        statusBanner = message
        statusIsError = isError
    }
}

private struct DockIconPickerPopover: View {
    let title: String
    let currentSpec: OneBoardCustomIconSpec?
    let onSelectSymbol: (String, String?) -> Void
    let onSelectEmoji: (String, String?) -> Void
    let onUpdateColor: (String?) -> Void
    let onPickImage: () -> Void
    let onReset: () -> Void

    @State private var symbolInput = ""
    @State private var emojiInput = ""
    @State private var selectedColorHex: String?

    private let curatedSymbols = [
        "sparkles", "star.fill", "heart.fill", "bolt.fill", "flame.fill", "leaf.fill",
        "moon.stars.fill", "sun.max.fill", "cloud.fill", "paperplane.fill", "folder.fill", "doc.text.fill",
        "terminal.fill", "curlybraces", "wand.and.stars", "paintbrush.fill", "slider.horizontal.3", "gearshape.fill",
        "cpu.fill", "network", "lock.shield.fill", "keyboard.fill", "tray.full.fill", "puzzlepiece.extension.fill",
    ]
    private let curatedEmojis = ["🔔", "🚪", "🥞", "🕰️", "🎒", "✨", "🚀", "🎨", "⚡️", "🔥", "🤖", "🌙"]
    private let curatedColors = ["#009FE8", "#E63946", "#FACC15", "#EC4899", "#10A37F", "#7C3AED"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                if currentSpec != nil {
                    Button(L10n.tr("恢复默认")) { onReset() }.controlSize(.small)
                }
            }
            HStack(spacing: 5) {
                Text(L10n.tr("底色")).font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(curatedColors, id: \.self) { hex in
                    Button {
                        selectedColorHex = hex
                        onUpdateColor(hex)
                    } label: {
                        Circle()
                            .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue)))
                            .frame(width: 15, height: 15)
                            .overlay(
                                Circle().strokeBorder(
                                    (selectedColorHex ?? currentSpec?.colorHex)?.uppercased() == hex ? Color.primary : Color.clear,
                                    lineWidth: 1.5
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                ColorPicker(
                    "",
                    selection: Binding(
                        get: { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: selectedColorHex ?? currentSpec?.colorHex ?? "#009FE8", fallback: .systemBlue)) },
                        set: { let hex = OneBoardThemeColorParser.hexString(from: NSColor($0)); selectedColorHex = hex; onUpdateColor(hex) }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
            }
            Divider().opacity(0.4)
            HStack(spacing: 6) {
                TextField(L10n.tr("输入 SF Symbol 名称"), text: $symbolInput).textFieldStyle(.roundedBorder)
                Button(L10n.tr("应用")) {
                    let s = symbolInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty { onSelectSymbol(s, selectedColorHex ?? currentSpec?.colorHex) }
                }.controlSize(.small)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 6), spacing: 6) {
                ForEach(curatedSymbols, id: \.self) { sym in
                    Button { onSelectSymbol(sym, selectedColorHex ?? currentSpec?.colorHex) } label: {
                        Image(systemName: sym).font(.system(size: 12)).frame(width: 24, height: 24)
                            .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
            Divider().opacity(0.4)
            HStack(spacing: 6) {
                TextField(L10n.tr("输入 Emoji"), text: $emojiInput).textFieldStyle(.roundedBorder)
                Button(L10n.tr("应用")) {
                    let e = emojiInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !e.isEmpty { onSelectEmoji(e, selectedColorHex ?? currentSpec?.colorHex) }
                }.controlSize(.small)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 6), spacing: 6) {
                ForEach(curatedEmojis, id: \.self) { emoji in
                    Button { onSelectEmoji(emoji, selectedColorHex ?? currentSpec?.colorHex) } label: {
                        Text(emoji).font(.system(size: 14)).frame(width: 24, height: 24)
                            .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
            Divider().opacity(0.4)
            Button(L10n.tr("选择本地图片 (PNG / SVG)…")) { onPickImage() }.frame(maxWidth: .infinity)
        }
        .padding(12)
        .frame(width: 242)
        .onAppear { selectedColorHex = currentSpec?.colorHex }
    }
}
