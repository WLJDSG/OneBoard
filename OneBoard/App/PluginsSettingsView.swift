import AppKit
import AVKit
import OneBoardCore
import SwiftUI

enum PluginsSectionTab: String, CaseIterable, Identifiable {
    case installed
    case market
    case developer

    var id: String { rawValue }
    static var primaryTabs: [PluginsSectionTab] { [.installed, .market] }

    var title: String {
        switch self {
        case .installed: return L10n.tr("已安装")
        case .market: return L10n.tr("插件市场")
        case .developer: return L10n.tr("开发者")
        }
    }
}

@MainActor
final class PluginsToolbarBridge: ObservableObject {
    @Published var showSourcesSheet = false
    @Published var showAddThirdPartySheet = false
    @Published var showDeveloperSheet = false
    @Published var marketQuery: String?
    @Published var refreshTick = 0
    @Published var dismissSheetsTick = 0

    func triggerRefresh() {
        refreshTick &+= 1
    }

    func dismissAllSheets() {
        showSourcesSheet = false
        showAddThirdPartySheet = false
        showDeveloperSheet = false
        dismissSheetsTick &+= 1
    }
}

enum PluginIconTheme: String, CaseIterable {
    case azure, indigo, teal, coral, emerald, violet, rose, amber, slate

    var topColor: Color {
        switch self {
        case .azure:   return Color(red: 0.22, green: 0.52, blue: 0.92)
        case .indigo:  return Color(red: 0.31, green: 0.40, blue: 0.90)
        case .teal:    return Color(red: 0.13, green: 0.63, blue: 0.71)
        case .coral:   return Color(red: 0.88, green: 0.43, blue: 0.32)
        case .emerald: return Color(red: 0.17, green: 0.62, blue: 0.44)
        case .violet:  return Color(red: 0.49, green: 0.37, blue: 0.90)
        case .rose:    return Color(red: 0.80, green: 0.33, blue: 0.48)
        case .amber:   return Color(red: 0.84, green: 0.55, blue: 0.18)
        case .slate:   return Color(red: 0.36, green: 0.41, blue: 0.49)
        }
    }

    var bottomColor: Color {
        switch self {
        case .azure:   return Color(red: 0.14, green: 0.38, blue: 0.75)
        case .indigo:  return Color(red: 0.21, green: 0.28, blue: 0.72)
        case .teal:    return Color(red: 0.08, green: 0.46, blue: 0.55)
        case .coral:   return Color(red: 0.74, green: 0.29, blue: 0.20)
        case .emerald: return Color(red: 0.12, green: 0.47, blue: 0.33)
        case .violet:  return Color(red: 0.35, green: 0.24, blue: 0.74)
        case .rose:    return Color(red: 0.65, green: 0.22, blue: 0.37)
        case .amber:   return Color(red: 0.69, green: 0.41, blue: 0.10)
        case .slate:   return Color(red: 0.24, green: 0.28, blue: 0.35)
        }
    }

    static func resolve(pluginID: String) -> PluginIconTheme {
        switch pluginID {
        case OneBoardPluginID.clipboard, OneBoardPluginID.launcher:
            return .indigo
        case OneBoardPluginID.screenshot, OneBoardPluginID.gateway, OneBoardPluginID.networkCapture:
            return .teal
        case OneBoardPluginID.calendar:
            return .coral
        case OneBoardPluginID.todo:
            return .emerald
        case OneBoardPluginID.fileStaging, OneBoardPluginID.finderEnhancements:
            return .amber
        case OneBoardPluginID.appUninstaller:
            return .rose
        case OneBoardPluginID.mouseScrolling, OneBoardPluginID.aiHub:
            return .azure
        case OneBoardPluginID.systemStatus, OneBoardPluginID.localIntelligence, OneBoardPluginID.screenMemory:
            return .violet
        case OneBoardPluginID.textTools:
            return .slate
        default:
            let all = PluginIconTheme.allCases
            let hash = pluginID.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
            return all[abs(hash) % all.count]
        }
    }
}

/// 统一的插件市场展示模型（聚合当前源下的内置扩展与远端市场条目）。
private struct UnifiedMarketPlugin: Identifiable, SearchablePlugin {
    enum Backing {
        case builtinOfficial(OneBoardPluginDescriptor)
        case external(OneBoardMarketplaceItem)
    }

    let id: String
    let name: String
    let summary: String
    let icon: String
    let iconTheme: PluginIconTheme
    let categoryKey: String
    let categoryLabel: String
    let isOfficial: Bool
    let isNative: Bool
    let isBuiltin: Bool
    let version: String?
    let sizeLabel: String
    let sourceLabel: String
    let author: String
    let permissions: [OneBoardPluginPermission]
    let systemPermissions: [OneBoardPluginSystemPermissionRequirement]
    let highlights: [String]
    let usageSteps: [String]
    let previewImages: [String]
    let previewVideoURL: String?
    let backing: Backing
}

private struct PostInstallPermissionPrompt: Identifiable {
    let id = UUID()
    let pluginName: String
    let requirements: [OneBoardPluginSystemPermissionRequirement]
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
    @ObservedObject var toolbarBridge: PluginsToolbarBridge

    @ObservedObject private var registry = FeaturePluginRegistry.shared
    @ObservedObject private var store = InstalledPluginStore.shared

    @State private var installedSearch = InstalledPluginSearch()
    @FocusState private var installedSearchFocused: Bool
    @State private var selectedSourceID: String = OneBoardMarketplaceSource.officialID
    @State private var selectedCategoryKey: String? = nil
    @State private var searchText = ""
    @State private var showCoreDisclosure = false
    @State private var pendingInstallItem: OneBoardMarketplaceItem?
    @State private var pendingUninstallTarget: PendingUninstallTarget?
    @State private var pendingDependencyAction: PendingDependencyAction?
    @State private var activeDetailPlugin: UnifiedMarketPlugin?
    @State private var postInstallPermissionPrompt: PostInstallPermissionPrompt?
    @State private var statusBanner: (id: UUID, text: String, isError: Bool, actionTitle: String?, action: (() -> Void)?)?

    private let installedCategoryOrder = ["日常效率", "系统增强", "AI 中心", "开发工具"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if store.isSafeMode {
                    safeModeBanner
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
            .padding(.bottom, 56)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
        .buttonStyle(SettingsActionStyle())
        .toggleStyle(SettingsToggleStyle())
        .overlay(alignment: .bottom) {
            if let banner = statusBanner {
                floatingToastView(banner)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: statusBanner?.id)
        .onChange(of: toolbarBridge.marketQuery, initial: true) { _, query in
            guard let query else { return }
            selectedSourceID = OneBoardMarketplaceSource.officialID
            selectedCategoryKey = nil
            searchText = query
            toolbarBridge.marketQuery = nil
        }
        .onChange(of: toolbarBridge.refreshTick) { _, _ in
            Task { await refreshActiveSource() }
        }
        .onChange(of: toolbarBridge.dismissSheetsTick) { _, _ in
            resetAllLocalSheets()
        }
        .onDisappear {
            resetAllLocalSheets()
        }
        .task {
            await store.refreshOfficialMarketplaceIfNeeded()
        }
        .sheet(item: $postInstallPermissionPrompt) { prompt in
            PluginPostInstallPermissionSheet(
                pluginName: prompt.pluginName,
                requirements: prompt.requirements
            ) {
                postInstallPermissionPrompt = nil
            }
        }
        .sheet(item: $pendingInstallItem) { item in
            PluginInstallPermissionSheet(item: item) {
                installMarketplaceItem(item)
                pendingInstallItem = nil
            } onCancel: {
                pendingInstallItem = nil
            }
        }
        .sheet(isPresented: $toolbarBridge.showSourcesSheet) {
            MarketplaceSourcesSheet(
                store: store,
                officialCount: officialBuiltinDescriptors.count + store.marketplaceCatalog.plugins.count,
                onStatus: { text, isError in
                    showBanner(text, isError: isError)
                }
            )
        }
        .sheet(isPresented: $toolbarBridge.showAddThirdPartySheet) {
            AddThirdPartyPluginSheet(
                store: store,
                onPreviewReady: { item in
                    toolbarBridge.showAddThirdPartySheet = false
                    pendingInstallItem = item
                },
                onLocalInstalled: { record in
                    toolbarBridge.showAddThirdPartySheet = false
                    showBanner(L10n.format("已安装 %@", record.manifest.name), isError: false)
                }
            )
        }
        .sheet(isPresented: $toolbarBridge.showDeveloperSheet) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L10n.tr("开发者工具"))
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Button(L10n.tr("完成")) {
                        toolbarBridge.showDeveloperSheet = false
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                }
                ScrollView {
                    developerView
                }
                .scrollIndicators(.hidden)
                .hideAppKitScrollIndicators()
            }
            .padding(20)
            .frame(width: 680, height: 520)
        }
        .sheet(item: $activeDetailPlugin) { plugin in
            let availableUpdate = store.availableUpdate(for: plugin.id)
            PluginDetailSheet(
                plugin: plugin,
                isInstalled: isPluginInstalled(plugin),
                isEnabled: registry.isEnabled(plugin.id),
                isDownloading: store.downloadingPluginIDs.contains(plugin.id),
                availableUpdate: availableUpdate,
                onPrimaryInstall: {
                    activeDetailPlugin = nil
                    triggerInstall(for: plugin)
                },
                onUpdate: availableUpdate.map { update in
                    {
                        activeDetailPlugin = nil
                        updateSinglePlugin(update)
                    }
                },
                onEnable: {
                    enablePlugin(plugin)
                },
                onToggleEnabled: { enabled in
                    togglePlugin(plugin, enabled: enabled)
                },
                onUninstall: {
                    activeDetailPlugin = nil
                    requestUninstall(for: plugin)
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

    private var builtinDescriptors: [OneBoardPluginDescriptor] {
        let externalIDs = Set(store.installedPlugins.lazy.map(\.id))
        return registry.descriptors.filter { !externalIDs.contains($0.id) }
    }

    private var officialBuiltinDescriptors: [OneBoardPluginDescriptor] {
        builtinDescriptors.filter { !$0.isCore }
    }

    private var enabledSources: [OneBoardMarketplaceSource] {
        store.marketplaceSources.filter(\.isEnabled)
    }

    private var activeSource: OneBoardMarketplaceSource {
        enabledSources.first(where: { $0.id == selectedSourceID })
            ?? store.marketplaceSources.first(where: { $0.isOfficial })
            ?? store.marketplaceSources.first
            ?? OneBoardMarketplaceSource(
                id: OneBoardMarketplaceSource.officialID,
                name: L10n.tr("OneBoard 官方"),
                urlString: store.marketplaceIndexURLString,
                isOfficial: true
            )
    }

    private func categoryDisplayLabel(for pluginID: String, category: OneBoardPluginCategory, customName: String?) -> (key: String, label: String) {
        if let customName, !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
            return ("custom:\(trimmed)", trimmed)
        }
        if pluginID == OneBoardPluginID.textTools {
            return (OneBoardPluginCategory.developer.rawValue, L10n.tr("开发工具"))
        }
        switch category {
        case .core:
            return (category.rawValue, L10n.tr("核心本体"))
        case .dailyTools:
            return (category.rawValue, L10n.tr("日常效率"))
        case .systemEnhancement:
            return (category.rawValue, L10n.tr("系统增强"))
        case .aiHub:
            return (category.rawValue, L10n.tr("AI 中心"))
        case .developer:
            return (category.rawValue, L10n.tr("开发工具"))
        }
    }

    private func marketPlugins(for source: OneBoardMarketplaceSource) -> [UnifiedMarketPlugin] {
        var result: [UnifiedMarketPlugin] = []
        if source.isOfficial {
            for desc in officialBuiltinDescriptors {
                if desc.id == OneBoardPluginID.finderEnhancements,
                   store.items(forSourceID: source.id).contains(where: { $0.id == desc.id }) { continue }
                let cat = categoryDisplayLabel(for: desc.id, category: desc.category, customName: nil)
                result.append(UnifiedMarketPlugin(
                    id: desc.id,
                    name: desc.displayName,
                    summary: desc.summary,
                    icon: desc.systemImage,
                    iconTheme: PluginIconTheme.resolve(pluginID: desc.id),
                    categoryKey: cat.key,
                    categoryLabel: cat.label,
                    isOfficial: true,
                    isNative: true,
                    isBuiltin: true,
                    version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0",
                    sizeLabel: L10n.tr("内置"),
                    sourceLabel: L10n.tr("官方内置"),
                    author: "OneBoard",
                    permissions: [],
                    systemPermissions: desc.systemPermissions,
                    highlights: desc.highlights,
                    usageSteps: desc.usageSteps,
                    previewImages: [],
                    previewVideoURL: nil,
                    backing: .builtinOfficial(desc)
                ))
            }
        }
        for item in store.items(forSourceID: source.id) {
            let cat = categoryDisplayLabel(for: item.id, category: item.category, customName: item.categoryName)
            result.append(UnifiedMarketPlugin(
                id: item.id,
                name: item.name,
                summary: item.summary,
                icon: item.icon,
                iconTheme: PluginIconTheme.resolve(pluginID: item.id),
                categoryKey: cat.key,
                categoryLabel: cat.label,
                isOfficial: source.isOfficial,
                isNative: item.kind != .js,
                isBuiltin: false,
                version: item.version,
                sizeLabel: item.sizeLabel,
                sourceLabel: source.isOfficial ? L10n.tr("官方扩展") : (item.sourceName ?? source.name),
                author: item.author,
                permissions: item.permissions,
                systemPermissions: item.systemPermissions ?? [],
                highlights: item.highlights ?? [],
                usageSteps: item.usageSteps ?? [],
                previewImages: item.previewImages ?? [],
                previewVideoURL: item.previewVideoURL,
                backing: .external(item)
            ))
        }
        return result
    }

    private func isPluginInstalled(_ plugin: UnifiedMarketPlugin) -> Bool {
        switch plugin.backing {
        case .builtinOfficial(let desc): return registry.isInstalled(desc.id)
        case .external(let item): return store.isInstalled(item.id)
        }
    }

    // MARK: - Banner & Toast

    private var safeModeBanner: some View {
        HStack(spacing: 8) {
            Text(L10n.tr("安全模式"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.orange.opacity(0.14), in: Capsule())
            Text(L10n.tr("当前以安全模式运行，外部插件已暂停加载。"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func floatingToastView(
        _ banner: (id: UUID, text: String, isError: Bool, actionTitle: String?, action: (() -> Void)?)
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(banner.isError ? .orange : SettingsPalette.teal)
            Text(banner.text)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            if let actionTitle = banner.actionTitle, let action = banner.action {
                Button(actionTitle) {
                    action()
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .controlSize(.small)
            }
            Button {
                statusBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.leading, 2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(banner.isError ? Color.orange.opacity(0.35) : SettingsPalette.border, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)
    }

    // MARK: - Tab 1: 已安装

    private var installedPluginSearch: some View {
        HStack(spacing: 6) {
            Button { installedSearchFocused = true } label: {
                Image(systemName: "magnifyingglass")
            }
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityLabel(L10n.tr("搜索已安装插件"))
            .help(L10n.tr("搜索已安装插件"))
            TextField(L10n.tr("搜索已安装插件"), text: $installedSearch.text)
                .textFieldStyle(.plain)
                .foregroundStyle(.primary)
                .focused($installedSearchFocused)
                .onExitCommand {
                    if installedSearch.text.isEmpty {
                        installedSearchFocused = false
                    } else {
                        installedSearch.text = ""
                    }
                }
            if !installedSearch.text.isEmpty {
                Button {
                    installedSearch.text = ""
                    installedSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .accessibilityLabel(L10n.tr("清除搜索"))
                .help(L10n.tr("清除搜索"))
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
    }

    private func installedEmptyView(_ empty: InstalledPluginSearch.EmptyState) -> some View {
        SettingsCard {
            HStack {
                switch empty {
                case .noPlugins:
                    Text(L10n.tr("还没有安装插件"))
                    Spacer()
                    Button(L10n.tr("前往插件市场")) { selectedSection = .market }
                case .otherSources(let count):
                    Text(installedSearch.query.isEmpty
                         ? L10n.tr("此来源还没有已安装插件")
                         : L10n.format("其他来源有 %@ 个匹配的插件", String(count)))
                    Spacer()
                    Button(L10n.tr("显示全部来源")) { installedSearch.source = .all }
                case .noMatches:
                    Text(L10n.tr("已安装的插件中没有匹配项"))
                    Spacer()
                    Button(L10n.tr("清除搜索")) {
                        installedSearch.text = ""
                        installedSearchFocused = true
                    }
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .buttonStyle(SettingsActionStyle(prominent: true))
            .padding(18)
        }
    }

    private var installedView: some View {
        let builtins = builtinDescriptors
        let coreDescriptors = builtins.filter(\.isCore)
        let installedBuiltins = builtins.filter { !$0.isCore && registry.isInstalled($0.id) }
        let records = store.installedPlugins
        let totalInstalled = installedBuiltins.count + records.count
        let totalEnabled = installedBuiltins.filter { registry.isEnabled($0.id) }.count
            + records.filter { registry.isEnabled($0.id) }.count
        let catalogByID = Dictionary(store.marketplaceCatalog.plugins.lazy.map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first })
        let recordsByID = Dictionary(records.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let updates = store.availableUpdates
        let updatesByID = Dictionary(updates.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let installedItems: [UnifiedMarketPlugin] =
            records.map { record in
                let isOfficial = store.isOfficialInstallation(record)
                let marketItem = isOfficial ? catalogByID[record.id] : nil
                let cat = categoryDisplayLabel(
                    for: record.id,
                    category: record.manifest.category ?? .developer,
                    customName: nil
                )
                return UnifiedMarketPlugin(
                    id: record.id,
                    name: record.manifest.name,
                    summary: record.manifest.summary ?? "",
                    icon: record.manifest.icon ?? "puzzlepiece.extension.fill",
                    iconTheme: PluginIconTheme.resolve(pluginID: record.id),
                    categoryKey: cat.key,
                    categoryLabel: cat.label,
                    isOfficial: isOfficial,
                    isNative: record.manifest.kind != .js,
                    isBuiltin: false,
                    version: record.manifest.version,
                    sizeLabel: record.manifest.kind == .js ? "JS" : L10n.tr("原生"),
                    sourceLabel: record.isDeveloperLink ? L10n.tr("本地开发") : (isOfficial ? L10n.tr("官方扩展") : L10n.tr("三方")),
                    author: record.manifest.author ?? "OneBoard",
                    permissions: record.manifest.permissions,
                    systemPermissions: record.manifest.systemPermissions ?? [],
                    highlights: record.manifest.highlights ?? marketItem?.highlights ?? [],
                    usageSteps: record.manifest.usageSteps ?? marketItem?.usageSteps ?? [],
                    previewImages: record.manifest.previewImages ?? marketItem?.previewImages ?? [],
                    previewVideoURL: record.manifest.previewVideoURL ?? marketItem?.previewVideoURL,
                    backing: .external(OneBoardMarketplaceItem(
                        id: record.id,
                        name: record.manifest.name,
                        version: record.manifest.version,
                        author: record.manifest.author ?? "OneBoard",
                        summary: record.manifest.summary ?? "",
                        highlights: record.manifest.highlights ?? marketItem?.highlights,
                        usageSteps: record.manifest.usageSteps ?? marketItem?.usageSteps,
                        previewImages: record.manifest.previewImages ?? marketItem?.previewImages,
                        previewVideoURL: record.manifest.previewVideoURL ?? marketItem?.previewVideoURL,
                        category: record.manifest.category ?? .developer,
                        kind: record.manifest.kind,
                        icon: record.manifest.icon ?? "puzzlepiece.extension.fill",
                        verified: isOfficial,
                        permissions: record.manifest.permissions,
                        systemPermissions: record.manifest.systemPermissions
                    ))
                )
            } + installedBuiltins.map { desc in
                let cat = categoryDisplayLabel(for: desc.id, category: desc.category, customName: nil)
                return UnifiedMarketPlugin(
                    id: desc.id,
                    name: desc.displayName,
                    summary: desc.summary,
                    icon: desc.systemImage,
                    iconTheme: PluginIconTheme.resolve(pluginID: desc.id),
                    categoryKey: cat.key,
                    categoryLabel: cat.label,
                    isOfficial: true,
                    isNative: true,
                    isBuiltin: true,
                    version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0",
                    sizeLabel: L10n.tr("官方内置"),
                    sourceLabel: L10n.tr("官方内置"),
                    author: "OneBoard",
                    permissions: [],
                    systemPermissions: desc.systemPermissions,
                    highlights: desc.highlights,
                    usageSteps: desc.usageSteps,
                    previewImages: [],
                    previewVideoURL: nil,
                    backing: .builtinOfficial(desc)
                )
            }

        let (allVisibleItems, empty) = installedSearch.results(in: installedItems)
        let groups = Dictionary(grouping: allVisibleItems, by: \.categoryLabel)
        var orderedGroups: [String] = installedCategoryOrder.filter { label in
            groups[label] != nil
        }
        for item in allVisibleItems where !orderedGroups.contains(item.categoryLabel) {
            orderedGroups.append(item.categoryLabel)
        }

        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text(installedSearch.query.isEmpty && installedSearch.source == .all
                     ? L10n.format("已安装 %@ 个 · 已启用 %@ 个", String(totalInstalled), String(totalEnabled))
                     : L10n.format("显示 %@ 个 · 共安装 %@ 个", String(allVisibleItems.count), String(totalInstalled)))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                installedPluginSearch
                HStack(spacing: 4) {
                    ForEach(InstalledPluginSearch.Source.allCases) { filter in
                        let active = installedSearch.source == filter
                        Button(filter.title) { installedSearch.source = filter }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .primary : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(active ? Color.primary.opacity(0.08) : Color.clear, in: Capsule())
                    }
                }
                .fixedSize()
                Button {
                    Task { await refreshActiveSource() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                        Text(L10n.tr("检查更新"))
                    }
                }
                .fixedSize()
                .disabled(store.isRefreshingMarketplace)
            }

            if !store.pendingRestartPluginIDs.isEmpty {
                SettingsCard {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.orange)
                        Text(L10n.tr("已更新原生插件，重启 OneBoard 后生效"))
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Button(L10n.tr("立即重启")) {
                            (NSApp.delegate as? AppDelegate)?.relaunchApplication()
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }

            if !updates.isEmpty {
                SettingsCard {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(SettingsPalette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.format("发现 %@ 个插件可更新", String(updates.count)))
                                .font(.system(size: 13, weight: .semibold))
                            Text(updates.map { "\($0.item.name) v\($0.installedVersion) → v\($0.item.version)" }.joined(separator: " · "))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            updateAllPlugins()
                        } label: {
                            if store.isUpdatingAllPlugins {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.mini)
                                    Text(L10n.tr("正在更新…"))
                                }
                            } else {
                                Text(L10n.tr("全部更新"))
                            }
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                        .disabled(store.isUpdatingAllPlugins)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }

            if let empty {
                installedEmptyView(empty)
            } else {
                ForEach(orderedGroups, id: \.self) { groupLabel in
                    if let groupItems = groups[groupLabel] {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(groupLabel)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                            SettingsCard {
                                VStack(spacing: 0) {
                                    ForEach(Array(groupItems.enumerated()), id: \.element.id) { idx, item in
                                        if idx > 0 {
                                            Divider().opacity(0.35).padding(.horizontal, 18)
                                        }
                                        installedSetappRow(item, record: recordsByID[item.id], update: updatesByID[item.id])
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if installedSearch.query.isEmpty, installedSearch.source != .thirdParty, !coreDescriptors.isEmpty {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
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
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showCoreDisclosure {
                            ForEach(coreDescriptors) { descriptor in
                                Divider().opacity(0.35).padding(.horizontal, 16)
                                HStack(spacing: 12) {
                                    PluginAppStoreIcon(symbol: descriptor.systemImage, theme: .slate, size: 30)
                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(descriptor.displayName)
                                            .font(.system(size: 13, weight: .medium))
                                        if !descriptor.summary.isEmpty {
                                            Text(descriptor.summary)
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Text(L10n.tr("核心"))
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
    }

    private func installedSetappRow(
        _ plugin: UnifiedMarketPlugin,
        record: InstalledPluginRecord?,
        update: AvailablePluginUpdate?
    ) -> some View {
        let enabled = registry.isEnabled(plugin.id)
        let isDownloading = store.downloadingPluginIDs.contains(plugin.id)
        let needsRestart = store.pendingRestartPluginIDs.contains(plugin.id)
        return HStack(spacing: 14) {
            PluginAppStoreIcon(symbol: plugin.icon, theme: plugin.iconTheme, size: 38)
                .opacity(enabled ? 1.0 : 0.45)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(plugin.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .opacity(enabled ? 1.0 : 0.6)
                    if !plugin.isOfficial {
                        Text(plugin.sourceLabel)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }
                if !plugin.summary.isEmpty {
                    Text(plugin.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 10)

            if let update {
                Text("v\(update.installedVersion) → v\(update.item.version)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SettingsPalette.accent)
            } else if needsRestart, let version = plugin.version {
                Text("v\(version) · \(L10n.tr("重启后生效"))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
            } else if let version = plugin.version {
                Text(plugin.isBuiltin ? "v\(version) · \(L10n.tr("官方内置"))" : "v\(version) · \(plugin.sizeLabel)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            if let record, let firstCommand = record.commands.first, enabled {
                Button(L10n.tr("运行")) {
                    runCommand(pluginID: record.id, commandID: firstCommand.id)
                }
                .controlSize(.small)
            }

            if isDownloading {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text(L10n.tr("更新中"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
            } else if let update {
                Button {
                    updateSinglePlugin(update)
                } label: {
                    Text(L10n.tr("更新"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SettingsPalette.onAccent)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(SettingsPalette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(store.isUpdatingAllPlugins)
            }

            Button {
                requestUninstall(for: plugin)
            } label: {
                Text(L10n.tr("卸载"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Color.primary.opacity(0.055), in: Capsule())
            }
            .buttonStyle(.plain)

            Toggle("", isOn: Binding(
                get: { registry.isEnabled(plugin.id) },
                set: { next in togglePlugin(plugin, enabled: next) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .onTapGesture {
            activeDetailPlugin = plugin
        }
    }

    // MARK: - Tab 2: 插件市场（Mac App Store / Setapp 风格）

    private var marketView: some View {
        let source = activeSource
        let sourceItems = marketPlugins(for: source)

        // 分类完全跟着当前选中的市场源动态生成
        var categoryEntries: [(key: String, label: String)] = []
        for item in sourceItems {
            if !categoryEntries.contains(where: { $0.key == item.categoryKey }) {
                categoryEntries.append((item.categoryKey, item.categoryLabel))
            }
        }
        let activeCategoryKey: String? = {
            if let key = selectedCategoryKey, categoryEntries.contains(where: { $0.key == key }) {
                return key
            }
            return nil
        }()

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = sourceItems.filter { plugin in
            let matchesCategory = (activeCategoryKey == nil) || (plugin.categoryKey == activeCategoryKey)
            return matchesCategory && plugin.matchesPluginQuery(q)
        }

        let spotlightPlugin: UnifiedMarketPlugin? = {
            guard activeCategoryKey == nil && q.isEmpty && !sourceItems.isEmpty else { return nil }
            if source.isOfficial {
                return sourceItems.first(where: { $0.id == OneBoardPluginID.localIntelligence && !isPluginInstalled($0) })
                    ?? sourceItems.first(where: { !isPluginInstalled($0) })
                    ?? sourceItems.first
            }
            return sourceItems.first(where: { !isPluginInstalled($0) }) ?? sourceItems.first
        }()

        let sourceError = source.lastError ?? (source.isOfficial ? store.lastMarketplaceError : nil)

        return VStack(alignment: .leading, spacing: 18) {
            // 唯一顶栏：左侧 [市场源切换 ▾] | 纯功能分类；右侧胶囊搜索框
            HStack(spacing: 10) {
                Menu {
                    ForEach(enabledSources) { itemSource in
                        Button {
                            selectedSourceID = itemSource.id
                            selectedCategoryKey = nil
                        } label: {
                            HStack {
                                Text(itemSource.isOfficial ? L10n.tr("OneBoard 官方") : itemSource.name)
                                if itemSource.id == source.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    Divider()
                    Button(L10n.tr("管理市场源…")) {
                        toolbarBridge.showSourcesSheet = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: source.isOfficial ? "checkmark.seal.fill" : "globe")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsPalette.accent)
                        Text(source.isOfficial ? L10n.tr("OneBoard 官方") : source.name)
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

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        categoryPillButton(title: L10n.tr("全部"), active: activeCategoryKey == nil) {
                            selectedCategoryKey = nil
                        }
                        ForEach(categoryEntries, id: \.key) { entry in
                            categoryPillButton(title: entry.label, active: activeCategoryKey == entry.key) {
                                selectedCategoryKey = entry.key
                            }
                        }
                    }
                }
                .hideAppKitScrollIndicators()

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField(L10n.tr("搜索插件…"), text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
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

            if store.isRefreshingMarketplace && sourceItems.isEmpty {
                SettingsCard {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(L10n.tr("正在拉取插件市场索引…"))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(18)
                }
            } else if let sourceError, sourceItems.isEmpty {
                SettingsCard {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.tr("插件市场索引拉取失败"))
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(sourceError)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Button(L10n.tr("重试")) {
                            Task { await refreshActiveSource() }
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    }
                    .padding(18)
                }
            } else {
                if let hero = spotlightPlugin {
                    PluginSetappSpotlightHero(
                        plugin: hero,
                        eyebrow: source.isOfficial ? L10n.tr("官方精选") : L10n.tr("社区推荐"),
                        isInstalled: isPluginInstalled(hero),
                        isDownloading: store.downloadingPluginIDs.contains(hero.id),
                        onPrimaryAction: {
                            if isPluginInstalled(hero) {
                                activeDetailPlugin = hero
                            } else {
                                triggerInstall(for: hero)
                            }
                        },
                        onOpenDetail: {
                            activeDetailPlugin = hero
                        }
                    )
                }

                if filtered.isEmpty {
                    SettingsCard {
                        HStack {
                            Text(L10n.tr("未找到匹配的插件"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(18)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(activeCategoryKey == nil
                             ? "\(source.isOfficial ? L10n.tr("OneBoard 官方") : source.name) · \(L10n.tr("全部插件"))"
                             : (categoryEntries.first(where: { $0.key == activeCategoryKey })?.label ?? ""))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.85))
                            .padding(.horizontal, 2)

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 260, maximum: 360), spacing: 14)],
                            spacing: 14
                        ) {
                            ForEach(filtered) { plugin in
                                let availableUpdate = store.availableUpdate(for: plugin.id)
                                PluginSetappCard(
                                    plugin: plugin,
                                    isInstalled: isPluginInstalled(plugin),
                                    isEnabled: registry.isEnabled(plugin.id),
                                    isDownloading: store.downloadingPluginIDs.contains(plugin.id),
                                    hasUpdate: availableUpdate != nil,
                                    onInstall: { triggerInstall(for: plugin) },
                                    onUpdate: availableUpdate.map { update in { updateSinglePlugin(update) } },
                                    onEnable: { enablePlugin(plugin) },
                                    onOpenDetail: { activeDetailPlugin = plugin }
                                )
                            }
                        }
                    }
                }
            }
        }
        .task {
            await store.refreshOfficialMarketplaceIfNeeded()
        }
    }

    private func categoryPillButton(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? .primary : .secondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(active ? Color.primary.opacity(0.08) : Color.clear, in: Capsule())
    }

    // MARK: - Tab 3: 开发者（收纳至更多菜单）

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
                if let record = store.installedPlugins.first(where: { $0.id == record.id }) {
                    performUninstall(.external(record))
                }
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border))
    }

    // MARK: - Actions

    private func refreshActiveSource() async {
        if selectedSection == .installed {
            await store.refreshAllMarketplaceSources()
        } else {
            await store.refreshMarketplaceSource(id: activeSource.id)
        }
        if let err = activeSource.lastError ?? store.lastMarketplaceError {
            showBanner(err, isError: true)
        } else if !store.availableUpdates.isEmpty {
            showBanner(L10n.format("发现 %@ 个插件可更新", String(store.availableUpdates.count)), isError: false)
        } else if selectedSection == .installed {
            showBanner(L10n.tr("所有已安装插件均为最新版本"), isError: false)
        } else {
            showBanner(L10n.tr("已刷新插件市场源"), isError: false)
        }
    }

    private func updateSinglePlugin(_ update: AvailablePluginUpdate) {
        Task {
            do {
                let record = try await store.installMarketplaceItemAsync(update.item)
                SystemCapabilityViewModel.shared.refresh()
                if store.pendingRestartPluginIDs.contains(update.id) {
                    showBanner(
                        L10n.format("已更新 %@ 至 v%@，重启后生效", record.manifest.name, record.manifest.version),
                        isError: false,
                        actionTitle: L10n.tr("立即重启"),
                        action: {
                            (NSApp.delegate as? AppDelegate)?.relaunchApplication()
                        }
                    )
                } else {
                    showBanner(
                        L10n.format("已更新 %@ 至 v%@", record.manifest.name, record.manifest.version),
                        isError: false
                    )
                }
            } catch {
                showBanner(error.localizedDescription, isError: true)
            }
        }
    }

    private func updateAllPlugins() {
        Task {
            let result = await store.updateAllAvailablePlugins()
            SystemCapabilityViewModel.shared.refresh()
            if result.updatedNames.isEmpty && result.failed.isEmpty {
                showBanner(L10n.tr("所有已安装插件均为最新版本"), isError: false)
            } else if result.failed.isEmpty {
                let countText = String(result.updatedNames.count)
                if result.requiresRestart {
                    showBanner(
                        L10n.format("已更新 %@ 个插件，重启后生效", countText),
                        isError: false,
                        actionTitle: L10n.tr("立即重启"),
                        action: {
                            (NSApp.delegate as? AppDelegate)?.relaunchApplication()
                        }
                    )
                } else {
                    showBanner(L10n.format("已更新 %@ 个插件", countText), isError: false)
                }
            } else {
                let summary = L10n.format(
                    "已更新 %@ 个，%@ 个失败",
                    String(result.updatedNames.count),
                    String(result.failed.count)
                )
                showBanner(summary, isError: true)
            }
        }
    }

    private func triggerInstall(for plugin: UnifiedMarketPlugin) {
        switch plugin.backing {
        case .builtinOfficial(let desc):
            requestInstallBuiltin(desc)
        case .external(let item):
            // 官方已签名校验的插件直接下载安装，三方/未校验插件保留权限确认弹窗
            if item.verified && plugin.isOfficial {
                installMarketplaceItem(item)
            } else {
                pendingInstallItem = item
            }
        }
    }

    private func enablePlugin(_ plugin: UnifiedMarketPlugin) {
        switch plugin.backing {
        case .builtinOfficial(let desc):
            requestToggleBuiltin(desc, enabled: true)
        case .external:
            registry.setEnabled(true, for: plugin.id)
            showBanner(L10n.format("已启用 %@", plugin.name), isError: false)
        }
    }

    private func togglePlugin(_ plugin: UnifiedMarketPlugin, enabled: Bool) {
        switch plugin.backing {
        case .builtinOfficial(let desc):
            requestToggleBuiltin(desc, enabled: enabled)
        case .external:
            registry.setEnabled(enabled, for: plugin.id)
        }
    }

    private func requestUninstall(for plugin: UnifiedMarketPlugin) {
        switch plugin.backing {
        case .builtinOfficial(let desc):
            pendingUninstallTarget = .builtin(desc)
        case .external:
            if let record = store.installedPlugins.first(where: { $0.id == plugin.id }) {
                pendingUninstallTarget = .external(record)
            }
        }
    }

    private func resetAllLocalSheets() {
        activeDetailPlugin = nil
        pendingInstallItem = nil
        pendingUninstallTarget = nil
        pendingDependencyAction = nil
        postInstallPermissionPrompt = nil
    }

    private func showBanner(
        _ text: String,
        isError: Bool,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        let bannerID = UUID()
        statusBanner = (bannerID, text, isError, actionTitle, action)
        if !isError && actionTitle == nil {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.5))
                if statusBanner?.id == bannerID {
                    statusBanner = nil
                }
            }
        }
    }

    private func installMarketplaceItem(_ item: OneBoardMarketplaceItem) {
        Task {
            do {
                let record = try await store.installMarketplaceItemAsync(item)
                SystemCapabilityViewModel.shared.refresh()
                let perms = record.manifest.systemPermissions ?? item.systemPermissions ?? []
                let missingRequired = await ungrantedSystemPermissions(for: perms.filter(\.isRequired))
                if !missingRequired.isEmpty {
                    postInstallPermissionPrompt = PostInstallPermissionPrompt(
                        pluginName: item.name,
                        requirements: missingRequired
                    )
                    showBanner(L10n.format("已安装 %@", item.name), isError: false)
                } else {
                    let missing = await ungrantedSystemPermissionNames(for: perms)
                    if missing.isEmpty {
                        showBanner(L10n.format("已安装 %@", item.name), isError: false)
                    } else {
                        showBanner(
                            L10n.format("已安装 %@，需开启权限：%@", item.name, missing.joined(separator: "、")),
                            isError: false,
                            actionTitle: L10n.tr("前往授权"),
                            action: {
                                SettingsWindowManager.shared.show(selectedTab: .authorization)
                            }
                        )
                    }
                }
            } catch {
                showBanner(error.localizedDescription, isError: true)
            }
        }
    }

    @MainActor
    private func ungrantedSystemPermissions(for requirements: [OneBoardPluginSystemPermissionRequirement]) async -> [OneBoardPluginSystemPermissionRequirement] {
        var result: [OneBoardPluginSystemPermissionRequirement] = []
        var seen = Set<OneBoardSystemPermissionKind>()
        let cap = SystemCapabilityViewModel.shared
        for req in requirements where seen.insert(req.kind).inserted {
            let granted: Bool
            switch req.kind {
            case .accessibility: granted = cap.accessibilityGranted
            case .screenRecording: granted = cap.screenRecordingGranted
            case .notifications: granted = await PermissionManager.shared.hasNotificationPermission()
            case .location: granted = LocationAuthorization.shared.granted
            case .calendar: granted = PermissionManager.shared.hasCalendarPermission
            case .reminders: granted = PermissionManager.shared.hasRemindersPermission
            case .fullDiskAccess: granted = cap.fullDiskAccessGranted
            case .automation: granted = !PermissionManager.shared.checkBrowserAutomationStatus().grantedNames.isEmpty
            case .gatewayHelper: granted = cap.gatewayHelperInstalled
            case .uninstallerHelper: granted = cap.uninstallerHelperInstalled
            case .finderExtension: granted = cap.finderExtensionEnabled
            case .folderPreview: granted = cap.folderPreviewEnabled
            case .appManagement: granted = (cap.appManagementGranted == true)
            }
            if !granted {
                result.append(req)
            }
        }
        return result
    }

    @MainActor
    private func ungrantedSystemPermissionNames(for requirements: [OneBoardPluginSystemPermissionRequirement]) async -> [String] {
        var names: [String] = []
        var seen = Set<OneBoardSystemPermissionKind>()
        let cap = SystemCapabilityViewModel.shared
        for req in requirements where seen.insert(req.kind).inserted {
            switch req.kind {
            case .accessibility:
                if !PermissionManager.shared.hasAccessibilityPermission {
                    names.append(L10n.tr("辅助功能"))
                }
            case .screenRecording:
                if !PermissionManager.shared.hasScreenRecordingPermission {
                    names.append(L10n.tr("屏幕录制"))
                }
            case .notifications:
                if !(await PermissionManager.shared.hasNotificationPermission()) {
                    names.append(L10n.tr("通知"))
                }
            case .location:
                if !LocationAuthorization.shared.granted { names.append(L10n.tr("定位服务")) }
            case .calendar:
                if !PermissionManager.shared.hasCalendarPermission {
                    names.append(L10n.tr("日历"))
                }
            case .reminders:
                if !PermissionManager.shared.hasRemindersPermission {
                    names.append(L10n.tr("提醒事项"))
                }
            case .fullDiskAccess:
                if !PermissionManager.shared.hasFullDiskAccessPermission {
                    names.append(L10n.tr("完全磁盘访问权限"))
                }
            case .gatewayHelper:
                if !cap.gatewayHelperInstalled {
                    names.append(L10n.tr("网关安全 Helper"))
                }
            case .uninstallerHelper:
                if !cap.uninstallerHelperInstalled {
                    names.append(L10n.tr("应用清理 Helper"))
                }
            case .finderExtension:
                var finderEnabled = cap.finderExtensionEnabled
                if !finderEnabled {
                    finderEnabled = await Task.detached(priority: .utility) {
                        PermissionManager.shared.checkFinderExtensionEnabled()
                    }.value
                }
                if !finderEnabled {
                    names.append(OneBoardSystemManagedCapability.finderExtension.title)
                }
            case .folderPreview:
                if !cap.folderPreviewEnabled {
                    names.append(OneBoardSystemManagedCapability.folderPreview.title)
                }
            case .automation, .appManagement:
                break
            }
        }
        return names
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
            MenuPanelLayout.recordUninstall(Set(removed))
            if removed.count > 1 {
                showBanner(L10n.format("已卸载 %@ 及关联依赖插件", descriptor.displayName), isError: false)
            } else {
                showBanner(L10n.format("已卸载 %@", descriptor.displayName), isError: false)
            }
        case .external(let record):
            do {
                try store.uninstallPlugin(id: record.id, removeLocalData: removeLocalData)
                MenuPanelLayout.recordUninstall([record.id], keepData: !removeLocalData)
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
}

// MARK: - Apple 级立体渐变图标与 Setapp 风格组件

private struct PluginAppStoreIcon: View {
    let symbol: String
    let theme: PluginIconTheme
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

private struct PluginAppStoreCapsuleButton: View {
    let isInstalled: Bool
    let isEnabled: Bool
    let isDownloading: Bool
    var hasUpdate: Bool = false
    let onInstall: () -> Void
    var onUpdate: (() -> Void)? = nil
    let onEnable: () -> Void

    @State private var isHovered = false

    var body: some View {
        if isDownloading {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text(L10n.tr("下载中"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
        } else if isInstalled {
            if hasUpdate, let onUpdate {
                Button(action: onUpdate) {
                    Text(L10n.tr("更新"))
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
            } else if isEnabled {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(L10n.tr("已安装"))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Color.primary.opacity(0.055), in: Capsule())
            } else {
                Button(action: onEnable) {
                    Text(L10n.tr("启用"))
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
                Text(L10n.tr("获取"))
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

private struct PluginSetappSpotlightHero: View {
    let plugin: UnifiedMarketPlugin
    let eyebrow: String
    let isInstalled: Bool
    let isDownloading: Bool
    let onPrimaryAction: () -> Void
    let onOpenDetail: () -> Void

    private var bannerGradient: LinearGradient {
        if plugin.isOfficial {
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

                Text(plugin.name)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(plugin.summary)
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
                                Text(L10n.tr("下载中…"))
                            } else if isInstalled {
                                Text(L10n.tr("查看详情"))
                            } else {
                                Text("\(L10n.tr("获取")) · \(plugin.sizeLabel)")
                            }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 0.12, green: 0.16, blue: 0.28))
                        .padding(.horizontal, 15)
                        .frame(height: 30)
                        .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isDownloading)

                    if !isInstalled {
                        Button(action: onOpenDetail) {
                            Text(L10n.tr("了解详情"))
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

            PluginAppStoreIcon(symbol: plugin.icon, theme: plugin.iconTheme, size: 70)
                .padding(.trailing, 28)
        }
        .frame(height: 158)
        .frame(maxWidth: .infinity)
        .background(bannerGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture {
            onOpenDetail()
        }
    }
}

private struct PluginSetappCard: View {
    let plugin: UnifiedMarketPlugin
    let isInstalled: Bool
    let isEnabled: Bool
    let isDownloading: Bool
    var hasUpdate: Bool = false
    let onInstall: () -> Void
    var onUpdate: (() -> Void)? = nil
    let onEnable: () -> Void
    let onOpenDetail: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var footerText: String {
        if plugin.isBuiltin {
            return "\(plugin.categoryLabel) · \(L10n.tr("官方内置"))"
        }
        return "\(plugin.categoryLabel) · \(plugin.sizeLabel)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                PluginAppStoreIcon(symbol: plugin.icon, theme: plugin.iconTheme, size: 44)
                Spacer()
                PluginAppStoreCapsuleButton(
                    isInstalled: isInstalled,
                    isEnabled: isEnabled,
                    isDownloading: isDownloading,
                    hasUpdate: hasUpdate,
                    onInstall: onInstall,
                    onUpdate: onUpdate,
                    onEnable: onEnable
                )
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(plugin.name)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    if !plugin.isOfficial {
                        Text(L10n.tr("三方"))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }
                Text(plugin.summary.isEmpty ? plugin.categoryLabel : plugin.summary)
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

// MARK: - 插件详情 Sheet

private struct PluginDetailSheet: View {
    let plugin: UnifiedMarketPlugin
    let isInstalled: Bool
    let isEnabled: Bool
    let isDownloading: Bool
    var availableUpdate: AvailablePluginUpdate? = nil
    let onPrimaryInstall: () -> Void
    var onUpdate: (() -> Void)? = nil
    let onEnable: () -> Void
    let onToggleEnabled: (Bool) -> Void
    let onUninstall: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var zoomedImageURL: URL?
    @State private var activeVideoPlayer: AVPlayer?

    private var videoURL: URL? {
        guard let raw = plugin.previewVideoURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    private var imageURLs: [URL] {
        plugin.previewImages.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return URL(string: trimmed)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 16) {
                        PluginAppStoreIcon(symbol: plugin.icon, theme: plugin.iconTheme, size: 60)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                Text(plugin.name)
                                    .font(.system(size: 18, weight: .bold))
                                    .lineLimit(1)
                                if plugin.isOfficial {
                                    HStack(spacing: 3) {
                                        Image(systemName: "checkmark.seal.fill")
                                            .font(.system(size: 10))
                                        Text(L10n.tr("官方认证"))
                                            .font(.system(size: 10.5, weight: .semibold))
                                    }
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(SettingsPalette.accent.opacity(0.11), in: Capsule())
                                } else {
                                    Text(plugin.sourceLabel)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Color.orange.opacity(0.12), in: Capsule())
                                }
                            }

                            Text(plugin.summary.isEmpty ? plugin.categoryLabel : plugin.summary)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 10)

                        headerAction
                    }
                    .padding(22)
                    .background(
                        LinearGradient(
                            colors: [
                                plugin.iconTheme.topColor.opacity(colorScheme == .dark ? 0.20 : 0.10),
                                plugin.iconTheme.bottomColor.opacity(0.02),
                                .clear,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                    Divider().opacity(0.35)

                    HStack(spacing: 0) {
                        metaColumn(
                            title: L10n.tr("版本"),
                            value: availableUpdate.map { "v\($0.installedVersion) → v\($0.item.version)" }
                                ?? (plugin.version.map { "v\($0)" } ?? "1.0.0")
                        )
                        verticalSeparator
                        metaColumn(title: L10n.tr("包体积"), value: plugin.sizeLabel)
                        verticalSeparator
                        metaColumn(title: L10n.tr("运行方式"), value: plugin.isBuiltin ? L10n.tr("官方内置") : (plugin.isNative ? L10n.tr("原生插件") : L10n.tr("JS 沙箱")))
                        verticalSeparator
                        metaColumn(title: L10n.tr("分类"), value: plugin.categoryLabel)
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 12)

                    Divider().opacity(0.35)

                    VStack(alignment: .leading, spacing: 18) {
                        if videoURL != nil || !imageURLs.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(L10n.tr("预览与演示"))
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if videoURL != nil {
                                        Text(L10n.tr("含视频介绍与界面预览"))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.tertiary)
                                    }
                                }

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 12) {
                                        if let videoURL {
                                            videoPreviewCard(url: videoURL)
                                        }
                                        ForEach(imageURLs, id: \.absoluteString) { imgURL in
                                            screenshotPreviewCard(url: imgURL)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                                .hideAppKitScrollIndicators()
                            }
                        }

                        if !plugin.highlights.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(L10n.tr("核心能力"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 9) {
                                    ForEach(plugin.highlights, id: \.self) { bullet in
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 12))
                                                .foregroundStyle(plugin.iconTheme.topColor)
                                                .padding(.top, 1.5)
                                            Text(L10n.tr(bullet))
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

                        if !plugin.usageSteps.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(L10n.tr("快速上手"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 9) {
                                    ForEach(Array(plugin.usageSteps.enumerated()), id: \.offset) { idx, step in
                                        HStack(alignment: .top, spacing: 10) {
                                            Text("\(idx + 1)")
                                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .frame(width: 18, height: 18)
                                                .background(plugin.iconTheme.topColor, in: Circle())
                                                .padding(.top, 1)
                                            Text(L10n.tr(step))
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

                        if isInstalled {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L10n.tr("运行控制"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(isEnabled ? L10n.tr("插件已启用") : L10n.tr("插件已停用"))
                                            .font(.system(size: 13, weight: .semibold))
                                        Text(isEnabled ? L10n.tr("正在后台提供能力与快捷入口") : L10n.tr("停用后将立即释放内存与权限占用"))
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { isEnabled },
                                        set: { onToggleEnabled($0) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                                }
                                .padding(13)
                                .background(SettingsPalette.canvas.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.tr("权限与安全"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 7) {
                                    Image(systemName: plugin.isOfficial ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(plugin.isOfficial ? SettingsPalette.teal : .orange)
                                    Text(plugin.isOfficial
                                         ? L10n.tr("官方 Ed25519 签名校验 · Apple Team ID 同源验证")
                                         : L10n.format("第三方来源（%@）· 安装前将确认权限", plugin.author))
                                        .font(.system(size: 12, weight: .medium))
                                }

                                Divider().opacity(0.35)

                                if plugin.permissions.isEmpty && plugin.systemPermissions.isEmpty {
                                    HStack(spacing: 6) {
                                        Image(systemName: "lock.open.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(SettingsPalette.teal)
                                        Text(L10n.tr("无需额外系统隐私权限"))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                    }
                                } else {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ForEach(plugin.permissions, id: \.self) { perm in
                                            HStack(spacing: 6) {
                                                Image(systemName: "key.fill")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(.secondary)
                                                Text(perm.localizedTitle)
                                                    .font(.system(size: 12))
                                            }
                                        }
                                        ForEach(plugin.systemPermissions, id: \.kind) { req in
                                            if !req.reason.isEmpty {
                                                HStack(spacing: 6) {
                                                    Image(systemName: "hand.raised.fill")
                                                        .font(.system(size: 10))
                                                        .foregroundStyle(.secondary)
                                                    Text(req.reason)
                                                        .font(.system(size: 12))
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        }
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

            Divider().opacity(0.35)
            HStack {
                Spacer()
                Button(L10n.tr("完成")) { dismiss() }
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 640, height: 580)
        .onDisappear {
            activeVideoPlayer?.pause()
            activeVideoPlayer = nil
        }
        .sheet(item: Binding(
            get: { zoomedImageURL.map { IdentifiableURL(url: $0) } },
            set: { if $0 == nil { zoomedImageURL = nil } }
        )) { item in
            VStack(spacing: 12) {
                AsyncImage(url: item.url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    case .failure:
                        Image(systemName: "photo")
                            .font(.system(size: 32))
                            .foregroundStyle(.secondary)
                    default:
                        ProgressView()
                    }
                }
                .frame(maxWidth: 760, maxHeight: 500)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack {
                    Spacer()
                    Button(L10n.tr("关闭")) { zoomedImageURL = nil }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                }
            }
            .padding(20)
        }
    }

    private struct IdentifiableURL: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    @ViewBuilder
    private func videoPreviewCard(url: URL) -> some View {
        if let player = activeVideoPlayer {
            VideoPlayer(player: player)
                .frame(width: 260, height: 154)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsPalette.border))
        } else {
            Button {
                let player = AVPlayer(url: url)
                activeVideoPlayer = player
                player.play()
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [plugin.iconTheme.topColor.opacity(0.9), plugin.iconTheme.bottomColor],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 260, height: 154)
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 2)
                    VStack {
                        Spacer()
                        HStack {
                            Label(L10n.tr("功能视频演示"), systemImage: "film")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.32))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func screenshotPreviewCard(url: URL) -> some View {
        Button {
            zoomedImageURL = url
        } label: {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                case .failure:
                    ZStack {
                        SettingsPalette.surface
                        Image(systemName: "photo")
                            .foregroundStyle(.tertiary)
                    }
                default:
                    ZStack {
                        SettingsPalette.surface
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .frame(width: 240, height: 154)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SettingsPalette.border))
        }
        .buttonStyle(.plain)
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
    private var headerAction: some View {
        if isDownloading {
            HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text(L10n.tr("下载中…"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
        } else if isInstalled {
            HStack(spacing: 8) {
                if availableUpdate != nil, let onUpdate {
                    Button(action: onUpdate) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 12))
                            Text(L10n.tr("更新"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(SettingsPalette.onAccent)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(SettingsPalette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                if !isEnabled {
                    Button(action: onEnable) {
                        Text(L10n.tr("启用"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SettingsPalette.onAccent)
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .background(SettingsPalette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button(action: onUninstall) {
                    Text(L10n.tr("卸载"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        } else {
            Button(action: onPrimaryInstall) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12.5))
                    Text(L10n.tr("获取"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(SettingsPalette.onAccent)
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(SettingsPalette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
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
                PluginAppStoreIcon(symbol: item.icon, theme: PluginIconTheme.resolve(pluginID: item.id), size: 36)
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
                        if let err = store.lastMarketplaceError {
                            onStatus(err, true)
                        } else {
                            onStatus(L10n.tr("已刷新插件市场源"), false)
                        }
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
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(source.isOfficial ? L10n.tr("OneBoard 官方市场") : source.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                if source.isOfficial {
                                    Text(L10n.tr("官方认证"))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(SettingsPalette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(SettingsPalette.accent.opacity(0.11), in: Capsule())
                                }
                                Text(L10n.format("%@ 个插件", String(source.isOfficial ? officialCount : source.pluginCount)))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if let err = source.lastError {
                                Text(err)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.red)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else if source.isOfficial {
                                Text(L10n.tr("GitHub 官方发行源 · Ed25519 签名校验"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else {
                                Text(URL(string: source.urlString)?.host ?? source.urlString)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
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
                        }

                        Button {
                            Task { await store.refreshMarketplaceSource(id: source.id) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                        .disabled(store.isRefreshingMarketplace)

                        if !source.isOfficial {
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
    @State private var folderImport: Task<Void, Never>?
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
                    .disabled(isLoading || folderImport != nil || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                Button(folderImport == nil ? L10n.tr("选择文件夹…") : L10n.tr("安装中…")) {
                    pickLocalFolder()
                }
                .buttonStyle(SettingsActionStyle())
                .disabled(isLoading || folderImport != nil)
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
        .onDisappear { folderImport?.cancel() }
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
        errorMessage = nil
        folderImport = Task { @MainActor in
            defer { folderImport = nil }
            do {
                let record = try await store.installLocalPluginAsync(from: url)
                onLocalInstalled(record)
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - 安装后必需权限引导 Sheet

private struct PluginPostInstallPermissionSheet: View {
    let pluginName: String
    let requirements: [OneBoardPluginSystemPermissionRequirement]
    let onDismiss: () -> Void

    @ObservedObject private var capabilities = SystemCapabilityViewModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SettingsBadgeIcon(symbol: "lock.shield.fill", color: SettingsPalette.accent, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.format("为「%@」开启必需权限", pluginName))
                        .font(.system(size: 15, weight: .semibold))
                    Text(L10n.tr("完成授权后核心功能即可立即使用"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider().opacity(0.45)

            VStack(spacing: 8) {
                ForEach(requirements, id: \.kind) { req in
                    let granted = isGranted(req.kind)
                    HStack(spacing: 10) {
                        Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(granted ? SettingsPalette.teal : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(for: req.kind))
                                .font(.system(size: 13, weight: .medium))
                            if !req.reason.isEmpty {
                                Text(L10n.tr(req.reason))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if granted {
                            Text(L10n.tr("已开启"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(SettingsPalette.teal)
                        } else if req.kind == .gatewayHelper, let operation = capabilities.gatewayHelperOperation {
                            Button(L10n.tr(operation == .installing ? "安装中" : "卸载中")) {}
                                .buttonStyle(SettingsActionStyle())
                                .controlSize(.small)
                                .disabled(true)
                        } else if req.kind == .uninstallerHelper, let operation = capabilities.uninstallerHelperOperation {
                            Button(L10n.tr(operation == .installing ? "安装中" : "卸载中")) {}
                                .buttonStyle(SettingsActionStyle())
                                .controlSize(.small)
                                .disabled(true)
                        } else {
                            Button(L10n.tr("前往授权")) {
                                triggerAuth(for: req.kind)
                            }
                            .buttonStyle(SettingsActionStyle(prominent: true))
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SettingsPalette.border))
                }
            }

            HStack {
                Spacer()
                Button(L10n.tr("稍后再说"), action: onDismiss)
                    .buttonStyle(SettingsActionStyle())
                Button(L10n.tr("完成"), action: onDismiss)
                    .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(18)
        .frame(width: 440)
        .onAppear { capabilities.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            capabilities.refresh()
        }
    }

    private func title(for kind: OneBoardSystemPermissionKind) -> String {
        switch kind {
        case .accessibility: return L10n.tr("辅助功能")
        case .screenRecording: return L10n.tr("屏幕录制")
        case .notifications: return L10n.tr("通知")
        case .location: return L10n.tr("定位服务")
        case .calendar: return L10n.tr("日历")
        case .reminders: return L10n.tr("提醒事项")
        case .fullDiskAccess: return L10n.tr("完全磁盘访问权限")
        case .automation: return L10n.tr("自动化")
        case .gatewayHelper: return L10n.tr("网关安全 Helper")
        case .uninstallerHelper: return L10n.tr("应用清理 Helper")
        case .finderExtension: return L10n.tr("访达右键扩展")
        case .folderPreview: return L10n.tr("文件夹预览")
        case .appManagement: return L10n.tr("App 管理")
        }
    }

    private func isGranted(_ kind: OneBoardSystemPermissionKind) -> Bool {
        switch kind {
        case .accessibility: return capabilities.accessibilityGranted
        case .screenRecording: return capabilities.screenRecordingGranted
        case .notifications: return capabilities.notificationGranted
        case .location: return LocationAuthorization.shared.granted
        case .calendar: return capabilities.calendarGranted
        case .reminders: return capabilities.remindersGranted
        case .fullDiskAccess: return capabilities.fullDiskAccessGranted
        case .automation: return !capabilities.browserAutomationGrantedNames.isEmpty
        case .gatewayHelper: return capabilities.gatewayHelperInstalled
        case .uninstallerHelper: return capabilities.uninstallerHelperInstalled
        case .finderExtension: return capabilities.finderExtensionEnabled
        case .folderPreview: return capabilities.folderPreviewEnabled
        case .appManagement: return (capabilities.appManagementGranted == true)
        }
    }

    private func triggerAuth(for kind: OneBoardSystemPermissionKind) {
        switch kind {
        case .accessibility: capabilities.setAccessibilityEnabled(true)
        case .screenRecording: capabilities.setScreenRecordingEnabled(true)
        case .notifications: capabilities.setNotificationEnabled(true)
        case .location: LocationAuthorization.shared.requestOrManage()
        case .calendar: capabilities.setCalendarEnabled(true)
        case .reminders: capabilities.setRemindersEnabled(true)
        case .fullDiskAccess: PermissionManager.shared.openFullDiskAccessSettings()
        case .automation: PermissionManager.shared.openAutomationSettings()
        case .gatewayHelper: capabilities.setGatewayHelperEnabled(true)
        case .uninstallerHelper: capabilities.setUninstallerHelperEnabled(true)
        case .finderExtension: PermissionManager.shared.openSystemCapability(.finderExtension)
        case .folderPreview: PermissionManager.shared.openSystemCapability(.folderPreview)
        case .appManagement: PermissionManager.shared.openSystemCapability(.appManagement)
        }
    }
}
