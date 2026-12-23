import AppKit
import Combine
import SwiftUI

/// 回想窗口顶部分段标签。
enum ScreenMemoryWindowTab: String, CaseIterable, Identifiable {
    case qa = "qa"
    case knowledge = "knowledge"
    case files = "files"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .qa: return "回想"
        case .knowledge: return "知识库"
        case .files: return "文件与范围"
        }
    }

    var symbol: String {
        switch self {
        case .qa: return "sparkles"
        case .knowledge: return "brain.head.profile"
        case .files: return "folder.badge.magnifyingglass"
        }
    }
}

/// 记忆来源筛选选项。
enum ScreenMemorySourceFilter: String, CaseIterable, Identifiable {
    case all = "all"
    case screen = "screen"
    case file = "file"
    case clipboard = "clipboard"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .screen: return "画面"
        case .file: return "文件"
        case .clipboard: return "剪贴板"
        }
    }

    var sourceTypes: Set<Int>? {
        switch self {
        case .all:
            if !IntelligenceServices.memory { return [1] }
            return IntelligenceServices.knowledge ? nil : [0, 2]
        case .screen: return [0]
        case .file: return [1]
        case .clipboard: return [2]
        }
    }
}

/// 屏幕时光机 / 回想窗口管理器。
@MainActor
final class ScreenMemoryWindowManager: NSObject, NSWindowDelegate {
    static let shared = ScreenMemoryWindowManager()
    var window: NSWindow?
    private var activeTab: ScreenMemoryWindowTab?

    private override init() {
        super.init()
    }

    func show(
        initialQuery: String = "",
        focusFrameID: String? = nil,
        autoAsk: Bool = false,
        initialTab: ScreenMemoryWindowTab = .qa
    ) {
        guard IntelligenceServices.knowledge || IntelligenceServices.memory else { return }
        guard initialTab == .qa || IntelligenceServices.knowledge else { return }
        if let existing = window, activeTab == initialTab, initialQuery.isEmpty, focusFrameID == nil, !autoAsk {
            PluginAuxiliaryWindowFocus.beginPresentation(window: existing, role: .persistent, activateApp: true)
            return
        }
        close()
        activeTab = initialTab
        let window = PluginManagedWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.title = L10n.tr("回想")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 760, height: 540)
        let hostingView = NSHostingView(
            rootView: ScreenMemoryExplorerView(
                initialQuery: initialQuery,
                focusFrameID: focusFrameID,
                autoAsk: autoAsk,
                initialTab: initialTab
            )
        )
        // 禁止 SwiftUI 内容固有尺寸反向锁死 NSWindow 最小尺寸，确保窗口可自由缩放
        hostingView.sizingOptions = []
        window.contentView = hostingView
        window.center()
        self.window = window
        PluginAuxiliaryWindowFocus.registerWindow(window, role: .persistent, windowID: "ScreenMemoryWindow")
        PluginAuxiliaryWindowFocus.beginPresentation(window: window, role: .persistent, activateApp: true)
    }

    func toggleFromShortcut(initialTab: ScreenMemoryWindowTab = .qa) {
        if let window, window.isVisible, NSApp.isActive, window.isKeyWindow, activeTab == initialTab {
            window.orderOut(nil)
            PluginAuxiliaryWindowFocus.endPresentation(window: window, restoreFocus: true)
            return
        }
        show(initialTab: initialTab)
    }

    func close() {
        guard let current = window else { return }
        current.delegate = nil
        current.contentView = nil
        current.close()
        PluginAuxiliaryWindowFocus.unregisterWindow(current)
        window = nil
        activeTab = nil
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow, closedWindow === window else { return }
        closedWindow.delegate = nil
        window = nil
        activeTab = nil
        DispatchQueue.main.async {
            closedWindow.contentView = nil
        }
        PluginAuxiliaryWindowFocus.endPresentation(window: closedWindow, restoreFocus: true)
        PluginAuxiliaryWindowFocus.unregisterWindow(closedWindow)
    }
}

struct ScreenMemoryExplorerView: View {
    @ObservedObject var scheduler = ScreenMemoryCaptureScheduler.shared
    @ObservedObject var modelManager = LocalModelManager.shared
    @State var selectedTab: ScreenMemoryWindowTab
    @State var showingModelDownloadConfirm = false
    @State var query: String
    @State var sourceFilter: ScreenMemorySourceFilter = .all
    @State var hits: [ScreenMemorySearchHit] = []
    @State var qaTurns: [ScreenMemoryQATurn] = []
    @State var lastMatchedEntities: [ScreenMemoryEntity] = []
    @State var expandedTerms: [String] = []
    @State var isDeepSearching = false
    /// 深搜阶段指示：0 空闲，1 语义检索，2 整理证据，3 生成答案。
    @State var deepStage = 0
    @State var showEvidence = false
    @State var statusBanner: String?
    @State var focusedFrameID: String?
    @State var previewHit: ScreenMemorySearchHit?
    @State var answerTask: Task<Void, Never>?
    @State var searchDebounceTask: Task<Void, Never>?
    @State var deepHintQuery: String?
    @State var followUpText: String = ""
    @State var expandedHistoryTurnIDs: Set<String> = []
    @State var autoAskOnAppear: Bool

    // 知识库标签状态
    @State var facts: [ScreenMemoryFactRecord] = []
    @State var selectedFactID: String? = nil
    @State var selectedFactCategory: ScreenMemoryFactCategory? = nil
    @State var factSearchQuery: String = ""
    @State var isDistillingFacts = false
    @State var editingFact: ScreenMemoryFactRecord? = nil
    @State var showingAddFactSheet = false
    @State var prefilledFactSeed: FactDraftSeed? = nil
    @State var showingEraseByAppSheet = false

    // 文件与范围标签状态
    @State var fileSummary = ScreenMemoryFileIndexSummary()
    @State var indexedFiles: [ScreenMemoryIndexedFileItem] = []
    @State var fileSearchQuery: String = ""
    @State var indexedFilesPageLimit: Int = 50
    @State var indexedFilesHasMore: Bool = false
    @State var fileSearchTask: Task<Void, Never>?
    @State var isLoadingIndexedFiles = false
    @State var hasLoadedIndexedFiles = false
    @State var isScanningFiles = false
    @State var fileScanActive = false
    @AppStorage(ScreenMemoryFileIndexer.enabledDefaultsKey) var fileIndexEnabled = true
    @AppStorage(ScreenMemoryFileIndexer.includeCodeFilesDefaultsKey) var fileIndexIncludeCode = false
    @AppStorage(ScreenMemoryFileIndexer.scopeModeDefaultsKey) var fileIndexScopeRaw = ScreenMemoryFileIndexScopeMode.fullHome.rawValue
    @State var customDirectories: [URL] = ScreenMemoryFileIndexer.customDirectories
    @State var networkDirectories: [URL] = ScreenMemoryFileIndexer.networkDirectories
    @State var nasOnlineByPath: [String: Bool] = [:]
    @State var showNetworkPathInput = false
    @State var networkPathInput = ""
    @State var networkPathChecking = false
    @State var networkPathMessage: String?
    @State var hasProtectedFoldersAccess: Bool = ScreenMemoryFileIndexer.hasProtectedFoldersAccess()

    init(
        initialQuery: String,
        focusFrameID: String? = nil,
        autoAsk: Bool = false,
        initialTab: ScreenMemoryWindowTab = .qa
    ) {
        _selectedTab = State(initialValue: initialTab)
        _query = State(initialValue: initialTab == .qa ? initialQuery : "")
        _factSearchQuery = State(initialValue: initialTab == .knowledge ? initialQuery : "")
        _fileSearchQuery = State(initialValue: initialTab == .files ? initialQuery : "")
        _focusedFrameID = State(initialValue: focusFrameID)
        _autoAskOnAppear = State(initialValue: initialTab == .qa && autoAsk && !initialQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider().opacity(0.4)

            VStack(alignment: .leading, spacing: 12) {
                switch selectedTab {
                case .qa:
                    qaAndTimelineView
                case .knowledge:
                    knowledgeBaseView
                case .files:
                    fileIndexView
                }

                if let statusBanner {
                    Text(statusBanner).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 18)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .background(SettingsBackdrop())
        .sheet(item: $previewHit) { hit in
            memoryPreviewSheet(hit)
        }
        .sheet(isPresented: $showingAddFactSheet) {
            FactEditorSheet(existing: nil) { cat, subject, fact, pinned in
                Task {
                    _ = try? await ScreenMemoryStore.shared.upsertFactAsync(
                        category: cat,
                        subject: subject,
                        fact: fact,
                        sourceType: "manual",
                        sourceRefs: [],
                        confidence: 0.95,
                        pinned: pinned
                    )
                    await refreshFacts()
                    statusBanner = L10n.tr("已添加到个人知识库")
                }
            }
        }
        .sheet(item: $prefilledFactSeed) { seed in
            FactEditorSheet(
                existing: nil,
                initialCategory: seed.category,
                initialSubject: seed.subject,
                initialFact: seed.fact
            ) { cat, subject, fact, pinned in
                Task {
                    _ = try? await ScreenMemoryStore.shared.upsertFactAsync(
                        category: cat,
                        subject: subject,
                        fact: fact,
                        sourceType: "manual",
                        sourceRefs: [],
                        confidence: 0.95,
                        pinned: pinned
                    )
                    await refreshFacts()
                    statusBanner = L10n.tr("已存入个人知识库")
                }
            }
        }
        .sheet(isPresented: $showingEraseByAppSheet) {
            EraseByAppSheet { appName, removed in
                statusBanner = L10n.format("已清空 %@ 的 %@ 条记忆", appName, String(removed))
                runFastSearch()
            }
        }
        .sheet(isPresented: $showingModelDownloadConfirm) {
            LocalModelDownloadConfirmSheet {
                showingModelDownloadConfirm = false
                modelManager.markDownloadPromptHandled()
                statusBanner = L10n.tr("未下载本地模型时自动使用 FTS5 与实体规则直答")
            } onConfirm: {
                showingModelDownloadConfirm = false
                modelManager.startBackgroundDownloadMissingModels()
                statusBanner = L10n.tr("已开始后台下载本地 AI 模型，下载完成前自动使用规则直答")
            }
        }
        .sheet(item: $editingFact) { fact in
            FactEditorSheet(existing: fact) { cat, subject, text, pinned in
                Task {
                    try? await ScreenMemoryStore.shared.updateFactAsync(
                        id: fact.id,
                        category: cat,
                        subject: subject,
                        fact: text,
                        pinned: pinned
                    )
                    await refreshFacts()
                    statusBanner = L10n.tr("已更新知识条目")
                }
            }
        }
        .onAppear {
            runFastSearch()
            prioritizeRecentHotFramesOCR()
            if IntelligenceServices.knowledge {
                refreshNASOnlineStatus()
                Task {
                    async let _ = refreshFacts()
                    async let _ = refreshFileIndexState()
                }
            }
            if autoAskOnAppear {
                autoAskOnAppear = false
                runDeepSemanticSearch()
            }
        }
        .onDisappear { searchDebounceTask?.cancel(); answerTask?.cancel(); fileSearchTask?.cancel() }
        .onReceive(ScreenMemoryFileIndexer.shared.scanning.receive(on: RunLoop.main)) { active in
            fileScanActive = active
        }
        .onReceive(NotificationCenter.default.publisher(for: .screenMemoryStoreDidChange)
            .throttle(for: .milliseconds(750), scheduler: RunLoop.main, latest: true)) { _ in
            Task {
                if selectedTab == .knowledge { await refreshFacts() }
                if selectedTab == .files { await refreshFileIndexState() }
            }
        }
        .onChange(of: query) { _, _ in
            focusedFrameID = nil
            scheduleFastSearch()
        }
        .onChange(of: sourceFilter) { _, _ in
            runFastSearch()
        }
        .onChange(of: selectedTab) { _, tab in
            NSApp.keyWindow?.title = Self.windowTitle(for: tab)
            Task {
                if tab == .knowledge { await refreshFacts() }
                if tab == .files { await refreshFileIndexState() }
            }
        }
        .onChange(of: selectedFactCategory) { _, _ in
            Task { await refreshFacts() }
        }
        .onChange(of: factSearchQuery) { _, _ in
            Task { await refreshFacts() }
        }
        .onChange(of: fileSearchQuery) { _, _ in
            fileSearchTask?.cancel()
            indexedFilesPageLimit = 50
            fileSearchTask = Task {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
                await refreshIndexedFilesListOnly()
            }
        }
    }

    // MARK: - 顶部标题与分段导航

    private static func windowTitle(for tab: ScreenMemoryWindowTab) -> String {
        switch tab {
        case .qa: return L10n.tr("回想")
        case .knowledge: return L10n.tr("个人知识库")
        case .files: return L10n.tr("文件与范围")
        }
    }

    var headerBar: some View {
        let headerTitle = Self.windowTitle(for: selectedTab)
        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: selectedTab.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                Text(headerTitle)
                    .font(.system(size: 14.5, weight: .bold))
            }
            .fixedSize()
            .frame(minWidth: 112, alignment: .leading)

            Spacer(minLength: 8)

            HStack(spacing: 0) {
                ForEach(ScreenMemoryWindowTab.allCases.filter { $0 == .qa || IntelligenceServices.knowledge }) { tab in
                    let active = selectedTab == tab
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { selectedTab = tab }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L10n.tr(tab.title))
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(active ? SettingsPalette.accent : SettingsPalette.muted)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(active ? SettingsPalette.surface : Color.clear)
                                .shadow(color: active ? Color.black.opacity(0.06) : .clear, radius: 2, y: 1)
                        )
                        // 把边缘和分段间距分给按钮，避免透明区域落到窗口拖动层。
                        .padding(.leading, tab == .qa ? 3 : 1)
                        .padding(.trailing, tab == .files ? 3 : 1)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .background(
                SettingsPalette.hover.opacity(0.75),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(SettingsPalette.border, lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 8)

            if IntelligenceServices.memory {
                HStack(spacing: 8) {
                    Toggle(L10n.tr("记录"), isOn: Binding(
                        get: { scheduler.isEnabled },
                        set: { next in
                            scheduler.isEnabled = next
                            if next && modelManager.shouldPromptDownloadOnEnable {
                                showingModelDownloadConfirm = true
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()

                    Divider().frame(height: 12)

                    Menu {
                        Button {
                            if scheduler.isPaused { scheduler.resume() } else { scheduler.pause(minutes: 15) }
                        } label: {
                            Label(
                                scheduler.isPaused ? L10n.tr("恢复记录") : L10n.tr("暂停 15 分钟"),
                                systemImage: scheduler.isPaused ? "play.circle" : "pause.circle"
                            )
                        }
                        Button {
                            statusBanner = L10n.tr("正在抹除最近 15 分钟…")
                            Task {
                                let count = (try? await ScreenMemoryStore.shared.eraseRecentAsync(minutes: 15)) ?? 0
                                ScreenMemoryCaptureScheduler.refreshDirectoryBytes()
                                statusBanner = L10n.format("已抹除最近 15 分钟的 %@ 条记录", String(count))
                                runFastSearch()
                            }
                        } label: {
                            Label(L10n.tr("抹除最近 15 分钟"), systemImage: "clock.arrow.circlepath")
                        }
                        Divider()
                        Button {
                            showingEraseByAppSheet = true
                        } label: {
                            Label(L10n.tr("按应用遗忘"), systemImage: "app.badge.minus")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L10n.tr("隐私清理"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(SettingsPalette.hover.opacity(0.65), in: Capsule())
                .overlay(Capsule().strokeBorder(SettingsPalette.border, lineWidth: 1))
            }
        }
        .padding(.leading, 78)
        .padding(.trailing, 18)
        .frame(height: 48)
    }

}
