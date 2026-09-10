// OneBoard embedded settings. GPL-3.0; uses the upstream Thaw managers and cache.
import AppKit
import SwiftUI

nonisolated enum EmbeddedBarStyle: String, CaseIterable {
    case compact, rounded, capsule

    var title: String {
        switch self {
        case .compact: "紧凑"
        case .rounded: "圆角"
        case .capsule: "胶囊"
        }
    }

    func cornerRadius(height: CGFloat) -> CGFloat {
        switch self {
        case .compact: 4
        case .rounded: height / 4
        case .capsule: height / 2
        }
    }
}

/// The preview owns only presentation state. Simulating reveal never moves real items.
@MainActor
struct EmbeddedMenuBarSettings: View {
    let state: AppState
    @State private var selection = 2
    @State private var activeDisplayID: String?
    @State private var expanded = true
    @State private var more = false
    @State private var refreshing = false
    @State private var demoTask: Task<Void, Never>?
    @State private var hoverTask: Task<Void, Never>?
    @AppStorage("OneBoard.ExpandedBarStyle", store: Defaults.store) private var styleValue = EmbeddedBarStyle.rounded.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var style: EmbeddedBarStyle { EmbeddedBarStyle(rawValue: styleValue) ?? .rounded }
    private var displays: DisplaySettingsManager { state.settings.displaySettings }
    private var displayID: String? { activeDisplayID }
    private var configuration: DisplayIceBarConfiguration {
        displayID.map { displays.configuration(forUUID: $0) } ?? displays.globalConfiguration
    }
    private var previewAlignment: Alignment {
        switch configuration.iceBarLocation {
        case .leftAligned: .leading
        case .mousePointer, .dynamic: .center
        case .iceIcon, .rightAligned: .trailing
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            preview.padding(.horizontal, 28)
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(Array(["图标整理", "展开方式", "外观"].enumerated()), id: \.offset) { index, title in
                        choice(title, selected: selection == index) { selection = index; more = false }
                    }
                    Spacer()
                    if let id = displayID, let name = displays.knownDisplays[id]?.name {
                        Text(name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                Divider().padding(.horizontal, 20)
                Group {
                    if selection == 0 {
                        MenuBarLayoutSettingsPane(itemManager: state.itemManager, advancedSettings: state.settings.advanced)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                if selection == 2 { appearanceControls } else { interactionControls }
                                Divider().padding(.vertical, 14)
                                DisclosureGroup(isExpanded: $more) {
                                    advancedControls.padding(.top, 12)
                                } label: {
                                    label("更多设置", "图标刷新频率、显示器与其他高级选项")
                                }
                            }
                            .padding(20)
                            .padding(.bottom, 8)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            }
            .background(EmbeddedSettingsStyle.surface, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 28).padding(.bottom, 16)
        }
        .environment(state)
        .environment(\.embeddedOneBoardSettings, true)
        .toggleStyle(EmbeddedSettingsToggleStyle())
        .controlSize(.small)
        .tint(EmbeddedSettingsStyle.accent)
        .frame(minWidth: 480, minHeight: 350)
        .task {
            state.imageCache.markSettingsPaneOpened()
            await refresh()
        }
        .onDisappear {
            demoTask?.cancel()
            hoverTask?.cancel()
            state.imageCache.markSettingsPaneClosed()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            Task { await refresh() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
            if activeDisplayID != displays.activeMenuBarDisplayUUID { Task { await refresh() } }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("实时预览").font(.system(size: 18, weight: .semibold))
                    Text("无需展开真实菜单栏，也能查看效果").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 2) {
                    choice("收起", selected: !expanded, prominent: true) { stopDemo(); expanded = false }
                    choice("展开", selected: expanded, prominent: true) { stopDemo(); expanded = true }
                }
                .padding(2).background(EmbeddedSettingsStyle.surface, in: RoundedRectangle(cornerRadius: 9))
            }
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "apple.logo")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            Text("Finder").fontWeight(.semibold)
                            ForEach(["文件", "编辑", "显示", "前往", "窗口", "帮助"], id: \.self) { Text($0) }
                        }.fixedSize()
                        HStack(spacing: 10) { Text("Finder").fontWeight(.semibold); Text("文件") }
                    }
                    Spacer(minLength: 8)
                    if !configuration.useIceBar && expanded { iconStrip(section: .hidden, limit: 3) }
                    dividerPreview
                    iconStrip(section: .visible, limit: 3)
                    Button { stopDemo(); expanded.toggle() } label: {
                        Image(systemName: "square.3.layers.3d")
                    }.buttonStyle(.plain).help("点击演示展开或收起")
                }
                .font(.system(size: 12))
                .padding(.horizontal, 14).frame(height: 34)
                .background(EmbeddedSettingsStyle.surface, in: RoundedRectangle(cornerRadius: 8))
                .onTapGesture {
                    if state.settings.general.showOnClick { expanded.toggle() }
                }
                .onHover { inside in
                    hoverTask?.cancel()
                    if inside && state.settings.general.showOnHover {
                        hoverTask = Task { @MainActor in
                            try? await Task.sleep(for: .seconds(state.settings.advanced.showOnHoverDelay))
                            guard !Task.isCancelled else { return }
                            expanded = true
                        }
                    }
                }
                ZStack(alignment: previewAlignment) {
                    Color.clear
                    if expanded && configuration.useIceBar {
                        previewShelf
                            .padding(.horizontal, configuration.iceBarLocation == .iceIcon ? 24 : 0)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .frame(height: configuration.iceBarLayout == .horizontal ? 45 : 78)
                .clipped()
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: expanded)
            HStack(spacing: 8) {
                Text(previewCaption).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("演示展开") { demonstrate() }.buttonStyle(.bordered)
                Button { Task { await refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                }.buttonStyle(.bordered).disabled(refreshing).help("刷新图标")
            }
        }
        .padding(16)
        .background(EmbeddedSettingsStyle.previewBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.06)))
    }

    private var previewCaption: String {
        let items = state.itemManager.itemCache.managedItems(for: .hidden)
        if items.isEmpty { return refreshing ? "正在读取图标…" : "隐藏区域暂无图标；可在“图标整理”中拖入" }
        if items.contains(where: { state.imageCache.images[$0.tag] == nil }) {
            return "部分图标使用缓存或应用图标代替；外观调整即时生效"
        }
        return "预览独立展开，外观调整即时生效"
    }

    private var previewShelf: some View {
        Group {
            if configuration.iceBarLayout == .horizontal {
                iconStrip(section: .hidden, limit: 9)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26)), count: configuration.iceBarLayout == .vertical ? 1 : min(configuration.gridColumns, 6)), spacing: 5) {
                    ForEach(Array(state.itemManager.itemCache.managedItems(for: .hidden).prefix(configuration.iceBarLayout == .vertical ? 2 : 12)), id: \.tag) { item in
                        previewIcon(item)
                    }
                }.fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(EmbeddedSettingsStyle.surface, in: RoundedRectangle(cornerRadius: style.cornerRadius(height: 36)))
        .overlay(RoundedRectangle(cornerRadius: style.cornerRadius(height: 36)).strokeBorder(.primary.opacity(0.09)))
    }

    private func iconStrip(section: MenuBarSection.Name, limit: Int) -> some View {
        let items = state.itemManager.itemCache.managedItems(for: section).filter { !$0.isControlItem }
        return HStack(spacing: 10) {
            ForEach(Array(items.prefix(limit)), id: \.tag) { item in previewIcon(item) }
            if items.count > limit { Text("+\(items.count - limit)").font(.system(size: 10)).foregroundStyle(.secondary) }
            if items.isEmpty && section == .hidden { Text("暂无隐藏图标").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    private func previewIcon(_ item: MenuBarItem) -> some View {
        let capture = state.imageCache.image(for: item.tag)?.appearanceAdaptiveImage(for: item.tag)
        let image = capture ?? item.sourceApplication?.icon
        let width: CGFloat = capture.map { min(78, max(20, $0.size.width / max(1, $0.size.height) * 22)) } ?? 22
        return Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed").resizable().scaledToFit()
            }
        }.frame(width: width, height: 22).help(item.displayName).accessibilityLabel(item.displayName)
    }

    @ViewBuilder private var dividerPreview: some View {
        switch state.settings.advanced.sectionDividerStyle {
        case .noDivider: EmptyView()
        case .chevron: Image(systemName: "chevron.right").font(.system(size: 9))
        case .dot: Image(systemName: "circle.fill").font(.system(size: 4))
        case .line: Rectangle().fill(.secondary).frame(width: 1, height: 14)
        }
    }

    private var appearanceControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            label("展开栏样式", "隐藏图标展开后的面板形状")
            HStack(spacing: 10) {
                ForEach(EmbeddedBarStyle.allCases, id: \.self) { candidate in
                    Button { styleValue = candidate.rawValue; expanded = true } label: {
                        VStack(spacing: 8) {
                            HStack(spacing: 9) {
                                Image(systemName: "wifi")
                                Image(systemName: "headphones")
                                Image(systemName: "calendar")
                            }
                            .font(.system(size: 12)).padding(.horizontal, 12).frame(height: 30)
                            .background(EmbeddedSettingsStyle.surface, in: RoundedRectangle(cornerRadius: candidate.cornerRadius(height: 30)))
                            .overlay(RoundedRectangle(cornerRadius: candidate.cornerRadius(height: 30)).strokeBorder(.primary.opacity(0.16)))
                            Text(candidate.title).font(.system(size: 12, weight: .medium))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .foregroundStyle(candidate == style ? EmbeddedSettingsStyle.accent : .primary)
                        .background(candidate == style ? EmbeddedSettingsStyle.accent.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(candidate == style ? EmbeddedSettingsStyle.accent : .primary.opacity(0.10)))
                    }.buttonStyle(.plain).accessibilityAddTraits(candidate == style ? .isSelected : [])
                }
            }
            Divider()
            row("展开位置", "选择当前显示器上隐藏图标面板出现的位置") {
                Picker("展开位置", selection: configBinding(\.iceBarLocation, update: { $0.withIceBarLocation($1) })) {
                    ForEach(IceBarLocation.allCases) { value in Text(locationTitle(value)).tag(value) }
                }.labelsHidden().frame(maxWidth: 200)
            }
            Divider()
            row("区域分隔线", "图标展开时，在不同区域之间显示标记") {
                HStack(spacing: 6) {
                    ForEach(SectionDividerStyle.allCases.filter { $0 != .chevron || state.settings.advanced.sectionDividerStyle == .chevron }) { value in
                        Button { state.settings.advanced.sectionDividerStyle = value } label: {
                            HStack(spacing: 8) {
                                if value == .dot { Image(systemName: "circle.fill").font(.system(size: 5)) }
                                if value == .line { Text("│") }
                                Text(dividerTitle(value))
                            }
                            .font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity).frame(height: 32)
                            .foregroundStyle(state.settings.advanced.sectionDividerStyle == value ? EmbeddedSettingsStyle.accent : .primary)
                            .background(state.settings.advanced.sectionDividerStyle == value ? EmbeddedSettingsStyle.accent.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(state.settings.advanced.sectionDividerStyle == value ? EmbeddedSettingsStyle.accent : .primary.opacity(0.10)))
                        }.buttonStyle(.plain)
                    }
                }.frame(minWidth: 260, maxWidth: 400)
            }
            if !configuration.useIceBar {
                Text("当前在系统菜单栏内展开；启用独立展开栏后，面板样式才会用于实际图标。").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }.disabled(displayID == nil)
    }

    private var interactionControls: some View {
        @Bindable var general = state.settings.general
        @Bindable var advanced = state.settings.advanced
        return VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: configBinding(\.useIceBar, update: { $0.withUseIceBar($1) })) {
                label("使用独立展开栏", "在菜单栏下方显示隐藏图标，避免被刘海遮挡")
            }
            Divider()
            Toggle(isOn: $general.showOnClick) { label("点击空白处展开", "点击菜单栏的空白区域，显示隐藏图标") }
            Toggle(isOn: $general.showOnHover) { label("悬停展开", "鼠标停留在菜单栏空白区域时展开；可在上方预览中体验") }
            if general.showOnHover {
                row("悬停等待", "停留多久后展开") {
                    Slider(value: $advanced.showOnHoverDelay, in: 0...1, step: 0.1).frame(width: 130)
                    Text(String(format: "%.1f 秒", advanced.showOnHoverDelay)).monospacedDigit().frame(width: 45)
                }
            }
            Toggle(isOn: $general.showOnScroll) { label("滚动展开", "在菜单栏上滚动鼠标或滑动触控板时展开") }
            Divider()
            Toggle(isOn: $general.autoRehide) { label("自动收起", "使用后按下方方式收起隐藏图标") }
            if general.autoRehide {
                Picker("收起方式", selection: $general.rehideStrategy) {
                    Text("智能收起").tag(RehideStrategy.smart)
                    Text("定时收起").tag(RehideStrategy.timed)
                    Text("切换应用时").tag(RehideStrategy.focusedApp)
                }
                if general.rehideStrategy == .timed {
                    row("展开时长", "演示展开会使用这个等待时间") {
                        Slider(value: $general.rehideInterval, in: 0...30, step: 1).frame(width: 130)
                        Text("\(Int(general.rehideInterval)) 秒").monospacedDigit().frame(width: 45)
                    }
                }
            }
        }
    }

    private var advancedControls: some View {
        @Bindable var advanced = state.settings.advanced
        let fps = Binding<Double>(get: { advanced.iconRefreshInterval > 0 ? 1 / advanced.iconRefreshInterval : 0 }, set: { advanced.iconRefreshInterval = $0 > 0 ? 1 / $0 : 0 })
        return VStack(alignment: .leading, spacing: 14) {
            row("图标刷新频率", "只影响动态图标的更新；越高越流畅，也会增加 CPU 占用。0 表示关闭定时刷新") {
                Slider(value: fps, in: 0...MenuBarItemImageCache.maxIconRefreshRate, step: 1).frame(width: 120)
                Text("\(Int(fps.wrappedValue)) fps").monospacedDigit().frame(width: 45)
            }
            row("图标排列", "选择独立展开栏内的图标排列方式") {
                Picker("图标排列", selection: configBinding(\.iceBarLayout, update: { $0.withIceBarLayout($1) })) {
                    ForEach(IceBarLayout.allCases) { Text($0.localized).tag($0) }
                }.labelsHidden()
            }
            DisclosureGroup("显示器、全局模板与间距") {
                DisplaySettingsPane(displaySettings: displays).frame(height: 400)
            }
            DisclosureGroup("其他手势与收起选项") {
                GeneralSettingsPane(settings: state.settings.general, advancedSettings: advanced).frame(height: 350)
            }
        }
    }

    private func configBinding<Value>(_ keyPath: KeyPath<DisplayIceBarConfiguration, Value>, update: @escaping (DisplayIceBarConfiguration, Value) -> DisplayIceBarConfiguration) -> Binding<Value> {
        Binding(get: { configuration[keyPath: keyPath] }, set: { value in
            guard let id = displayID else { return }
            displays.updateConfiguration(forDisplayUUID: id) { update($0, value) }
        })
    }

    private func choice(_ title: String, selected: Bool, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 14).frame(height: 30)
                .foregroundStyle(selected ? (prominent ? Color.white : EmbeddedSettingsStyle.accent) : .secondary)
                .background(selected ? EmbeddedSettingsStyle.accent.opacity(prominent ? 1 : 0.10) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row<Content: View>(_ title: String, _ detail: String, @ViewBuilder content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { label(title, detail); Spacer(minLength: 8); content() }
            VStack(alignment: .leading, spacing: 10) { label(title, detail); HStack { content() } }
        }
    }

    private func locationTitle(_ value: IceBarLocation) -> String {
        switch value {
        case .dynamic: "自动选择位置"
        case .mousePointer: "鼠标指针下方"
        case .iceIcon: "菜单栏图标下方"
        case .leftAligned: "屏幕左侧"
        case .rightAligned: "屏幕右侧"
        }
    }

    private func dividerTitle(_ value: SectionDividerStyle) -> String {
        switch value {
        case .noDivider: "无"
        case .chevron: "箭头"
        case .dot: "圆点"
        case .line: "竖线"
        }
    }

    private func stopDemo() { demoTask?.cancel(); hoverTask?.cancel() }

    private func demonstrate() {
        stopDemo()
        expanded = false
        demoTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            expanded = true
            if state.settings.general.autoRehide && state.settings.general.rehideStrategy == .timed {
                try? await Task.sleep(for: .seconds(state.settings.general.rehideInterval))
                guard !Task.isCancelled else { return }
                expanded = false
            }
        }
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        activeDisplayID = displays.activeMenuBarDisplayUUID
        defer { refreshing = false }
        await state.itemManager.cacheItemsRegardless(skipRecentMoveCheck: true)
        guard !Task.isCancelled else { return }
        await state.imageCache.updateCacheWithoutChecks(sections: MenuBarSection.Name.allCases)
    }
}
