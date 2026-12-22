import SwiftUI

// All state in this experiment belongs to the prototype window.
enum PanelZone: String, CaseIterable, Identifiable {
    case grid = "快捷卡片", list = "操作列表", more = "更多工具"
    var id: Self { self }
}

struct PanelTool: Identifiable {
    let id: String
    let icon: String
    let color: Color
    let detail: String
    let key: String
    let zone: PanelZone
    init(_ title: String, _ icon: String, _ color: Color, _ detail: String, _ zone: PanelZone, _ key: String = "") {
        id = title
        self.icon = icon
        self.color = color
        self.detail = detail
        self.zone = zone
        self.key = key
    }
    var provider: String? {
        switch id {
        case "剪贴板": "clipboard"
        case "待办列表": "todo"
        case "工具箱": "text-tools"
        case "文件处理": "file-processing"
        case "网络抓包": "network-capture"
        case "应用管理": "app-uninstaller"
        case "在桌面新建文件": "finder-enhancements"
        case "截图历史": "screenshot"
        case "快捷搜索", "启动台": "launcher"
        case "网关切换": "gateway"
        case "文件暂存", "扫码互传": "file-staging"
        case "本地知识库", "屏幕记忆": "local-intelligence"
        default: nil
        }
    }
    static let all: [PanelTool] = [
        .init("剪贴板", "doc.on.clipboard.fill", .indigo, "历史与收藏", .grid),
        .init("待办列表", "checklist", .green, "8 项待办", .grid),
        .init("工具箱", "curlybraces", .gray, "文本与加密", .grid),
        .init("文件处理", "square.stack.3d.up.fill", .blue, "压缩与转换", .grid),
        .init("网络抓包", "network", .cyan, "工作台", .grid),
        .init("应用管理", "square.grid.2x2.fill", .teal, "卸载与清理", .grid),
        .init("在桌面新建文件", "doc.badge.plus", .orange, "选择文件类型", .list),
        .init("截图历史", "clock.arrow.circlepath", .blue, "截图与录屏", .list, "⌥H"),
        .init("快捷搜索", "magnifyingglass", .indigo, "搜索与命令", .list, "⌘Space"),
        .init("启动台", "square.grid.3x3.fill", .purple, "全部应用", .list, "⌥L"),
        .init("网关切换", "network", .cyan, "网络配置", .list, "⌥G"),
        .init("文件暂存", "tray.full.fill", .orange, "暂存区", .more),
        .init("扫码互传", "qrcode", .teal, "局域网传输", .more),
        .init("远程桌面", "display.2", .blue, "我的设备", .more),
        .init("本地知识库", "books.vertical.fill", .purple, "文件与索引", .more),
        .init("屏幕记忆", "clock.arrow.circlepath", .pink, "回想", .more)
    ]
}

struct PanelLayout {
    var order = Dictionary(grouping: PanelTool.all, by: \.zone)
    var hidden = Set<String>()
    mutating func updatePlugin(_ id: String, installed: Bool) {
        for tool in PanelTool.all where tool.provider.map({ "com.oneboard.plugin." + $0 == id }) == true {
            if installed {
                if !order.values.joined().contains(where: { $0.id == tool.id }) { move(tool, to: .more) }
            } else {
                for zone in PanelZone.allCases { order[zone]?.removeAll { $0.id == tool.id } }
                hidden.remove(tool.id)
            }
        }
    }

    var status = true
    func tools(_ zone: PanelZone, hidden isHidden: Bool = false) -> [PanelTool] {
        order[zone, default: []].filter { hidden.contains($0.id) == isHidden }
    }
    func accepts(_ zone: PanelZone) -> Bool { zone != .grid || tools(.grid).count < 8 }
    mutating func move(_ tool: PanelTool, to zone: PanelZone) {
        guard accepts(zone) else { return }
        for section in PanelZone.allCases { order[section]?.removeAll { $0.id == tool.id } }
        hidden.remove(tool.id)
        order[zone, default: []].append(tool)
    }
    // Section markers are fixed. Only commit a complete, valid permutation.
    mutating func arrange(_ ids: [String]) -> Bool {
        var next = [PanelZone: [PanelTool]]()
        var zone = PanelZone.grid
        let original = order.values.flatMap { $0 }
        for id in ids {
            if let header = PanelZone(rawValue: id) { zone = header }
            else if let tool = original.first(where: { $0.id == id }) {
                next[zone, default: []].append(tool)
            }
        }
        guard next[.grid, default: []].count <= 8 else { return false }
        for section in PanelZone.allCases {
            next[section, default: []] += tools(section, hidden: true)
        }
        guard Set(next.values.flatMap { $0 }.map(\.id)) == Set(original.map(\.id)) else { return false }
        order = next
        return true
    }
}

struct WorkspacePanel: View {
    @ObservedObject var state: PrototypeState
    var settings: (() -> Void)? = nil
    var customize: () -> Void
    @State private var hovered = ""
    @State private var popup = ""
    @State private var choosingType = false
    @State private var demo = ""

    private func show(_ title: String) {
        popup = ""
        demo = title
    }

    var body: some View {
        let grid = state.panel.tools(.grid)
        let list = state.panel.tools(.list)
        let more = state.panel.tools(.more)
        VStack(spacing: 0) {
            if !grid.isEmpty {
                LazyVGrid(columns: [.init(.flexible(), spacing: 8), .init(.flexible())], spacing: 8) {
                    ForEach(grid) { tile($0) }
                }.padding(12)
                if !list.isEmpty || !more.isEmpty { Divider().padding(.horizontal, 12) }
            }
            if !list.isEmpty || !more.isEmpty {
                VStack(spacing: 2) {
                    ForEach(list) { row($0) }
                    if !more.isEmpty {
                        row(PanelTool("更多工具", "ellipsis.circle", .secondary, "", .list))
                    }
                }.padding(8)
            } else if grid.isEmpty {
                Button("添加常用工具", action: customize).padding(24)
            }
            Divider()
            HStack(spacing: 18) {
                Button(action: settings ?? customize) {
                    Label("设置", systemImage: "gearshape")
                }
                Spacer()
                Button("维护") { popup = "维护" }
                    .popover(isPresented: opened("维护")) {
                        popupList(["检查更新", "查看运行日志", "重新启动"])
                    }
                Button("退出") { show("退出 OneBoard") }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .buttonStyle(.plain).padding(.horizontal, 16).frame(height: 42)
        }
        .frame(width: 310)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 16))
        .contextMenu { Button("自定义菜单栏", action: customize) }
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(FeaturePalette.border))
        .popover(isPresented: Binding(get: { !demo.isEmpty }, set: { if !$0 { demo = "" } })) {
            Label("预览动作 · " + demo, systemImage: "checkmark.circle").padding(14)
        }
        .prototypeStatus(.iterating("快捷面板"), highlightIterating: state.highlightIteratingOnly)
    }

    private func opened(_ id: String) -> Binding<Bool> {
        Binding(get: { popup == id }, set: { if $0 { popup = id } else if popup == id { popup = "" } })
    }
    private func popupList(_ titles: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(titles, id: \.self) { title in
                Button(title) { show(title) }.buttonStyle(.plain).padding(5)
            }
        }.padding(8)
    }
    @ViewBuilder private func children(_ tool: PanelTool) -> some View {
        if tool.id == "更多工具" {
            VStack(spacing: 2) {
                if choosingType {
                    Button("返回更多工具") { choosingType = false }.buttonStyle(.plain).padding(6)
                    popupList(state.contextMenuEnabledFileTypes.map { "新建 ." + $0 + " 文件" })
                } else {
                ForEach(state.panel.tools(.more)) { item in
                    Button {
                        if item.id == "在桌面新建文件" { choosingType = true }
                        else { run(item) }
                    } label: {
                        HStack {
                            Image(systemName: item.icon).frame(width: 18)
                            Text(item.id)
                            Spacer()
                        }.padding(6).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Divider()
                Button("自定义菜单…") { popup = ""; customize() }.buttonStyle(.plain).padding(6)
                }
            }.padding(8).frame(width: 196).onDisappear { choosingType = false }
        } else if tool.id == "在桌面新建文件" {
            popupList(state.contextMenuEnabledFileTypes.map { "新建 .\($0) 文件" })
        }
    }
    private func run(_ tool: PanelTool) {
        if ["在桌面新建文件", "更多工具"].contains(tool.id) && popup != "更多工具" { popup = tool.id }
        else { show(tool.id) }
    }
    private func tile(_ tool: PanelTool) -> some View {
        Button { run(tool) } label: {
            HStack(spacing: 9) {
                SettingsBadgeIcon(symbol: tool.icon, color: tool.color, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.id == "在桌面新建文件" ? "桌面新建" : tool.id).font(.system(size: 12.5, weight: .semibold))
                    Text(tool.detail).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer(minLength: 0)
            }.padding(9)
                .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(hovered == tool.id ? SettingsPalette.accent : FeaturePalette.border))
        }.buttonStyle(.plain).onHover { hovered = $0 ? tool.id : "" }
            .popover(isPresented: opened(tool.id)) { children(tool) }
    }
    private func row(_ tool: PanelTool) -> some View {
        Button { run(tool) } label: {
            HStack(spacing: 10) {
                Image(systemName: tool.icon).frame(width: 17).foregroundStyle(.secondary)
                Text(tool.id).font(.system(size: 13, weight: .medium))
                Spacer()
                if ["在桌面新建文件", "更多工具"].contains(tool.id) {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(tool.key).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
                .background(hovered == tool.id ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).onHover { hovered = $0 ? tool.id : "" }
            .popover(isPresented: opened(tool.id)) { children(tool) }
    }
}

struct PanelDesigner: View {
    @ObservedObject var state: PrototypeState
    @State private var query = ""
    @State private var reveal = false
    @State private var expanded = false
    @State private var limit = false
    private var rows: [MenuLayoutRow] {
        PanelZone.allCases.flatMap { zone in
            [MenuLayoutRow(id: zone.rawValue)] + state.panel.tools(zone).filter(matches).map { MenuLayoutRow(id: $0.id, tool: $0) }
        }
    }
    private func matches(_ tool: PanelTool) -> Bool {
        query.isEmpty || tool.id.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        VStack(spacing: 14) {
            SettingsCard {
                HStack(spacing: 24) {
                    Text("状态图标").fontWeight(.semibold)
                    if state.available("calendar") { Toggle("日历", isOn: $state.calendarShowInMenuBar).toggleStyle(WorkspaceSwitch()).fixedSize() }
                    if state.available("system-status") { Toggle("Mac 状态", isOn: $state.panel.status).toggleStyle(WorkspaceSwitch()).fixedSize() }
                    Spacer()
                    Button("恢复默认布局") {
                        var reset = PanelLayout()
                        for plugin in state.pluginItems where !plugin.isInstalled { reset.updatePlugin(plugin.id, installed: false) }
                        state.panel = reset
                        query = ""; reveal = false; limit = false
                    }.buttonStyle(SettingsActionStyle())
                }.font(.system(size: 13)).padding(.horizontal, 16).padding(.vertical, 12)
            }
            HStack(alignment: .top, spacing: 18) {
                editor
                ScrollView {
                    VStack(spacing: 14) {
                        HStack {
                            Text("实时预览").font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Button { expanded = true } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                            }.buttonStyle(.plain).help("单独查看快捷面板")
                        }
                        WorkspacePanel(state: state, settings: { expanded = false }) { query = ""; reveal = true }
                    }.padding(18).frame(width: 362)
                        .background(SettingsPalette.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                }.frame(width: 362).scrollIndicators(.hidden)
            }
        }.padding(.horizontal, 28).padding(.bottom, 22)
            .sheet(isPresented: $expanded) {
                VStack { WorkspacePanel(state: state) { expanded = false }; Button("完成") { expanded = false } }
                    .padding(22)
            }
            .onAppear { focus(state.workspaceFocus) }
            .onChange(of: state.workspaceFocus) { _, value in focus(value) }
            .prototypeStatus(.iterating("菜单栏布局"), highlightIterating: state.highlightIteratingOnly)
    }

    private func focus(_ value: String) {
        query = !value.isEmpty && PanelTool.all.contains(where: { $0.id.contains(value) }) ? value : ""
    }

    private var editor: some View {
        SettingsCard {
            VStack(spacing: 6) {
                LabelledSearch(text: $query, prompt: "搜索全部工具")
                if limit {
                    Text("快捷卡片已满，请先移出一张卡片").font(.caption).foregroundStyle(.orange)
                }
                ScrollView {
                    VStack(spacing: 0) {
                        SettingsReorderList(items: rows, title: { $0.id }, onCommit: { ids in
                            limit = !state.panel.arrange(ids)
                        }, rowSpacing: 0) { row, handle in
                            if let tool = row.tool {
                                toolRow(tool, hidden: false, handle: handle)
                            } else if let zone = PanelZone(rawValue: row.id) {
                                let count = state.panel.tools(zone).filter(matches).count
                                HStack(spacing: 8) {
                                    Text(zone.rawValue).fontWeight(.semibold)
                                    Text(String(count) + (zone == .grid && query.isEmpty ? " / 8" : ""))
                                        .foregroundStyle(.secondary).monospacedDigit()
                                    Spacer()
                                    if zone == .grid && !state.panel.accepts(zone) { Text("已满").foregroundStyle(.orange) }
                                }.font(.system(size: 12)).padding(.horizontal, 6).frame(height: 30)
                                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        let hidden = PanelTool.all.filter { state.panel.hidden.contains($0.id) && matches($0) }
                        Button { reveal.toggle() } label: {
                            HStack {
                                Image(systemName: reveal || !query.isEmpty ? "chevron.down" : "chevron.right")
                                Text("已隐藏  " + String(hidden.count))
                                Spacer()
                            }.font(.system(size: 12, weight: .medium)).frame(height: 30).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(!query.isEmpty || hidden.isEmpty)
                        if reveal || !query.isEmpty {
                            ForEach(hidden) { tool in toolRow(tool, hidden: true, handle: AnyView(EmptyView())) }
                        }
                        if rows.count == 3 && hidden.isEmpty { Text("没有匹配的工具").foregroundStyle(.secondary) }
                    }
                }.scrollIndicators(.hidden)
            }.padding(12)
        }.frame(maxWidth: .infinity)
    }

    private func toolRow(_ tool: PanelTool, hidden: Bool, handle: AnyView) -> some View {
        let zone = PanelZone.allCases.first { state.panel.order[$0]?.contains(where: { $0.id == tool.id }) == true } ?? tool.zone
        return HStack(spacing: 9) {
            if query.isEmpty { handle }
            SettingsBadgeIcon(symbol: tool.icon, color: tool.color, size: 19)
            Text(tool.id).font(.system(size: 12.5))
            Spacer()
            if hidden { Text(zone.rawValue).font(.caption).foregroundStyle(.secondary) }
            Button {
                limit = false
                if hidden {
                    if state.panel.accepts(zone) { state.panel.hidden.remove(tool.id) }
                    else { limit = true }
                } else { state.panel.hidden.insert(tool.id) }
            } label: { Image(systemName: hidden ? "eye.slash" : "eye").frame(width: 24, height: 26) }
                .buttonStyle(.plain).help(hidden ? "恢复显示" : "隐藏")
            Menu {
                ForEach(PanelZone.allCases.filter { $0 != zone }) { target in
                    Button("移至" + target.rawValue) { state.panel.move(tool, to: target); limit = false }
                        .disabled(!state.panel.accepts(target))
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().help("移动工具")
        }.padding(.horizontal, 5).frame(height: 30)
    }
}

private struct MenuLayoutRow: Identifiable {
    let id: String
    var tool: PanelTool? = nil
}
