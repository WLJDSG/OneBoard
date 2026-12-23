import SwiftUI
import OneBoardCore

enum PanelZone: String, CaseIterable, Identifiable {
    case grid, list, more
    var id: String { ":" + rawValue }
    var title: String {
        switch self {
        case .grid: L10n.tr("快捷卡片")
        case .list: L10n.tr("操作列表")
        case .more: L10n.tr("更多工具")
        }
    }
}

struct PanelTool: RawRepresentable, Hashable, Identifiable, Sendable {
    let rawValue: String
    private init(_ id: String) { rawValue = id }
    init?(rawValue: String) {
        guard Self.allCases.contains(where: { $0.rawValue == rawValue }) ||
              QuickLaunchBindings.featureOwner(rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }
    static let clipboard = Self("clipboard")
    static let todo = Self("todo")
    static let tools = Self("tools")
    static let files = Self("files")
    static let capture = Self("capture")
    static let apps = Self("apps")
    static let newFile = Self("newFile")
    static let history = Self("history")
    static let search = Self("search")
    static let launchpad = Self("launchpad")
    static let gateway = Self("gateway")
    static let staging = Self("staging")
    static let transfer = Self("transfer")
    static let remote = Self("remote")
    static let knowledge = Self("knowledge")
    static let memory = Self("memory")
    static let allCases: [Self] = [.clipboard, .todo, .tools, .files, .capture, .apps, .newFile, .history,
                                   .search, .launchpad, .gateway, .transfer, .remote, .knowledge, .memory]
    @MainActor static var registered: [Self] {
        allCases + QuickLaunchBindings.catalog.extraPanels.compactMap(Self.init(rawValue:))
    }
    var id: String { rawValue }
    static let remoteID = "com.oneboard.plugin.remote-desktop"

    var themeIconTargetID: String { "menuTool.\(id)" }

    var fallbackThemeIconTargetID: String? {
        switch self {
        case .clipboard: return "history"
        case .todo: return "schedule"
        case .files: return "files"
        case .apps: return "appManager"
        case .history: return "screenshotHistory"
        case .search, .launchpad: return "launcher"
        case .gateway: return "gateway"
        case .remote: return "plugin:com.oneboard.plugin.remote-desktop:remoteDesktop"
        case .knowledge: return "intelligence"
        case .memory: return "plugin:com.oneboard.plugin.screen-memory:screenMemory"
        default: return nil
        }
    }

    @MainActor func resolvedThemeIconTargetID(using manager: OneBoardThemeManager = .shared) -> String {
        if manager.customIcon(for: themeIconTargetID) != nil {
            return themeIconTargetID
        }
        if let fallback = fallbackThemeIconTargetID, manager.customIcon(for: fallback) != nil {
            return fallback
        }
        return themeIconTargetID
    }

    @MainActor var info: (title: String, icon: String, tint: Color, detail: String, plugin: String) {
        if let tool = QuickLaunchBindings.catalog.panels[id], self == .apps || id.hasPrefix(QuickLaunchBindings.featurePrefix) {
            return (tool.title, tool.symbol, tool.color, tool.detail.isEmpty && self == .apps ? L10n.tr("卸载与清理") : tool.detail, tool.plugin)
        }
        return switch self {
        case .clipboard: (L10n.tr("剪贴板"), "doc.on.clipboard.fill", .indigo, L10n.tr("历史与收藏"), OneBoardPluginID.clipboard)
        case .todo: (L10n.tr("待办列表"), "checklist", .green, L10n.tr("快速查看"), OneBoardPluginID.todo)
        case .tools: (L10n.tr("工具箱"), "curlybraces", .gray, L10n.tr("文本与加密"), OneBoardPluginID.textTools)
        case .files: (L10n.tr("文件处理"), "square.stack.3d.up.fill", .blue, L10n.tr("压缩与转换"), OneBoardPluginID.fileProcessing)
        case .capture: (L10n.tr("网络抓包"), "globe", .cyan, L10n.tr("工作台"), OneBoardPluginID.networkCapture)
        case .newFile: (L10n.tr("在桌面新建文件"), "doc.badge.plus", .orange, L10n.tr("新建文件类型"), OneBoardPluginID.finderEnhancements)
        case .history: (L10n.tr("截图历史"), "clock.arrow.circlepath", .blue, L10n.tr("截图与录屏"), OneBoardPluginID.screenshot)
        case .search: (L10n.tr("快捷搜索"), "magnifyingglass", .indigo, L10n.tr("搜索与命令"), OneBoardPluginID.launcher)
        case .launchpad: (L10n.tr("启动台"), "square.grid.3x3.fill", .purple, L10n.tr("全部应用"), OneBoardPluginID.launcher)
        case .gateway: (L10n.tr("网关切换"), "network", .cyan, L10n.tr("网络配置"), OneBoardPluginID.gateway)
        case .staging: (L10n.tr("文件暂存"), "tray.fill", .orange, L10n.tr("文件暂存区"), OneBoardPluginID.fileStaging)
        case .transfer: (L10n.tr("扫码互传"), "qrcode", .teal, L10n.tr("局域网传输"), OneBoardPluginID.fileStaging)
        case .remote: (L10n.tr("远程桌面"), "display.2", .blue, L10n.tr("设置"), Self.remoteID)
        case .knowledge: (L10n.tr("本地知识库"), "books.vertical.fill", .purple, L10n.tr("文件与索引"), OneBoardPluginID.localIntelligence)
        case .memory: (L10n.tr("屏幕记忆"), "clock.arrow.circlepath", .pink, L10n.tr("回想"), OneBoardPluginID.screenMemory)
        default: ("", "", .clear, "", QuickLaunchBindings.featureOwner(id) ?? "")
        }
    }

    @MainActor func available(_ registry: FeaturePluginRegistry, defaults: UserDefaults = .standard) -> Bool {
        if id.hasPrefix(QuickLaunchBindings.featurePrefix), QuickLaunchBindings.catalog.panels[id]?.available(in: .shared) != true { return false }
        if self == .transfer && defaults.object(forKey: "lanDrop.enabled") as? Bool == false { return false }
        if self == .history && registry.isActive(OneBoardPluginID.screenRecording) { return true }
        guard registry.isActive(info.plugin) else { return false }
        if self == .search { return defaults.object(forKey: "launcher.commandPaletteEnabled") as? Bool ?? true }
        if self == .launchpad { return defaults.object(forKey: "launcher.launchpadEnabled") as? Bool ?? true }
        return true
    }

    @MainActor func run() {
        guard available(.shared) else { return }
        let manager = MenuBarManager.shared
        switch self {
        case .clipboard: manager.openClipboardFromPopover()
        case .todo: manager.openTodoFromPopover()
        case .tools: manager.openTextToolsFromPopover()
        case .files: manager.openFileProcessingFromPopover()
        case .capture: manager.openNetworkCaptureFromPopover()
        case .history: manager.openScreenshotHistoryFromPopover()
        case .search: manager.openCommandPaletteFromPopover()
        case .launchpad: manager.openLaunchpadFromPopover()
        case .gateway: manager.openGatewayFromPopover()
        case .newFile: break // Uses the existing file type submenu.
        case .staging, .memory, .knowledge:
            manager.closeMainMenuPanel()
            let action = self == .staging ? "openShelf" : "openWindow"
            _ = InstalledPluginStore.shared.performAction(forPluginID: info.plugin, action: action,
                payloadJSON: self == .knowledge ? #"{"initialTab":"knowledge"}"# : nil)
        default:
            guard QuickLaunchBindings.catalog.panels[id] != nil else { return }
            manager.closeMainMenuPanel()
            Task { @MainActor in QuickLaunchBindings.catalog.panels[id]?.invoke() }
        }
    }
}

/// Section markers and stable action ids keep ordering independent of language and plugin availability.
struct MenuPanelLayout: Codable, Equatable {
    static let key = "settings.menuPanel.v1"
    static let initial = [":grid", "clipboard","todo","tools","files","capture","apps",
                          ":list","newFile","history","search","launchpad","gateway",
                          ":more","transfer","remote","knowledge","memory"]
    var order = initial
    var hidden = Set<String>()
    @MainActor static func current(_ data: Data) -> Self {
        load(data, registeredIDs: QuickLaunchBindings.catalog.extraPanels)
    }

    static func load(_ data: Data, registeredIDs: [String] = []) -> Self {
        var layout = decoded(data)
        var seen = Set(layout.order)
        for id in registeredIDs where QuickLaunchBindings.featureOwner(id) != nil && seen.insert(id).inserted {
            layout.order.append(id)
        }
        return layout
    }

    private static func decoded(_ data: Data) -> Self {
        guard var layout = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        var seen = Set<String>()
        layout.order = layout.order.filter { (initial.contains($0) || QuickLaunchBindings.featureOwner($0) != nil) && seen.insert($0).inserted }
        guard layout.order.first == PanelZone.grid.id,
              layout.order.filter({ $0.hasPrefix(":") }) == PanelZone.allCases.map(\.id) else { return Self() }
        layout.order += initial.filter { !seen.contains($0) }
        layout.hidden.formIntersection(layout.order.filter { !$0.hasPrefix(":") })
        return layout.tools(.grid).count <= 8 ? layout : Self()
    }

    // Only explicit uninstall changes placement. Keep visibility choices across reinstall.
    @MainActor static func recordUninstall(_ providers: Set<String>, keepData: Bool = true, defaults: UserDefaults = .standard) {
        var layout = load(defaults.data(forKey: key) ?? Data())
        let moved = layout.order.filter { id in
            guard let tool = PanelTool(rawValue: id) else { return false }
            if keepData && [OneBoardPluginID.fileStaging, OneBoardPluginID.todo].contains(tool.info.plugin) { return false }
            return providers.contains(tool.info.plugin)
        }
        guard !moved.isEmpty else { return }
        layout.order.removeAll { moved.contains($0) }
        layout.order += moved
        if let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: key) }
    }

    func zone(_ tool: PanelTool) -> PanelZone {
        let preceding = order.prefix { $0 != tool.id }
        return PanelZone.allCases.last { preceding.contains($0.id) } ?? .more
    }

    func tools(_ section: PanelZone) -> [PanelTool] {
        order.compactMap(PanelTool.init(rawValue:)).filter { !hidden.contains($0.id) && zone($0) == section }
    }

    mutating func apply(_ ids: [String], active: Set<String>) -> Bool {
        let included = Set(order.filter { $0.hasPrefix(":") || (active.contains($0) && !hidden.contains($0)) })
        guard ids.count == included.count, Set(ids) == included,
              ids.filter({ $0.hasPrefix(":") }) == PanelZone.allCases.map(\.id) else { return false }
        var next = self
        next.order = ids.filter { $0 != PanelZone.grid.id }
        next.order.insert(PanelZone.grid.id, at: 0)
        // Preserve unavailable and hidden slots within their original section.
        for group in PanelZone.allCases {
            guard let oldStart = order.firstIndex(of: group.id),
                  let start = next.order.firstIndex(of: group.id) else { return false }
            let oldSection = order.dropFirst(oldStart + 1).prefix { !$0.hasPrefix(":") }
            var end = next.order.dropFirst(start + 1).firstIndex { $0.hasPrefix(":") } ?? next.order.endIndex
            for (slot, id) in oldSection.enumerated() where !included.contains(id) {
                next.order.insert(id, at: min(start + 1 + slot, end))
                end += 1
            }
        }
        guard next.tools(.grid).count <= 8 else { return false }
        self = next
        return true
    }

    mutating func move(_ tool: PanelTool, to target: PanelZone) -> Bool {
        var next = self
        next.order.removeAll { $0 == tool.id }
        guard let start = next.order.firstIndex(of: target.id) else { return false }
        let end = next.order.dropFirst(start + 1).firstIndex { $0.hasPrefix(":") } ?? next.order.endIndex
        next.order.insert(tool.id, at: end)
        next.hidden.remove(tool.id)
        guard next.tools(.grid).count <= 8 else { return false }
        self = next
        return true
    }
}

struct MenuLayoutSettings: View {
    @ObservedObject private var registry = FeaturePluginRegistry.shared
    @AppStorage(MenuPanelLayout.key) private var data = Data()
    @AppStorage(Constants.UserDefaultsKeys.calendarShowInMenuBar) private var calendar = true
    // The external system-status plugin uses this key, not the legacy host key.
    @AppStorage("macStatus.showInMenuBar") private var status = true
    @State private var query = ""
    @State private var reveal = false
    @State private var full = false

    private struct Row: Identifiable {
        let id: String
        var tool: PanelTool? { PanelTool(rawValue: id) }
        var section: PanelZone? { PanelZone.allCases.first { $0.id == id } }
        @MainActor var title: String { tool?.info.title ?? section?.title ?? "" }
    }

    private func save(_ layout: MenuPanelLayout) {
        if let encoded = try? JSONEncoder().encode(layout) { data = encoded }
        full = false
    }

    private func refresh(_ plugin: String) {
        _ = InstalledPluginStore.shared.performAction(forPluginID: plugin, action: "updateVisibility")
    }

    var body: some View {
        VStack(spacing: 14) {
            SettingsCard {
                HStack(spacing: 16) {
                    if registry.isActive(OneBoardPluginID.calendar) || registry.isActive(OneBoardPluginID.systemStatus) {
                        Text(L10n.tr("状态图标")).fontWeight(.semibold)
                    }
                    if registry.isActive(OneBoardPluginID.calendar) {
                        Toggle(L10n.tr("日历"), isOn: $calendar)
                            .onChange(of: calendar) { _, _ in refresh(OneBoardPluginID.calendar) }
                    }
                    if registry.isActive(OneBoardPluginID.systemStatus) {
                        Toggle(L10n.tr("Mac 状态"), isOn: $status)
                            .onChange(of: status) { _, _ in refresh(OneBoardPluginID.systemStatus) }
                    }
                    Spacer()
                    Button(L10n.tr("恢复默认布局")) {
                        save(MenuPanelLayout())
                        query = ""
                        reveal = false
                    }.buttonStyle(SettingsActionStyle())
                }.font(.system(size: 13)).toggleStyle(.switch).controlSize(.small).padding(12)
            }
            HStack(alignment: .top, spacing: 14) {
                editor
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L10n.tr("实时预览")).font(.system(size: 13, weight: .semibold))
                        MainMenuPopoverView(preview: true)
                    }.padding(14).background(SettingsPalette.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                }.frame(width: 340)
            }
        }.padding(.horizontal, InterfaceMetrics.pageInset).padding(.bottom, 18)
    }

    private var editor: some View {
        let layout = MenuPanelLayout.current(data)
        let active = Set(PanelTool.registered.filter { $0.available(registry) }.map(\.id))
        let results = layout.order.compactMap(PanelTool.init(rawValue:)).filter {
            active.contains($0.id) && (query.isEmpty || $0.info.title.localizedCaseInsensitiveContains(query) || $0.info.plugin.localizedCaseInsensitiveContains(query))
        }
        let hidden = results.filter { layout.hidden.contains($0.id) }
        let rows = layout.order.filter { id in
            id.hasPrefix(":") || (!layout.hidden.contains(id) && results.contains { $0.id == id })
        }.map(Row.init)
        return SettingsCard {
            VStack(spacing: 6) {
                TextField(L10n.tr("搜索全部工具"), text: $query).textFieldStyle(.roundedBorder)
                if full { Text(L10n.tr("快捷卡片已满，请先移出一张卡片")).foregroundStyle(.orange).font(.caption) }
                ScrollView {
                    VStack(spacing: 0) {
                        SettingsReorderList(items: rows, title: { $0.title }, onCommit: { ids in
                            var edited = layout
                            if edited.apply(ids, active: active) { save(edited) } else { full = true }
                        }, rowSpacing: 0) { row, handle in
                            if let tool = row.tool {
                                toolRow(tool, layout, handle: handle)
                            } else if let section = row.section {
                                let count = layout.tools(section).filter { results.contains($0) }.count
                                HStack(spacing: 6) {
                                    Text(section.title).fontWeight(.semibold)
                                    Text(String(count) + (section == .grid ? " / 8" : "")).foregroundStyle(.secondary)
                                    Spacer()
                                }.font(.system(size: 12)).padding(.horizontal, 6).frame(height: 30)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        Button { reveal.toggle() } label: {
                            HStack {
                                Image(systemName: reveal || !query.isEmpty ? "chevron.down" : "chevron.right")
                                Text(L10n.tr("已隐藏") + "  " + String(hidden.count))
                                Spacer()
                            }.frame(height: 30).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(!query.isEmpty || hidden.isEmpty)
                        if reveal || !query.isEmpty {
                            ForEach(hidden) { tool in toolRow(tool, layout, handle: nil) }
                        }
                        if results.isEmpty { Text(L10n.tr("暂无操作")).foregroundStyle(.secondary) }
                    }
                }
            }.padding(12)
        }
    }

    private func toolRow(_ tool: PanelTool, _ layout: MenuPanelLayout, handle: AnyView?) -> some View {
        let hidden = layout.hidden.contains(tool.id)
        let zone = layout.zone(tool)
        return HStack(spacing: 8) {
            if query.isEmpty { handle }
            SettingsBadgeIcon(symbol: tool.info.icon, color: tool.info.tint, size: 19)
            Text(tool.info.title).lineLimit(1)
            if let owner = QuickLaunchBindings.featureOwner(tool.id) {
                Text(tool.info.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(owner)
            }
            Spacer(minLength: 0)
            Button {
                var next = layout
                if hidden {
                    guard zone != .grid || layout.tools(.grid).count < 8 else { full = true; return }
                    next.hidden.remove(tool.id)
                } else { next.hidden.insert(tool.id) }
                save(next)
            } label: {
                Image(systemName: hidden ? "eye.slash" : "eye").frame(width: 24, height: 27)
            }.buttonStyle(.plain).help(hidden ? L10n.tr("恢复") : L10n.tr("隐藏"))
            Menu {
                ForEach(PanelZone.allCases.filter { $0 != zone }) { target in
                    Button(L10n.format("移至%@", target.title)) {
                        var next = layout
                        if next.move(tool, to: target) { save(next) } else { full = true }
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
        }.font(.system(size: 12.5)).frame(height: 30).padding(.horizontal, 4)
    }
}
