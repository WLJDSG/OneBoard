import SwiftUI

// Use the same accent in live and offscreen previews, even in a non-key window.
struct WorkspaceSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Button { configuration.isOn.toggle() } label: {
                Capsule().fill(configuration.isOn ? SettingsPalette.accent : Color.secondary.opacity(0.28))
                    .frame(width: 36, height: 21)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 18, height: 18).padding(1.5)
                    }
            }.buttonStyle(.plain)
        }.accessibilityElement(children: .combine)
            .accessibilityValue(configuration.isOn ? "已开启" : "已关闭")
    }
}

struct WorkspaceSegments: View {
    let labels: [String]
    @Binding var selection: String
    var body: some View {
        SettingsSegmentedPicker(selection: $selection, options: labels.map { SettingsPickerOption($0, $0) })
    }
}

struct LabelledSearch: View {
    @Binding var text: String
    let prompt: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("清空搜索")
            }
        }.font(.system(size: 12)).padding(.horizontal, 9).frame(height: 30)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
    }
}

extension ProtoSettingsTab {
    var workspaceTitle: String {
        switch self {
        case .history: "剪贴板"
        case .schedule: "日历与待办"
        case .gateway: "网络与连接"
        case .aiModels, .aiAccounts: "AI 中心"
        case .plugins: "插件市场"
        default: title
        }
    }
    var workspaceIcon: String {
        switch self {
        case .history: "doc.on.clipboard.fill"
        default: systemImage
        }
    }
    var providers: [String] {
        switch self {
        case .history: ["clipboard"]
        case .translation, .recordings: ["screenshot"]
        case .schedule: ["calendar","todo"]
        case .launcher: ["launcher","mouse-scrolling"]
        case .macStatus: ["system-status"]
        case .aiModels, .aiAccounts: ["ai-hub"]
        case .memory, .intelligence: ["local-intelligence"]
        default: []
        }
    }
    var keywords: String {
        switch self {
        case .files: "访达 右键 废纸篓 新建文件 模板 暂存 设备互传 扫码 预览 接收 文件工具"
        case .recordings: "截图历史 录屏历史 保留时长"
        case .translation: "翻译 识图 OCR"
        case .appSettings: "应用管理 卸载 残留 扫描"
        case .history: "历史记录 收藏 保存 保留时长 图片 文件 富文本 密码 粘贴"
        case .menuLayout: "快捷面板 状态图标 快捷卡片 更多工具 操作列表 " + PanelTool.all.map(\.id).joined(separator: " ")
        case .launcher: "鼠标滚动 快捷搜索 启动台 滚轮"
        case .aiModels: "供应商 Codex Agent 账号 模型代理"
        case .gateway: "网关 连接 抓包 远程桌面"
        case .schedule: "日程 天气 提醒事项"
        case .authorization: "系统权限 AI 工具访问 MCP 配对 客户端 撤销"
        default: ""
        }
    }
}

extension PrototypeState {
    func available(_ key: String) -> Bool {
        !workspace || pluginItems.contains { $0.id == "com.oneboard.plugin." + key && $0.isInstalled }
    }

    static let workspaceGroups: [(id: String, title: String, tabs: [ProtoSettingsTab])] = [
        ("daily", "日常效率", [.history, .recordings, .translation, .schedule, .files]),
        ("system", "系统增强", [.launcher, .macStatus, .gateway]),
        ("ai", "AI 与知识", [.aiModels, .intelligence, .memory]),
        ("app", "应用", [.appSettings, .appearance, .menuLayout, .hotkeys, .authorization, .storage])
    ]
}

struct SettingsWorkspace<Content: View>: View {
    @ObservedObject var state: PrototypeState
    @ViewBuilder let content: () -> Content
    @Namespace private var selection
    @State private var search = ""
    @State private var hover: ProtoSettingsTab?
    @State private var collapsed = Set<String>()
    @State private var memoryDays = 7
    @State private var clipFlags = [true, true, false, true, false, true]
    @State private var screenEnabled = false
    @State private var aiSection = "Agent 客户端"
    private var current: ProtoSettingsTab { state.selectedSettingsTab }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    SettingsBadgeIcon(symbol: current.workspaceIcon, color: current.iconColor, size: 28)
                    Text(current.workspaceTitle).font(.system(size: 24, weight: .semibold))
                    Spacer()
                    if current == .plugins {
                        SettingsSegmentedPicker(selection: $state.pluginSectionTab,
                            options: ProtoPluginSectionTab.primaryTabs.map { SettingsPickerOption($0, $0.rawValue) }, compact: true)
                    } else if current == .authorization {
                        SettingsSegmentedPicker(selection: $state.accessSection,
                            options: ToolAccessPreview.Section.allCases.map { SettingsPickerOption($0, $0.rawValue) },
                            compact: true)
                    }
                }.padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 18)
                Group {
                    switch current {
                    case .history: clipboard
                    case .authorization where state.accessSection == .tools:
                        ToolAccessPage(model: $state.toolAccess)
                            .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
                    case .menuLayout:
                        PanelDesigner(state: state)
                    case .recordings:
                        SettingsForm {
                            Section {
                                SettingsDropdownPicker(title: "保留时长", selection: $state.screenshotRetentionDays,
                                    options: [7,30,90,-1].map { SettingsPickerOption($0, $0 == -1 ? "永久保留" : "\($0) 天") })
                                SettingsDropdownPicker(title: "最多保留条数", selection: $state.screenshotMaxCount,
                                    options: [50,100,200,500].map { SettingsPickerOption($0, "\($0) 条") })
                            } header: { Text("截图与录屏历史") }
                        }
                    case .memory:
                        SettingsForm {
                            Section {
                                Toggle("启用屏幕记忆", isOn: $screenEnabled).toggleStyle(WorkspaceSwitch())
                                if screenEnabled {
                                    SettingsDropdownPicker(title: "保留时长", selection: $memoryDays,
                                        options: [1,7,30].map { SettingsPickerOption($0, "\($0) 天") })
                                }
                            } header: { Text("记录与保留") }
                        }
                    case .aiModels, .aiAccounts:
                        VStack(alignment: .leading, spacing: 12) {
                            WorkspaceSegments(labels: ["Agent 客户端", "供应商"], selection: $aiSection)
                                .padding(.leading, 28)
                                .onChange(of: aiSection) { _, value in state.selectedSettingsTab = value == "供应商" ? .aiAccounts : .aiModels }
                            content()
                        }
                    default: content()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.padding(.trailing, 10)
        }.background(SettingsBackdrop())
            .prototypeStatus(.iterating("设置中心"), highlightIterating: state.highlightIteratingOnly)
    }

    private func select(_ tab: ProtoSettingsTab) {
        if let group = state.sidebarGroups.first(where: { $0.tabs.contains(tab) }) {
            collapsed.remove(group.id)
        }
        state.workspaceFocus = search
        if tab == .files && !state.available("finder-enhancements") { state.filePane = "文件工具" }
        if tab == .files && state.available("finder-enhancements") && !search.isEmpty {
            if search.contains("废纸篓") { state.finderScene = "废纸篓项目" }
            state.filePane = ["新建","模板","暂存","互传","扫码","预览","接收","工具"].contains(where: search.contains) ? "文件工具" : "右键菜单"
        }
        if tab == .aiModels {
            aiSection = search.contains("供应商") ? "供应商" : "Agent 客户端"
        }
        if tab == .authorization && !search.isEmpty {
            state.accessSection = ["AI", "工具访问", "MCP", "配对", "客户端", "撤销"].contains {
                $0.localizedCaseInsensitiveContains(search) || search.localizedCaseInsensitiveContains($0)
            } ? .tools : .system
        }
        state.selectedSettingsTab = tab == .aiModels && aiSection == "供应商" ? .aiAccounts : tab
        search = ""
    }

    private var missingPlugins: [ProtoPluginItem] {
        guard !search.isEmpty else { return [] }
        return state.pluginItems.filter { plugin in
            !plugin.isInstalled && (plugin.name.localizedCaseInsensitiveContains(search)
                || PrototypeState.workspaceGroups.flatMap(\.tabs).contains { tab in
                    tab.providers.contains { plugin.id == "com.oneboard.plugin." + $0 }
                        && (tab.workspaceTitle + tab.keywords).localizedCaseInsensitiveContains(search)
                })
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProtoWorkspaceSidebarBrand().padding(.bottom, -10)
            LabelledSearch(text: $search, prompt: "搜索设置").padding(.bottom, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(state.sidebarGroups, id: \.id) { group in
                            section(group.id, title: group.title, tabs: group.tabs)
                        }
                        ForEach(missingPlugins) { item in
                            Button {
                                state.selectedMarketplaceSourceID = item.sourceID
                                state.pluginSearchQuery = item.name
                                state.pluginMarketCategory = "全部"
                                state.pluginSectionTab = .market
                                select(.plugins)
                            } label: {
                                HStack {
                                    Text(item.name).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.down.circle")
                                }.padding(8)
                            }.buttonStyle(.plain).help("在插件市场查看")
                        }
                        if !search.isEmpty && missingPlugins.isEmpty && !state.sidebarGroups.flatMap(\.tabs).contains(where: matches) {
                            Text("没有匹配的设置").foregroundStyle(.secondary).padding()
                        }
                    }
                }.hideAppKitScrollIndicators()
                    .onAppear { if current == .menuLayout { proxy.scrollTo(current, anchor: .center) } }
                    .onChange(of: current) { _, tab in proxy.scrollTo(tab) }
            }
            Divider().padding(.vertical, 7)
            WorkspaceNavigationItem(title: "插件市场", icon: "puzzlepiece.extension.fill", iconColor: .purple,
                                    selected: current == .plugins, namespace: selection) { select(.plugins) }
            HStack {
                if state.sidebarEditing {
                    Button("恢复默认") {
                        state.sidebarGroups = PrototypeState.workspaceGroups
                        state.hiddenSidebarTabs = []; collapsed = []
                    }
                    Spacer()
                    Button("完成") { state.sidebarEditing = false }.foregroundStyle(SettingsPalette.accent)
                } else {
                    Button { state.sidebarEditing = true; search = "" } label: {
                        Label("整理", systemImage: "line.3.horizontal.decrease")
                    }
                    Spacer()
                    Button {
                        state.darkMode.toggle()
                        NSApp.windows.first?.appearance = NSAppearance(named: state.darkMode ? .darkAqua : .aqua)
                    } label: { Image(systemName: state.darkMode ? "sun.max" : "moon") }.help("切换样板间外观")
                }
            }.font(.system(size: 12)).foregroundStyle(.secondary).buttonStyle(.plain).padding(.horizontal, 12).padding(.vertical, 7)
        }.padding(12).padding(.top, 6).frame(width: 214).featureCardStyle()
            .padding(.leading, 18).padding(.vertical, 16)
    }

    private func matches(_ tab: ProtoSettingsTab) -> Bool {
        guard tab.providers.isEmpty || tab.providers.contains(where: state.available) else { return false }
        return search.isEmpty ? state.sidebarEditing || !state.hiddenSidebarTabs.contains(tab)
                       : (tab.workspaceTitle + tab.keywords).localizedCaseInsensitiveContains(search)
    }

    @ViewBuilder private func section(_ id: String, title: String, tabs: [ProtoSettingsTab]) -> some View {
        let filtered = tabs.filter(matches)
        let folded = collapsed.contains(id) && search.isEmpty && !state.sidebarEditing
        if !filtered.isEmpty {
            Button {
                if folded { collapsed.remove(id) } else { collapsed.insert(id) }
            } label: {
                HStack {
                    Text(title)
                    Spacer()
                    Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold))
                }.contentShape(Rectangle())
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .buttonStyle(.plain).padding(.horizontal, 12).padding(.vertical, 7)
            if state.sidebarEditing {
                SettingsReorderList(items: filtered, title: { $0.workspaceTitle }, onCommit: { ids in
                    guard let index = state.sidebarGroups.firstIndex(where: { $0.id == id }) else { return }
                    var moved = ids.compactMap(ProtoSettingsTab.init(rawValue:)).makeIterator()
                    state.sidebarGroups[index].tabs = tabs.map { filtered.contains($0) ? moved.next() ?? $0 : $0 }
                }, rowSpacing: 0) { tab, handle in
                    HStack {
                        handle
                        Text(tab.workspaceTitle)
                        Spacer()
                        if tab != .appSettings {
                            Button {
                                if state.hiddenSidebarTabs.contains(tab) { state.hiddenSidebarTabs.remove(tab) }
                                else { state.hiddenSidebarTabs.insert(tab); if current == tab { select(.appSettings) } }
                            } label: { Image(systemName: state.hiddenSidebarTabs.contains(tab) ? "eye.slash" : "eye") }
                                .buttonStyle(.plain).help("切换显示")
                        }
                    }.font(.system(size: 12)).padding(.horizontal, 8)
                }
            } else if !folded {
                ForEach(filtered) { tab in
                    let selected = tab == current || (current == .aiAccounts && tab == .aiModels)
                    Button { select(tab) } label: {
                        HStack(spacing: 10) {
                            SettingsBadgeIcon(symbol: tab.workspaceIcon, color: tab.iconColor, size: 19)
                            Text(tab.workspaceTitle).font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .lineLimit(1).minimumScaleFactor(0.85)
                            Spacer(minLength: 0)
                            Circle().fill(SettingsPalette.accent).frame(width: 5, height: 5).opacity(selected ? 1 : 0)
                        }.padding(.horizontal, 11).frame(height: 30).contentShape(Rectangle())
                            .foregroundStyle(selected ? SettingsPalette.accent : Color.primary.opacity(0.72))
                            .background(selected ? SettingsPalette.accent.opacity(0.11) :
                                hover == tab ? Color.primary.opacity(0.045) : .clear, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).id(tab).help(tab.workspaceTitle)
                        .onHover { hover = $0 ? tab : nil }
                }
            }
        }
    }

    private var clipboard: some View {
        SettingsForm {
            Section {
                SettingsDropdownPicker(title: "历史记录容量", selection: $state.clipboardMaxItems,
                    options: [100,200,500,1000].map { SettingsPickerOption($0, "\($0) 条") })
                SettingsDropdownPicker(title: "保留时长", selection: $state.clipboardRetentionDays,
                    options: [7,14,30,90,-1].map { SettingsPickerOption($0, $0 == -1 ? "永久" : "\($0) 天") })
            } header: { Text("历史记录") }
            Section {
                Toggle("记录图片", isOn: $clipFlags[0]).toggleStyle(WorkspaceSwitch())
                Toggle("记录文件", isOn: $clipFlags[1]).toggleStyle(WorkspaceSwitch())
                Toggle("记录富文本格式", isOn: $clipFlags[2]).toggleStyle(WorkspaceSwitch())
            } header: { Text("记录内容") }

            Section {
                Toggle("保留收藏项目", isOn: $clipFlags[3]).toggleStyle(WorkspaceSwitch())
                Toggle("忽略密码管理器", isOn: $clipFlags[4]).toggleStyle(WorkspaceSwitch())
            } header: { Text("内容过滤") }

            Section { Toggle("选中项目后直接粘贴", isOn: $clipFlags[5]).toggleStyle(WorkspaceSwitch()) } header: { Text("粘贴行为") }
        }
    }
}
