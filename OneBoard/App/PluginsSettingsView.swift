import AppKit
import OneBoardCore
import SwiftUI

enum PluginsSectionTab: String, CaseIterable, Identifiable {
    case installed
    case market
    case developer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .installed: return L10n.tr("已安装")
        case .market: return L10n.tr("插件市场")
        case .developer: return L10n.tr("开发者")
        }
    }
}

private enum InstalledSourceFilter: String, CaseIterable, Identifiable {
    case all
    case official
    case thirdParty

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L10n.tr("全部")
        case .official: return L10n.tr("官方")
        case .thirdParty: return L10n.tr("三方")
        }
    }
}

private enum MarketFilter: String, CaseIterable, Identifiable {
    case all
    case official
    case thirdParty
    case dailyTools
    case systemEnhancement
    case aiHub
    case developer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L10n.tr("全部")
        case .official: return L10n.tr("官方")
        case .thirdParty: return L10n.tr("三方")
        case .dailyTools: return L10n.tr("日常工具")
        case .systemEnhancement: return L10n.tr("系统增强")
        case .aiHub: return L10n.tr("AI 中心")
        case .developer: return L10n.tr("开发工具")
        }
    }
}

/// 统一的插件市场展示模型（聚合官方内置插件、官方 JS 插件与三方市场源插件）。
private struct UnifiedMarketPlugin: Identifiable {
    enum Backing {
        case builtinOfficial(OneBoardPluginDescriptor)
        case external(OneBoardMarketplaceItem)
    }

    let id: String
    let name: String
    let summary: String
    let icon: String
    let category: OneBoardPluginCategory
    let isOfficial: Bool
    let isNative: Bool
    let version: String?
    let sourceLabel: String
    let backing: Backing
}

private enum PendingUninstallTarget: Identifiable {
    case builtin(OneBoardPluginDescriptor)
    case external(InstalledPluginRecord)

    var id: String {
        switch self {
        case .builtin(let d): return "builtin:\(d.id)"
        case .external(let r): return "external:\(r.id)"
        }
    }

    var displayName: String {
        switch self {
        case .builtin(let d): return d.displayName
        case .external(let r): return r.manifest.name
        }
    }

    var isBuiltin: Bool {
        if case .builtin = self { return true }
        return false
    }
}

private struct PendingDependencyAction: Identifiable {
    enum Kind {
        case enableWithDependencies(target: OneBoardPluginDescriptor, dependencies: [OneBoardPluginDescriptor])
        case disableWithDependents(target: OneBoardPluginDescriptor, dependents: [OneBoardPluginDescriptor])
    }

    let id = UUID()
    let kind: Kind
}

struct BuiltinPluginsSettingsView: View {
    @Binding var selectedSection: PluginsSectionTab

    @ObservedObject private var registry = FeaturePluginRegistry.shared
    @ObservedObject private var store = InstalledPluginStore.shared

    @State private var installedFilter: InstalledSourceFilter = .all
    @State private var marketFilter: MarketFilter = .all
    @State private var searchText = ""
    @State private var showCoreDisclosure = false
    @State private var showSourcesSheet = false
    @State private var showAddThirdPartySheet = false
    @State private var pendingInstallItem: OneBoardMarketplaceItem?
    @State private var pendingUninstallTarget: PendingUninstallTarget?
    @State private var pendingDependencyAction: PendingDependencyAction?
    @State private var statusBanner: (text: String, isError: Bool)?

    private let categoryOrder: [OneBoardPluginCategory] = [
        .dailyTools, .systemEnhancement, .aiHub, .developer,
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if store.isSafeMode || statusBanner != nil {
                    bannerRow
                }

                switch selectedSection {
                case .installed:
                    installedView
                case .market:
                    marketView
                case .developer:
                    developerView
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
        .buttonStyle(SettingsActionStyle())
        .toggleStyle(SettingsToggleStyle())
        .sheet(item: $pendingInstallItem) { item in
            PluginInstallPermissionSheet(item: item) {
                installMarketplaceItem(item)
                pendingInstallItem = nil
            } onCancel: {
                pendingInstallItem = nil
            }
        }
        .sheet(isPresented: $showSourcesSheet) {
            MarketplaceSourcesSheet(
                store: store,
                officialCount: officialBuiltinDescriptors.count + store.marketplaceCatalog.plugins.count,
                onStatus: { text, isError in
                    showBanner(text, isError: isError)
                }
            )
        }
        .sheet(isPresented: $showAddThirdPartySheet) {
            AddThirdPartyPluginSheet(
                store: store,
                onPreviewReady: { item in
                    showAddThirdPartySheet = false
                    pendingInstallItem = item
                },
                onLocalInstalled: { record in
                    showAddThirdPartySheet = false
                    showBanner(L10n.format("已安装 %@", record.manifest.name), isError: false)
                }
            )
        }
        .alert(
            L10n.tr("卸载插件？"),
            isPresented: Binding(
                get: { pendingUninstallTarget != nil },
                set: { if !$0 { pendingUninstallTarget = nil } }
            ),
            presenting: pendingUninstallTarget
        ) { target in
            Button(L10n.tr("取消"), role: .cancel) {}
            if case .external(let record) = target,
               let subdirs = record.manifest.dataSubdirectories, !subdirs.isEmpty {
                Button(L10n.tr("卸载并清理本地数据"), role: .destructive) {
                    performUninstall(target, removeLocalData: true)
                }
            }
            Button(L10n.tr("确认卸载"), role: .destructive) {
                performUninstall(target)
            }
        } message: { target in
            switch target {
            case .builtin(let desc):
                let deps = registry.installedDependents(of: desc.id)
                if deps.isEmpty {
                    Text(L10n.format("将卸载「%@」并立即停用其页面、快捷键、菜单入口与权限，随时可在「插件市场」重新安装。", desc.displayName))
                } else {
                    let depNames = deps.map(\.displayName).joined(separator: "、")
                    Text(L10n.format("「%@」依赖此插件，卸载「%@」将一并卸载这些插件。", depNames, desc.displayName))
                }
            case .external(let record):
                if let subdirs = record.manifest.dataSubdirectories, !subdirs.isEmpty {
                    Text(L10n.format("将删除「%@」的本地插件包，并可选清理其本地数据（不影响 iCloud 备份）。", record.manifest.name))
                } else {
                    Text(L10n.format("将删除「%@」的本地插件包并清理该插件的本地配置。", record.manifest.name))
                }
            }
        }
        .alert(
            L10n.tr("插件依赖变更"),
            isPresented: Binding(
                get: { pendingDependencyAction != nil },
                set: { if !$0 { pendingDependencyAction = nil } }
            ),
            presenting: pendingDependencyAction
        ) { action in
            Button(L10n.tr("取消"), role: .cancel) {}
            switch action.kind {
            case .enableWithDependencies(let target, _):
                Button(L10n.tr("一并启用")) {
                    registry.enableWithDependencies(target.id)
                    showBanner(L10n.format("已启用 %@ 及所需依赖", target.displayName), isError: false)
                }
            case .disableWithDependents(let target, _):
                Button(L10n.tr("一并禁用"), role: .destructive) {
                    registry.disableWithDependents(target.id)
                    showBanner(L10n.format("已禁用 %@ 及依赖它的插件", target.displayName), isError: false)
                }
            }
        } message: { action in
            switch action.kind {
            case .enableWithDependencies(let target, let deps):
                let names = deps.map(\.displayName).joined(separator: "、")
                Text(L10n.format("启用「%@」需要先安装并启用「%@」，是否一并启用？", target.displayName, names))
            case .disableWithDependents(let target, let dependents):
                let names = dependents.map(\.displayName).joined(separator: "、")
                Text(L10n.format("「%@」依赖「%@」，禁用后这些插件也将一并禁用。", names, target.displayName))
            }
        }
    }

    // MARK: - Data Helpers

    private var externalIDs: Set<String> {
        Set(store.installedPlugins.map(\.id))
    }

    private var coreDescriptors: [OneBoardPluginDescriptor] {
        registry.descriptors.filter { $0.isCore && !externalIDs.contains($0.id) }
    }

    private var officialBuiltinDescriptors: [OneBoardPluginDescriptor] {
        registry.descriptors.filter { !$0.isCore && !externalIDs.contains($0.id) }
    }

    private var installedBuiltinDescriptors: [OneBoardPluginDescriptor] {
        officialBuiltinDescriptors.filter { registry.isInstalled($0.id) }
    }

    private var installedExternalOfficial: [InstalledPluginRecord] {
        let officialMarketIDs = Set(store.marketplaceCatalog.plugins.map(\.id))
        return store.installedPlugins.filter { !$0.isDeveloperLink && officialMarketIDs.contains($0.id) }
    }

    private var installedExternalThirdParty: [InstalledPluginRecord] {
        let officialMarketIDs = Set(store.marketplaceCatalog.plugins.map(\.id))
        return store.installedPlugins.filter { $0.isDeveloperLink || !officialMarketIDs.contains($0.id) }
    }

    private var unifiedMarketPlugins: [UnifiedMarketPlugin] {
        var result: [UnifiedMarketPlugin] = []
        for desc in officialBuiltinDescriptors {
            result.append(UnifiedMarketPlugin(
                id: desc.id,
                name: desc.displayName,
                summary: desc.summary,
                icon: desc.systemImage,
                category: desc.category,
                isOfficial: true,
                isNative: true,
                version: nil,
                sourceLabel: L10n.tr("官方内置"),
                backing: .builtinOfficial(desc)
            ))
        }
        for item in store.marketplaceCatalog.plugins {
            result.append(UnifiedMarketPlugin(
                id: item.id,
                name: item.name,
                summary: item.summary,
                icon: item.icon,
                category: item.category,
                isOfficial: true,
                isNative: item.kind != .js,
                version: item.version,
                sourceLabel: L10n.tr("官方扩展"),
                backing: .external(item)
            ))
        }
        for item in store.thirdPartyCatalogItems {
            result.append(UnifiedMarketPlugin(
                id: item.id,
                name: item.name,
                summary: item.summary,
                icon: item.icon,
                category: item.category,
                isOfficial: false,
                isNative: item.kind != .js,
                version: item.version,
                sourceLabel: item.sourceName ?? item.author,
                backing: .external(item)
            ))
        }
        return result
    }

    // MARK: - Banner

    private var bannerRow: some View {
        HStack(spacing: 8) {
            if store.isSafeMode {
                Text(L10n.tr("安全模式"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.14), in: Capsule())
            }
            if let banner = statusBanner {
                Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(banner.isError ? .orange : SettingsPalette.teal)
                Text(banner.text)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Button { statusBanner = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            (statusBanner?.isError == true ? Color.orange : SettingsPalette.teal).opacity(0.10),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
    }

    // MARK: - Tab 1: 已安装

    private var installedView: some View {
        let totalInstalled = installedBuiltinDescriptors.count + store.installedPlugins.count
        let totalEnabled = installedBuiltinDescriptors.filter { registry.isEnabled($0.id) }.count
            + store.installedPlugins.filter { registry.isEnabled($0.id) }.count

        let showOfficial = installedFilter == .all || installedFilter == .official
        let showThirdParty = installedFilter == .all || installedFilter == .thirdParty
        let visibleBuiltins = showOfficial ? installedBuiltinDescriptors : []
        let visibleExternal: [InstalledPluginRecord] = {
            switch installedFilter {
            case .all: return store.installedPlugins
            case .official: return installedExternalOfficial
            case .thirdParty: return installedExternalThirdParty
            }
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(L10n.format("已安装 %@ 个 · 已启用 %@ 个", String(totalInstalled), String(totalEnabled)))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 4) {
                    ForEach(InstalledSourceFilter.allCases) { filter in
                        filterPill(title: filter.title, active: installedFilter == filter) {
                            installedFilter = filter
                        }
                    }
                }
            }

            if visibleExternal.isEmpty && visibleBuiltins.isEmpty {
                SettingsCard {
                    HStack {
                        Text(L10n.tr("当前筛选下暂无已安装插件"))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.tr("前往插件市场")) {
                            selectedSection = .market
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    }
                    .padding(16)
                }
            } else {
                if !visibleExternal.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        if !visibleBuiltins.isEmpty {
                            Text(L10n.tr("扩展与三方插件"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                        }
                        SettingsCard {
                            VStack(spacing: 0) {
                                ForEach(Array(visibleExternal.enumerated()), id: \.element.id) { idx, record in
                                    if idx > 0 {
                                        Divider().opacity(0.45).padding(.horizontal, 16)
                                    }
                                    externalPluginRow(record)
                                }
                            }
                        }
                    }
                }

                if !visibleBuiltins.isEmpty {
                    ForEach(categoryOrder, id: \.self) { category in
                        let items = visibleBuiltins.filter { $0.category == category }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(categoryTitle(category))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                SettingsCard {
                                    VStack(spacing: 0) {
                                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, descriptor in
                                            if idx > 0 {
                                                Divider().opacity(0.45).padding(.horizontal, 16)
                                            }
                                            builtinPluginRow(descriptor)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if installedFilter != .thirdParty, !coreDescriptors.isEmpty {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showCoreDisclosure.toggle()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: showCoreDisclosure ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 12)
                                Text(L10n.format("核心本体 · %@ 个（始终启用）", String(coreDescriptors.count)))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showCoreDisclosure {
                            ForEach(coreDescriptors) { descriptor in
                                Divider().opacity(0.45).padding(.horizontal, 14)
                                HStack(spacing: 10) {
                                    SettingsBadgeIcon(symbol: descriptor.systemImage, color: .gray, size: 24)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(descriptor.displayName)
                                            .font(.system(size: 12.5, weight: .medium))
                                        if !descriptor.summary.isEmpty {
                                            Text(descriptor.summary)
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Text(L10n.tr("核心"))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.12), in: Capsule())
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                            }
                        }
                    }
                }
            }
        }
    }

    private func builtinPluginRow(_ descriptor: OneBoardPluginDescriptor) -> some View {
        let enabled = registry.isEnabled(descriptor.id)
        let depNames = descriptor.requiredPluginIDs.compactMap { registry.descriptor(for: $0)?.displayName }
        let permCount = descriptor.systemPermissions.count
        return HStack(spacing: 11) {
            SettingsBadgeIcon(
                symbol: descriptor.systemImage,
                color: enabled ? categoryColor(descriptor.category) : .gray,
                size: 28
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(descriptor.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .opacity(enabled ? 1 : 0.6)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(SettingsPalette.accent)
                    runtimeBadge(isNative: true)
                    if !depNames.isEmpty {
                        metaPill(L10n.format("依赖：%@", depNames.joined(separator: "、")), color: .orange)
                    }
                    if permCount > 0 {
                        metaPill(L10n.format("%@ 项权限", String(permCount)), color: .secondary)
                    }
                }
                if !descriptor.summary.isEmpty {
                    Text(descriptor.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button(L10n.tr("卸载")) {
                pendingUninstallTarget = .builtin(descriptor)
            }
            .controlSize(.small)
            Toggle("", isOn: Binding(
                get: { registry.isEnabled(descriptor.id) },
                set: { next in
                    requestToggleBuiltin(descriptor, enabled: next)
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func externalPluginRow(_ record: InstalledPluginRecord) -> some View {
        let enabled = registry.isEnabled(record.id)
        let isOfficial = store.marketplaceCatalog.plugins.contains { $0.id == record.id }
        return HStack(spacing: 11) {
            SettingsBadgeIcon(
                symbol: record.manifest.icon ?? "puzzlepiece.extension.fill",
                color: enabled ? (isOfficial ? SettingsPalette.accent : .purple) : .gray,
                size: 28
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(record.manifest.name)
                        .font(.system(size: 13, weight: .semibold))
                        .opacity(enabled ? 1 : 0.6)
                    if isOfficial {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(SettingsPalette.accent)
                    } else {
                        sourceBadge(record.isDeveloperLink ? L10n.tr("本地开发") : L10n.tr("三方"))
                    }
                    Text("v\(record.manifest.version)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    runtimeBadge(isNative: record.manifest.kind != .js)
                }
                if let summary = record.manifest.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let firstCommand = record.commands.first, enabled {
                Button(L10n.tr("运行")) {
                    runCommand(pluginID: record.id, commandID: firstCommand.id)
                }
                .controlSize(.small)
            }
            Button(L10n.tr("卸载")) {
                pendingUninstallTarget = .external(record)
            }
            .controlSize(.small)
            Toggle("", isOn: Binding(
                get: { registry.isEnabled(record.id) },
                set: { registry.setEnabled($0, for: record.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Tab 2: 插件市场

    private var marketView: some View {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = unifiedMarketPlugins.filter { plugin in
            let matchesFilter: Bool = {
                switch marketFilter {
                case .all: return true
                case .official: return plugin.isOfficial
                case .thirdParty: return !plugin.isOfficial
                case .dailyTools: return plugin.category == .dailyTools
                case .systemEnhancement: return plugin.category == .systemEnhancement
                case .aiHub: return plugin.category == .aiHub
                case .developer: return plugin.category == .developer
                }
            }()
            guard matchesFilter else { return false }
            guard !q.isEmpty else { return true }
            return plugin.name.localizedCaseInsensitiveContains(q)
                || plugin.summary.localizedCaseInsensitiveContains(q)
                || plugin.id.localizedCaseInsensitiveContains(q)
                || plugin.sourceLabel.localizedCaseInsensitiveContains(q)
        }

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField(L10n.tr("搜索官方或三方插件…"), text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SettingsPalette.border))
                .frame(maxWidth: 260)

                Spacer()

                Button {
                    showSourcesSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "globe")
                            .font(.system(size: 11.5))
                        Text(L10n.format("市场源 (%@)", String(store.marketplaceSources.count)))
                    }
                }

                Button {
                    showAddThirdPartySheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(L10n.tr("添加三方插件"))
                    }
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }

            HStack(spacing: 5) {
                ForEach(MarketFilter.allCases) { filter in
                    filterPill(title: filter.title, active: marketFilter == filter) {
                        marketFilter = filter
                    }
                }
                Spacer()
            }

            if q.isEmpty && marketFilter == .all {
                presetPacksBar
            }

            if filtered.isEmpty {
                SettingsCard {
                    HStack {
                        Text(marketFilter == .thirdParty
                             ? L10n.tr("暂无三方插件，可点击右上角添加三方市场源或导入插件")
                             : L10n.tr("未找到匹配的插件"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if marketFilter == .thirdParty {
                            Button(L10n.tr("管理市场源")) {
                                showSourcesSheet = true
                            }
                        }
                    }
                    .padding(16)
                }
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(filtered) { plugin in
                        marketPluginCard(plugin)
                    }
                }
            }
        }
    }

    private var presetPacksBar: some View {
        HStack(spacing: 8) {
            ForEach(FeaturePluginRegistry.officialPresetPacks) { pack in
                let allActive = pack.pluginIDs.allSatisfy { registry.isInstalled($0) && registry.isEnabled($0) }
                HStack(spacing: 8) {
                    Image(systemName: pack.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsPalette.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.tr(pack.title))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(L10n.tr(pack.summary))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button(allActive ? L10n.tr("已启用") : L10n.tr("一键安装")) {
                        let affected = registry.applyPresetPack(pack)
                        if affected.isEmpty {
                            showBanner(L10n.format("「%@」中的插件已全部启用", L10n.tr(pack.title)), isError: false)
                        } else {
                            showBanner(L10n.format("已应用「%@」（启用 %@ 个插件）", L10n.tr(pack.title), String(affected.count)), isError: false)
                        }
                    }
                    .controlSize(.small)
                    .disabled(allActive)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border))
            }
        }
    }

    private func marketPluginCard(_ plugin: UnifiedMarketPlugin) -> some View {
        let isInstalled: Bool = {
            switch plugin.backing {
            case .builtinOfficial(let desc): return registry.isInstalled(desc.id)
            case .external(let item): return store.isInstalled(item.id)
            }
        }()
        let isEnabled = registry.isEnabled(plugin.id)
        let isDownloading = store.downloadingPluginIDs.contains(plugin.id)

        return SettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    SettingsBadgeIcon(
                        symbol: plugin.icon,
                        color: plugin.isOfficial ? categoryColor(plugin.category) : .purple,
                        size: 28
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(plugin.name)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                            if plugin.isOfficial {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(SettingsPalette.accent)
                            }
                        }
                        HStack(spacing: 5) {
                            runtimeBadge(isNative: plugin.isNative)
                            if let version = plugin.version {
                                Text("v\(version)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Text(plugin.sourceLabel)
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }

                Text(plugin.summary.isEmpty ? categoryTitle(plugin.category) : plugin.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(categoryTitle(plugin.category))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 6)
                    if isDownloading {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(L10n.tr("下载中…"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    } else if isInstalled {
                        if !isEnabled {
                            Button(L10n.tr("启用")) {
                                switch plugin.backing {
                                case .builtinOfficial(let desc):
                                    requestToggleBuiltin(desc, enabled: true)
                                case .external:
                                    registry.setEnabled(true, for: plugin.id)
                                    showBanner(L10n.format("已启用 %@", plugin.name), isError: false)
                                }
                            }
                            .controlSize(.small)
                        } else {
                            Text(L10n.tr("已安装"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(SettingsPalette.teal)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(SettingsPalette.teal.opacity(0.12), in: Capsule())
                        }
                    } else {
                        Button(L10n.tr("安装")) {
                            switch plugin.backing {
                            case .builtinOfficial(let desc):
                                requestInstallBuiltin(desc)
                            case .external(let item):
                                pendingInstallItem = item
                            }
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        .controlSize(.small)
                    }
                }
            }
            .padding(12)
        }
    }

    // MARK: - Tab 3: 开发者

    private var developerView: some View {
        let devPlugins = store.installedPlugins.filter(\.isDeveloperLink)
        return VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(L10n.tr("本地开发插件"))
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        if !devPlugins.isEmpty {
                            Button(L10n.tr("全部重载")) {
                                for record in devPlugins {
                                    _ = try? store.reloadPlugin(id: record.id)
                                }
                                showBanner(L10n.format("已重载 %@ 个开发插件", String(devPlugins.count)), isError: false)
                            }
                        }
                        Button(L10n.tr("新建示例插件…")) {
                            createSamplePlugin()
                        }
                        Button(L10n.tr("加载本地目录…")) {
                            pickLocalDeveloperPlugin()
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    }

                    if devPlugins.isEmpty {
                        Text(L10n.tr("选择包含 manifest.json 与 main.js 的本地目录挂载，支持保存后一键热重载调试。"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(devPlugins) { record in
                                developerPluginRow(record)
                            }
                        }
                    }
                }
                .padding(14)
            }

            SettingsCard {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.tr("自定义插件规范"))
                            .font(.system(size: 13, weight: .semibold))
                        Text("manifest.json + main.js · API: oneboard.registerCommand / clipboard / kv / log")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(L10n.tr("复制清单模板")) {
                        let template = """
                        {
                          "id": "dev.yourname.my-plugin",
                          "name": "My Plugin",
                          "version": "1.0.0",
                          "kind": "js",
                          "entry": "main.js",
                          "author": "Your Name",
                          "summary": "Custom OneBoard plugin",
                          "category": "developer",
                          "icon": "hammer.fill",
                          "permissions": ["launcher.commands", "clipboard.read"]
                        }
                        """
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(template, forType: .string)
                        showBanner(L10n.tr("已复制 manifest.json 模板"), isError: false)
                    }
                }
                .padding(14)
            }

            SettingsCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.tr("运行日志"))
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        if !store.logs.isEmpty {
                            Button(L10n.tr("清空")) {
                                store.clearLogs()
                            }
                            .controlSize(.small)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if store.logs.isEmpty {
                            Text(L10n.tr("暂无运行日志"))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        } else {
                            ForEach(store.logs.suffix(16).reversed()) { entry in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(entry.level.uppercased())
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(entry.level == "error" ? .red : (entry.level == "warn" ? .orange : .secondary))
                                        .frame(width: 38, alignment: .leading)
                                    Text(entry.pluginID)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Text(entry.message)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .lineLimit(2)
                                    Spacer()
                                }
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

    private func developerPluginRow(_ record: InstalledPluginRecord) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(registry.isEnabled(record.id) ? Color.green : Color.gray)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(record.manifest.name)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("v\(record.manifest.version)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(record.manifest.id)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Text(record.directoryURL.path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if let firstCmd = record.commands.first {
                Button(L10n.tr("运行")) {
                    runCommand(pluginID: record.id, commandID: firstCmd.id)
                }
                .controlSize(.small)
            }
            Button(L10n.tr("热重载")) {
                do {
                    _ = try store.reloadPlugin(id: record.id)
                    showBanner(L10n.format("已重载 %@", record.manifest.name), isError: false)
                } catch {
                    showBanner(error.localizedDescription, isError: true)
                }
            }
            .controlSize(.small)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([record.directoryURL])
            } label: {
                Image(systemName: "folder")
            }
            .controlSize(.small)
            .help(L10n.tr("打开目录"))
            Button(L10n.tr("移除")) {
                performUninstall(.external(record))
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border))
    }

    // MARK: - Shared UI Bits

    private func filterPill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? SettingsPalette.onAccent : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(active ? SettingsPalette.accent : Color.primary.opacity(0.05), in: Capsule())
    }

    private func runtimeBadge(isNative: Bool) -> some View {
        let color: Color = isNative ? .blue : .teal
        return Text(isNative ? L10n.tr("原生") : "JS")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func sourceBadge(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.purple)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(Color.purple.opacity(0.12), in: Capsule())
    }

    private func metaPill(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.10), in: Capsule())
            .lineLimit(1)
    }

    // MARK: - Actions

    private func showBanner(_ text: String, isError: Bool) {
        statusBanner = (text, isError)
    }

    private func installMarketplaceItem(_ item: OneBoardMarketplaceItem) {
        Task {
            do {
                _ = try await store.installMarketplaceItemAsync(item)
                showBanner(L10n.format("已安装 %@", item.name), isError: false)
            } catch {
                showBanner(error.localizedDescription, isError: true)
            }
        }
    }

    private func requestToggleBuiltin(_ descriptor: OneBoardPluginDescriptor, enabled: Bool) {
        if enabled {
            let missingDeps = registry.missingOrDisabledDependencies(for: descriptor.id)
            if missingDeps.isEmpty {
                registry.setEnabled(true, for: descriptor.id)
                showBanner(L10n.format("已启用 %@", descriptor.displayName), isError: false)
            } else {
                pendingDependencyAction = PendingDependencyAction(
                    kind: .enableWithDependencies(target: descriptor, dependencies: missingDeps)
                )
            }
        } else {
            let dependents = registry.enabledDependents(of: descriptor.id)
            if dependents.isEmpty {
                registry.setEnabled(false, for: descriptor.id)
            } else {
                pendingDependencyAction = PendingDependencyAction(
                    kind: .disableWithDependents(target: descriptor, dependents: dependents)
                )
            }
        }
    }

    private func requestInstallBuiltin(_ descriptor: OneBoardPluginDescriptor) {
        let missingDeps = registry.missingOrDisabledDependencies(for: descriptor.id)
        if missingDeps.isEmpty {
            registry.reinstallBuiltin(descriptor.id)
            showBanner(L10n.format("已安装 %@", descriptor.displayName), isError: false)
        } else {
            pendingDependencyAction = PendingDependencyAction(
                kind: .enableWithDependencies(target: descriptor, dependencies: missingDeps)
            )
        }
    }

    private func performUninstall(_ target: PendingUninstallTarget, removeLocalData: Bool = false) {
        switch target {
        case .builtin(let descriptor):
            let removed = registry.uninstallBuiltinWithDependents(descriptor.id)
            if removed.count > 1 {
                showBanner(L10n.format("已卸载 %@ 及关联依赖插件", descriptor.displayName), isError: false)
            } else {
                showBanner(L10n.format("已卸载 %@", descriptor.displayName), isError: false)
            }
        case .external(let record):
            do {
                try store.uninstallPlugin(id: record.id, removeLocalData: removeLocalData)
                showBanner(L10n.format("已卸载 %@", record.manifest.name), isError: false)
            } catch {
                showBanner(error.localizedDescription, isError: true)
            }
        }
    }

    private func runCommand(pluginID: String, commandID: String) {
        Task {
            do {
                let output = try await store.invokeCommandAsync(pluginID: pluginID, commandID: commandID, input: "")
                showBanner(L10n.format("运行结果：%@", output), isError: false)
            } catch {
                showBanner(error.localizedDescription, isError: true)
            }
        }
    }

    private func pickLocalDeveloperPlugin() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let record = try store.linkDeveloperPlugin(at: url)
            showBanner(L10n.format("已挂载 %@", record.manifest.name), isError: false)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    private func createSamplePlugin() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let createdURL = try store.createSampleDeveloperPlugin(in: url)
            _ = try store.linkDeveloperPlugin(at: createdURL)
            showBanner(L10n.tr("已创建并挂载示例插件"), isError: false)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    private func categoryTitle(_ category: OneBoardPluginCategory) -> String {
        switch category {
        case .core: return L10n.tr("核心本体")
        case .dailyTools: return L10n.tr("日常工具")
        case .systemEnhancement: return L10n.tr("系统增强")
        case .aiHub: return L10n.tr("AI 中心")
        case .developer: return L10n.tr("开发与抓包")
        }
    }

    private func categoryColor(_ category: OneBoardPluginCategory) -> Color {
        switch category {
        case .core: return .gray
        case .dailyTools: return .indigo
        case .systemEnhancement: return .teal
        case .aiHub: return .purple
        case .developer: return .blue
        }
    }
}

// MARK: - 权限确认 Sheet

private struct PluginInstallPermissionSheet: View {
    let item: OneBoardMarketplaceItem
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: item.icon, color: item.verified ? SettingsPalette.accent : .purple, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.system(size: 15, weight: .semibold))
                        Text("v\(item.version)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text(item.verified ? L10n.tr("官方校验") : L10n.tr("第三方来源"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(item.verified ? SettingsPalette.accent : .orange)
                        Text("· \(item.author) · \(item.sizeLabel)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            Divider().opacity(0.45)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.tr("权限声明"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                if item.permissions.isEmpty {
                    Text(L10n.tr("无需额外权限"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(item.permissions, id: \.self) { perm in
                        HStack(spacing: 7) {
                            Circle()
                                .fill(perm.riskLevel == .high ? Color.red : (perm.riskLevel == .medium ? Color.orange : Color.green))
                                .frame(width: 6, height: 6)
                            Text(perm.localizedTitle)
                                .font(.system(size: 12.5))
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button(L10n.tr("取消"), action: onCancel)
                    .buttonStyle(SettingsActionStyle())
                Button(L10n.tr("确认安装"), action: onConfirm)
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}

// MARK: - 市场源管理 Sheet

private struct MarketplaceSourcesSheet: View {
    @ObservedObject var store: InstalledPluginStore
    let officialCount: Int
    let onStatus: (String, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var newURL = ""
    @State private var isAdding = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.tr("插件市场源"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(L10n.tr("全部刷新")) {
                    Task {
                        await store.refreshAllMarketplaceSources()
                        onStatus(L10n.tr("已刷新三方市场源"), false)
                    }
                }
                .buttonStyle(SettingsActionStyle())
                .disabled(store.isRefreshingMarketplace)
            }

            VStack(spacing: 8) {
                ForEach(store.marketplaceSources) { source in
                    HStack(spacing: 10) {
                        SettingsBadgeIcon(
                            symbol: source.isOfficial ? "checkmark.seal.fill" : "globe",
                            color: source.isOfficial ? SettingsPalette.accent : .purple,
                            size: 24
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(source.isOfficial ? L10n.tr("OneBoard 官方市场") : source.name)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(L10n.format("%@ 个插件", String(source.isOfficial ? officialCount : source.pluginCount)))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Text(source.isOfficial ? L10n.tr("内置官方功能与认证扩展") : source.urlString)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(source.lastError != nil ? .red : .secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if !source.isOfficial {
                            Toggle("", isOn: Binding(
                                get: { source.isEnabled },
                                set: { store.setMarketplaceSourceEnabled(id: source.id, enabled: $0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)

                            Button {
                                Task { await store.refreshMarketplaceSource(id: source.id) }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)

                            Button {
                                store.removeMarketplaceSource(id: source.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border))
                }
            }

            Divider().opacity(0.45)

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("添加三方插件市场"))
                    .font(.system(size: 12.5, weight: .semibold))
                HStack(spacing: 8) {
                    TextField(L10n.tr("市场名称（可选）"), text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                    TextField(L10n.tr("https://example.com/plugins-index.json"), text: $newURL)
                        .textFieldStyle(.roundedBorder)
                    Button(isAdding ? L10n.tr("添加中…") : L10n.tr("添加")) {
                        addSource()
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(isAdding || newURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
            }

            HStack {
                Spacer()
                Button(L10n.tr("完成")) { dismiss() }
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(18)
        .frame(width: 520)
    }

    private func addSource() {
        isAdding = true
        errorMessage = nil
        Task {
            defer { isAdding = false }
            do {
                let source = try await store.addMarketplaceSource(name: newName, urlString: newURL)
                if let err = source.lastError {
                    errorMessage = err
                } else {
                    newName = ""
                    newURL = ""
                    onStatus(L10n.format("已添加市场源「%@」", source.name), false)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - 添加三方插件 Sheet

private struct AddThirdPartyPluginSheet: View {
    @ObservedObject var store: InstalledPluginStore
    let onPreviewReady: (OneBoardMarketplaceItem) -> Void
    let onLocalInstalled: (InstalledPluginRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var urlInput = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.tr("添加三方插件"))
                .font(.system(size: 15, weight: .semibold))

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("通过链接安装（manifest.json 或 .js）"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("https://example.com/plugin/manifest.json", text: $urlInput)
                        .textFieldStyle(.roundedBorder)
                    Button(isLoading ? L10n.tr("解析中…") : L10n.tr("解析")) {
                        fetchRemote()
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(isLoading || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Divider().opacity(0.45)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("从本地文件夹导入"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(L10n.tr("选择包含 manifest.json 的三方插件目录并复制到本地安装。"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.tr("选择文件夹…")) {
                    pickLocalFolder()
                }
                .buttonStyle(SettingsActionStyle())
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(L10n.tr("取消")) { dismiss() }
                    .buttonStyle(SettingsActionStyle())
            }
        }
        .padding(18)
        .frame(width: 440)
    }

    private func fetchRemote() {
        guard let url = URL(string: urlInput.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            errorMessage = L10n.tr("请输入有效的链接地址")
            return
        }
        isLoading = true
        errorMessage = nil
        Task {
            defer { isLoading = false }
            do {
                let item = try await store.fetchRemotePluginPreview(from: url)
                onPreviewReady(item)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func pickLocalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let record = try store.installLocalPlugin(from: url)
            onLocalInstalled(record)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
