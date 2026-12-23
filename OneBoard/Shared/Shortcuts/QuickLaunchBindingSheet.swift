import SwiftUI
import AppKit
import Carbon.HIToolbox
import KeyboardShortcuts
import OneBoardCore


enum QuickLaunchTargetTab: String, CaseIterable, Identifiable {
    case all
    case tool
    case app
    case web
    case shortcut
    case file

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L10n.tr("全部")
        case .tool: return L10n.tr("工具")
        case .app: return L10n.tr("应用")
        case .web: return L10n.tr("网页")
        case .shortcut: return L10n.tr("快捷指令")
        case .file: return L10n.tr("文件")
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .tool: return "wrench.and.screwdriver"
        case .app: return "app.badge"
        case .web: return "globe"
        case .shortcut: return "sparkles"
        case .file: return "folder"
        }
    }
}

/// 点击任意键位后直接弹出的单步绑定面板，搜索优先 + 轻量自动宽度筛选标签
struct QuickLaunchBindingSheet: View {
    let keyLabel: String
    let existing: QuickLaunchBinding?
    let isHoldOverlay: Bool
    private let commitBinding: (QuickLaunchBinding) -> Void
    @State private var registrationIssue: String?
    let onUnbind: () -> Void
    let onCancel: () -> Void

    @AppStorage(QuickLaunchModifierPreset.storageKey) private var modifierPresetRaw = QuickLaunchModifierPreset.option.rawValue
    @State private var selectedTab: QuickLaunchTargetTab
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    @State private var query = ""
    @State private var webDraft = QuickLaunchBinding(kind: "web")
    private typealias Tool = (String, String, String)
    @State private var toolEntries: [QuickLaunchSearchEntry<Tool>]?
    @State private var shortcutEntries: [QuickLaunchSearchEntry<String>]?
    @State private var appEntries: [QuickLaunchSearchEntry<URL>]?

    init(
        keyLabel: String,
        existing: QuickLaunchBinding?,
        isHoldOverlay: Bool,
        onBind: @escaping (QuickLaunchBinding) -> Void,
        onUnbind: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.keyLabel = keyLabel
        self.existing = existing
        self.isHoldOverlay = isHoldOverlay
        self.commitBinding = onBind
        self.onUnbind = onUnbind
        self.onCancel = onCancel

        let initialTab: QuickLaunchTargetTab
        switch existing?.kind {
        case "tool": initialTab = .tool
        case "app": initialTab = .app
        case "web": initialTab = .web
        case "shortcut": initialTab = .shortcut
        case "file", "folder": initialTab = .file
        default: initialTab = .all
        }
        _selectedTab = State(initialValue: initialTab)
        if existing?.kind == "web", let existing {
            _webDraft = State(initialValue: existing)
        }
    }

    private func onBind(_ binding: QuickLaunchBinding) {
        if let issue = QuickLaunchBindings.registrationIssue(for: keyLabel, preset: .current()) {
            registrationIssue = issue
            return
        }
        commitBinding(binding)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedQueryURL: URL? {
        guard !trimmedQuery.isEmpty,
              let url = URL(string: trimmedQuery),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host,
              !host.isEmpty else { return nil }
        return url
    }

    private var needsApps: Bool { selectedTab == .all || selectedTab == .app }
    private var needsShortcuts: Bool { selectedTab == .all || selectedTab == .shortcut }
    private var needsTools: Bool { selectedTab == .all || selectedTab == .tool }

    private func matchingTools(_ search: QuickLaunchSearchQuery) -> [Tool] {
        guard needsTools else { return [] }
        let _ = pluginRegistry.registeredPluginIDs
        let _ = pluginRegistry.disabledPluginIDs
        let _ = pluginRegistry.uninstalledPluginIDs
        let tools: [Tool]
        if search.text.isEmpty {
            tools = QuickLaunchBindings.tools
        } else {
            // 初次打开立即输入时也能搜索，插件启停状态始终按当前值判断。
            let entries = toolEntries ?? QuickLaunchBindings.tools.map {
                QuickLaunchSearchEntry($0, name: $0.1, alternate: Self.toolSubtitle(for: $0.0))
            }
            tools = search.results(in: entries)
        }
        return tools.filter { QuickLaunchBindings.isToolEnabled($0.0) }
    }

    var body: some View {
        let search = QuickLaunchSearchQuery(query)
        let tools = matchingTools(search)
        let apps = needsApps ? search.results(in: appEntries ?? []) : []
        let shortcuts = needsShortcuts ? search.results(in: shortcutEntries ?? []) : []
        let hasURL = selectedTab == .all && normalizedQueryURL != nil
        let count = tools.count + apps.count + shortcuts.count + (hasURL ? 1 : 0)
        VStack(alignment: .leading, spacing: 0) {
            // 顶部标题栏
            HStack(spacing: 12) {
                HStack(spacing: 3) {
                    Text((QuickLaunchModifierPreset(rawValue: modifierPresetRaw) ?? .option).symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(keyLabel)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(FeaturePalette.border, lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("配置快捷键"))
                        .font(.system(size: 15, weight: .semibold))
                    if let existing {
                        Text(L10n.format("当前已绑定：%@", existing.displayTitle))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(L10n.tr("选择一个动作，按下快捷键立即触发"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                if existing != nil {
                    Button(L10n.tr("解除绑定"), role: .destructive, action: onUnbind)
                        .buttonStyle(SettingsActionStyle())
                }
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.05), in: Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("取消"))
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            // 顶部固定搜索框
            searchBar
                .padding(.horizontal, 20)
                .padding(.bottom, 10)

            // 轻量自动宽度筛选标签栏
            HStack(spacing: 6) {
                ForEach(QuickLaunchTargetTab.allCases) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 11, weight: .medium))
                            Text(tab.title)
                        }
                    }
                    .buttonStyle(FeatureSelectionStyle(selected: selectedTab == tab, horizontalPadding: 9))
                }
                Spacer(minLength: 0)
                if selectedTab != .web && selectedTab != .file {
                    Text(L10n.format("%@ 项", String(count)))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            Divider().opacity(0.6)

            Group {
                switch selectedTab {
                case .all:
                    allList(filteredTools: tools, filteredApps: apps, filteredShortcuts: shortcuts)
                case .tool:
                    toolsList(filteredTools: tools)
                case .app:
                    appsList(filteredApps: apps)
                case .shortcut:
                    shortcutsList(filteredShortcuts: shortcuts)
                case .web:
                    webForm
                case .file:
                    filePickerSection
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 18)
        }
        .frame(width: 600, height: 520)
        .background(SettingsBackdrop())
        .alert(registrationIssue ?? "", isPresented: Binding(
            get: { registrationIssue != nil },
            set: { if !$0 { registrationIssue = nil } }
        )) {
            Button(L10n.tr("好"), role: .cancel) { registrationIssue = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: QuickLaunchBindings.featuresChanged)) { _ in
            toolEntries = nil
        }
        .task(id: needsTools) {
            guard needsTools, toolEntries == nil else { return }
            let names = QuickLaunchBindings.tools.map { ($0, Self.toolSubtitle(for: $0.0)) }
            let entries = try? await Self.prepare("tools") {
                names.map { QuickLaunchSearchEntry($0.0, name: $0.0.1, alternate: $0.1) }
            }
            if !Task.isCancelled { toolEntries = entries }
        }
        .task(id: needsApps) {
            guard needsApps, appEntries == nil else { return }
            let entries = try? await Self.prepare("apps") { try Self.loadInstalledApplications() }
            if !Task.isCancelled { appEntries = entries }
        }
        .task(id: needsShortcuts) {
            guard needsShortcuts, shortcutEntries == nil else { return }
            let entries = try? await Self.prepare("shortcuts") { try Self.loadShortcuts() }
            if !Task.isCancelled { shortcutEntries = entries }
        }
        .onChange(of: query) { _, newValue in
            if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               selectedTab == .web || selectedTab == .file {
                selectedTab = .all
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(L10n.tr("搜索工具、应用、快捷指令，或输入网址…"), text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(FeaturePalette.border, lineWidth: 1)
        )
    }

    private func allList(filteredTools: [Tool], filteredApps: [URL], filteredShortcuts: [String]) -> some View {
        let visibleTools = filteredTools.filter { !QuickLaunchBindings.hiddenAliasIDs.contains($0.0) }
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        let previewApps = trimmedQuery.isEmpty ? Array(filteredApps.prefix(6)) : filteredApps
        let previewShortcuts = trimmedQuery.isEmpty ? Array(filteredShortcuts.prefix(4)) : filteredShortcuts

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let url = normalizedQueryURL {
                    let hostTitle = url.host?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString
                    let quickBinding = QuickLaunchBinding(kind: "web", target: url.absoluteString, title: hostTitle)
                    sectionHeader(L10n.tr("网页链接"))
                    HStack(spacing: 10) {
                        QuickLaunchOptionRowCard(
                            title: L10n.format("绑定网页：%@", hostTitle),
                            subtitle: url.absoluteString,
                            isSelected: existing?.kind == "web" && existing?.target == url.absoluteString,
                            icon: { QuickLaunchWebThumbnail(binding: quickBinding, size: 32) },
                            action: { onBind(quickBinding) }
                        )
                        Button(L10n.tr("自定义…")) {
                            webDraft = quickBinding
                            selectedTab = .web
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                }
                ForEach(QuickLaunchBindings.toolCategories, id: \.title) { category in
                    let groupTools = category.ids.compactMap { id in visibleTools.first(where: { $0.0 == id }) }
                    if !groupTools.isEmpty {
                        sectionHeader(L10n.tr(category.title))
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(groupTools, id: \.0) { toolRowCard($0) }
                        }
                    }
                }
                if !previewApps.isEmpty {
                    sectionHeader(
                        L10n.tr("应用"),
                        actionTitle: trimmedQuery.isEmpty && filteredApps.count > 6
                            ? L10n.format("查看全部 %@ 个 ›", String(filteredApps.count))
                            : nil,
                        action: { selectedTab = .app }
                    )
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(previewApps, id: \.path) { appRowCard($0) }
                    }
                }
                if !previewShortcuts.isEmpty {
                    sectionHeader(
                        L10n.tr("快捷指令"),
                        actionTitle: trimmedQuery.isEmpty && filteredShortcuts.count > 4
                            ? L10n.format("查看全部 %@ 个 ›", String(filteredShortcuts.count))
                            : nil,
                        action: { selectedTab = .shortcut }
                    )
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(previewShortcuts, id: \.self) { shortcutRowCard($0) }
                    }
                }
                if normalizedQueryURL == nil && visibleTools.isEmpty && filteredApps.isEmpty && filteredShortcuts.isEmpty {
                    emptySearchView
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func toolsList(filteredTools: [Tool]) -> some View {
        let visibleTools = filteredTools.filter { !QuickLaunchBindings.hiddenAliasIDs.contains($0.0) }
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(QuickLaunchBindings.toolCategories, id: \.title) { category in
                    let groupTools = category.ids.compactMap { id in visibleTools.first(where: { $0.0 == id }) }
                    if !groupTools.isEmpty {
                        sectionHeader(L10n.tr(category.title))
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(groupTools, id: \.0) { tool in
                                toolRowCard(tool)
                            }
                        }
                    }
                }
                if visibleTools.isEmpty {
                    if trimmedQuery.isEmpty {
                        Text(L10n.tr("暂无可用工具，请先在「插件市场」安装对应插件"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                    } else {
                        emptySearchView
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func toolRowCard(_ tool: (String, String, String)) -> some View {
        let visual = QuickLaunchBindings.toolVisual(for: tool.0)
        let isBound = existing?.kind == "tool" && existing?.target == tool.0
        return QuickLaunchOptionRowCard(
            title: tool.1,
            subtitle: Self.toolSubtitle(for: tool.0),
            isSelected: isBound,
            icon: {
                QuickLaunchToolIcon(symbol: visual.symbol, color: visual.color, size: 32)
            },
            action: {
                onBind(QuickLaunchBinding(kind: "tool", target: tool.0, title: tool.1))
            }
        )
    }

    private func appRowCard(_ appURL: URL) -> some View {
        let display = QuickLaunchBindings.appDisplayInfo(for: appURL)
        let isBound = existing?.kind == "app" && existing?.target == appURL.path
        return QuickLaunchOptionRowCard(
            title: display.title,
            subtitle: display.subtitle,
            isSelected: isBound,
            icon: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable()
                    .frame(width: 32, height: 32)
            },
            action: {
                onBind(QuickLaunchBinding(kind: "app", target: appURL.path, title: display.title))
            }
        )
    }

    private func shortcutRowCard(_ name: String) -> some View {
        let isBound = existing?.kind == "shortcut" && existing?.target == name
        return QuickLaunchOptionRowCard(
            title: name,
            subtitle: L10n.tr("Apple 快捷指令"),
            isSelected: isBound,
            icon: {
                QuickLaunchToolIcon(symbol: "sparkles", color: .pink, size: 32)
            },
            action: {
                onBind(QuickLaunchBinding(kind: "shortcut", target: name, title: name))
            }
        )
    }

    private func appsList(filteredApps: [URL]) -> some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return ScrollView {
            if filteredApps.isEmpty {
                emptySearchView
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(filteredApps, id: \.path) { appURL in
                        appRowCard(appURL)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .scrollIndicators(.hidden)
    }

    private func shortcutsList(filteredShortcuts: [String]) -> some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return ScrollView {
            if filteredShortcuts.isEmpty {
                emptySearchView
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(filteredShortcuts, id: \.self) { name in
                        shortcutRowCard(name)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .scrollIndicators(.hidden)
    }

    private static let webPresets: [(name: String, url: String, icon: String, color: Color)] = [
        ("GitHub", "https://github.com", "chevron.left.forwardslash.chevron.right", .primary),
        ("ChatGPT", "https://chatgpt.com", "sparkles", .teal),
        ("Notion", "https://www.notion.so", "doc.text", .orange),
        ("Gmail", "https://mail.google.com", "envelope.fill", .red),
        ("Linear", "https://linear.app", "checklist", .indigo),
        ("Localhost", "http://localhost:3000", "network", .blue),
    ]

    private var quickFolderPresets: [(name: String, path: String, icon: String, color: Color)] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            (L10n.tr("桌面"), home + "/Desktop", "menubar.dock.rectangle", .blue),
            (L10n.tr("下载"), home + "/Downloads", "arrow.down.circle.fill", .teal),
            (L10n.tr("文稿"), home + "/Documents", "doc.fill", .indigo),
            (L10n.tr("主目录"), home, "house.fill", .orange),
        ]
    }

    private var webForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    QuickLaunchWebThumbnail(binding: webDraft, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(webDraft.displayTitle.isEmpty ? L10n.tr("打开指定网页") : webDraft.displayTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(webDraft.target.isEmpty ? "https://example.com" : webDraft.target)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(webDraft.imageData == nil ? L10n.tr("选择图片…") : L10n.tr("更换图片…")) {
                        chooseWebImage()
                    }
                    .buttonStyle(SettingsActionStyle())
                    if webDraft.imageData != nil {
                        Button(L10n.tr("重置")) { webDraft.imageData = nil }
                            .buttonStyle(SettingsActionStyle())
                    }
                }
                Divider().opacity(0.5)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.tr("显示名称")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        TextField(L10n.tr("例如：GitHub"), text: $webDraft.title)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.tr("网页地址")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        TextField("https://example.com", text: $webDraft.target)
                    }
                }
            }
            .padding(14)
            .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FeaturePalette.border))

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("常用站点快速填入"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(Self.webPresets, id: \.name) { preset in
                        Button {
                            webDraft.title = preset.name
                            webDraft.target = preset.url
                        } label: {
                            HStack(spacing: 8) {
                                QuickLaunchToolIcon(symbol: preset.icon, color: preset.color, size: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(preset.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(preset.url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: ""))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(FeaturePalette.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(FeaturePalette.border))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(L10n.tr("绑定")) { onBind(webDraft) }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(!["https", "http"].contains(URL(string: webDraft.target)?.scheme ?? ""))
            }
        }
        .textFieldStyle(.roundedBorder)
    }

    private var filePickerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                QuickLaunchOptionRowCard(
                    title: L10n.tr("选择文件…"),
                    subtitle: L10n.tr("快速打开文档、脚本或任意文件"),
                    isSelected: existing?.kind == "file",
                    icon: { QuickLaunchToolIcon(symbol: "doc.fill", color: .blue, size: 36) },
                    action: { chooseFile(kind: "file") }
                )
                QuickLaunchOptionRowCard(
                    title: L10n.tr("选择文件夹…"),
                    subtitle: L10n.tr("在 Finder 中快速打开常用目录"),
                    isSelected: existing?.kind == "folder",
                    icon: { QuickLaunchToolIcon(symbol: "folder.fill", color: .cyan, size: 36) },
                    action: { chooseFile(kind: "folder") }
                )
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("常用目录快捷绑定"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(quickFolderPresets, id: \.path) { folder in
                        QuickLaunchOptionRowCard(
                            title: folder.name,
                            subtitle: folder.path,
                            isSelected: existing?.kind == "folder" && existing?.target == folder.path,
                            icon: { QuickLaunchToolIcon(symbol: folder.icon, color: folder.color, size: 28) },
                            action: {
                                onBind(QuickLaunchBinding(kind: "folder", target: folder.path, title: folder.name))
                            }
                        )
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func sectionHeader(_ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FeaturePalette.accent)
            }
        }
        .padding(.horizontal, 2)
    }

    private var emptySearchView: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20))
                .foregroundStyle(.tertiary)
            Text(L10n.tr("没有匹配的结果"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private static func toolSubtitle(for target: String) -> String {
        if let owner = QuickLaunchBindings.featureOwner(target) { return owner }
        switch target {
        case "appManager": return L10n.tr("查看应用、卸载与扫描残留")
        case "clipboard": return L10n.tr("查看与粘贴剪贴板历史")
        case "screenshot": return L10n.tr("区域截图与标注")
        case "screenshotHistory": return L10n.tr("浏览与回看历史截图和录屏")
        case "screenRecording": return L10n.tr("框选屏幕区域并录制视频")
        case "translate": return L10n.tr("即时翻译当前选中文字")
        case "gateway": return L10n.tr("快速切换网络网关配置")
        case "todo": return L10n.tr("打开日程面板")
        case "addTodo": return L10n.tr("把当前选中文字加入待办")
        case "calendar": return L10n.tr("打开日程面板")
        case "status": return L10n.tr("查看系统监控与设备电量")
        case "textTools": return L10n.tr("打开文本与开发工具箱")
        case "polish": return L10n.tr("AI 润色当前选中文字")
        case "summarize": return L10n.tr("AI 总结当前选中内容")
        case "explainError": return L10n.tr("AI 解释选中报错或截图")
        case "localIP": return L10n.tr("查看本机局域网与公网 IP")
        case "openPolish": return L10n.tr("打开文本润色工具页")
        case "openSummarize": return L10n.tr("打开文本摘要工具页")
        case "openExplainError": return L10n.tr("打开报错解释工具页")
        case "json": return L10n.tr("格式化与校验 JSON")
        case "xml": return L10n.tr("格式化与校验 XML")
        case "jwt": return L10n.tr("解码与验证 JWT 令牌")
        case "timestamp": return L10n.tr("日期与 Unix 时间戳互转")
        case "crypto": return L10n.tr("哈希、编解码与对称/非对称加密")
        default: return ""
        }
    }

    private func chooseFile(kind: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = kind == "folder"
        panel.canChooseFiles = kind == "file"
        panel.allowsMultipleSelection = false
        let apply: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            let title = kind == "folder"
                ? url.lastPathComponent
                : url.deletingPathExtension().lastPathComponent
            onBind(QuickLaunchBinding(kind: kind, target: url.path, title: title))
        }
        if isHoldOverlay { OptionHoldBindingsPanel.shared.chooseFile(panel, completion: apply) }
        else { apply(panel.runModal()) }
    }

    private func chooseWebImage() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedFileTypes = ["png", "jpg", "jpeg", "heic", "webp"]
        let apply: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            webDraft.imageData = try? Data(contentsOf: url)
        }
        if isHoldOverlay { OptionHoldBindingsPanel.shared.chooseFile(panel, completion: apply) }
        else { apply(panel.runModal()) }
    }

    // 面板控制任务生命周期，切换到无关标签时取消。快速重开时等前一轮交还资源。
    private nonisolated static let readers = ResourceManager.BoundedTaskScheduler(
        capacity: ResourceManager.shared.cpu.maxBackgroundConcurrency
    )

    @concurrent
    private static func prepare<T: Sendable>(_ key: String, read: @Sendable () throws -> T) async throws -> T {
        while !readers.tryEnqueue(taskId: "quickLaunch.\(key)") {
            try await Task.sleep(for: .milliseconds(50))
        }
        defer { _ = readers.dequeue() }
        try Task.checkCancellation()
        let result = try read()
        try Task.checkCancellation()
        return result
    }

    private nonisolated static func loadShortcuts() throws -> [QuickLaunchSearchEntry<String>] {
        let result = ProcessRunner.run(executablePath: "/usr/bin/shortcuts", arguments: ["list"], timeout: 10)
        guard result.exitCode == 0 else { return [] }
        return try result.stdoutString.components(separatedBy: .newlines).compactMap {
            try Task.checkCancellation()
            let name = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : QuickLaunchSearchEntry(name, name: name)
        }
    }

    private nonisolated static func loadInstalledApplications() throws -> [QuickLaunchSearchEntry<URL>] {
        try QuickLaunchApplicationCatalog.applications().map { url in
            try Task.checkCancellation()
            return QuickLaunchSearchEntry(url, name: url.deletingPathExtension().lastPathComponent,
                                          alternate: FileManager.default.displayName(atPath: url.path))
        }
    }
}

struct QuickLaunchOptionRowCard<Icon: View>: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    @ViewBuilder let icon: () -> Icon
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                icon()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(SettingsPalette.accent)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? SettingsPalette.accent.opacity(hovered ? 0.14 : 0.09)
                    : (hovered ? FeaturePalette.surface : FeaturePalette.surface.opacity(0.65)),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? SettingsPalette.accent.opacity(0.45)
                            : (hovered ? SettingsPalette.accent.opacity(0.28) : FeaturePalette.border),
                        lineWidth: 1
                    )
            )
            .scaleEffect(hovered && !reduceMotion ? 1.01 : 1)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }
}

struct QuickLaunchKeycapButton: View {
    let key: String
    let binding: QuickLaunchBinding?
    let compact: Bool
    let action: () -> Void

    @AppStorage("launcher.replaceSpotlight") private var replaceSpotlight = false
    @AppStorage(QuickLaunchModifierPreset.storageKey) private var modifierPresetRaw = QuickLaunchModifierPreset.option.rawValue
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shortcutDisplay: String {
        if key == "Space", replaceSpotlight, binding?.target == "commandPalette" {
            return "⌘Space"
        }
        let symbol = (QuickLaunchModifierPreset(rawValue: modifierPresetRaw) ?? .option).symbol
        return symbol + key
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let binding {
                    if key == "Space" {
                        HStack(spacing: 8) {
                            keyBindingIcon(binding, size: 22)
                            Text(shortcutDisplay)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(binding.displayTitle)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                    } else {
                        VStack(spacing: compact ? 3 : 5) {
                            keyBindingIcon(binding, size: compact ? 22 : 30)
                            if !compact {
                                Text(shortcutDisplay)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            Text(binding.displayTitle)
                                .font(.system(size: compact ? 8.5 : 9.5, weight: .medium))
                                .lineLimit(1)
                        }
                    }
                } else {
                    Text(key)
                        .font(.system(size: compact ? 13 : (key == "Space" ? 14 : 18), weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: compact ? 60 : (key == "Space" ? 48 : 76))
            .background(
                binding == nil
                    ? Color.primary.opacity(hovered ? 0.065 : 0.03)
                    : SettingsPalette.accent.opacity(hovered ? 0.16 : 0.1),
                in: RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
                    .stroke(
                        binding == nil
                            ? Color.primary.opacity(hovered ? 0.18 : 0.08)
                            : SettingsPalette.accent.opacity(hovered ? 0.48 : 0.28)
                    )
            )
            .scaleEffect(hovered && !reduceMotion ? 1.02 : 1)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }

    @ViewBuilder
    private func keyBindingIcon(_ binding: QuickLaunchBinding, size: CGFloat) -> some View {
        if ["app", "file", "folder"].contains(binding.kind) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: binding.target))
                .resizable()
                .frame(width: size, height: size)
        } else if binding.kind == "web" {
            QuickLaunchWebThumbnail(binding: binding, size: size)
        } else if binding.kind == "shortcut" {
            QuickLaunchToolIcon(symbol: "sparkles", color: .pink, size: size)
        } else {
            let visual = QuickLaunchBindings.toolVisual(for: binding.target)
            QuickLaunchToolIcon(symbol: visual.symbol, color: visual.color, size: size)
        }
    }
}

struct QuickLaunchWebThumbnail: View {
    let binding: QuickLaunchBinding
    var size: CGFloat = 30

    var body: some View {
        if let data = binding.imageData, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        } else {
            let host = URL(string: binding.target)?.host?.replacingOccurrences(of: "www.", with: "") ?? binding.target
            let name = host.split(separator: ".").first.map(String.init) ?? "WEB"
            Text(String(name.prefix(2)).uppercased())
                .font(.system(size: max(8, size * 0.34), weight: .bold))
                .frame(width: size, height: size)
                .foregroundStyle(.white)
                .background(SettingsPalette.accent, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        }
    }
}
