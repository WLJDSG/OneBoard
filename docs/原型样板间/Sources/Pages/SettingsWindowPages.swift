import SwiftUI

/// 1:1 还原 OneBoardApp.swift 的完整设置窗口（4 大分组 16 个真实 Tab，已上线基线）
struct SettingsWindowPrototypeView: View {
    @ObservedObject var state: PrototypeState
    @Namespace private var sidebarNamespace
    @State private var networkDemo: PrototypeSurface?
    @State private var previewHoldPanel = false
    @State private var defaultList = "系统默认"
    @State private var excludedLists: Set<String> = []
    private let reminderLists = ["提醒", "年度计划", "工作", "家庭", "旅行", "购物", "阅读", "学习"]

    private var reminderGroups: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("同步分组")
                Spacer()
                if !excludedLists.isEmpty {
                    Button("全部列表") { excludedLists.removeAll() }
                        .buttonStyle(.borderless)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                ForEach(reminderLists, id: \.self) { name in
                    let selected = !excludedLists.contains(name)
                    Button {
                        if !selected {
                            excludedLists.remove(name)
                        } else if excludedLists.count < reminderLists.count - 1 {
                            excludedLists.insert(name)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Color.blue).frame(width: 8, height: 8)
                            Text(name).lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? Color.blue : Color.secondary)
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(selected ? Color.blue.opacity(0.08) : Color.secondary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @FocusState private var installedSearchFocused: Bool
    @State private var holdKey = PhysicalHoldKey(58)?.label ?? "⌥"

    var body: some View {
        Group {
            if state.workspace {
                SettingsWorkspace(state: state) { tabContent }
            } else {
                baseline
            }
        }
        .sheet(isPresented: Binding(get: { !previewHoldPanel && state.editingKeycap != nil }, set: { if !$0 { state.editingKeycap = nil } })) {
            if let key = state.editingKeycap {
                ProtoQuickLaunchBindingSheet(state: state, keyLabel: key, initialTab: "网页") {
                    state.editingKeycap = nil
                }
            }
        }
        .sheet(isPresented: Binding(get: { state.pluginPendingInstallID != nil }, set: { if !$0 { state.pluginPendingInstallID = nil } })) {
            if let id = state.pluginPendingInstallID, let item = state.pluginItems.first(where: { $0.id == id }) {
                pluginInstallSheet(for: item)
            }
        }
        .sheet(isPresented: Binding(get: { state.pluginPendingUninstallID != nil }, set: { if !$0 { state.pluginPendingUninstallID = nil } })) {
            if let id = state.pluginPendingUninstallID, let item = state.pluginItems.first(where: { $0.id == id }) {
                pluginUninstallSheet(for: item)
            }
        }
        .sheet(isPresented: $state.showDeveloperSheet) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("开发者工具")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Button("完成") { state.showDeveloperSheet = false }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                }
                ScrollView {
                    pluginsDeveloperView
                }
                .scrollIndicators(.hidden)
                .hideAppKitScrollIndicators()
            }
            .padding(20)
            .frame(width: 680, height: 520)
        }
        .sheet(isPresented: Binding(get: { state.activeDetailPluginID != nil }, set: { if !$0 { state.activeDetailPluginID = nil } })) {
            if let id = state.activeDetailPluginID, let item = state.pluginItems.first(where: { $0.id == id }) {
                let sourceName = state.marketplaceSources.first(where: { $0.id == item.sourceID })?.name ?? "OneBoard 官方"
                VStack(spacing: 0) {
                    ProtoPluginDetailView(
                        item: item,
                        sourceName: sourceName,
                        isDownloading: state.downloadingPluginIDs.contains(item.id),
                        showRuntimeSwitch: item.isInstalled,
                        onInstall: {
                            if item.isOfficial {
                                state.installPlugin(item.id)
                            } else {
                                state.activeDetailPluginID = nil
                                state.pluginPendingInstallID = item.id
                            }
                        },
                        onToggleEnabled: {
                            state.togglePluginEnabled(item.id)
                        },
                        onUninstall: {
                            state.activeDetailPluginID = nil
                            state.pluginUninstallDeleteData = false
                            state.pluginPendingUninstallID = item.id
                        }
                    )
                    Divider().opacity(0.35)
                    HStack {
                        Spacer()
                        Button("完成") { state.activeDetailPluginID = nil }
                            .buttonStyle(SettingsActionStyle(prominent: true))
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
                .frame(width: 640, height: 580)
            }
        }
    }

    private var baseline: some View {
        HStack(spacing: 0) {
            // 1:1 还原真实左侧分组侧栏（宽度 214pt）
            VStack(alignment: .leading, spacing: 0) {
                ProtoWorkspaceSidebarBrand()
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(state.sidebarGroups, id: \.id) { group in
                            navigationGroup(group.id, title: group.title, tabs: group.tabs)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .hideAppKitScrollIndicators()

                Divider().opacity(0.45).padding(.top, 6)

                HStack(spacing: 6) {
                    if state.sidebarEditing {
                        Button("恢复默认") {
                            state.resetSidebarLayout()
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)

                        Spacer()

                        Button("完成") {
                            state.sidebarEditing = false
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        .controlSize(.small)
                    } else {
                        Button {
                            state.sidebarEditing = true
                        } label: {
                            Label("整理", systemImage: "line.3.horizontal.decrease")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            }
            .padding(14)
            .padding(.top, 10)
            .frame(width: CGFloat(state.figmaSidebarWidth))
            .featureCardStyle()
            .overlay {
                if state.figmaCanvasActive && state.figmaSelectedNode == "sidebar" {
                    figmaSelectionFrame(label: "sidebar · \(Int(state.figmaSidebarWidth)) × 728", showWidthHandle: true)
                }
            }
            .padding(.leading, 18)
            .padding(.vertical, 16)
            .onTapGesture {
                if state.figmaCanvasActive { state.figmaSelectedNode = "sidebar" }
            }

            // 右侧主内容区
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    SettingsBadgeIcon(
                        symbol: state.selectedSettingsTab.systemImage,
                        color: state.selectedSettingsTab.iconColor,
                        size: 28
                    )
                    Text(state.selectedSettingsTab.title)
                        .font(.system(size: 24, weight: .semibold))
                    Spacer()
                    if state.selectedSettingsTab == .hotkeys {
                        Button("预览绑定窗口") { previewHoldPanel = true }
                            .sheet(isPresented: $previewHoldPanel) {
                                VStack(spacing: 16) {
                                    HStack {
                                        Label("快捷键", systemImage: "keyboard").font(.headline)
                                        Spacer()
                                        Text(holdKey.hasPrefix("鼠标") ? "松开后可点击，点外部或按 Esc 关闭" : "松开 \(holdKey) 关闭").font(.caption).foregroundStyle(.secondary)
                                        Button("关闭") { previewHoldPanel = false }.keyboardShortcut(.cancelAction)
                                    }
                                    Text("左键执行，右键修改或解除绑定，点击未绑定键位添加绑定")
                                        .font(.callout).foregroundStyle(.secondary)
                                    keyboardGrid(overlay: true)
                                }
                                .padding(20).frame(width: 920)
                                .sheet(isPresented: Binding(get: { state.editingKeycap != nil }, set: { if !$0 { state.editingKeycap = nil } })) {
                                    if let key = state.editingKeycap { keycapBindingSheet(for: key) }
                                }
                            }
                        Toggle("模拟安全输入锁定", isOn: $state.secureInputLocked)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    } else if state.selectedSettingsTab == .plugins {
                        HStack(spacing: 8) {
                            SettingsSegmentedPicker(
                                selection: $state.pluginSectionTab,
                                options: ProtoPluginSectionTab.primaryTabs.map { SettingsPickerOption($0, $0.rawValue) },
                                compact: true
                            )
                            Menu {
                                Button("刷新当前源") {
                                    state.pluginToastMessage = "已刷新插件市场源"
                                }
                                Button("管理市场源…") {
                                    state.showcaseOverlay = "pluginSources"
                                }
                                Button("导入三方插件…") {
                                    state.pluginToastMessage = "选择本地插件目录或输入清单链接"
                                }
                                Divider()
                                Button("开发者工具（本地调试与日志）") {
                                    state.showDeveloperSheet = true
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .background(Color.primary.opacity(0.05), in: Circle())
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("更多选项与开发者工具")
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)
                .padding(.bottom, 14)

                tabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .overlay {
                        if state.figmaCanvasActive && state.figmaSelectedNode == "card" {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color(red: 0.05, green: 0.60, blue: 1.0), lineWidth: 1.5)
                                .overlay(alignment: .topLeading) {
                                    figmaNodeTag("card · radius: 12px · \(state.figmaCardStyle)")
                                        .offset(x: 8, y: -11)
                                }
                                .overlay(alignment: .topTrailing) {
                                    Circle()
                                        .fill(.white)
                                        .overlay(Circle().strokeBorder(Color(red: 0.05, green: 0.60, blue: 1.0), lineWidth: 1.5))
                                        .frame(width: 9, height: 9)
                                        .offset(x: -14, y: 14)
                                }
                                .padding(.horizontal, 26)
                                .padding(.top, 6)
                                .padding(.bottom, 22)
                                .allowsHitTesting(false)
                        }
                    }
            }
            .padding(.trailing, 10)
        }
        .overlay {
            if state.figmaCanvasActive {
                figmaLiveCanvasOverlay
            }
        }
        .overlay {
            showcaseOverlayView
        }

    }

    @ViewBuilder
    private var showcaseOverlayView: some View {
        if !state.showcaseOverlay.isEmpty {
            ZStack {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .onTapGesture { state.showcaseOverlay = "" }

                switch state.showcaseOverlay {
                case "hotkeyBindingWeb":
                    ProtoQuickLaunchBindingSheet(state: state, keyLabel: "W", initialTab: "网页") {
                        state.showcaseOverlay = ""
                    }
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SettingsPalette.border))
                    .shadow(color: Color.black.opacity(0.22), radius: 28, x: 0, y: 12)
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                case "hotkeyBindingFile":
                    ProtoQuickLaunchBindingSheet(state: state, keyLabel: "F", initialTab: "文件") {
                        state.showcaseOverlay = ""
                    }
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SettingsPalette.border))
                    .shadow(color: Color.black.opacity(0.22), radius: 28, x: 0, y: 12)
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                case "pluginSources":
                    ProtoMarketplaceSourcesSheet(state: state) {
                        state.showcaseOverlay = ""
                    }
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SettingsPalette.border))
                    .shadow(color: Color.black.opacity(0.22), radius: 28, x: 0, y: 12)
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                case "pluginDetail":
                    if let item = state.pluginItems.first(where: { $0.id == "com.oneboard.plugin.local-intelligence" }) ?? state.pluginItems.first {
                        VStack(spacing: 0) {
                            ProtoPluginDetailView(
                                item: item,
                                sourceName: "OneBoard 官方",
                                isDownloading: false,
                                showRuntimeSwitch: item.isInstalled,
                                onInstall: { state.installPlugin(item.id) },
                                onToggleEnabled: { state.togglePluginEnabled(item.id) },
                                onUninstall: { state.showcaseOverlay = "" }
                            )
                            Divider().opacity(0.35)
                            HStack {
                                Spacer()
                                Button("完成") { state.showcaseOverlay = "" }
                                    .buttonStyle(SettingsActionStyle(prominent: true))
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                        }
                        .frame(width: 640, height: 580)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SettingsPalette.border))
                        .shadow(color: Color.black.opacity(0.22), radius: 28, x: 0, y: 12)
                        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                    }

                case "icloud-conflict":
                    ProtoICloudConflictSheet { choice in
                        state.storageActionMessage = "已按「\(choice)」处理 iCloud 配置差异"
                        state.showcaseOverlay = ""
                    } onCancel: {
                        state.showcaseOverlay = ""
                    }
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SettingsPalette.border))
                    .shadow(color: Color.black.opacity(0.22), radius: 28, x: 0, y: 12)
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                default:
                    EmptyView()
                }
            }
        }
    }

    // MARK: - 真实窗口 Figma 实时画布覆盖层（原型预览）

    private func figmaNodeTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color(red: 0.05, green: 0.60, blue: 1.0), in: Capsule())
    }

    private func figmaAnchorDot() -> some View {
        Rectangle()
            .fill(.white)
            .overlay(Rectangle().strokeBorder(Color(red: 0.05, green: 0.60, blue: 1.0), lineWidth: 1.25))
            .frame(width: 6, height: 6)
    }

    private func figmaSelectionFrame(label: String, showWidthHandle: Bool = false) -> some View {
        let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)
        return ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(figmaBlue, lineWidth: 1.5)
                .allowsHitTesting(false)
            VStack {
                HStack {
                    figmaAnchorDot().offset(x: -3, y: -3)
                    Spacer()
                    figmaAnchorDot().offset(x: 3, y: -3)
                }
                Spacer()
                HStack {
                    figmaAnchorDot().offset(x: -3, y: 3)
                    Spacer()
                    figmaAnchorDot().offset(x: 3, y: 3)
                }
            }
            .allowsHitTesting(false)

            VStack {
                HStack {
                    figmaNodeTag(label).offset(x: 8, y: -11)
                    Spacer()
                }
                Spacer()
            }
            .allowsHitTesting(false)

            if showWidthHandle {
                HStack {
                    Spacer()
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(figmaBlue)
                        .frame(width: 5, height: 34)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white, lineWidth: 1))
                        .offset(x: 2.5)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    let next = min(280, max(180, state.figmaSidebarWidth + Double(value.translation.width)))
                                    state.figmaSidebarWidth = next
                                }
                        )
                }
            }
        }
    }

    private var figmaLiveCanvasOverlay: some View {
        let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)
        return ZStack {
            if state.figmaShowDockZones {
                // 顶部吸附热区
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: "dock.rectangle")
                        Text("拖至此处切换为顶部导航栏")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(figmaBlue)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(figmaBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(figmaBlue, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    )
                    .padding(.horizontal, 250)
                    .padding(.top, 56)
                    Spacer()
                }

                // 右侧吸附热区
                HStack {
                    Spacer()
                    VStack(spacing: 6) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 18))
                        Text("拖至右侧栏")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(figmaBlue)
                    .frame(width: 120)
                    .frame(maxHeight: .infinity)
                    .background(figmaBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(figmaBlue, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    )
                    .padding(.vertical, 64)
                    .padding(.trailing, 260)
                }
            }

            VStack(spacing: 0) {
                // 顶部极简 Figma 画布浮条
                HStack(spacing: 8) {
                    Circle().fill(figmaBlue).frame(width: 7, height: 7)
                    Text("主题画布")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("选中: \(state.figmaSelectedNode)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(SettingsPalette.hover, in: Capsule())

                    Divider().frame(height: 14)

                    Button(state.figmaShowDockZones ? "隐藏拖拽热区" : "拖拽换位热区") {
                        state.figmaShowDockZones.toggle()
                    }
                    .controlSize(.small)

                    Button("CSS 覆写") {
                        state.figmaShowCSSDrawer.toggle()
                    }
                    .buttonStyle(SettingsActionStyle(prominent: state.figmaShowCSSDrawer))
                    .controlSize(.small)

                    Button("导出 .obtheme.zip") {
                        state.pluginToastMessage = "已导出完整主题分享包"
                    }
                    .controlSize(.small)

                    Button("退出画布") {
                        state.figmaCanvasActive = false
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(figmaBlue.opacity(0.45), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.12), radius: 12, y: 4)
                .padding(.top, 10)

                Spacer()

                // 底部悬浮 CSS 覆写抽屉
                if state.figmaShowCSSDrawer {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "chevron.left.forwardslash.chevron.right")
                                .font(.system(size: 11))
                                .foregroundStyle(figmaBlue)
                            Text("style.css（实时双向覆写）")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            Spacer()
                            Label("语法正常 · 已实时应用", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.green)
                            Button {
                                state.figmaShowCSSDrawer = false
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        TextEditor(text: $state.figmaCSSCode)
                            .font(.system(size: 11.5, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(height: 128)
                            .padding(6)
                            .background(SettingsPalette.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .padding(12)
                    .frame(maxWidth: 680)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SettingsPalette.border))
                    .shadow(color: Color.black.opacity(0.18), radius: 18, y: 6)
                    .padding(.bottom, 16)
                }
            }

            // 右侧轻量悬浮检查器 HUD
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("节点检查器")
                            .font(.system(size: 11.5, weight: .semibold))
                        Spacer()
                        Text(state.figmaSelectedNode)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(figmaBlue)
                    }

                    HStack(spacing: 6) {
                        ForEach(["sidebar", "card", "button", "icon"], id: \.self) { node in
                            Button(node) {
                                state.figmaSelectedNode = node
                            }
                            .font(.system(size: 10.5, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                state.figmaSelectedNode == node ? figmaBlue.opacity(0.16) : SettingsPalette.hover,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                            .foregroundStyle(state.figmaSelectedNode == node ? figmaBlue : .secondary)
                            .buttonStyle(.plain)
                        }
                    }

                    Divider().opacity(0.45)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("侧栏位置与宽度").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            ForEach([("left", "左"), ("right", "右"), ("top", "顶")], id: \.0) { item in
                                Button(item.1) { state.figmaSidebarPosition = item.0 }
                                    .buttonStyle(FeatureSelectionStyle(selected: state.figmaSidebarPosition == item.0, horizontalPadding: 8))
                            }
                        }
                        HStack {
                            Slider(value: $state.figmaSidebarWidth, in: 180...280, step: 2)
                            Text("\(Int(state.figmaSidebarWidth))px")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("卡片与按钮").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            ForEach([("bordered", "边框"), ("elevated", "阴影"), ("glass", "玻璃")], id: \.0) { item in
                                Button(item.1) { state.figmaCardStyle = item.0 }
                                    .buttonStyle(FeatureSelectionStyle(selected: state.figmaCardStyle == item.0, horizontalPadding: 6))
                            }
                        }
                        Toggle("双列卡片网格", isOn: $state.figmaContentTwoColumn)
                            .font(.system(size: 11))
                    }

                    Button("替换图标 / 壁纸…") {
                        state.figmaSelectedNode = "icon"
                    }
                    .frame(maxWidth: .infinity)
                    .controlSize(.small)
                }
                .padding(12)
                .frame(width: 236)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SettingsPalette.border))
                .shadow(color: Color.black.opacity(0.16), radius: 16, y: 6)
                .padding(.trailing, 18)
            }
        }
    }

    @ViewBuilder
    private func navigationGroup(_ groupID: String, title: String, tabs: [ProtoSettingsTab]) -> some View {
        let visibleTabs = state.sidebarEditing ? tabs : tabs.filter { !state.hiddenSidebarTabs.contains($0) }
        if !visibleTabs.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 13)
                    .padding(.top, 10)
                    .padding(.bottom, 5)
                ForEach(visibleTabs) { tab in
                    if state.sidebarEditing {
                        let isHidden = state.hiddenSidebarTabs.contains(tab)
                        let isLocked = PrototypeState.coreLockedTabs.contains(tab)
                        HStack(spacing: 6) {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(state.styleSidebarIcon == "monochrome" ? Color.secondary : tab.iconColor)
                                .frame(width: 16)
                            Text(tab.title)
                                .font(.system(size: 12.5))
                                .foregroundStyle(isHidden ? .tertiary : .primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if isLocked {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            } else {
                                Button {
                                    state.toggleHidden(tab)
                                } label: {
                                    Image(systemName: isHidden ? "eye.slash" : "eye")
                                        .font(.system(size: 11))
                                        .foregroundStyle(isHidden ? Color.secondary : SettingsPalette.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            SettingsPalette.hover.opacity(tab == state.selectedSettingsTab ? 0.9 : 0.45),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    } else {
                        WorkspaceNavigationItem(
                            title: tab.title,
                            icon: tab.systemImage,
                            iconColor: state.styleSidebarIcon == "monochrome" ? nil : tab.iconColor,
                            selected: tab == state.selectedSettingsTab,
                            namespace: sidebarNamespace
                        ) {
                            state.selectedSettingsTab = tab
                        }
                        if tab == .files {
                            WorkspaceNavigationItem(
                                title: "应用管理", icon: "square.grid.2x2.fill",
                                iconColor: state.styleSidebarIcon == "monochrome" ? nil : .teal,
                                selected: false, namespace: sidebarNamespace
                            ) { state.surface = .appUninstaller }
                            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch state.selectedSettingsTab {
        case .menuLayout, .recordings, .memory:
            PanelDesigner(state: state)
        case .plugins:
            pluginsPage
        case .hotkeys:
            hotkeysPage
        case .history:
            // 1:1 还原真实 HistorySettingsView.swift
            SettingsForm {
                Section {
                    SettingsDropdownPicker(
                        title: "历史记录容量",
                        selection: $state.clipboardMaxItems,
                        options: [
                            SettingsPickerOption(100, "100 条"),
                            SettingsPickerOption(200, "200 条（默认）"),
                            SettingsPickerOption(500, "500 条"),
                            SettingsPickerOption(1000, "1000 条"),
                        ]
                    )
                    SettingsDropdownPicker(
                        title: "保留时长",
                        selection: $state.clipboardRetentionDays,
                        options: [
                            SettingsPickerOption(7, "7 天"),
                            SettingsPickerOption(14, "14 天"),
                            SettingsPickerOption(30, "30 天（默认）"),
                            SettingsPickerOption(90, "90 天"),
                            SettingsPickerOption(-1, "永久"),
                        ]
                    )
                } header: { Text("剪贴板历史") }

                Section {
                    SettingsDropdownPicker(
                        title: "保留时长",
                        selection: $state.screenshotRetentionDays,
                        options: [
                            SettingsPickerOption(7, "7 天"),
                            SettingsPickerOption(30, "30 天（默认）"),
                            SettingsPickerOption(90, "90 天"),
                            SettingsPickerOption(-1, "永久保留"),
                        ]
                    )
                    SettingsDropdownPicker(
                        title: "最多保留条数",
                        selection: $state.screenshotMaxCount,
                        options: [
                            SettingsPickerOption(50, "50 条"),
                            SettingsPickerOption(100, "100 条（默认）"),
                            SettingsPickerOption(200, "200 条"),
                            SettingsPickerOption(500, "500 条"),
                        ]
                    )
                } header: { Text("截图与录屏历史") }
            }
        case .translation:
            // 1:1 还原真实 TranslationSettingsView.swift
            SettingsForm {
                Section {
                    SettingsDropdownPicker(
                        title: "翻译源语言",
                        selection: $state.translationSourceLang,
                        options: ["自动检测", "简体中文", "繁体中文", "英语", "日语", "韩语"].map { SettingsPickerOption($0, $0) }
                    )
                    SettingsDropdownPicker(
                        title: "翻译目标语言",
                        selection: $state.translationTargetLang,
                        options: ["简体中文", "繁体中文", "英语", "日语", "韩语"].map { SettingsPickerOption($0, $0) }
                    )
                    SettingsDropdownPicker(
                        title: "OCR 识别语言",
                        selection: $state.ocrLanguage,
                        options: ["中文（简体）", "中文（繁体）", "英文", "日文"].map { SettingsPickerOption($0, $0) }
                    )
                } header: { Text("语言偏好") }

                Section {
                    SettingsDropdownPicker(
                        title: "翻译服务",
                        selection: $state.translationService,
                        options: ["Apple 翻译", "Google 翻译", "AI 翻译"].map { SettingsPickerOption($0, $0) }
                    )
                } header: { Text("翻译服务") }

                Section {
                    SettingsDropdownPicker(
                        title: "文字识别服务",
                        selection: $state.ocrService,
                        options: ["Apple Vision（离线）", "AI 识别"].map { SettingsPickerOption($0, $0) }
                    )
                } header: { Text("文字识别") }
            }
        case .schedule:
            SettingsForm {
                if state.available("calendar") {
                    Section {
                        SettingsSegmentedPicker(
                            title: "每周开始于",
                            selection: $state.calendarWeekStart,
                            options: ["周日", "周一"].map { SettingsPickerOption($0, $0) }
                        )
                        Toggle("在菜单栏显示日程", isOn: $state.calendarShowInMenuBar)
                        Toggle("同步系统日历", isOn: $state.calendarSyncApple)
                    } header: { Text("日历") }
                }

                if state.available("todo") {
                    Section {
                        SettingsDropdownPicker(
                            title: "历史保留天数",
                            selection: $state.todoRetentionDays,
                            options: [
                                SettingsPickerOption(7, "7 天"),
                                SettingsPickerOption(14, "14 天"),
                                SettingsPickerOption(30, "30 天"),
                                SettingsPickerOption(90, "90 天"),
                                SettingsPickerOption(-1, "永久（默认）"),
                            ]
                        )
                        Toggle("到期提醒通知", isOn: $state.todoNotifyEnabled)
                        Toggle("同步系统提醒事项", isOn: $state.todoSyncReminders)
                        if state.todoSyncReminders {
                            SettingsDropdownPicker(
                                title: "默认新建列表",
                                selection: $defaultList,
                                options: (["系统默认"] + reminderLists).map { SettingsPickerOption($0, $0) }
                            )
                            reminderGroups
                                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                        }
                    } header: { Text("待办") }
                }
            }
        case .files, .contextMenu:
            filesAndFinderPage
        case .launcher, .mouseScrolling:
            // 合并页：启动器（快捷搜索 + 启动台）+ 鼠标滚动
            SettingsForm {
                if state.available("launcher") {
                    Section {
                        Toggle("启用快捷搜索", isOn: $state.commandPaletteEnabled)
                        if state.commandPaletteEnabled {
                            Toggle("替代系统聚焦搜索（⌘Space）", isOn: $state.replaceSpotlightEnabled)
                            Toggle("搜索本机文件（支持 f / file 前缀）", isOn: $state.fileSearchEnabled)
                            if state.fileSearchEnabled {
                                SettingsDropdownPicker(
                                    title: "搜索范围",
                                    selection: $state.fileSearchScope,
                                    options: ["主目录（~）", "桌面与文稿", "自定义目录"].map { SettingsPickerOption($0, $0) }
                                )
                            }
                            Toggle("搜索浏览器标签页（支持 tab / t 前缀）", isOn: $state.browserTabSearchEnabled)
                            LabeledContent("终端命令速查（sh / cmd）") {
                                Text("本地模板 + AI 生成与静态高危拦截")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } header: { Text("快捷搜索") }
                }

                if state.available("launcher") {
                    Section {
                        Toggle("启用全屏启动台", isOn: $state.launchpadEnabled)
                        if state.launchpadEnabled {
                            Toggle("触控板四指 / 五指捏合打开", isOn: $state.pinchEnabled)
                        }
                    } header: { Text("全屏启动台") }
                }

                if state.available("mouse-scrolling") {
                    Section {
                        Toggle("启用鼠标滚动调整", isOn: $state.mouseScrollMasterEnabled)
                        if state.mouseScrollMasterEnabled {
                            Toggle("平滑滚动", isOn: $state.smoothScrollEnabled)
                            Toggle("反转滚轮方向", isOn: $state.reverseScrollEnabled)
                            SettingsSegmentedPicker(
                                title: "手感预设",
                                selection: $state.mouseScrollPreset,
                                options: ["柔和", "标准", "跟手"].map { SettingsPickerOption($0, $0) },
                                compact: true
                            )
                            DisclosureGroup("高级参数", isExpanded: $state.showMouseScrollAdvanced) {
                                VStack(spacing: 10) {
                                    HStack {
                                        Text("最短步长").font(.system(size: 12)).frame(width: 68, alignment: .leading)
                                        Slider(value: $state.scrollMinStep, in: 1...100, step: 1)
                                        Text("\(Int(state.scrollMinStep)) px").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                                    }
                                    HStack {
                                        Text("速度增益").font(.system(size: 12)).frame(width: 68, alignment: .leading)
                                        Slider(value: $state.scrollSpeed, in: 0.1...5.0, step: 0.1)
                                        Text(String(format: "%.1fx", state.scrollSpeed)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                                    }
                                    HStack {
                                        Text("持续时间").font(.system(size: 12)).frame(width: 68, alignment: .leading)
                                        Slider(value: $state.scrollDuration, in: 0.1...2.0, step: 0.05)
                                        Text(String(format: "%.2fs", state.scrollDuration)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                                    }
                                    HStack {
                                        Spacer()
                                        Button("恢复默认参数") {
                                            state.scrollMinStep = 24; state.scrollSpeed = 1.6; state.scrollDuration = 0.45
                                        }
                                        .buttonStyle(SettingsActionStyle())
                                        .controlSize(.small)
                                    }
                                }
                                .padding(.top, 6)
                            }
                        }
                    } header: { Text("鼠标滚动") }
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                }
            }
        case .macStatus:
            SettingsForm {
                Section {
                    HStack(spacing: 10) {
                        Text("菜单栏效果预览")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(SettingsPalette.accent)
                            Text(state.macStatusMenuMode == "上传 / 下载速度"
                                 ? "↑ 1.2 MB/s  ↓ 8.4 MB/s"
                                 : (state.macStatusMenuMode == "CPU 使用率" ? "CPU 18%" : "内存 14.2 / 24 GB"))
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                        .opacity(state.macStatusShowInMenuBar ? 1 : 0.45)
                    }
                    Toggle("在菜单栏显示 Mac 状态", isOn: $state.macStatusShowInMenuBar)
                    if state.macStatusShowInMenuBar {
                        SettingsSegmentedPicker(
                            title: "显示指标",
                            selection: $state.macStatusMenuMode,
                            options: ["上传 / 下载速度", "CPU 使用率", "内存使用率"].map { SettingsPickerOption($0, $0) },
                            compact: true
                        )
                    }
                } header: { Text("菜单栏监控") }
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                Section {
                    Toggle("USB / Wi-Fi 读取已配对 iPhone / iPad", isOn: $state.usbWiFiBatteryEnabled)
                    Toggle("低电量提醒通知", isOn: $state.lowBatteryAlertEnabled)
                    if state.lowBatteryAlertEnabled {
                        SettingsSegmentedPicker(
                            title: "提醒阈值",
                            selection: $state.lowBatteryThreshold,
                            options: [15, 20, 30].map { SettingsPickerOption($0, "\($0)%") },
                            compact: true
                        )
                    }
                    HStack {
                        Text("iPhone / iPad 快捷指令同步")
                            .font(.system(size: 13))
                        Spacer()
                        Button("配置") {}
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)
                    }
                } header: { Text("多设备电量") }
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            }
        case .gateway:
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if state.workspace {
                        SettingsCard {
                            HStack {
                                Label("网络工具", systemImage: "network")
                                Spacer()
                                if state.available("network-capture") { Button("网络抓包") { networkDemo = .networkAndCapture } }
                                Button("远程桌面") { networkDemo = .remoteDesktop }
                            }.padding(14)
                        }
                        .sheet(item: $networkDemo) { surface in
                            VStack {
                                HStack { Text(surface.shortTitle); Spacer(); Button("完成") { networkDemo = nil } }
                                if surface == .remoteDesktop { RemoteDesktopPrototypeView(state: state) }
                                else { NetworkCaptureMockDiffPrototypeView(state: state) }
                            }.padding().frame(width: 1000, height: 700)
                        }
                    }
                    if state.available("gateway") {
                        SettingsCard {
                            HStack(spacing: 12) {
                                Circle().fill(Color.teal).frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text("代理网关").font(.system(size: 14, weight: .semibold))
                                        Text("Wi-Fi · en0").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                                            .padding(.horizontal, 7).padding(.vertical, 2)
                                            .background(Color.primary.opacity(0.05), in: Capsule())
                                    }
                                    Text("本机 192.168.31.147  ·  网关 192.168.31.3  ·  DNS 192.168.31.3")
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("刷新") {}
                                    .buttonStyle(SettingsActionStyle())
                            }
                            .padding(14)
                        }
                        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                        SettingsCard {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("网关配置").font(.system(size: 14, weight: .semibold))
                                    Text("2").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                    Spacer()
                                    Button("+ 新增网关") {}.buttonStyle(SettingsActionStyle(prominent: true))
                                }
                                gatewayProfileRow("国内网关", "网关 192.168.31.1 · DNS 192.168.31.1", active: state.selectedGateway.contains("10.0.1.1") == false && state.selectedGateway.contains("192.168.31.1")) {
                                    state.selectedGateway = "国内网关 (192.168.31.1)"
                                }
                                gatewayProfileRow("代理网关", "网关 192.168.31.3 · DNS 192.168.31.3", active: state.selectedGateway.contains("10.0.1.1") || state.selectedGateway.contains("192.168.31.3")) {
                                    state.selectedGateway = "代理网关 (192.168.31.3)"
                                }
                            }
                            .padding(14)
                        }
                        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        case .aiModels:
            SettingsForm {
                Section {
                    SettingsDropdownPicker(
                        title: "当前激活配置",
                        selection: $state.selectedAIProfile,
                        options: [
                            SettingsPickerOption("Claude Code · Anthropic 官方", "Claude Code · Anthropic 官方"),
                            SettingsPickerOption("Codex · OpenAI 工作区", "Codex · OpenAI 工作区"),
                            SettingsPickerOption("Antigravity · Gemini 2.5", "Antigravity · Gemini 2.5"),
                        ]
                    )
                    LabeledContent("内置 Rust 代理") { Text("运行中 · 协议转换与本机 Token 统计") }
                } header: { Text("Agent 客户端模型切换") }
            }
        case .aiAccounts:
            SettingsForm {
                Section {
                    LabeledContent("OpenAI Codex") { Text("已授权 2 个工作区 · 7 天额度 92%") }
                    LabeledContent("Google / Antigravity") { Text("已同步本地登录态 · 5h 75% / 7d 45%") }
                    LabeledContent("DeepSeek") { Text("API 余额 ¥ 48.20 · 源站实时查询") }
                    LabeledContent("WorkBuddy") { Text("固定积分 100 · 今日已自动签到 +100") }
                } header: { Text("官方账号与 API 供应商") }
            }
        case .intelligence:
            SettingsForm {
                Section {
                    Toggle("开启回想与本地知识库", isOn: $state.kbRecordingEnabled)
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("18 条知识 · 4534 份文件 · 语义索引中 7%")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    SettingsDropdownPicker(
                        title: "推理方式",
                        selection: $state.kbEngineMode,
                        options: ["仅在本机（MLX）", "自动混合", "云端 AI"].map { SettingsPickerOption($0, $0) }
                    )
                    SettingsDropdownPicker(
                        title: "语义嵌入模型",
                        selection: $state.kbEmbeddingModel,
                        options: ["bge-small-zh-v1.5（已就绪）", "bge-base-zh-v1.5", "bge-small-en-v1.5"].map { SettingsPickerOption($0, $0) }
                    )
                    SettingsDropdownPicker(
                        title: "推理生成模型",
                        selection: $state.kbGenerationModel,
                        options: ["Qwen2.5-3B-4bit（推荐 · 已就绪）", "Qwen2.5-1.5B-4bit", "Qwen2.5-0.5B-4bit"].map { SettingsPickerOption($0, $0) }
                    )
                } header: { Text("本地模型与状态") }

                Section {
                    SettingsDropdownPicker(
                        title: "全盘文件索引范围",
                        selection: $state.kbFileScopeMode,
                        options: ["整个主目录（~）", "桌面 / 文稿 / 下载", "自定义目录"].map { SettingsPickerOption($0, $0) }
                    )
                    Toggle("包含代码与配置", isOn: $state.kbIncludeCodeFiles)
                    HStack {
                        Text("存储与保留周期").font(.system(size: 13, weight: .medium))
                        Spacer()
                        Button("前往数据与备份") { state.selectedSettingsTab = .storage }
                    }
                } header: { Text("文件索引与数据管理") }

                Section {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("保存目录").font(.system(size: 13, weight: .medium))
                            Text(state.webArchiveDirectory.isEmpty ? "未配置（首次归档时引导选择）" : state.webArchiveDirectory)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(state.webArchiveDirectory.isEmpty ? .orange : .secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("选择目录…") {
                            if state.webArchiveDirectory == "~/Documents/OneBoard 网页归档" {
                                state.webArchiveDirectory = "~/Obsidian/WebClips"
                            } else if state.webArchiveDirectory == "~/Obsidian/WebClips" {
                                state.webArchiveDirectory = ""
                            } else {
                                state.webArchiveDirectory = "~/Documents/OneBoard 网页归档"
                            }
                        }
                        if !state.webArchiveDirectory.isEmpty {
                            Button { } label: {
                                Image(systemName: "folder")
                            }
                            .help("在 Finder 中打开")
                        }
                    }
                    HStack(spacing: 8) {
                        Text("触发方式").font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text("⌘Space 输入 clip").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
                        Button("配置快捷键") { state.selectedSettingsTab = .hotkeys }
                        Button("预览提示") {
                            state.webArchiveToastState = "done"
                            state.surface = .screenMemory
                            state.kbActiveTab = "回想"
                        }
                    }
                } header: { Text("网页离线归档") }
            }
        case .appearance:
            AppearanceThemePrototypePage(state: state)
        case .samplePlugin:
            SamplePluginSchemaPrototypePage(state: state)
        case .appSettings, .about:
            // 合并页：通用（外观 / 语言 / 启动）+ 关于与更新
            SettingsForm {
                if state.workspace && state.available("app-uninstaller") {
                    Section {
                        Toggle("应用移入废纸篓时扫描残留", isOn: $state.uninstallAutoDetect).toggleStyle(WorkspaceSwitch())
                    } header: { Text("应用卸载") }
                }
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("外观").font(.system(size: 13, weight: .semibold))
                        HStack(spacing: 10) {
                            ForEach([("跟随系统", "desktopcomputer"), ("浅色", "sun.max"), ("深色", "moon")], id: \.0) { item in
                                Button {
                                    state.appAppearanceMode = item.0
                                    if item.0 == "深色" { state.darkMode = true }
                                    if item.0 == "浅色" { state.darkMode = false }
                                } label: {
                                    Label(item.0, systemImage: item.1).frame(maxWidth: .infinity)
                                }
                                .buttonStyle(SettingsActionStyle(prominent: state.appAppearanceMode == item.0))
                            }
                        }
                    }
                }
                Section {
                    SettingsDropdownPicker(
                        title: "界面语言",
                        selection: $state.appLanguage,
                        options: ["简体中文", "繁體中文", "English"].map { SettingsPickerOption($0, $0) }
                    )
                    Toggle("开机自启", isOn: $state.launchAtLogin)
                } header: { Text("语言与启动") }

                Section {
                    HStack(spacing: 14) {
                        SettingsBadgeIcon(symbol: "square.stack.3d.up.fill", color: SettingsPalette.accent, size: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text("OneBoard")
                                    .font(.system(size: 16, weight: .bold))
                                Text("v\(state.appVersion)")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(SettingsPalette.accent.opacity(0.08), in: Capsule())
                                Text("已是最新版本")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(Color.green.opacity(0.12), in: Capsule())
                            }
                            Text("一个轻巧、专注的 macOS 效率工具")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("更新日志") {}
                            .buttonStyle(SettingsActionStyle())
                        Button("检查更新") {}
                            .buttonStyle(SettingsActionStyle(prominent: true))
                    }
                    .padding(.vertical, 4)

                    Toggle("自动检查更新", isOn: $state.autoCheckUpdates)
                } header: { Text("关于与更新") }
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            }
        case .authorization:
            SettingsForm {
                Section {
                    LabeledContent("辅助功能") { Text("已授权").foregroundStyle(.green) }
                    LabeledContent("屏幕录制") { Text("已授权").foregroundStyle(.green) }
                    LabeledContent("通知与日历") { Text("已授权").foregroundStyle(.green) }
                    HStack(spacing: 10) {
                        SettingsBadgeIcon(symbol: "location.fill", color: SettingsPalette.accent, size: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("定位服务").fontWeight(.medium)
                            Text("日历天气 · 自动识别所在城市").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(state.weatherLocationGranted ? "已授权" : "未请求")
                            .foregroundStyle(state.weatherLocationGranted ? Color.green : Color.secondary)
                        if !state.weatherLocationGranted {
                            Button("申请授权") { state.weatherLocationGranted = true }
                                .buttonStyle(SettingsActionStyle())
                        }
                    }.prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                    LabeledContent("文件夹快速查看扩展") { Text("由 macOS 系统设置管理").foregroundStyle(.secondary) }
                    LabeledContent("输入监控") { Text("不需要（严格遵守零输入监控红线）").foregroundStyle(.secondary) }
                } header: { Text("系统权限与扩展") }
            }
        case .storage, .iCloud:
            // 1:1 还原真实 StorageManagementSettingsView（本机数据）+ CloudSyncSettingsView（iCloud 备份）合并页
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsCard {
                        VStack(alignment: .leading, spacing: 12) {
                            let total = max(1, state.dbSizeMB + state.screenshotSizeMB + state.recallImageSizeMB + state.localModelSizeMB + state.captureSizeMB + state.cacheSizeMB)
                            HStack(alignment: .firstTextBaseline) {
                                Text("本机数据")
                                    .font(.system(size: 14, weight: .semibold))
                                Spacer()
                                Text(String(format: "%.2f GB", total / 1024))
                                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                            }

                            GeometryReader { geo in
                                HStack(spacing: 2) {
                                    RoundedRectangle(cornerRadius: 4).fill(Color.blue)
                                        .frame(width: max(6, geo.size.width * (state.dbSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.indigo)
                                        .frame(width: max(6, geo.size.width * (state.screenshotSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.purple)
                                        .frame(width: max(6, geo.size.width * (state.recallImageSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.orange)
                                        .frame(width: max(6, geo.size.width * (state.localModelSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.teal)
                                        .frame(width: max(6, geo.size.width * (state.captureSizeMB / total)))
                                    RoundedRectangle(cornerRadius: 4).fill(Color.gray.opacity(0.6))
                                        .frame(width: max(6, geo.size.width * (state.cacheSizeMB / total)))
                                }
                            }
                            .frame(height: 8)
                            .clipShape(Capsule())

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                                storageLegend("主数据库", state.dbSizeMB, .blue)
                                storageLegend("截图与录屏", state.screenshotSizeMB, .indigo)
                                storageLegend("回想原图", state.recallImageSizeMB, .purple)
                                storageLegend("本地模型", state.localModelSizeMB, .orange)
                                storageLegend("抓包与缓存", state.captureSizeMB + state.cacheSizeMB, .teal)
                            }

                            Divider().opacity(0.45)

                            HStack(spacing: 8) {
                                Button("打开目录") { state.storageActionMessage = "已在 Finder 中显示" }
                                    .buttonStyle(SettingsActionStyle())
                                Button("清理缓存") { state.clearTemporaryCaches() }
                                    .buttonStyle(SettingsActionStyle())
                                Button("清理回想原图") {}
                                    .buttonStyle(SettingsActionStyle())
                                Spacer(minLength: 8)
                                Button("整理数据库") { state.vacuumDatabase() }
                                    .buttonStyle(SettingsActionStyle(prominent: true))
                            }
                        }
                        .padding(16)
                    }
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                    SettingsCard {
                        VStack(spacing: 0) {
                            backupRow {
                                HStack {
                                    Text("原图保留").font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Text("14 天").font(.system(size: 12.5)).foregroundStyle(.secondary)
                                }
                            }
                            backupDivider
                            backupRow {
                                HStack {
                                    Text("摘要保留").font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Text("365 天").font(.system(size: 12.5)).foregroundStyle(.secondary)
                                }
                            }
                            backupDivider
                            backupRow {
                                HStack {
                                    Text("个人知识库").font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Text("5 条").font(.system(size: 12.5)).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                    SettingsCard {
                        VStack(spacing: 0) {
                            backupRow {
                                HStack(spacing: 10) {
                                    Toggle("自动备份到 iCloud", isOn: $state.iCloudBackupEnabled)
                                    Spacer(minLength: 8)
                                    Text(state.iCloudBackupEnabled ? "已开启" : "未开启")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(state.iCloudBackupEnabled ? SettingsPalette.teal : .secondary)
                                }
                            }

                            backupDivider

                            backupRow {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("备份位置").font(.system(size: 12.5, weight: .medium))
                                        Text("iCloud Drive/app/oneboard")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    Button("更改") {}
                                    Button { } label: { Image(systemName: "folder").frame(width: 16, height: 16) }
                                    Button("断开") {}
                                }
                            }

                            backupDivider

                            backupRow {
                                HStack(spacing: 10) {
                                    Button("立即备份") {}
                                    Button("从备份恢复") {
                                        state.showcaseOverlay = "icloud-conflict"
                                    }
                                    Spacer(minLength: 8)
                                    Text("上次备份 2026/12/4 04:09")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            backupDivider

                            backupRow {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 10) {
                                        Toggle("端到端加密", isOn: $state.iCloudEncryptionEnabled)
                                        Spacer(minLength: 8)
                                        Text(state.iCloudEncryptionEnabled ? "已加密" : "未加密")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(state.iCloudEncryptionEnabled ? SettingsPalette.teal : .secondary)
                                    }
                                    Text(state.iCloudEncryptionEnabled
                                         ? "备份用你的主密码加密，只有这台设备能解开。"
                                         : "开启后备份内容加密，别人拿到文件也打不开。")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if state.iCloudEncryptionEnabled {
                                backupDivider

                                backupRow {
                                    HStack(spacing: 8) {
                                        Text("恢复密钥").font(.system(size: 12.5))
                                        Text(state.showRecoveryKeySheet ? state.recoveryKeyText : "OBRK-••••-••••-••••-••••-••••")
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        Spacer(minLength: 8)
                                        Button(state.showRecoveryKeySheet ? "隐藏" : "查看") {
                                            state.showRecoveryKeySheet.toggle()
                                        }
                                        Button("复制") {}
                                    }
                                }

                                backupDivider

                                backupRow {
                                    HStack {
                                        Button("修改主密码") { state.showMasterPasswordSheet.toggle() }
                                        Spacer()
                                    }
                                }
                            }

                            backupDivider

                            backupRow {
                                Toggle("包含个人知识库（长期记忆）", isOn: $state.iCloudIncludeKnowledgeBase)
                            }
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                    .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                }
                .padding(.top, 8)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .hideAppKitScrollIndicators()
            .toggleStyle(SettingsToggleStyle())
        }
    }

    private func gatewayMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func gatewayProfileRow(_ title: String, _ summary: String, active: Bool, onSwitch: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            SettingsBadgeIcon(symbol: "network", color: active ? SettingsPalette.accent : .gray, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13.5, weight: .semibold))
                    if active {
                        Text("使用中").font(.system(size: 10, weight: .semibold)).foregroundStyle(.teal)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                    }
                }
                Text(summary).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
            }
            Spacer()
            if !active { Button("切换", action: onSwitch) }
            Button("编辑") {}
        }
        .padding(11)
        .background(active ? SettingsPalette.accent.opacity(0.04) : SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? SettingsPalette.accent.opacity(0.4) : SettingsPalette.border))
    }

    private func storageLegend(_ title: String, _ mb: Double, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary)
            Text(String(format: "%.1f MB", mb)).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
        }
    }

    private var backupDivider: some View {
        Divider().opacity(0.45).padding(.horizontal, 20)
    }

    private func backupRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
    }

    // MARK: - 1:1 还原真实「设置 → 快捷键」+ 模块七增量改造

    private var hotkeysPage: some View {
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 新增 1：安全输入锁定提示条
                if state.secureInputLocked {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("全局快捷键已暂停：\(state.secureInputAppName) 正在使用安全输入")
                                .font(.system(size: 13, weight: .semibold))
                            Text("macOS 在密码框或安全输入期间屏蔽所有第三方热键，离开密码框或重启应用后自动恢复。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("切换到 Chrome") {}
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.32)))
                }

                // 白色键盘卡片 + 顶部嵌入「速启触发修饰键」
                SettingsCard {
                    VStack(spacing: 14) {
                        HStack(alignment: .center, spacing: 12) {
                            Label("绑定窗口", systemImage: "keyboard").font(.system(size: 13, weight: .medium))
                            PrototypeHoldRecorder(key: $holdKey)
                                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                            Spacer()
                            HStack(spacing: 8) {
                                Text("触发修饰键")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                SettingsSegmentedPicker(
                                    selection: $state.modifierPreset,
                                    options: QuickLaunchModifierPreset.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                                    compact: true
                                )
                            }
                        }.prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

                        Divider().opacity(0.45)

                        keyboardGrid(overlay: false)
                    }
                    .padding(18)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    private func keyboardGrid(overlay: Bool) -> some View {
        let keyboardRows: [[String]] = [
            (1...12).map { "F\($0)" },
            Array("1234567890").map(String.init),
            Array("QWERTYUIOP").map(String.init),
            Array("ASDFGHJKL").map(String.init),
            Array("ZXCVBNM").map(String.init),
            ["Space"],
        ]

        return VStack(spacing: 6) {
            ForEach(0..<keyboardRows.count, id: \.self) { row in
                let isFunctionRow = row == 0
                let isSpaceRow = keyboardRows[row] == ["Space"]
                HStack(spacing: 5) {
                    ForEach(keyboardRows[row], id: \.self) { key in
                        Button {
                            if overlay && state.keyBindings[key] != nil {
                                previewHoldPanel = false
                            } else {
                                state.editingKeycap = key
                            }
                        } label: {
                            keycapView(
                                key: key,
                                binding: state.keyBindings[key],
                                modifier: state.modifierPreset.rawValue,
                                compact: isFunctionRow,
                                isSpace: isSpaceRow
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if overlay && state.keyBindings[key] != nil {
                                Button("修改绑定") { state.editingKeycap = key }
                                Button("解除绑定") { state.keyBindings.removeValue(forKey: key) }
                            }
                        }
                    }
                }
                .padding(.horizontal, isFunctionRow ? 0 : (isSpaceRow ? 140 : CGFloat(row - 1) * 14))
            }
        }
    }

    private func keycapView(
        key: String,
        binding: ProtoKeyBinding?,
        modifier: String,
        compact: Bool,
        isSpace: Bool
    ) -> some View {
        let bound = binding != nil
        return Group {
            if isSpace {
                HStack(spacing: 8) {
                    if let b = binding {
                        SettingsBadgeIcon(symbol: b.symbol, color: b.color, size: 22)
                        Text(state.replaceSpotlightEnabled ? "⌘Space" : "\(modifier)Space")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(b.title).font(.system(size: 12.5, weight: .medium))
                    } else {
                        Text("Space").font(.system(size: 12, weight: .medium))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            } else if compact {
                Text(key)
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
            } else if let b = binding {
                VStack(spacing: 3) {
                    SettingsBadgeIcon(symbol: b.symbol, color: b.color, size: 24)
                    Text("\(modifier)\(key)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(b.title)
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .frame(height: 66)
            } else {
                Text(key)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 66)
            }
        }
        .background(
            bound ? SettingsPalette.accent.opacity(0.10) : SettingsPalette.canvas,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(bound ? SettingsPalette.accent.opacity(0.32) : SettingsPalette.border, lineWidth: 1)
        )
    }

    private func keycapBindingSheet(for key: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("配置快捷键：\(state.modifierPreset.rawValue) + \(key)")
                .font(.system(size: 16, weight: .semibold))
            Text("选择一个 OneBoard 工具立即绑定到此键位（原型交互演示）：")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            let options: [(String, String, Color)] = [
                ("应用管理", "square.grid.2x2.fill", .teal),
                ("扫码互传", "qrcode.viewfinder", .green),
                ("翻译面板", "character.bubble.fill", .blue),
                ("Agent 客户端", "sparkles.rectangle.stack.fill", .indigo),
                ("供应商", "square.stack.3d.up.fill", .blue),
                ("远程桌面设置", "display.2", .blue),
                ("归档当前网页", "globe", .teal),
                ("文本 Diff 对比", "arrow.left.arrow.right.square", .blue),
                ("二维码扫码", "qrcode.viewfinder", .green),
                ("录屏", "record.circle.fill", .red),
                ("剪贴板", "doc.on.clipboard.fill", .indigo),
            ]
            ScrollView {
                ForEach(options, id: \.0) { item in
                    Button {
                        state.keyBindings[key] = .init(title: item.0, symbol: item.1, color: item.2)
                        state.editingKeycap = nil
                    } label: {
                        HStack {
                            SettingsBadgeIcon(symbol: item.1, color: item.2, size: 22)
                            Text(item.0).font(.system(size: 13))
                            Spacer()
                            Text("绑定").font(.system(size: 11.5)).foregroundStyle(SettingsPalette.accent)
                        }
                        .padding(8)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }.frame(height: 300)
            HStack {
                if state.keyBindings[key] != nil {
                    Button("清除绑定") {
                        state.keyBindings.removeValue(forKey: key)
                        state.editingKeycap = nil
                    }
                }
                Spacer()
                Button("取消") { state.editingKeycap = nil }
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    // MARK: - 插件与插件市场（已安装 / 插件市场 / 开发者）

    private var pluginsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch state.pluginSectionTab {
                case .installed:
                    pluginsInstalledView
                case .market:
                    pluginsMarketView
                case .developer:
                    pluginsDeveloperView
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 56)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
        .buttonStyle(SettingsActionStyle())
        .toggleStyle(SettingsToggleStyle())
        .overlay(alignment: .bottom) {
            if !state.pluginToastMessage.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(SettingsPalette.teal)
                    Text(state.pluginToastMessage)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    Button {
                        state.pluginToastMessage = ""
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(SettingsPalette.border, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)
                .padding(.bottom, 18)
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            }
        }
    }

    private var installedPluginSearch: some View {
        HStack(spacing: 6) {
            Button { installedSearchFocused = true } label: {
                Image(systemName: "magnifyingglass")
            }
            .keyboardShortcut("f", modifiers: .command)
            .help("搜索已安装插件")
            TextField("搜索已安装插件", text: $state.installedPluginQuery)
                .textFieldStyle(.plain)
                .foregroundStyle(.primary)
                .focused($installedSearchFocused)
                .onExitCommand {
                    if state.installedPluginQuery.isEmpty {
                        installedSearchFocused = false
                    } else {
                        state.installedPluginQuery = ""
                    }
                }
            if !state.installedPluginQuery.isEmpty {
                Button {
                    state.installedPluginQuery = ""
                    installedSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .help("清除搜索")
            } else if !installedSearchFocused {
                Text("⌘F").font(.system(size: 11))
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 11)
        .frame(width: 180, height: 30)
        .background(Color.primary.opacity(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(installedSearchFocused ? SettingsPalette.accent : .clear))
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private var pluginsInstalledView: some View {
        let allInstalled = state.pluginItems.filter(\.isInstalled)
        let enabledCount = allInstalled.filter(\.isEnabled).count
        let totalMB = allInstalled.reduce(0.0) { $0 + $1.sizeMB }
        let updatableCount = allInstalled.filter { $0.latestVersion != nil }.count

        let query = state.installedPluginQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = allInstalled.filter { item in
            query.isEmpty || item.name.localizedCaseInsensitiveContains(query)
                || item.summary.localizedCaseInsensitiveContains(query)
                || item.category.localizedCaseInsensitiveContains(query)
                || item.id.localizedCaseInsensitiveContains(query)
        }
        let filteredInstalled = matches.filter { item in
            switch state.pluginInstalledFilter {
            case "官方": return item.isOfficial
            case "三方": return !item.isOfficial
            default: return true
            }
        }
        let categoryOrder = ["日常效率", "系统增强", "AI 中心", "开发工具", "效率脚本", "DevOps"]

        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text(query.isEmpty && state.pluginInstalledFilter == "全部"
                     ? "已安装 \(allInstalled.count) 个 · 已启用 \(enabledCount) 个 · 占用 \(String(format: "%.1f MB", totalMB))"
                     : "显示 \(filteredInstalled.count) 个 · 共安装 \(allInstalled.count) 个")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                installedPluginSearch
                HStack(spacing: 4) {
                    ForEach(["全部", "官方", "三方"], id: \.self) { filter in
                        let active = state.pluginInstalledFilter == filter
                        Button(filter) { state.pluginInstalledFilter = filter }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .primary : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(active ? Color.primary.opacity(0.08) : Color.clear, in: Capsule())
                    }
                }
                if updatableCount > 0 {
                    Button("全部更新 (\(updatableCount))") {
                        for p in allInstalled where p.latestVersion != nil {
                            state.updatePlugin(p.id)
                        }
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                } else {
                    Button {
                        state.pluginToastMessage = "所有已安装插件均为最新版本"
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11))
                            Text("检查更新")
                        }
                    }
                }
            }

            if filteredInstalled.isEmpty {
                SettingsCard {
                    HStack {
                        if allInstalled.isEmpty {
                            Text("还没有安装插件")
                            Spacer()
                            Button("前往插件市场") { state.pluginSectionTab = .market }
                        } else if !matches.isEmpty {
                            Text(query.isEmpty ? "此来源还没有已安装插件" : "其他来源有 \(matches.count) 个匹配的插件")
                            Spacer()
                            Button("显示全部来源") { state.pluginInstalledFilter = "全部" }
                        } else {
                            Text("已安装的插件中没有匹配项")
                            Spacer()
                            Button("清除搜索") {
                                state.installedPluginQuery = ""
                                installedSearchFocused = true
                            }
                        }
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .padding(18)
                }
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
            } else {
                ForEach(categoryOrder, id: \.self) { category in
                    let group = filteredInstalled.filter { $0.category == category }
                    if !group.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(category)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)

                            SettingsCard {
                                VStack(spacing: 0) {
                                    ForEach(Array(group.enumerated()), id: \.element.id) { index, item in
                                        if index > 0 {
                                            Divider().opacity(0.35).padding(.horizontal, 18)
                                        }
                                        installedSetappRow(item)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if query.isEmpty && state.pluginInstalledFilter != "三方" {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                state.showCorePlugins.toggle()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: state.showCorePlugins ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 12)
                                Text("核心本体 · \(state.corePluginSummaries.count) 个（始终启用）")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if state.showCorePlugins {
                            ForEach(Array(state.corePluginSummaries.enumerated()), id: \.offset) { _, core in
                                Divider().opacity(0.35).padding(.horizontal, 16)
                                HStack(spacing: 12) {
                                    ProtoAppStoreIcon(symbol: core.icon, theme: .slate, size: 30)
                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(core.name)
                                            .font(.system(size: 13, weight: .medium))
                                        Text(core.summary)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text("核心")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                            }
                        }
                    }
                }
            }
        }
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private func installedSetappRow(_ item: ProtoPluginItem) -> some View {
        HStack(spacing: 14) {
            ProtoAppStoreIcon(symbol: item.icon, theme: item.iconTheme, size: 38)
                .opacity(item.isEnabled ? 1.0 : 0.45)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .opacity(item.isEnabled ? 1.0 : 0.6)
                Text(item.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            Text(item.runtime == .builtin ? "v\(item.version) · 官方内置" : "v\(item.version) · \(item.formattedSize)")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)

            Button {
                state.pluginUninstallDeleteData = false
                state.pluginPendingUninstallID = item.id
            } label: {
                Text("卸载")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Color.primary.opacity(0.055), in: Capsule())
            }
            .buttonStyle(.plain)

            Toggle("", isOn: Binding(
                get: { item.isEnabled },
                set: { _ in state.togglePluginEnabled(item.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .onTapGesture {
            state.activeDetailPluginID = item.id
        }
    }

    private var pluginsMarketView: some View {
        let sourceItems = state.pluginItems.filter { $0.sourceID == state.selectedMarketplaceSourceID }
        let selectedSource = state.marketplaceSources.first(where: { $0.id == state.selectedMarketplaceSourceID })
            ?? state.marketplaceSources.first!

        // 分类完全跟着当前选中的市场源动态走
        var orderedCategories: [String] = []
        for item in sourceItems where !orderedCategories.contains(item.category) {
            orderedCategories.append(item.category)
        }
        let categoryTabs = ["全部"] + orderedCategories
        let activeCategory = categoryTabs.contains(state.pluginMarketCategory) ? state.pluginMarketCategory : "全部"

        let query = state.pluginSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = sourceItems.filter { item in
            let matchCat = (activeCategory == "全部") || (item.category == activeCategory)
            let matchQuery = query.isEmpty
                || item.name.lowercased().contains(query)
                || item.summary.lowercased().contains(query)
                || item.category.lowercased().contains(query)
            return matchCat && matchQuery
        }

        let spotlightItem: ProtoPluginItem? = {
            guard activeCategory == "全部" && query.isEmpty else { return nil }
            if selectedSource.isOfficial {
                return sourceItems.first(where: { $0.id == "com.oneboard.plugin.local-intelligence" }) ?? sourceItems.first
            }
            return sourceItems.first
        }()

        return VStack(alignment: .leading, spacing: 18) {
            // 唯一顶栏：左侧 [市场源切换 ▾] | 纯功能分类；右侧胶囊搜索框
            HStack(spacing: 10) {
                Menu {
                    ForEach(state.marketplaceSources) { source in
                        Button {
                            state.selectedMarketplaceSourceID = source.id
                            state.pluginMarketCategory = "全部"
                        } label: {
                            HStack {
                                Text(source.name)
                                if source.id == state.selectedMarketplaceSourceID {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    Divider()
                    Button("管理市场源…") {
                        state.showcaseOverlay = "pluginSources"
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: selectedSource.isOfficial ? "checkmark.seal.fill" : "globe")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsPalette.accent)
                        Text(selectedSource.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(SettingsPalette.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(SettingsPalette.border))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Rectangle()
                    .fill(Color.primary.opacity(0.10))
                    .frame(width: 1, height: 16)

                HStack(spacing: 3) {
                    ForEach(categoryTabs, id: \.self) { cat in
                        let active = activeCategory == cat
                        Button(cat) {
                            state.pluginMarketCategory = cat
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? .primary : .secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(active ? Color.primary.opacity(0.08) : Color.clear, in: Capsule())
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField("搜索插件…", text: $state.pluginSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !state.pluginSearchQuery.isEmpty {
                        Button { state.pluginSearchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .frame(width: 185, height: 30)
                .background(Color.primary.opacity(0.05), in: Capsule())
            }

            // 精选聚焦横幅（Mac App Store / Setapp Spotlight Hero）
            if let hero = spotlightItem {
                ProtoSetappSpotlightHero(
                    item: hero,
                    eyebrow: selectedSource.isOfficial ? "官方精选" : "社区推荐",
                    isDownloading: state.downloadingPluginIDs.contains(hero.id),
                    onPrimaryAction: {
                        if hero.isInstalled {
                            state.activeDetailPluginID = hero.id
                        } else if hero.isOfficial {
                            state.installPlugin(hero.id)
                        } else {
                            state.pluginPendingInstallID = hero.id
                        }
                    },
                    onOpenDetail: {
                        state.activeDetailPluginID = hero.id
                    }
                )
            }

            if filtered.isEmpty {
                SettingsCard {
                    HStack {
                        Text("未找到匹配的插件")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(18)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(activeCategory == "全部" ? "\(selectedSource.name) · 全部插件" : activeCategory)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(.horizontal, 2)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 265, maximum: 360), spacing: 14)],
                        spacing: 14
                    ) {
                        ForEach(filtered) { item in
                            ProtoSetappCard(
                                item: item,
                                isDownloading: state.downloadingPluginIDs.contains(item.id),
                                onInstall: {
                                    if item.isOfficial {
                                        state.installPlugin(item.id)
                                    } else {
                                        state.pluginPendingInstallID = item.id
                                    }
                                },
                                onEnable: {
                                    state.togglePluginEnabled(item.id)
                                    state.pluginToastMessage = "已启用「\(item.name)」"
                                },
                                onOpenDetail: {
                                    state.activeDetailPluginID = item.id
                                }
                            )
                        }
                    }
                }
            }
        }
        .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
    }

    private func pluginRuntimeBadge(_ runtime: ProtoPluginRuntime) -> some View {
        let color: Color = {
            switch runtime {
            case .builtin: return .teal
            case .native: return .blue
            case .js: return .purple
            }
        }()
        return Text(runtime.rawValue)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.12), in: Capsule())
    }

    private var pluginsDeveloperView: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("本地开发目录").font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Button("全部重载") {
                            for idx in state.devPlugins.indices {
                                state.devPlugins[idx].lastReload = "00:22:31"
                            }
                            state.pluginDevLogs.append("[00:22:31] [HotReload] 已重载全部本地插件")
                            state.pluginToastMessage = "已重载 \(state.devPlugins.count) 个本地插件"
                        }
                        Button("+ 加载目录…") {
                            let count = state.devPlugins.count + 1
                            state.devPlugins.append(.init(
                                id: "dev.local.sample-\(count)",
                                name: "自定义插件 #\(count)",
                                path: "~/Projects/oneboard-plugin-\(count)",
                                version: "0.1.0-dev",
                                watching: true,
                                lastReload: "00:22:35"
                            ))
                            state.pluginDevLogs.append("[00:22:35] [Host] 已挂载本地开发插件 #\(count)")
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    }

                    ForEach(state.devPlugins) { dev in
                        HStack(spacing: 10) {
                            Circle().fill(Color.green).frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(dev.name).font(.system(size: 13, weight: .semibold))
                                    Text("v\(dev.version)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                                    Text("热重载 · \(dev.lastReload)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SettingsPalette.teal)
                                }
                                Text(dev.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("重载") {
                                state.pluginDevLogs.append("[00:22:40] [HotReload] \(dev.id) 重新加载完成 (11ms)")
                            }
                            Button("移除") {
                                state.devPlugins.removeAll { $0.id == dev.id }
                            }
                        }
                        .padding(10)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border))
                    }
                }
                .padding(14)
            }
            .prototypeStatus(.iterating("开发者本地热重载"), highlightIterating: state.highlightIteratingOnly)

            SettingsCard {
                HStack(spacing: 10) {
                    Text("从仓库安装").font(.system(size: 13, weight: .semibold))
                    TextField("输入插件仓库或清单地址", text: $state.pluginCustomURL)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(SettingsPalette.border))
                    Button("解析安装") {
                        let target = state.pluginCustomURL.isEmpty ? "owner/oneboard-demo" : state.pluginCustomURL
                        state.pluginDevLogs.append("[00:22:44] [Source] 解析第三方源清单 -> \(target)")
                        state.pluginToastMessage = "已解析远端 manifest.json（第三方未审核源）"
                    }
                }
                .padding(14)
            }

            SettingsCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("运行日志").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("清空") { state.pluginDevLogs.removeAll() }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if state.pluginDevLogs.isEmpty {
                            Text("暂无日志").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary)
                        } else {
                            ForEach(state.pluginDevLogs.suffix(8), id: \.self) { line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .padding(14)
            }
        }
    }

    private func pluginInstallSheet(for item: ProtoPluginItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: item.icon, color: item.color, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name).font(.system(size: 15, weight: .semibold))
                        Text("v\(item.version)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        pluginRuntimeBadge(item.runtime)
                        Text(item.isOfficial ? "官方校验" : "社区开源").font(.system(size: 11)).foregroundStyle(.secondary)
                        Text(String(format: "%.1f MB", item.sizeMB)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
            }
            Divider().opacity(0.45)
            VStack(alignment: .leading, spacing: 6) {
                Text("申请权限").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(item.permissions, id: \.self) { perm in
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield").font(.system(size: 11.5)).foregroundStyle(SettingsPalette.accent)
                        Text(perm).font(.system(size: 12.5))
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("取消") { state.pluginPendingInstallID = nil }
                Button("确认安装") {
                    state.installPlugin(item.id)
                    state.pluginPendingInstallID = nil
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private func pluginUninstallSheet(for item: ProtoPluginItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("卸载「\(item.name)」？")
                .font(.system(size: 15, weight: .semibold))
            Toggle("同时清理本地数据（PluginData）", isOn: $state.pluginUninstallDeleteData)
                .font(.system(size: 12.5))
            HStack(spacing: 8) {
                Spacer()
                Button("取消") { state.pluginPendingUninstallID = nil }
                Button("确认卸载") {
                    state.uninstallPlugin(item.id, deleteData: state.pluginUninstallDeleteData)
                    state.pluginPendingUninstallID = nil
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(18)
        .frame(width: 320)
    }
}

private struct ProtoSoftIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 36

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(color.opacity(colorScheme == .dark ? 0.20 : 0.11))
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .strokeBorder(color.opacity(colorScheme == .dark ? 0.34 : 0.20), lineWidth: 1)
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct ProtoAppStoreCapsuleButton: View {
    let isInstalled: Bool
    let isEnabled: Bool
    let isDownloading: Bool
    let onInstall: () -> Void
    let onEnable: () -> Void

    @State private var isHovered = false

    var body: some View {
        if isDownloading {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("下载中")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
        } else if isInstalled {
            if isEnabled {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("已安装")
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Color.primary.opacity(0.055), in: Capsule())
            } else {
                Button(action: onEnable) {
                    Text("启用")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 13)
                        .frame(height: 26)
                        .background(Color.primary.opacity(isHovered ? 0.11 : 0.065), in: Capsule())
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
            }
        } else {
            Button(action: onInstall) {
                Text("获取")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isHovered ? SettingsPalette.onAccent : SettingsPalette.accent)
                    .padding(.horizontal, 15)
                    .frame(height: 26)
                    .background(
                        isHovered ? SettingsPalette.accent : SettingsPalette.accent.opacity(0.11),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
        }
    }
}

private struct ProtoAppStoreIcon: View {
    let symbol: String
    let theme: ProtoIconTheme
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [theme.topColor, theme.bottomColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: theme.bottomColor.opacity(0.28), radius: size * 0.14, x: 0, y: size * 0.07)

            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.42), Color.white.opacity(0.08), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )

            Image(systemName: symbol)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: Color.black.opacity(0.15), radius: 1, x: 0, y: 1)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct ProtoSetappSpotlightHero: View {
    let item: ProtoPluginItem
    let eyebrow: String
    let isDownloading: Bool
    let onPrimaryAction: () -> Void
    let onOpenDetail: () -> Void

    private var bannerGradient: LinearGradient {
        if item.isOfficial {
            return LinearGradient(
                colors: [
                    Color(red: 0.12, green: 0.16, blue: 0.28),
                    Color(red: 0.18, green: 0.24, blue: 0.42),
                    Color(red: 0.22, green: 0.30, blue: 0.48),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [
                Color(red: 0.18, green: 0.16, blue: 0.20),
                Color(red: 0.27, green: 0.21, blue: 0.26),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(eyebrow)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.14), in: Capsule())

                Text(item.name)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(item.summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(2)
                    .lineSpacing(2)

                Spacer(minLength: 4)

                HStack(spacing: 10) {
                    Button(action: onPrimaryAction) {
                        HStack(spacing: 5) {
                            if isDownloading {
                                ProgressView().controlSize(.mini)
                                Text("下载中…")
                            } else if item.isInstalled {
                                Text("查看详情")
                            } else {
                                Text("获取 · \(item.formattedSize)")
                            }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 0.12, green: 0.16, blue: 0.28))
                        .padding(.horizontal, 15)
                        .frame(height: 30)
                        .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if !item.isInstalled {
                        Button(action: onOpenDetail) {
                            Text("了解详情")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.leading, 26)
            .padding(.vertical, 22)

            Spacer(minLength: 12)

            HStack(spacing: 16) {
                if !item.highlights.isEmpty {
                    VStack(alignment: .trailing, spacing: 6) {
                        ForEach(item.highlights.prefix(3), id: \.self) { bullet in
                            Text(bullet)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(Color.white.opacity(0.10), in: Capsule())
                        }
                    }
                }
                ProtoAppStoreIcon(symbol: item.icon, theme: item.iconTheme, size: 70)
            }
            .padding(.trailing, 26)
        }
        .frame(height: 158)
        .frame(maxWidth: .infinity)
        .background(bannerGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 6)
    }
}

private struct ProtoSetappCard: View {
    let item: ProtoPluginItem
    let isDownloading: Bool
    let onInstall: () -> Void
    let onEnable: () -> Void
    let onOpenDetail: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var footerText: String {
        if item.runtime == .builtin {
            return "\(item.category) · 官方内置"
        }
        return "\(item.category) · \(item.formattedSize)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                ProtoAppStoreIcon(symbol: item.icon, theme: item.iconTheme, size: 44)
                Spacer()
                ProtoAppStoreCapsuleButton(
                    isInstalled: item.isInstalled,
                    isEnabled: item.isEnabled,
                    isDownloading: isDownloading,
                    onInstall: onInstall,
                    onEnable: onEnable
                )
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(item.name)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    if !item.isOfficial {
                        Text("三方")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }
                Text(item.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .lineSpacing(2.5)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            }

            Text(footerText)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            SettingsPalette.surface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isHovered ? SettingsPalette.accent.opacity(0.35) : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.065),
                    lineWidth: isHovered ? 1 : 0.75
                )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.22 : (isHovered ? 0.08 : 0.04)),
            radius: isHovered ? 12 : 8,
            x: 0,
            y: isHovered ? 4 : 2
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onHover { isHovered = $0 }
        .onTapGesture { onOpenDetail() }
    }
}

private struct ProtoHeroIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 56

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.95), color.opacity(0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: color.opacity(0.28), radius: 8, x: 0, y: 4)
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct ProtoPluginDetailView: View {
    let item: ProtoPluginItem
    let sourceName: String
    let isDownloading: Bool
    let showRuntimeSwitch: Bool
    let onInstall: () -> Void
    let onToggleEnabled: () -> Void
    let onUninstall: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isPlayingDemoVideo = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 顶部渐变氛围 Hero 区
                HStack(alignment: .top, spacing: 16) {
                    ProtoAppStoreIcon(symbol: item.icon, theme: item.iconTheme, size: 60)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 7) {
                            Text(item.name)
                                .font(.system(size: 18, weight: .bold))
                                .lineLimit(1)
                            if item.isOfficial {
                                HStack(spacing: 3) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.system(size: 10))
                                    Text("官方认证")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(SettingsPalette.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(SettingsPalette.accent.opacity(0.11), in: Capsule())
                            } else {
                                HStack(spacing: 3) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 10))
                                    Text(sourceName)
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Color.orange.opacity(0.12), in: Capsule())
                            }
                        }

                        Text(item.summary)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 10)

                    heroActionArea
                }
                .padding(22)
                .background(
                    LinearGradient(
                        colors: [
                            item.color.opacity(colorScheme == .dark ? 0.20 : 0.10),
                            item.color.opacity(0.02),
                            .clear,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

                Divider().opacity(0.35)

                // App Store 风格 4 栏元数据条
                HStack(spacing: 0) {
                    metaColumn(title: "版本", value: "v\(item.version)")
                    verticalSeparator
                    metaColumn(title: "包体积", value: item.formattedSize)
                    verticalSeparator
                    metaColumn(title: "运行方式", value: runtimeDetailLabel)
                    verticalSeparator
                    metaColumn(title: "分类", value: item.category)
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 12)

                Divider().opacity(0.35)

                VStack(alignment: .leading, spacing: 18) {
                    if showRuntimeSwitch {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("运行控制")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.isEnabled ? "插件已启用" : "插件已停用")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(item.isEnabled ? "正在后台提供能力与快捷入口" : "停用后将立即释放内存与权限占用")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { item.isEnabled },
                                    set: { _ in onToggleEnabled() }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            }
                            .padding(13)
                            .background(SettingsPalette.canvas.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    // 预览与演示（视频介绍 + 高保真界面插图横滑）
                    if item.hasPreviewVideo || !item.previewCaptions.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("预览与演示")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if item.hasPreviewVideo {
                                    Text("含视频介绍与界面预览")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.tertiary)
                                }
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    if item.hasPreviewVideo {
                                        videoPreviewCard
                                    }
                                    ForEach(Array(item.previewCaptions.enumerated()), id: \.offset) { idx, caption in
                                        screenshotPreviewCard(index: idx, caption: caption)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .hideAppKitScrollIndicators()
                        }
                    }

                    // 核心能力亮点
                    if !item.highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("核心能力")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 9) {
                                ForEach(item.highlights, id: \.self) { bullet in
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(item.color.opacity(0.85))
                                            .padding(.top, 1.5)
                                        Text(bullet)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.primary.opacity(0.9))
                                            .lineSpacing(2)
                                    }
                                }
                            }
                            .padding(13)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SettingsPalette.canvas.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    // 快速上手步骤
                    if !item.usageSteps.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("快速上手")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 9) {
                                ForEach(Array(item.usageSteps.enumerated()), id: \.offset) { index, step in
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("\(index + 1)")
                                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                            .frame(width: 18, height: 18)
                                            .background(item.color.opacity(0.85), in: Circle())
                                            .padding(.top, 1)
                                        Text(step)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.primary.opacity(0.9))
                                            .lineSpacing(2)
                                    }
                                }
                            }
                            .padding(13)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(SettingsPalette.canvas.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    // 权限与安全校验
                    VStack(alignment: .leading, spacing: 8) {
                        Text("权限与安全")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 7) {
                                Image(systemName: item.isOfficial ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(item.isOfficial ? SettingsPalette.teal : .orange)
                                Text(item.isOfficial
                                     ? "官方 Ed25519 签名校验 · Apple Team ID 同源验证"
                                     : "第三方来源（\(item.author)）· 安装前将确认权限")
                                    .font(.system(size: 12, weight: .medium))
                            }

                            Divider().opacity(0.35)

                            if item.permissions.isEmpty {
                                HStack(spacing: 6) {
                                    Image(systemName: "lock.open.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(SettingsPalette.teal)
                                    Text("无需额外系统隐私权限")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                HStack(spacing: 6) {
                                    ForEach(item.permissions, id: \.self) { perm in
                                        HStack(spacing: 4) {
                                            Image(systemName: "key.fill")
                                                .font(.system(size: 9))
                                                .foregroundStyle(.secondary)
                                            Text(perm)
                                                .font(.system(size: 11, weight: .medium))
                                        }
                                        .foregroundStyle(.primary.opacity(0.85))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(SettingsPalette.surface, in: Capsule())
                                        .overlay(Capsule().strokeBorder(SettingsPalette.border))
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(SettingsPalette.canvas.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(22)
            }
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
    }

    private var runtimeDetailLabel: String {
        switch item.runtime {
        case .builtin: return "官方内置"
        case .native: return "原生插件"
        case .js: return "JS 沙箱"
        }
    }

    private func metaColumn(title: String, value: String) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var verticalSeparator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(width: 1, height: 24)
    }

    @ViewBuilder
    private var heroActionArea: some View {
        if isDownloading {
            HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("下载中…")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
        } else if item.isInstalled {
            HStack(spacing: 8) {
                if !item.isEnabled && !showRuntimeSwitch {
                    Button(action: onToggleEnabled) {
                        Text("启用")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SettingsPalette.onAccent)
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .background(SettingsPalette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if !showRuntimeSwitch {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                        Text("已安装")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SettingsPalette.teal)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(SettingsPalette.teal.opacity(0.12), in: Capsule())
                }

                Button(action: onUninstall) {
                    Text("卸载")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        } else {
            Button(action: onInstall) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12.5))
                    Text("获取")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(SettingsPalette.onAccent)
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(SettingsPalette.accent, in: Capsule())
                .shadow(color: SettingsPalette.accent.opacity(0.24), radius: 6, x: 0, y: 2)
            }
            .buttonStyle(.plain)
        }
    }

    private var videoPreviewCard: some View {
        Button {
            isPlayingDemoVideo.toggle()
        } label: {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [item.iconTheme.topColor.opacity(0.88), item.iconTheme.bottomColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 248, height: 146)

                // 模拟界面缩略骨架
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Circle().fill(Color.white.opacity(0.35)).frame(width: 6, height: 6)
                        Circle().fill(Color.white.opacity(0.25)).frame(width: 6, height: 6)
                        RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.22)).frame(width: 90, height: 8)
                    }
                    RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.16)).frame(width: 196, height: 42)
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.14)).frame(width: 94, height: 34)
                        RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.14)).frame(width: 96, height: 34)
                    }
                }
                .padding(14)
                .frame(width: 248, height: 146, alignment: .topLeading)

                // 居中播放按钮
                Image(systemName: isPlayingDemoVideo ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 2)
                    .frame(width: 248, height: 146)

                HStack {
                    Label(isPlayingDemoVideo ? "正在演示" : "功能视频演示", systemImage: "film")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("0:45")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.32))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.16)))
        }
        .buttonStyle(.plain)
    }

    private func screenshotPreviewCard(index: Int, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(SettingsPalette.surface)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        ProtoAppStoreIcon(symbol: item.icon, theme: item.iconTheme, size: 18)
                        RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.12)).frame(width: 82, height: 9)
                        Spacer()
                        RoundedRectangle(cornerRadius: 3).fill(item.color.opacity(0.24)).frame(width: 34, height: 12)
                    }
                    RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)).frame(height: 36)
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 5).fill(item.color.opacity(0.12)).frame(height: 28)
                        RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.05)).frame(height: 28)
                    }
                }
                .padding(11)
            }
            .frame(width: 214, height: 120)

            Text(caption)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(width: 214, alignment: .leading)
                .background(SettingsPalette.canvas.opacity(0.85))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsPalette.border))
    }
}

// MARK: - 快捷键配置弹窗（优化网页与文件 Tab 留白）

private struct ProtoQuickLaunchBindingSheet: View {
    @ObservedObject var state: PrototypeState
    let keyLabel: String
    @State var selectedTab: String
    let onClose: () -> Void

    @State private var query = ""
    @State private var webTitle = "GitHub"
    @State private var webURL = "https://github.com"

    private let tabs: [(id: String, icon: String)] = [
        ("全部", "square.grid.2x2"),
        ("工具", "wrench.and.screwdriver"),
        ("应用", "app.badge"),
        ("网页", "globe"),
        ("快捷指令", "sparkles"),
        ("文件", "folder"),
    ]

    private let webPresets: [(name: String, url: String, icon: String, color: Color)] = [
        ("GitHub", "https://github.com", "chevron.left.forwardslash.chevron.right", .primary),
        ("ChatGPT", "https://chatgpt.com", "sparkles", .teal),
        ("Notion", "https://www.notion.so", "doc.text", .orange),
        ("Gmail", "https://mail.google.com", "envelope.fill", .red),
        ("Linear", "https://linear.app", "checklist", .indigo),
        ("Localhost", "http://localhost:3000", "network", .blue),
    ]

    private let folderPresets: [(name: String, path: String, icon: String, color: Color)] = [
        ("桌面", "~/Desktop", "menubar.dock.rectangle", .blue),
        ("下载", "~/Downloads", "arrow.down.circle.fill", .teal),
        ("文稿", "~/Documents", "doc.fill", .indigo),
        ("开发工作区", "~/办公/workspace", "hammer.fill", .orange),
    ]

    init(state: PrototypeState, keyLabel: String, initialTab: String, onClose: @escaping () -> Void) {
        self.state = state
        self.keyLabel = keyLabel
        self._selectedTab = State(initialValue: initialTab)
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部标题栏
            HStack(spacing: 12) {
                HStack(spacing: 3) {
                    Text(state.modifierPreset.rawValue)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(keyLabel)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsPalette.border))

                VStack(alignment: .leading, spacing: 2) {
                    Text("配置快捷键")
                        .font(.system(size: 15, weight: .semibold))
                    Text("选择一个动作，按下快捷键立即触发")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.05), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            // 搜索框
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索工具、应用、快捷指令，或输入网址…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SettingsPalette.border))
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            // 筛选标签栏
            HStack(spacing: 6) {
                ForEach(tabs, id: \.id) { tab in
                    Button {
                        selectedTab = tab.id
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.icon).font(.system(size: 11, weight: .medium))
                            Text(tab.id)
                        }
                    }
                    .buttonStyle(FeatureSelectionStyle(selected: selectedTab == tab.id, horizontalPadding: 9))
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            Divider().opacity(0.5)

            Group {
                if selectedTab == "文件" {
                    fileTabContent
                } else {
                    webTabContent
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 18)
        }
        .frame(width: 600, height: 470)
    }

    private var webTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    SettingsBadgeIcon(symbol: "globe", color: .blue, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(webTitle.isEmpty ? "打开指定网页" : webTitle)
                            .font(.system(size: 14, weight: .semibold))
                        Text(webURL.isEmpty ? "https://example.com" : webURL)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("选择图标…") {}
                        .buttonStyle(SettingsActionStyle())
                }

                Divider().opacity(0.45)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("显示名称").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        TextField("例如：GitHub", text: $webTitle)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("网页地址").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        TextField("https://example.com", text: $webURL)
                    }
                }
                .textFieldStyle(.roundedBorder)
            }
            .padding(14)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsPalette.border))

            VStack(alignment: .leading, spacing: 8) {
                Text("常用站点快速填入")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(webPresets, id: \.name) { preset in
                        Button {
                            webTitle = preset.name
                            webURL = preset.url
                        } label: {
                            HStack(spacing: 8) {
                                SettingsBadgeIcon(symbol: preset.icon, color: preset.color, size: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(preset.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
                                    Text(preset.url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: ""))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(SettingsPalette.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 0)
            HStack {
                Text("绑定后按下 \(state.modifierPreset.rawValue)\(keyLabel) 将用默认浏览器直接打开")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("绑定网页") {
                    state.keyBindings[keyLabel] = .init(title: webTitle, symbol: "globe", color: .blue)
                    onClose()
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
    }

    private var fileTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                fileActionCard(symbol: "doc.fill", color: .blue, title: "选择文件…", subtitle: "快速打开文档、脚本或任意文件")
                fileActionCard(symbol: "folder.fill", color: .cyan, title: "选择文件夹…", subtitle: "在访达中快速直达常用工作目录")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("常用目录快捷绑定")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(folderPresets, id: \.name) { folder in
                        Button {
                            state.keyBindings[keyLabel] = .init(title: folder.name, symbol: folder.icon, color: folder.color)
                            onClose()
                        } label: {
                            HStack(spacing: 10) {
                                SettingsBadgeIcon(symbol: folder.icon, color: folder.color, size: 28)
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(folder.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.primary)
                                    Text(folder.path).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text("绑定").font(.system(size: 11, weight: .medium)).foregroundStyle(SettingsPalette.accent)
                            }
                            .padding(10)
                            .background(SettingsPalette.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SettingsPalette.border))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func fileActionCard(symbol: String, color: Color, title: String, subtitle: String) -> some View {
        Button {
            onClose()
        } label: {
            HStack(spacing: 12) {
                SettingsBadgeIcon(symbol: symbol, color: color, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsPalette.border))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 插件市场源弹窗（隐藏官方底层路径）

private struct ProtoMarketplaceSourcesSheet: View {
    @ObservedObject var state: PrototypeState
    let onClose: () -> Void

    @State private var newName = ""
    @State private var newURL = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("插件市场源")
                        .font(.system(size: 16, weight: .semibold))
                    Text("管理官方发行源与第三方扩展索引")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    state.pluginToastMessage = "已刷新全部插件市场源"
                } label: {
                    Label("全部刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SettingsActionStyle())
            }

            VStack(spacing: 10) {
                ForEach(state.marketplaceSources) { source in
                    HStack(spacing: 12) {
                        SettingsBadgeIcon(
                            symbol: source.isOfficial ? "checkmark.seal.fill" : "globe",
                            color: source.isOfficial ? SettingsPalette.accent : .purple,
                            size: 32
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(source.isOfficial ? "OneBoard 官方市场" : source.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                if source.isOfficial {
                                    Text("官方认证")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(SettingsPalette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(SettingsPalette.accent.opacity(0.11), in: Capsule())
                                }
                                Text(source.isOfficial ? "15 个插件" : "3 个插件")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Text(source.isOfficial
                                 ? "GitHub 官方发行源 · Ed25519 签名校验"
                                 : (URL(string: source.url)?.host ?? source.url))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if !source.isOfficial {
                            Toggle("", isOn: .constant(true))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                        }
                        Button {} label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                        if !source.isOfficial {
                            Button {} label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)
                        }
                    }
                    .padding(12)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(SettingsPalette.border))
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("添加三方插件市场")
                    .font(.system(size: 12.5, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("市场名称（可选）", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 135)
                    TextField("https://example.com/catalog.json", text: $newURL)
                        .textFieldStyle(.roundedBorder)
                    Button("添加") {}
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        .disabled(newURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(12)
            .background(SettingsPalette.canvas.opacity(0.75), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(SettingsPalette.border))

            HStack {
                Spacer()
                Button("完成", action: onClose)
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}

struct ProtoWorkspaceSidebarBrand: View {
    private static let appIconImage: NSImage? = {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let candidates = [
            cwd.appendingPathComponent("OneBoard/Resources/AppIcon.icns"),
            URL(fileURLWithPath: "/Applications/OneBoard.app/Contents/Resources/AppIcon.icns"),
        ]
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let img = NSImage(contentsOf: url) {
                return img
            }
        }
        return nil
    }()

    var body: some View {
        HStack(spacing: 10) {
            if let icon = Self.appIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 21)).foregroundStyle(SettingsPalette.onAccent)
                    .frame(width: 42, height: 42)
                    .background(SettingsPalette.accent, in: RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("OneBoard").font(.system(size: 18, weight: .bold))
            }
        }.padding(.horizontal, 12).padding(.bottom, 22)
    }
}

private struct ProtoICloudConflictSheet: View {
    let onSelect: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: "icloud.and.arrow.down.fill", color: .cyan, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("检测到 iCloud 备份与本机配置存在差异")
                        .font(.system(size: 15.5, weight: .semibold))
                    Text("请选择如何处理双端数据差异")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                conflictSideCard(
                    title: "本机当前配置",
                    icon: "laptopcomputer",
                    color: .blue,
                    updatedAt: "2026/12/13 23:20",
                    items: ["AI 账号 3 个 · 待办 8 条", "网关配置 2 个 · 倒数日 2 个", "个人知识库 42 条"]
                )
                conflictSideCard(
                    title: "iCloud 云端备份",
                    icon: "icloud.fill",
                    color: .cyan,
                    updatedAt: "2026/12/13 21:45",
                    items: ["AI 账号 2 个 · 待办 6 条", "网关配置 1 个 · 倒数日 3 个", "个人知识库 38 条"]
                )
            }

            Text("集合类数据（账号、待办、倒数日、网关、个人知识库）按条目合并并保留较新修改，单值设置按较新时间生效；操作前会自动保留一份云端快照。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button("以本机为准") { onSelect("以本机为准") }
                    .buttonStyle(SettingsActionStyle())
                Button("以云端为准") { onSelect("以云端为准") }
                    .buttonStyle(SettingsActionStyle())
                Button("智能合并（推荐）") { onSelect("智能合并") }
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func conflictSideCard(
        title: String,
        icon: String,
        color: Color,
        updatedAt: String,
        items: [String]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
            }
            Text("更新时间：\(updatedAt)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Divider().opacity(0.4)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items, id: \.self) { line in
                    Text("• \(line)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(SettingsPalette.border))
    }
}


private struct PrototypeHoldRecorder: View {
    @Binding var key: String
    @State private var monitor: Any?
    @State private var feedbackMonitor: Any?
    @State private var pressed = false
    private var recording: Bool {
        monitor != nil
    }

    var body: some View {
        let mouse = key.hasPrefix("鼠标")
        let matched = !recording && mouse && pressed
        HStack(spacing: 8) {
            Button(action: start) {
                HStack(spacing: 6) {
                    Image(systemName: recording ? "keyboard" : (matched ? "checkmark.circle.fill" : "pencil"))
                    Text(recording ? "请按键盘按键或鼠标中键、侧键" : (mouse ? key : "长按「\(key)」1 秒"))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(matched ? Color.white : SettingsPalette.accent)
                .padding(.horizontal, 10).frame(height: 30)
                .background(SettingsPalette.accent.opacity(matched ? 1 : 0.09), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SettingsPalette.accent.opacity(recording ? 0.6 : 0)))
                .animation(matched ? nil : .easeOut(duration: 0.35), value: matched)
            }.buttonStyle(.plain)
            if recording {
                Text("Esc 取消").font(.caption).foregroundStyle(.secondary)
            } else if mouse {
                Text("轻按确认，长按 1 秒打开").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            guard feedbackMonitor == nil else { return }
            feedbackMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp]) { event in
                let name = event.buttonNumber == 2 ? "鼠标中键" : "鼠标侧键 \(event.buttonNumber - 2)"
                if name == key { pressed = event.type == .otherMouseDown }
                return event
            }
        }
        .onDisappear {
            stop()
            if let feedbackMonitor { NSEvent.removeMonitor(feedbackMonitor) }
            feedbackMonitor = nil
            pressed = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .otherMouseDown, .leftMouseDown, .rightMouseDown]) { event in
            switch event.type {
            case .leftMouseDown, .rightMouseDown:
                stop()
                return event
            case .otherMouseDown:
                key = event.buttonNumber == 2 ? "鼠标中键" : "鼠标侧键 \(event.buttonNumber - 2)"
            case .flagsChanged, .keyDown:
                if event.keyCode == 53 { stop(); return nil }
                guard let physical = PhysicalHoldKey.pressed(in: event) else {
                    return event.type == .flagsChanged ? event : nil
                }
                key = physical.label
            default: return event
            }
            stop()
            return nil
        }
    }
}
