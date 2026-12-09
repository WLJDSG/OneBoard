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
private enum ScreenMemorySourceFilter: String, CaseIterable, Identifiable {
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
        case .all: return nil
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
    private var window: NSWindow?

    private override init() {
        super.init()
    }

    func show(
        initialQuery: String = "",
        focusFrameID: String? = nil,
        autoAsk: Bool = false,
        initialTab: ScreenMemoryWindowTab = .qa
    ) {
        close()
        let window = NSWindow(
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
        NotificationCenter.default.post(name: .oneBoardWillActivateAuxiliaryWindow, object: nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func close() {
        window?.delegate = nil
        window?.contentView = nil
        window?.close()
        window = nil
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow, closedWindow === window else { return }
        closedWindow.delegate = nil
        window = nil
        DispatchQueue.main.async {
            closedWindow.contentView = nil
        }
    }
}

private struct ScreenMemoryExplorerView: View {
    @ObservedObject private var scheduler = ScreenMemoryCaptureScheduler.shared
    @ObservedObject private var modelManager = LocalModelManager.shared
    @State private var selectedTab: ScreenMemoryWindowTab
    @State private var showingModelDownloadConfirm = false
    @State private var query: String
    @State private var sourceFilter: ScreenMemorySourceFilter = .all
    @State private var hits: [ScreenMemorySearchHit] = []
    @State private var qaTurns: [ScreenMemoryQATurn] = []
    @State private var lastMatchedEntities: [ScreenMemoryEntity] = []
    @State private var expandedTerms: [String] = []
    @State private var isDeepSearching = false
    /// 深搜阶段指示：0 空闲，1 语义检索，2 整理证据，3 生成答案。
    @State private var deepStage = 0
    @State private var showEvidence = false
    @State private var statusBanner: String?
    @State private var focusedFrameID: String?
    @State private var previewHit: ScreenMemorySearchHit?
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var deepHintQuery: String?
    @State private var followUpText: String = ""
    @State private var expandedHistoryTurnIDs: Set<String> = []
    @State private var autoAskOnAppear: Bool

    // 知识库标签状态
    @State private var facts: [ScreenMemoryFactRecord] = []
    @State private var selectedFactID: String? = nil
    @State private var selectedFactCategory: ScreenMemoryFactCategory? = nil
    @State private var factSearchQuery: String = ""
    @State private var isDistillingFacts = false
    @State private var editingFact: ScreenMemoryFactRecord? = nil
    @State private var showingAddFactSheet = false
    @State private var prefilledFactSeed: FactDraftSeed? = nil
    @State private var showingEraseByAppSheet = false

    // 文件与范围标签状态
    @State private var fileSummary = ScreenMemoryFileIndexSummary()
    @State private var indexedFiles: [ScreenMemoryIndexedFileItem] = []
    @State private var fileSearchQuery: String = ""
    @State private var indexedFilesPageLimit: Int = 50
    @State private var indexedFilesHasMore: Bool = false
    @State private var fileSearchTask: Task<Void, Never>?
    @State private var isLoadingIndexedFiles = false
    @State private var hasLoadedIndexedFiles = false
    @State private var isScanningFiles = false
    @State private var showingCustomDirPicker = false
    @State private var showingNetworkDirPicker = false
    @AppStorage(ScreenMemoryFileIndexer.enabledDefaultsKey) private var fileIndexEnabled = true
    @AppStorage(ScreenMemoryFileIndexer.includeCodeFilesDefaultsKey) private var fileIndexIncludeCode = false
    @AppStorage(ScreenMemoryFileIndexer.scopeModeDefaultsKey) private var fileIndexScopeRaw = ScreenMemoryFileIndexScopeMode.fullHome.rawValue
    @State private var customDirectories: [URL] = ScreenMemoryFileIndexer.customDirectories
    @State private var networkDirectories: [URL] = ScreenMemoryFileIndexer.networkDirectories
    @State private var mountedNASVolumes: [URL] = ScreenMemoryFileIndexer.mountedNetworkVolumes()
    @State private var nasOnlineByPath: [String: Bool] = [:]
    @State private var showNetworkPathInput = false
    @State private var networkPathInput = ""
    @State private var networkPathChecking = false
    @State private var networkPathMessage: String?
    @State private var hasProtectedFoldersAccess: Bool = ScreenMemoryFileIndexer.hasProtectedFoldersAccess()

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
            refreshNASOnlineStatus()
            Task {
                async let _ = refreshFacts()
                async let _ = refreshFileIndexState()
            }
            if autoAskOnAppear {
                autoAskOnAppear = false
                runDeepSemanticSearch()
            }
        }
        .onDisappear { searchDebounceTask?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: .screenMemoryStoreDidChange)) { _ in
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
        .sheet(isPresented: $showingCustomDirPicker) {
            DirectoryBrowserSheet(
                title: L10n.tr("选择本机扫描目录"),
                initiallySelectedPaths: Set(customDirectories.map { $0.standardizedFileURL.path })
            ) { urls in
                var dirs = ScreenMemoryFileIndexer.customDirectories
                for url in urls where !dirs.contains(url) {
                    dirs.append(url)
                }
                ScreenMemoryFileIndexer.customDirectories = dirs
                customDirectories = dirs
                Task.detached(priority: .utility) {
                    _ = try? ScreenMemoryFileIndexer.shared.scanIncremental(dirs: urls, limit: 64)
                }
            }
        }
        .sheet(isPresented: $showingNetworkDirPicker) {
            DirectoryBrowserSheet(
                title: L10n.tr("选择 NAS / 网络目录"),
                initialDirectory: URL(fileURLWithPath: "/Volumes", isDirectory: true),
                initiallySelectedPaths: Set(networkDirectories.map { $0.standardizedFileURL.path }),
                showLocalQuickLocations: false
            ) { urls in
                var dirs = ScreenMemoryFileIndexer.networkDirectories
                for url in urls where !dirs.contains(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path }) {
                    dirs.append(url)
                }
                ScreenMemoryFileIndexer.networkDirectories = dirs
                networkDirectories = ScreenMemoryFileIndexer.networkDirectories
                mountedNASVolumes = ScreenMemoryFileIndexer.mountedNetworkVolumes()
                refreshNASOnlineStatus()
                statusBanner = L10n.tr("已添加网络存储目录，正在后台扫描 NAS 文档…")
                Task.detached(priority: .utility) {
                    _ = try? ScreenMemoryFileIndexer.shared.scanIncremental(dirs: urls, limit: 64)
                }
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

    private var headerBar: some View {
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

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                ForEach(ScreenMemoryWindowTab.allCases) { tab in
                    let active = selectedTab == tab
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { selectedTab = tab }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L10n.tr(tab.title))
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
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
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                SettingsPalette.hover.opacity(0.75),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(SettingsPalette.border, lineWidth: 1)
            )
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 8)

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
        .padding(.leading, 78)
        .padding(.trailing, 18)
        .frame(height: 48)
    }

    // MARK: - Tab 1: 问答与时间轴

    private var qaAndTimelineView: some View {
        let parsed = ScreenMemoryQueryParser.parse(query)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(SettingsPalette.accent)
                    TextField(L10n.tr("问一句或搜关键词…"), text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium))
                        .onSubmit { runDeepSemanticSearch() }
                    Button(isDeepSearching ? L10n.tr("思考中…") : L10n.tr("问一句")) {
                        runDeepSemanticSearch()
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .controlSize(.small)
                    .disabled(isDeepSearching || trimmedQuery.isEmpty)
                }

                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ScreenMemorySourceFilter.allCases) { filter in
                                let selected = sourceFilter == filter
                                Button {
                                    sourceFilter = filter
                                } label: {
                                    Text(L10n.tr(filter.title))
                                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? SettingsPalette.onAccent : SettingsPalette.muted)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 3)
                                        .background(
                                            Capsule().fill(selected ? SettingsPalette.accent : SettingsPalette.hover)
                                        )
                                }
                                .buttonStyle(.plain)
                            }

                            if trimmedQuery.isEmpty {
                                Rectangle()
                                    .fill(SettingsPalette.border)
                                    .frame(width: 1, height: 12)
                                    .padding(.horizontal, 2)
                                ForEach(["最近推进的项目", "刚才和谁聊过", "刚复制过什么"], id: \.self) { suggestion in
                                    Button {
                                        query = suggestion
                                        runDeepSemanticSearch()
                                    } label: {
                                        Text(L10n.tr(suggestion))
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2.5)
                                            .overlay(
                                                Capsule().strokeBorder(SettingsPalette.border, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if let t = parsed.timeLabel {
                                badgePill(L10n.format("时间：%@", t), color: SettingsPalette.accent)
                            }
                            if let c = parsed.colorFilter {
                                badgePill(L10n.format("色调：%@", c), color: .red)
                            }
                            if !expandedTerms.isEmpty {
                                ForEach(expandedTerms.prefix(4), id: \.self) { term in
                                    Button {
                                        query = term
                                        runDeepSemanticSearch()
                                    } label: {
                                        Text(term)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.secondary.opacity(0.08), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            if deepStage == 0, !isDeepSearching,
                               !trimmedQuery.isEmpty,
                               hits.count <= 2, deepHintQuery != query {
                                Button {
                                    deepHintQuery = query
                                    runDeepSemanticSearch()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "sparkles")
                                        Text(L10n.tr("语义深搜"))
                                    }
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    ScreenMemoryIndexStatusView(
                        hitCount: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : hits.count,
                        compact: true
                    )
                    .fixedSize()
                }

                if deepStage > 0 {
                    HStack(spacing: 14) {
                        deepStageLabel(1, title: L10n.tr("检索记忆与知识库"))
                        deepStageLabel(2, title: L10n.tr("整理证据文字"))
                        deepStageLabel(3, title: L10n.tr("生成答案"))
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .featureCardStyle()

            if deepStage == 3 || !qaTurns.isEmpty {
                answerCard
                    .layoutPriority(1)
            }

            if hits.isEmpty {
                FeatureEmptyState(
                    title: "暂无匹配的记忆",
                    subtitle: "开启记录后，看过的画面、电脑里的文件与剪贴板会自动低功耗索引成记忆",
                    icon: "clock.arrow.trianglehead.counterclockwise.rotate.90"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .featureCardStyle()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 14)], spacing: 14) {
                            ForEach(hits) { hit in
                                MemoryCardView(
                                    hit: hit,
                                    isFocused: hit.id == focusedFrameID,
                                    onPreview: { previewHit = hit },
                                    onCopyText: { text in
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(text, forType: .string)
                                        statusBanner = L10n.tr("已复制文字")
                                    },
                                    onOpenPrimary: { openHitPrimary(hit) },
                                    onForget: {
                                        Task {
                                            try? await ScreenMemoryStore.shared.deleteFrameAsync(id: hit.frame.id)
                                            statusBanner = L10n.tr("已遗忘该条记忆")
                                            runFastSearch()
                                        }
                                    }
                                )
                                .id(hit.id)
                            }
                        }
                    }
                    .onChange(of: hits.map(\.id)) { _, ids in
                        guard let focusedFrameID, ids.contains(focusedFrameID) else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(focusedFrameID, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: 个人知识库（关于我）

    private var knowledgeBaseView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("长期个人记忆与事实"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(L10n.tr("自动沉淀项目、偏好、文档结论与有效联系人"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    guard !isDistillingFacts else { return }
                    isDistillingFacts = true
                    statusBanner = L10n.tr("正在从近期会话与本机文件中提炼知识…")
                    Task {
                        try? ScreenMemoryStore.shared.pruneNonPersonContacts()
                        _ = try? ScreenMemoryStore.shared.prunePollutedFacts()
                        _ = try? ScreenMemoryStore.shared.pruneOrphanVectors()
                        let added = await IdleIntelligenceScheduler.shared.distillKnowledgeNow()
                        await refreshFacts()
                        isDistillingFacts = false
                        statusBanner = added > 0
                            ? L10n.format("已更新 %@ 条个人知识", String(added))
                            : L10n.tr("已完成整理，暂无新增知识")
                    }
                } label: {
                    Text(isDistillingFacts ? L10n.tr("提炼中…") : L10n.tr("立即整理提炼"))
                }
                .buttonStyle(SettingsActionStyle())
                .disabled(isDistillingFacts)

                Button(L10n.tr("+ 手动添加记忆")) {
                    showingAddFactSheet = true
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    TextField(L10n.tr("搜索已沉淀的关于我的知识、项目、偏好或联系人…"), text: $factSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                }

                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            categoryChip(nil, title: L10n.tr("全部"))
                            ForEach(ScreenMemoryFactCategory.allCases) { cat in
                                categoryChip(cat, title: L10n.tr(cat.displayName))
                            }
                        }
                    }
                    Text(L10n.format("共 %@ 条", String(facts.count)))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .padding(14)
            .featureCardStyle()

            if facts.isEmpty {
                FeatureEmptyState(
                    title: "还没有沉淀的个人知识",
                    subtitle: "电脑空闲时会自动从你的工作会话和本机文档里提炼项目、偏好与联系人，也可以点右上角手动添加或立即提炼",
                    icon: "brain.head.profile"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .featureCardStyle()
            } else {
                let activeFact = facts.first(where: { $0.id == selectedFactID }) ?? facts.first
                HStack(alignment: .top, spacing: 12) {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(facts) { fact in
                                factListRow(fact, isSelected: fact.id == activeFact?.id)
                            }
                        }
                        .padding(8)
                    }
                    .frame(minWidth: 270, idealWidth: 330, maxWidth: 360, maxHeight: .infinity)
                    .featureCardStyle()

                    if let activeFact {
                        factDetailPanel(activeFact)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .featureCardStyle()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func factCategoryColor(_ category: ScreenMemoryFactCategory) -> Color {
        switch category {
        case .project: return .blue
        case .person: return .teal
        case .preference: return .indigo
        case .skillTool: return .orange
        case .docKnowledge: return .purple
        case .decision: return .green
        case .learningNote: return .cyan
        case .scheduleTodo: return .mint
        case .lifeFinance: return .pink
        case .accountEnv: return .brown
        }
    }

    private func categoryChip(_ category: ScreenMemoryFactCategory?, title: String) -> some View {
        let selected = selectedFactCategory == category
        let tint = category.map(factCategoryColor) ?? SettingsPalette.accent
        return Button {
            selectedFactCategory = category
        } label: {
            HStack(spacing: 4) {
                if let category {
                    Circle()
                        .fill(selected ? Color.white : factCategoryColor(category))
                        .frame(width: 5.5, height: 5.5)
                }
                Text(title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? .white : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(selected ? tint : Color.secondary.opacity(0.09)))
        }
        .buttonStyle(.plain)
    }

    private func factListRow(_ fact: ScreenMemoryFactRecord, isSelected: Bool) -> some View {
        let cat = fact.categoryEnum
        let color = factCategoryColor(cat)
        let dateStr = Date(timeIntervalSince1970: fact.lastConfirmedAt).formatted(date: .abbreviated, time: .shortened)
        return Button {
            selectedFactID = fact.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(color)
                        .frame(width: 6.5, height: 6.5)
                    Text(fact.subject)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if fact.pinned != 0 {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.orange)
                    }
                }

                Text(fact.fact.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(L10n.tr(cat.displayName))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(color)
                    if fact.evidenceCount > 1 {
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(.quaternary)
                        Text(L10n.format("印证 %@ 次", String(fact.evidenceCount)))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(dateStr)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? SettingsPalette.accent.opacity(0.11) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.32) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func factDetailPanel(_ fact: ScreenMemoryFactRecord) -> some View {
        let cat = fact.categoryEnum
        let color = factCategoryColor(cat)
        let dateStr = Date(timeIntervalSince1970: fact.lastConfirmedAt).formatted(date: .abbreviated, time: .shortened)
        let sourceRefs = fact.decodedSourceRefs
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: cat.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                    Text(L10n.tr(cat.displayName))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(color)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(color.opacity(0.12), in: Capsule())

                if fact.evidenceCount > 1 {
                    Text(L10n.format("印证 %@ 次", String(fact.evidenceCount)))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.08), in: Capsule())
                }

                Spacer(minLength: 8)

                Button {
                    Task {
                        try? await ScreenMemoryStore.shared.togglePinFactAsync(id: fact.id)
                        await refreshFacts()
                    }
                } label: {
                    Label(
                        fact.pinned != 0 ? L10n.tr("已置顶") : L10n.tr("置顶"),
                        systemImage: fact.pinned != 0 ? "pin.fill" : "pin"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(fact.pinned != 0 ? .orange : .secondary)
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)

                Button {
                    editingFact = fact
                } label: {
                    Label(L10n.tr("编辑"), systemImage: "pencil")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)

                Button {
                    let targetID = fact.id
                    Task {
                        try? await ScreenMemoryStore.shared.deleteFactAsync(id: targetID)
                        await refreshFacts()
                        statusBanner = L10n.tr("已遗忘该条个人知识")
                    }
                } label: {
                    Label(L10n.tr("遗忘"), systemImage: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)
            }

            Text(fact.subject)
                .font(.system(size: 17, weight: .semibold))
                .textSelection(.enabled)

            Divider().opacity(0.4)

            ScrollView {
                Text(fact.fact)
                    .font(.system(size: 13.5))
                    .lineSpacing(5.5)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !sourceRefs.isEmpty {
                Divider().opacity(0.4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("知识来源"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(sourceRefs.prefix(4), id: \.self) { ref in
                                let isPath = ref.hasPrefix("/")
                                let fileName = isPath ? URL(fileURLWithPath: ref).lastPathComponent : ref
                                HStack(spacing: 6) {
                                    Button {
                                        if isPath {
                                            let url = URL(fileURLWithPath: ref)
                                            if FileManager.default.fileExists(atPath: ref) {
                                                NSWorkspace.shared.open(url)
                                            }
                                        } else {
                                            query = fact.subject
                                            selectedTab = .qa
                                            runFastSearch()
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: isPath ? "doc.text" : "sparkles")
                                                .font(.system(size: 10.5))
                                            Text(isPath ? fileName : L10n.tr("在回想中查看相关记录"))
                                                .font(.system(size: 11, weight: .medium))
                                                .lineLimit(1)
                                            Image(systemName: "arrow.up.right")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                        .foregroundStyle(.primary)
                                    }
                                    .buttonStyle(.plain)

                                    if isPath && FileManager.default.fileExists(atPath: ref) {
                                        Button {
                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: ref)])
                                        } label: {
                                            Image(systemName: "folder")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help(L10n.tr("在 Finder 中显示"))
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                        }
                    }
                }
            }

            HStack {
                Text(L10n.format("最近更新于 %@", dateStr))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
        }
        .padding(18)
    }

    // MARK: - Tab 3: 文件与范围

    private var fileIndexView: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Toggle(L10n.tr("开启全盘文件知识索引"), isOn: $fileIndexEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)

                    Toggle(L10n.tr("包含代码与配置"), isOn: $fileIndexIncludeCode)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .onChange(of: fileIndexIncludeCode) { _, newValue in
                            if !newValue {
                                Task.detached(priority: .utility) {
                                    _ = try? ScreenMemoryStore.shared.pruneExcludedFileFrames(
                                        includeCodeFiles: false,
                                        documentExtensions: ScreenMemoryFileIndexer.documentExtensions
                                    )
                                    await MainActor.run {
                                        Task { await refreshFileIndexState() }
                                    }
                                }
                            }
                        }

                    Picker("", selection: $fileIndexScopeRaw) {
                        ForEach(ScreenMemoryFileIndexScopeMode.allCases) { mode in
                            Text(L10n.tr(mode.displayName)).tag(mode.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    .onChange(of: fileIndexScopeRaw) { _, _ in
                        ScreenMemoryFileIndexer.shared.restartHotspotWatcher()
                    }

                    Spacer()

                    Button {
                        guard !isScanningFiles else { return }
                        isScanningFiles = true
                        statusBanner = L10n.tr("正在增量扫描本机文档…")
                        Task {
                            let added = await ScreenMemoryFileIndexer.shared.scanNowAsync(limit: 2000, fullList: true)
                            await refreshFileIndexState()
                            isScanningFiles = false
                            statusBanner = L10n.format("扫描完成，新增或更新 %@ 份文件", String(added))
                        }
                    } label: {
                        Text(isScanningFiles ? L10n.tr("扫描中…") : L10n.tr("立即增量扫描"))
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(isScanningFiles || !fileIndexEnabled)
                }

                if !hasProtectedFoldersAccess {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text(L10n.tr("未授权访问桌面/文稿/下载，授予「完全磁盘访问权限」后可索引全部文档"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        Button(L10n.tr("去授权")) {
                            PermissionManager.shared.openSystemCapability(.fullDiskAccess)
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }

                if fileIndexScopeRaw == ScreenMemoryFileIndexScopeMode.custom.rawValue {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button(L10n.tr("+ 添加扫描目录")) {
                                showingCustomDirPicker = true
                            }
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)

                            ForEach(customDirectories, id: \.path) { dir in
                                HStack(spacing: 4) {
                                    Text(dir.lastPathComponent).font(.system(size: 10.5))
                                    Button {
                                        customDirectories.removeAll { $0 == dir }
                                        ScreenMemoryFileIndexer.customDirectories = customDirectories
                                    } label: {
                                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                }

                Divider().opacity(0.4)

                HStack(spacing: 8) {
                    Text(L10n.tr("NAS 目录"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(networkDirectories, id: \.path) { dir in
                                let online = nasOnlineByPath[dir.standardizedFileURL.path] ?? false
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(online ? Color.green : Color.orange)
                                        .frame(width: 6, height: 6)
                                    Text(dir.lastPathComponent)
                                        .font(.system(size: 11, weight: .medium))
                                    if !online {
                                        Text(L10n.tr("离线"))
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.orange)
                                    }
                                    Button {
                                        networkDirectories.removeAll { $0.standardizedFileURL.path == dir.standardizedFileURL.path }
                                        ScreenMemoryFileIndexer.networkDirectories = networkDirectories
                                        refreshNASOnlineStatus()
                                    } label: {
                                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.1), in: Capsule())
                                .help(dir.path)
                            }

                            let quickVolumes = mountedNASVolumes.filter { vol in
                                !networkDirectories.contains(where: { $0.standardizedFileURL.path == vol.standardizedFileURL.path })
                            }
                            ForEach(quickVolumes, id: \.path) { vol in
                                Button {
                                    var dirs = ScreenMemoryFileIndexer.networkDirectories
                                    dirs.append(vol)
                                    ScreenMemoryFileIndexer.networkDirectories = dirs
                                    networkDirectories = ScreenMemoryFileIndexer.networkDirectories
                                    refreshNASOnlineStatus()
                                    statusBanner = L10n.format("已添加挂载卷 %@，正在后台扫描 NAS 文档…", vol.lastPathComponent)
                                    Task.detached(priority: .utility) {
                                        _ = try? ScreenMemoryFileIndexer.shared.scanIncremental(dirs: [vol], limit: 64)
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "externaldrive.connected.to.line.below")
                                            .font(.system(size: 9.5))
                                        Text(L10n.format("+ %@", vol.lastPathComponent))
                                            .font(.system(size: 11, weight: .medium))
                                    }
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(SettingsPalette.accent.opacity(0.1), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Button(L10n.tr("+ 添加目录")) {
                        showingNetworkDirPicker = true
                    }
                    .buttonStyle(SettingsActionStyle())
                    .controlSize(.small)
                }

                HStack(spacing: 10) {
                    badgePill(L10n.format("已索引 %@ 份文件", String(fileSummary.totalFiles)), color: SettingsPalette.accent)
                    badgePill(L10n.format("共 %@ 个文本片段", String(fileSummary.totalChunks)), color: .green)
                    Spacer()
                    if let lastScan = ScreenMemoryFileIndexer.lastScanAt {
                        Text(L10n.format("上次扫描 %@", lastScan.formatted(date: .abbreviated, time: .shortened)))
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                    TextField(L10n.tr("按文件名、路径或正文筛选已索引文档…"), text: $fileSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(14)
            .featureCardStyle()

            if indexedFiles.isEmpty && (isLoadingIndexedFiles || !hasLoadedIndexedFiles) {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(L10n.tr("正在加载已索引文件…"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .featureCardStyle()
            } else if indexedFiles.isEmpty {
                FeatureEmptyState(
                    title: "暂无已索引文件",
                    subtitle: "默认覆盖整个用户主目录的文档（自动排除系统、代码依赖与敏感目录），点击「立即增量扫描」可马上建立索引",
                    icon: "doc.text.magnifyingglass"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .featureCardStyle()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(indexedFiles) { item in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "doc.text.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(item.fileName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                        if item.chunkCount > 1 {
                                            Text(L10n.format("%@ 片段", String(item.chunkCount)))
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 6).padding(.vertical, 1)
                                                .background(Color.secondary.opacity(0.1), in: Capsule())
                                        }
                                        Spacer()
                                        Text(Date(timeIntervalSince1970: item.modifiedAt).formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 10.5)).foregroundStyle(.tertiary)
                                    }
                                    Text(item.path)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if !item.snippet.isEmpty {
                                        Text(item.snippet)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                HStack(spacing: 6) {
                                    Button(L10n.tr("打开")) {
                                        NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
                                    }
                                    .buttonStyle(SettingsActionStyle(prominent: true))
                                    .controlSize(.small)
                                    Button(L10n.tr("Finder")) {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                                    }
                                    .buttonStyle(SettingsActionStyle())
                                    .controlSize(.small)
                                    Button(L10n.tr("移除")) {
                                        Task {
                                            try? await ScreenMemoryStore.shared.deleteFileIndexAsync(path: item.path)
                                            await refreshFileIndexState()
                                            statusBanner = L10n.tr("已从索引移除该文件")
                                        }
                                    }
                                    .buttonStyle(SettingsActionStyle())
                                    .controlSize(.small)
                                }
                            }
                            .padding(11)
                            .featureCardStyle()
                        }
                        if indexedFilesHasMore {
                            Button {
                                indexedFilesPageLimit += 50
                                Task { await refreshIndexedFilesListOnly() }
                            } label: {
                                Text(L10n.tr("加载更多"))
                                    .font(.system(size: 12, weight: .medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(SettingsActionStyle())
                            .onAppear {
                                indexedFilesPageLimit += 50
                                Task { await refreshIndexedFilesListOnly() }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 答案卡（支持多轮追问对话流）

    @ViewBuilder
    private var answerCard: some View {
        let latestTurn = qaTurns.last
        let earlierTurns = qaTurns.count > 1 ? Array(qaTurns.dropLast()) : []
        let parsedLatest = latestTurn.map { ScreenMemoryQAComposer.validateAnswer($0.answer) }

        VStack(alignment: .leading, spacing: 12) {
            // 顶部紧凑栏：标题 + 右侧轻量操作图标
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(SettingsPalette.accent)
                Text(qaTurns.count > 1 ? L10n.format("多轮问答 · 第 %@ 轮", String(qaTurns.count)) : L10n.tr("答案"))
                    .font(.system(size: 13, weight: .semibold))
                if deepStage == 3 && isDeepSearching {
                    ProgressView().controlSize(.mini)
                    Text(L10n.tr("生成中…")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let latestTurn, latestTurn.matchedFactCount > 0 {
                    Text(L10n.format("参考 %@ 条知识", String(latestTurn.matchedFactCount)))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.08), in: Capsule())
                }
                Spacer()
                if let latestTurn, let parsed = parsedLatest, !parsed.notFound {
                    HStack(spacing: 4) {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(latestTurn.answer, forType: .string)
                            statusBanner = L10n.tr("已复制答案")
                        } label: {
                            Label(L10n.tr("复制"), systemImage: "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)

                        Button {
                            let subject = String(latestTurn.question.prefix(24))
                            prefilledFactSeed = FactDraftSeed(
                                category: .decision,
                                subject: subject,
                                fact: parsed.conclusion
                            )
                        } label: {
                            Label(L10n.tr("存知识"), systemImage: "bookmark")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)

                        if !hits.isEmpty {
                            Button {
                                withAnimation(.easeOut(duration: 0.18)) { showEvidence.toggle() }
                            } label: {
                                Label(showEvidence ? L10n.tr("收起证据") : L10n.format("证据 (%@)", String(min(hits.count, 6))), systemImage: "photo.on.rectangle")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)
                        }
                    }
                }
                if !qaTurns.isEmpty {
                    Button {
                        qaTurns = []
                        lastMatchedEntities = []
                        followUpText = ""
                        expandedHistoryTurnIDs = []
                        showEvidence = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.secondary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("关闭答案"))
                }
            }

            if !earlierTurns.isEmpty {
                let offsetBase = max(1, qaTurns.count - min(2, earlierTurns.count))
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(earlierTurns.suffix(2).enumerated()), id: \.element.id) { idx, prev in
                        let turnNumber = offsetBase + idx
                        let isExpanded = expandedHistoryTurnIDs.contains(prev.id)
                        let prevConclusion = ScreenMemoryQAComposer.validateAnswer(prev.answer).conclusion
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    if isExpanded {
                                        expandedHistoryTurnIDs.remove(prev.id)
                                    } else {
                                        expandedHistoryTurnIDs.insert(prev.id)
                                    }
                                }
                            } label: {
                                HStack(alignment: .center, spacing: 6) {
                                    Text(L10n.format("第 %@ 轮", String(turnNumber)))
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                    Text(prev.question)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Text("→")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.tertiary)
                                    Text(prevConclusion.replacingOccurrences(of: "\n", with: " "))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(isExpanded ? L10n.tr("收起") : L10n.tr("展开"))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(SettingsPalette.accent)
                                        .fixedSize()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isExpanded {
                                Divider().opacity(0.35)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(L10n.format("问：%@", prev.question))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .textSelection(.enabled)
                                    StructuredAnswerBodyView(markdown: prevConclusion)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.top, 2)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            if let parsed = parsedLatest {
                if parsed.notFound {
                    HStack(spacing: 8) {
                        Text(L10n.tr("未在记忆中找到相关记录。"))
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.tr("看看最近记忆")) {
                            query = ""
                            runFastSearch()
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                } else {
                    // 舒展的可滚动正文区（内容未超 340pt 时完整展开不压扁，超出后支持滚动）
                    ViewThatFits(in: .vertical) {
                        StructuredAnswerBodyView(markdown: parsed.conclusion)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 2)

                        ScrollView {
                            StructuredAnswerBodyView(markdown: parsed.conclusion)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 2)
                        }
                        .frame(maxHeight: 340)
                    }

                    if !parsed.sources.isEmpty {
                        HStack(alignment: .center, spacing: 8) {
                            Text(L10n.tr("来源"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .fixedSize()

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(parsed.sources, id: \.self) { source in
                                        HStack(spacing: 5) {
                                            Image(systemName: sourceSymbolName(for: source))
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(.secondary.opacity(0.85))
                                            Text(source)
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                        .frame(maxWidth: 240, alignment: .leading)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(Color.secondary.opacity(0.14), lineWidth: 0.75)
                                        )
                                        .help(source)
                                    }
                                }
                            }
                        }
                    }

                    if showEvidence, !hits.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(hits.prefix(6))) { hit in
                                    EvidenceThumbView(hit: hit) { previewHit = hit }
                                }
                            }
                        }
                    }

                    Divider().opacity(0.35)

                    // 极简底部追问栏
                    HStack(spacing: 8) {
                        TextField(L10n.tr("继续追问…"), text: $followUpText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .onSubmit { runFollowUp() }
                        Button {
                            runFollowUp()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(followUpText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isDeepSearching ? Color.secondary.opacity(0.35) : SettingsPalette.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(followUpText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isDeepSearching)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(16)
        .featureCardStyle()
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous)
                .strokeBorder(SettingsPalette.accent.opacity(0.18), lineWidth: 1)
        )
    }

    private func sourceSymbolName(for source: String) -> String {
        let lower = source.lowercased()
        if source.contains("知识库") {
            return "bookmark"
        }
        if source.contains("剪贴板") {
            return "doc.on.clipboard"
        }
        let fileExtensions = [
            ".md", ".pdf", ".pptx", ".ppt", ".docx", ".doc", ".txt", ".xlsx", ".xls",
            ".csv", ".sql", ".json", ".yaml", ".yml", ".swift", ".py", ".ts", ".js",
            ".html", ".xml", ".log"
        ]
        if source.contains("片段") || source.contains("文件") || fileExtensions.contains(where: { lower.contains($0) }) {
            return "doc.text"
        }
        return "macwindow"
    }

    private struct StructuredAnswerBodyView: View {
        let markdown: String

        private enum Block: Identifiable {
            case paragraph(id: Int, text: String)
            case bullet(id: Int, marker: String, text: String)

            var id: Int {
                switch self {
                case .paragraph(let id, _), .bullet(let id, _, _): return id
                }
            }
        }

        private var splitSections: (primary: String, generalLines: [String]) {
            let lines = markdown
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if let idx = lines.firstIndex(where: { $0.contains("通用知识参考") }) {
                let primary = lines[..<idx].filter { !$0.isEmpty }.joined(separator: "\n")
                let rest = lines[(idx + 1)...].filter { !$0.isEmpty }
                return (primary, rest)
            }
            return (markdown, [])
        }

        private func parseBlocks(from text: String) -> [Block] {
            let lines = text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            var result: [Block] = []
            for (index, line) in lines.enumerated() {
                if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                    let content = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    result.append(.bullet(id: index, marker: "•", text: content))
                } else if let dotRange = line.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                    let marker = String(line[..<dotRange.upperBound]).trimmingCharacters(in: .whitespaces)
                    let content = String(line[dotRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    result.append(.bullet(id: index, marker: marker, text: content))
                } else {
                    result.append(.paragraph(id: index, text: line))
                }
            }
            return result
        }

        private func inlineText(_ raw: String) -> Text {
            if let attr = try? AttributedString(
                markdown: raw,
                options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) {
                return Text(attr)
            }
            return Text(raw)
        }

        @ViewBuilder
        private func renderBlocks(_ blocks: [Block], fontSize: CGFloat = 13.5, color: Color = .primary) -> some View {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(blocks) { block in
                    switch block {
                    case .paragraph(_, let text):
                        inlineText(text)
                            .font(.system(size: fontSize))
                            .lineSpacing(fontSize < 13 ? 4.5 : 5)
                            .foregroundStyle(color)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case .bullet(_, let marker, let text):
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(marker)
                                .font(.system(size: max(11.5, fontSize - 1), weight: .semibold))
                                .foregroundStyle(SettingsPalette.accent)
                                .frame(minWidth: 12, alignment: .leading)
                            inlineText(text)
                                .font(.system(size: fontSize))
                                .lineSpacing(4.5)
                                .foregroundStyle(color)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.leading, 4)
                    }
                }
            }
        }

        var body: some View {
            let sections = splitSections
            let primaryBlocks = parseBlocks(from: sections.primary)
            let generalBlocks = parseBlocks(from: sections.generalLines.joined(separator: "\n"))

            VStack(alignment: .leading, spacing: 10) {
                if !primaryBlocks.isEmpty {
                    renderBlocks(primaryBlocks)
                }

                if !generalBlocks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(L10n.tr("通用知识参考（非本机记录）"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }

                        renderBlocks(generalBlocks, fontSize: 12.5, color: .secondary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 0.75)
                    )
                }
            }
        }
    }

    // MARK: - 预览弹窗

    private func memoryPreviewSheet(_ hit: ScreenMemorySearchHit) -> some View {
        let hasImage = !hit.frame.imageRelPath.isEmpty
        let imgURL = ScreenMemoryStore.framesDirectory.appendingPathComponent(hit.frame.imageRelPath)
        let dateStr = Date(timeIntervalSince1970: hit.frame.capturedAt).formatted(date: .abbreviated, time: .shortened)
        let ocrText = hit.frame.ocrText ?? hit.sessionSummary ?? L10n.tr("等待后台文字识别…")
        let isLocalFile = hit.frame.urlOrPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
        let isWebURL = hit.frame.urlOrPath.map { $0.hasPrefix("http://") || $0.hasPrefix("https://") } ?? false

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(hit.frame.sourceType == 1 ? L10n.tr("文档内容预览") : (hit.frame.sourceType == 2 ? L10n.tr("剪贴板记忆预览") : L10n.tr("画面预览")))
                        .font(.system(size: 15, weight: .semibold))
                    Text("\(dateStr) · \(hit.frame.appName) · \(hit.frame.windowTitle)")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    previewHit = nil
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.secondary.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if hasImage {
                MemoryPreviewImage(url: imgURL, isEncrypted: hit.frame.isEncrypted != 0)
                    .frame(maxWidth: .infinity, maxHeight: 440)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: hit.frame.sourceType == 2 ? "doc.on.clipboard" : "doc.text")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(SettingsPalette.accent)
                    if let urlOrPath = hit.frame.urlOrPath, !urlOrPath.isEmpty {
                        Text(urlOrPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }

            Text(L10n.tr("记忆原文")).font(.system(size: 12, weight: .semibold))
            ScrollView {
                Text(ocrText)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: hasImage ? 110 : 280)

            HStack(spacing: 8) {
                Button(L10n.tr("遗忘此条")) {
                    let targetID = hit.frame.id
                    previewHit = nil
                    Task {
                        try? await ScreenMemoryStore.shared.deleteFrameAsync(id: targetID)
                        statusBanner = L10n.tr("已遗忘该条记忆")
                        runFastSearch()
                    }
                }
                .buttonStyle(SettingsActionStyle())
                Spacer()
                Button(L10n.tr("复制文字")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ocrText, forType: .string)
                    statusBanner = L10n.tr("已复制文字")
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                if isLocalFile, let path = hit.frame.urlOrPath {
                    Button(L10n.tr("打开原文件")) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    }
                    .buttonStyle(SettingsActionStyle())
                } else if isWebURL, let raw = hit.frame.urlOrPath, let url = URL(string: raw) {
                    Button(L10n.tr("打开网页")) {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(SettingsActionStyle())
                }
                if hasImage || isLocalFile {
                    Button(L10n.tr("在 Finder 中显示")) {
                        let revealURL = isLocalFile
                            ? URL(fileURLWithPath: hit.frame.urlOrPath ?? "")
                            : imgURL
                        NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                    }
                    .buttonStyle(SettingsActionStyle())
                }
                Button(L10n.tr("关闭")) { previewHit = nil }
                .buttonStyle(SettingsActionStyle())
            }
        }
        .padding(18)
        .frame(width: 860, height: 720)
    }

    // MARK: - 辅助方法与检索管线

    private func badgePill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }

    @ViewBuilder
    private func deepStageLabel(_ stage: Int, title: String) -> some View {
        HStack(spacing: 4) {
            if deepStage > stage {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.green)
            } else if deepStage == stage {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "circle")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(deepStage >= stage ? .primary : .secondary)
        }
    }

    private func openHitPrimary(_ hit: ScreenMemorySearchHit) {
        if hit.frame.sourceType == 1, let path = hit.frame.urlOrPath, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            return
        }
        if let raw = hit.frame.urlOrPath, (raw.hasPrefix("http://") || raw.hasPrefix("https://")), let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
            return
        }
        if hit.frame.sourceType == 2 {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(hit.frame.ocrText ?? hit.frame.windowTitle, forType: .string)
            statusBanner = L10n.tr("已重新复制到剪贴板")
            return
        }
        guard !hit.frame.appBundleID.isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: hit.frame.appBundleID) else { return }
        NSWorkspace.shared.open(url)
    }

    private func scheduleFastSearch() {
        searchDebounceTask?.cancel()
        searchDebounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            runFastSearch()
        }
    }

    private func runFastSearch() {
        let q = query
        let types = sourceFilter.sourceTypes
        Task.detached(priority: .userInitiated) {
            let result = (try? await ScreenMemoryStore.shared.searchAsync(query: q, sourceTypes: types)) ?? []
            await MainActor.run {
                hits = result
            }
        }
    }

    /// 打开回想窗口时，对最近积压跳过（ocrStatus == 3）的热帧优先补识别（最多 3 帧）。
    private func prioritizeRecentHotFramesOCR() {
        Task.detached(priority: .utility) {
            let backlog = (try? ScreenMemoryStore.shared.fetchFramesForOCRRetry(limit: 3)) ?? []
            let cutoff = Date().timeIntervalSince1970 - 15 * 60
            for frame in backlog where frame.capturedAt >= cutoff && !frame.imageRelPath.isEmpty {
                let imageURL = ScreenMemoryStore.framesDirectory.appendingPathComponent(frame.imageRelPath)
                guard let image = await ScreenMemoryThumbnailCache.shared.fullImage(for: imageURL, isEncrypted: frame.isEncrypted != 0) else { continue }
                if let text = try? await OCRServiceFactory.create().recognizeText(in: image, language: "zh-Hans").trimmingCharacters(in: .whitespacesAndNewlines) {
                    let combined = "\(frame.appName) \(frame.windowTitle)\n\(text)"
                    let embedding = text.isEmpty ? nil : LightweightTextEmbedder.embed(combined)
                    try? ScreenMemoryStore.shared.updateFrameOCR(
                        frameID: frame.id,
                        ocrText: text.isEmpty ? nil : text,
                        status: text.isEmpty ? 2 : 1,
                        embedding: embedding
                    )
                }
            }
        }
    }

    private func refreshFacts() async {
        await Task.detached(priority: .utility) {
            try? ScreenMemoryStore.shared.pruneNonPersonContacts()
            _ = try? ScreenMemoryStore.shared.prunePollutedFacts()
        }.value
        facts = await ScreenMemoryStore.shared.fetchFactsAsync(
            category: selectedFactCategory,
            query: factSearchQuery,
            limit: 200
        )
        if selectedFactID == nil || !facts.contains(where: { $0.id == selectedFactID }) {
            selectedFactID = facts.first?.id
        }
    }

    private func refreshFileIndexState() async {
        if !hasLoadedIndexedFiles {
            isLoadingIndexedFiles = true
        }
        networkDirectories = ScreenMemoryFileIndexer.networkDirectories
        refreshNASOnlineStatus()
        let requestLimit = indexedFilesPageLimit
        async let summaryTask = ScreenMemoryStore.shared.indexedFilesSummaryAsync()
        async let listTask = ScreenMemoryStore.shared.listIndexedFilesAsync(query: fileSearchQuery, limit: requestLimit + 1)
        async let envTask = Task.detached(priority: .userInitiated) {
            (
                ScreenMemoryFileIndexer.mountedNetworkVolumes(),
                ScreenMemoryFileIndexer.hasProtectedFoldersAccess()
            )
        }.value
        let (s, list, env) = await (summaryTask, listTask, envTask)
        mountedNASVolumes = env.0
        hasProtectedFoldersAccess = env.1
        fileSummary = s
        indexedFilesHasMore = list.count > requestLimit
        indexedFiles = Array(list.prefix(requestLimit))
        isLoadingIndexedFiles = false
        hasLoadedIndexedFiles = true
    }

    private func refreshIndexedFilesListOnly() async {
        let requestLimit = indexedFilesPageLimit
        let list = await ScreenMemoryStore.shared.listIndexedFilesAsync(query: fileSearchQuery, limit: requestLimit + 1)
        indexedFilesHasMore = list.count > requestLimit
        indexedFiles = Array(list.prefix(requestLimit))
    }

    /// 后台探测 NAS 目录在线状态，避免在视图渲染路径上对网络路径做同步 stat。
    private func refreshNASOnlineStatus() {
        let dirs = networkDirectories
        DispatchQueue.global(qos: .utility).async {
            var result: [String: Bool] = [:]
            for dir in dirs {
                result[dir.standardizedFileURL.path] = ScreenMemoryFileIndexer.isNetworkDirectoryOnline(dir)
            }
            DispatchQueue.main.async { self.nasOnlineByPath = result }
        }
    }

    /// 手动输入路径：后台解析并添加，不依赖系统打开面板。
    private func submitNetworkPathInput() {
        let raw = networkPathInput
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !networkPathChecking else { return }
        networkPathChecking = true
        networkPathMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let resolution = ScreenMemoryFileIndexer.resolveNetworkPathInput(raw)
            DispatchQueue.main.async {
                self.networkPathChecking = false
                switch resolution {
                case .resolved(let url):
                    var dirs = ScreenMemoryFileIndexer.networkDirectories
                    if !dirs.contains(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path }) {
                        dirs.append(url)
                        ScreenMemoryFileIndexer.networkDirectories = dirs
                    }
                    networkDirectories = ScreenMemoryFileIndexer.networkDirectories
                    mountedNASVolumes = ScreenMemoryFileIndexer.mountedNetworkVolumes()
                    refreshNASOnlineStatus()
                    networkPathInput = ""
                    showNetworkPathInput = false
                    statusBanner = L10n.tr("已添加网络存储目录，点击「立即增量扫描」即可索引 NAS 文档")
                case .notMounted:
                    networkPathMessage = L10n.tr("该网络共享尚未挂载，请先在 Finder 中连接后再添加")
                case .invalid:
                    networkPathMessage = L10n.tr("路径不存在或不可读")
                }
            }
        }
    }

    @MainActor private static var expansionCache: [String: [String]] = [:]

    private func runDeepSemanticSearch(isFollowUp: Bool = false) {
        let userQuestion = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userQuestion.isEmpty else { return }

        // 新提问清空旧多轮会话；追问保留历史并做指代消解改写检索词。
        let history = isFollowUp ? qaTurns : []
        if !isFollowUp {
            qaTurns = []
            lastMatchedEntities = []
            expandedHistoryTurnIDs = []
        }
        let effectiveSearchQuery: String
        if isFollowUp, let prev = history.last {
            effectiveSearchQuery = ScreenMemoryQAComposer.rewriteFollowUpQuery(
                followUp: userQuestion,
                previousQuestion: prev.question,
                previousAnswer: prev.answer,
                previousEntities: lastMatchedEntities
            )
        } else {
            effectiveSearchQuery = userQuestion
        }

        let activeSourceTypes = sourceFilter.sourceTypes
        isDeepSearching = true
        showEvidence = false
        deepStage = 1

        Task {
            async let entityMatchTask = Task.detached(priority: .userInitiated) {
                (try? ScreenMemoryStore.shared.matchingEntityFrameIDs(query: effectiveSearchQuery)) ?? (entities: [], frameIDs: Set<String>())
            }.value
            async let relevantFactsTask = ScreenMemoryStore.shared.searchRelevantFactsAsync(query: effectiveSearchQuery, limit: 6)

            let (entityMatch, relevantFacts) = await (entityMatchTask, relevantFactsTask)
            lastMatchedEntities = entityMatch.entities
            deepStage = 2

            // 1. 确定性直答（问「谁」/ 问「刚才复制了什么」）
            if ScreenMemoryQAComposer.isDirectEntityQuestion(userQuestion, entities: entityMatch.entities) {
                let directHits = (try? await ScreenMemoryStore.shared.searchAsync(
                    query: effectiveSearchQuery,
                    extraExpandedTerms: [],
                    boostFrameIDs: entityMatch.frameIDs,
                    sourceTypes: activeSourceTypes
                )) ?? []
                if !directHits.isEmpty,
                   let direct = ScreenMemoryQAComposer.directEntityAnswer(
                    question: userQuestion,
                    entities: entityMatch.entities,
                    hits: directHits
                   ) {
                    hits = directHits
                    qaTurns.append(ScreenMemoryQATurn(
                        question: userQuestion,
                        effectiveSearchQuery: effectiveSearchQuery,
                        answer: direct,
                        usedRelaxedSearch: false,
                        matchedFactCount: relevantFacts.count,
                        evidenceCount: min(directHits.count, 6)
                    ))
                    deepStage = 0
                    isDeepSearching = false
                    return
                }
            }

            if ScreenMemoryQAComposer.isDirectClipboardQuestion(userQuestion) {
                let clipHits = (try? await ScreenMemoryStore.shared.searchAsync(
                    query: "",
                    limit: 6,
                    sourceTypes: [2]
                )) ?? []
                if let direct = ScreenMemoryQAComposer.directClipboardAnswer(question: userQuestion, hits: clipHits) {
                    hits = clipHits
                    qaTurns.append(ScreenMemoryQATurn(
                        question: userQuestion,
                        effectiveSearchQuery: effectiveSearchQuery,
                        answer: direct,
                        usedRelaxedSearch: false,
                        matchedFactCount: relevantFacts.count,
                        evidenceCount: clipHits.count
                    ))
                    deepStage = 0
                    isDeepSearching = false
                    return
                }
            }

            // 2. 先用离线词表 + 同义词做首轮检索；仅当高相关命中不足 3 条时再调用本地 LLM 扩词
            let qaStartTime = Date()
            let queryTokens = ScreenMemoryTextIndex.tokens(for: effectiveSearchQuery)
            let subjectTokens = ScreenMemoryStore.extractSubjectTokens(from: effectiveSearchQuery)
            let subjectEquivalents = ScreenMemoryQueryExpansion.subjectEquivalents(for: subjectTokens)
            var terms = Array(ScreenMemoryQueryExpansion.associatedTerms(for: queryTokens)) + subjectEquivalents
            var seenTerms = Set(queryTokens.map { $0.lowercased() })
            var merged: [String] = []
            for term in terms where !seenTerms.contains(term.lowercased()) {
                seenTerms.insert(term.lowercased())
                merged.append(term)
            }

            var searchResult = try? await ScreenMemoryStore.shared.searchRelaxedAsync(
                query: effectiveSearchQuery,
                extraExpandedTerms: merged,
                boostFrameIDs: entityMatch.frameIDs,
                sourceTypes: activeSourceTypes
            )
            let strongInitialHits = (searchResult?.hits ?? []).filter { $0.score >= 4.5 && $0.matchReason != "暂无直接命中" }.count
            var didLLMExpand = false
            if strongInitialHits < 3 {
                if let cached = Self.expansionCache[effectiveSearchQuery.lowercased()] {
                    terms.append(contentsOf: cached)
                } else {
                    didLLMExpand = true
                    let expandPrompt = "请针对搜索词「\(effectiveSearchQuery)」直接给出 3 个强相关的英文或中文检索关键词，仅用英文逗号分隔，不要输出任何解释或提示词：\n"
                    let rawExpanded = (try? await IntelligenceBackendRouter.shared.complete(prompt: expandPrompt, preferCloudInHybrid: false)) ?? ""
                    let aiTerms = ScreenMemoryQueryExpansion.sanitized(rawExpanded, originalQuery: effectiveSearchQuery)
                    Self.expansionCache[effectiveSearchQuery.lowercased()] = aiTerms
                    terms.append(contentsOf: aiTerms)
                }
                merged.removeAll()
                var seenAll = Set(queryTokens.map { $0.lowercased() })
                for term in terms where !seenAll.contains(term.lowercased()) {
                    seenAll.insert(term.lowercased())
                    merged.append(term)
                }
                if !merged.isEmpty {
                    searchResult = try? await ScreenMemoryStore.shared.searchRelaxedAsync(
                        query: effectiveSearchQuery,
                        extraExpandedTerms: merged,
                        boostFrameIDs: entityMatch.frameIDs,
                        sourceTypes: activeSourceTypes
                    )
                }
            }
            expandedTerms = Array(merged.prefix(8))

            let refreshed = searchResult?.hits ?? hits
            let usedRelaxed = searchResult?.usedRelaxed ?? false
            hits = refreshed

            // 4. 拼 L3 长期知识 + L2/L1 证据上下文 → 问答生成
            deepStage = 3
            let contextTerms = Array(Set(queryTokens + subjectEquivalents))
            let context = ScreenMemoryQAComposer.composeEvidenceContext(
                hits: refreshed,
                entities: entityMatch.entities,
                facts: relevantFacts,
                queryTerms: contextTerms
            )

            if !context.isEmpty {
                let qaPrompt = ScreenMemoryQAComposer.qaPrompt(
                    question: userQuestion,
                    context: context,
                    historyTurns: history
                )
                var answer = ""
                var unavailableReason: String?
                do {
                    answer = try await IntelligenceBackendRouter.shared.complete(
                        prompt: qaPrompt,
                        systemInstructions: ScreenMemoryQAComposer.qaSystemInstructions,
                        preferCloudInHybrid: false
                    )
                } catch {
                    unavailableReason = error.localizedDescription
                }
                if ScreenMemoryQAComposer.looksLikeTemplateLeak(answer)
                    || ScreenMemoryQAComposer.looksLikeRepetitionLoop(answer)
                    || ScreenMemoryQAComposer.looksLikeBareTitleOnly(answer, hits: refreshed) {
                    let retryNote: String
                    if ScreenMemoryQAComposer.looksLikeRepetitionLoop(answer) {
                        retryNote = "\n\n注意：你上一次的回答陷入了重复列举。请合并同类项，用一句话简洁概括，最多列 6 项，禁止重复任何词项。"
                    } else if ScreenMemoryQAComposer.looksLikeBareTitleOnly(answer, hits: refreshed) {
                        retryNote = "\n\n注意：你上一次只输出了文件名或标题，没有回答具体内容。请直接提取记录正文里的具体步骤、命令或关键信息来回答。"
                    } else {
                        retryNote = "\n\n注意：你上一次的回答照抄了说明文字或编造了信息。只允许使用记录原文里的真实人名、文件名、应用名与时间。"
                    }
                    let retried = (try? await IntelligenceBackendRouter.shared.complete(
                        prompt: qaPrompt + retryNote,
                        systemInstructions: ScreenMemoryQAComposer.qaSystemInstructions,
                        preferCloudInHybrid: false
                    )) ?? ""
                    let trimmedRetry = retried.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedRetry.isEmpty,
                       !ScreenMemoryQAComposer.looksLikeTemplateLeak(trimmedRetry),
                       !ScreenMemoryQAComposer.looksLikeRepetitionLoop(trimmedRetry),
                       !ScreenMemoryQAComposer.looksLikeBareTitleOnly(trimmedRetry, hits: refreshed) {
                        answer = trimmedRetry
                    }
                }
                let candidateAnswer = ScreenMemoryQAComposer.finalizeAnswer(answer)
                    ?? ScreenMemoryQAComposer.directKnowledgeFallbackAnswer(question: userQuestion, facts: relevantFacts)
                let hasHighConfidenceHit = refreshed.contains {
                    $0.score >= 5.5
                        && $0.matchReason != "暂无直接命中"
                        && ($0.matchReason == "文字命中" || $0.matchReason == "关键词命中" || $0.matchReason == "你输入过")
                }
                let validation = candidateAnswer.map { ScreenMemoryQAComposer.validateAnswer($0) }
                let isBareTitle = candidateAnswer.map { ScreenMemoryQAComposer.looksLikeBareTitleOnly($0, hits: refreshed) } ?? true
                let modelFailed = (candidateAnswer == nil) || isBareTitle || ((validation?.notFound ?? false) && hasHighConfidenceHit)
                let finalAnswer: String
                let usedFallback: Bool
                if let candidateAnswer, unavailableReason == nil, !modelFailed {
                    finalAnswer = candidateAnswer
                    usedFallback = false
                } else {
                    usedFallback = true
                    finalAnswer = ScreenMemoryQAComposer.deterministicEvidenceFallbackAnswer(
                        question: userQuestion,
                        hits: refreshed,
                        facts: relevantFacts,
                        unavailableReason: unavailableReason ?? (modelFailed && hasHighConfidenceHit ? L10n.tr("已直接为你提取最相关的本地文档与知识记录") : nil),
                        queryTerms: contextTerms
                    )
                }
                let elapsedMs = Int(Date().timeIntervalSince(qaStartTime) * 1000)
                AppLogger.shared.info("[ScreenMemoryQA] hits=\(refreshed.count) strongInit=\(strongInitialHits) expand=\(didLLMExpand) relaxed=\(usedRelaxed) fallback=\(usedFallback) notFound=\(validation?.notFound ?? false) bareTitle=\(isBareTitle) elapsedMs=\(elapsedMs)")
                qaTurns.append(ScreenMemoryQATurn(
                    question: userQuestion,
                    effectiveSearchQuery: effectiveSearchQuery,
                    answer: finalAnswer,
                    usedRelaxedSearch: usedRelaxed,
                    matchedFactCount: relevantFacts.count,
                    evidenceCount: min(refreshed.count, 6)
                ))
            } else {
                let emptyAnswer = ScreenMemoryQAComposer.deterministicEvidenceFallbackAnswer(
                    question: userQuestion,
                    hits: refreshed,
                    facts: relevantFacts,
                    unavailableReason: nil,
                    queryTerms: contextTerms
                )
                qaTurns.append(ScreenMemoryQATurn(
                    question: userQuestion,
                    effectiveSearchQuery: effectiveSearchQuery,
                    answer: emptyAnswer,
                    usedRelaxedSearch: usedRelaxed,
                    matchedFactCount: relevantFacts.count,
                    evidenceCount: min(refreshed.count, 6)
                ))
            }
            deepStage = 0
            isDeepSearching = false
        }
    }

    private func runFollowUp() {
        let question = followUpText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !qaTurns.isEmpty else { return }
        followUpText = ""
        query = question
        runDeepSemanticSearch(isFollowUp: true)
    }
}

/// 按应用批量遗忘弹窗（级联清理该应用的全部画面、FTS、向量、实体与会话）。
private struct EraseByAppSheet: View {
    let onErased: (String, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var apps: [(bundleID: String, appName: String, count: Int)] = []
    @State private var isLoading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("按应用批量遗忘")).font(.system(size: 15, weight: .semibold))
                    Text(L10n.tr("清除指定应用的全部画面、识别文字、语义向量与会话记录"))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.tr("关闭")) { dismiss() }
                    .buttonStyle(SettingsActionStyle())
            }

            if isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if apps.isEmpty {
                FeatureEmptyState(
                    title: "暂无可清理的应用记录",
                    subtitle: "开启画面记录后，这里会按应用汇总已存条数",
                    icon: "app.dashed"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(apps, id: \.bundleID) { item in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.appName).font(.system(size: 13, weight: .semibold))
                                    Text("\(item.bundleID) · \(L10n.format("%@ 条记录", String(item.count)))")
                                        .font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(L10n.tr("清空该应用")) {
                                    Task {
                                        let removed = (try? await ScreenMemoryStore.shared.eraseByAppAsync(bundleID: item.bundleID)) ?? 0
                                        ScreenMemoryCaptureScheduler.refreshDirectoryBytes()
                                        apps.removeAll { $0.bundleID == item.bundleID }
                                        onErased(item.appName, removed)
                                    }
                                }
                                .buttonStyle(SettingsActionStyle())
                                .controlSize(.small)
                            }
                            .padding(10)
                            .featureCardStyle()
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 520, height: 420)
        .task {
            apps = await ScreenMemoryStore.shared.recordedAppsAsync(limit: 50)
            isLoading = false
        }
    }
}

/// 预填知识条目草稿（供答案卡「存入知识库」使用）。
private struct FactDraftSeed: Identifiable {
    let id = UUID().uuidString
    let category: ScreenMemoryFactCategory
    let subject: String
    let fact: String
}

/// 手动添加 / 编辑个人知识条目弹窗。
private struct FactEditorSheet: View {
    let existing: ScreenMemoryFactRecord?
    let onSave: (ScreenMemoryFactCategory, String, String, Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var category: ScreenMemoryFactCategory
    @State private var subject: String
    @State private var factText: String
    @State private var pinned: Bool

    init(
        existing: ScreenMemoryFactRecord?,
        initialCategory: ScreenMemoryFactCategory = .project,
        initialSubject: String = "",
        initialFact: String = "",
        onSave: @escaping (ScreenMemoryFactCategory, String, String, Bool) -> Void
    ) {
        self.existing = existing
        self.onSave = onSave
        _category = State(initialValue: existing?.categoryEnum ?? initialCategory)
        _subject = State(initialValue: existing?.subject ?? initialSubject)
        _factText = State(initialValue: existing?.fact ?? initialFact)
        _pinned = State(initialValue: (existing?.pinned ?? 0) != 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? L10n.tr("添加一条关于我的记忆") : L10n.tr("编辑个人知识"))
                .font(.system(size: 15, weight: .semibold))

            LabeledContent(L10n.tr("分类")) {
                Picker("", selection: $category) {
                    ForEach(ScreenMemoryFactCategory.allCases) { cat in
                        Text(L10n.tr(cat.displayName)).tag(cat)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("主题")).font(.system(size: 12, weight: .medium))
                TextField(L10n.tr("例如：OneBoard / 技术栈 / 常用工具 / 同事名字"), text: $subject)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("具体内容")).font(.system(size: 12, weight: .medium))
                TextEditor(text: $factText)
                    .font(.system(size: 12.5))
                    .frame(height: 88)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)))
            }

            Toggle(L10n.tr("置顶（问答时优先参考）"), isOn: $pinned)
                .toggleStyle(.switch)
                .controlSize(.small)

            HStack {
                Spacer()
                Button(L10n.tr("取消")) { dismiss() }
                    .buttonStyle(SettingsActionStyle())
                Button(L10n.tr("保存")) {
                    onSave(category, subject, factText, pinned)
                    dismiss()
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .disabled(factText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 460)
    }
}

/// 答案卡里的证据缩略图。
private struct EvidenceThumbView: View {
    let hit: ScreenMemorySearchHit
    let onPreview: () -> Void
    @State private var thumbnail: NSImage?

    private var hasImage: Bool { !hit.frame.imageRelPath.isEmpty }

    var body: some View {
        let imgURL = ScreenMemoryStore.framesDirectory.appendingPathComponent(hit.frame.imageRelPath)
        Button(action: onPreview) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08))
                    if !hasImage {
                        VStack(spacing: 4) {
                            Image(systemName: hit.frame.sourceType == 2 ? "doc.on.clipboard" : "doc.text")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(SettingsPalette.accent)
                            Text(hit.frame.sourceType == 2 ? L10n.tr("剪贴板") : L10n.tr("文件"))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    } else if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                }
                .frame(height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                let dateStr = Date(timeIntervalSince1970: hit.frame.capturedAt).formatted(date: .abbreviated, time: .shortened)
                Text("\(dateStr) · \(hit.frame.appName)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 170)
        }
        .buttonStyle(.plain)
        .task(id: hit.id) {
            guard thumbnail == nil, hasImage else { return }
            thumbnail = await ScreenMemoryThumbnailCache.shared.image(for: imgURL, isEncrypted: hit.frame.isEncrypted != 0)
        }
    }
}

/// 预览大图异步解码。
private struct MemoryPreviewImage: View {
    let url: URL
    var isEncrypted: Bool = false
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.05))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task(id: url) {
            image = await ScreenMemoryThumbnailCache.shared.fullImage(for: url, isEncrypted: isEncrypted)
        }
    }
}

/// 单张记忆卡片（支持一键回到现场：打开原文件 / 打开网页 / 打开原应用 / 遗忘此条）。
private struct MemoryCardView: View {
    let hit: ScreenMemorySearchHit
    let isFocused: Bool
    let onPreview: () -> Void
    let onCopyText: (String) -> Void
    let onOpenPrimary: () -> Void
    let onForget: () -> Void

    @State private var thumbnail: NSImage?
    @State private var isHovered = false

    private var imageURL: URL {
        ScreenMemoryStore.framesDirectory.appendingPathComponent(hit.frame.imageRelPath)
    }

    private var primaryActionLabel: String {
        if hit.frame.sourceType == 1 { return L10n.tr("打开原文件") }
        if hit.frame.sourceType == 2 { return L10n.tr("重新复制") }
        if let raw = hit.frame.urlOrPath, raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return L10n.tr("打开网页")
        }
        return L10n.tr("打开原应用")
    }

    var body: some View {
        let dateStr = Date(timeIntervalSince1970: hit.frame.capturedAt).formatted(date: .abbreviated, time: .shortened)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(dateStr)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                if hit.groupedCount > 0 {
                    Text("+" + String(hit.groupedCount))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.1), in: Capsule())
                }
                Spacer()
                if hit.matchReason != "时间轴" {
                    Text(hit.matchReason)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(hit.matchSource == "input" ? SettingsPalette.accent : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.1), in: Capsule())
                }
            }

            Button(action: onPreview) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.secondary.opacity(0.06))
                    if hit.frame.imageRelPath.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: hit.frame.sourceType == 2 ? "doc.on.clipboard" : "doc.text")
                                .font(.system(size: 26, weight: .regular))
                                .foregroundStyle(.secondary)
                            Text(hit.matchedSnippet ?? hit.frame.windowTitle)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .padding(.horizontal, 12)
                        }
                        .padding(10)
                    } else if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(height: 126)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .task(id: hit.frame.imageRelPath) {
                guard thumbnail == nil, !hit.frame.imageRelPath.isEmpty else { return }
                thumbnail = await ScreenMemoryThumbnailCache.shared.image(for: imageURL, isEncrypted: hit.frame.isEncrypted != 0)
            }

            Text("\(hit.frame.appName) · \(hit.frame.windowTitle)")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)

            Text(hit.matchedSnippet ?? hit.sessionSummary ?? hit.frame.ocrText ?? L10n.tr("识别中…"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Divider().opacity(0.35)

            HStack(spacing: 4) {
                Button(L10n.tr("复制")) {
                    onCopyText(hit.frame.ocrText ?? hit.sessionSummary ?? hit.frame.windowTitle)
                }
                .buttonStyle(MemoryCardGhostButtonStyle())

                Button(primaryActionLabel) {
                    onOpenPrimary()
                }
                .buttonStyle(MemoryCardGhostButtonStyle())

                Spacer(minLength: 4)

                Button {
                    onForget()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("遗忘此条记忆"))
            }
        }
        .padding(11)
        .featureCardStyle()
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                .strokeBorder(SettingsPalette.accent, lineWidth: isFocused ? 2 : 0)
        )
    }
}

private struct MemoryCardGhostButtonStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(hovered ? SettingsPalette.ink : SettingsPalette.muted)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovered ? SettingsPalette.hover : Color.clear)
            )
            .opacity(configuration.isPressed ? 0.72 : 1)
            .onHover { hovered = $0 }
    }
}

/// 索引状态行：回想窗口与设置页共用（记忆数、文件数、个人知识数、后台索引进度）。
struct ScreenMemoryIndexStatusView: View {
    var hitCount: Int? = nil
    var compact: Bool = false
    @ObservedObject private var idleScheduler = IdleIntelligenceScheduler.shared
    @State private var progress = ScreenMemoryStore.ScreenMemoryIndexProgress()
    private let refreshTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    private var isIndexing: Bool {
        idleScheduler.isRunningBatch || progress.hasPendingWork
    }

    private var statusText: String {
        if idleScheduler.isRunningBatch {
            return L10n.tr("正在整理…")
        }
        if let hitCount {
            if progress.factCount == 0 && progress.indexedFileCount == 0 {
                return L10n.format("命中 %@ 条", String(hitCount))
            }
            return L10n.format(
                "命中 %@ 条 · %@ 条知识 · %@ 份文件",
                String(hitCount),
                String(progress.factCount),
                String(progress.indexedFileCount)
            )
        }
        if progress.totalFrames == 0 && progress.factCount == 0 && progress.indexedFileCount == 0 {
            return L10n.tr("暂无记忆")
        }
        if progress.vectorPending > 0 {
            let percent = Int((progress.vectorRatio * 100).rounded())
            return L10n.format("%@ 条知识 · %@ 份文件 · 索引 %@%", String(progress.factCount), String(progress.indexedFileCount), String(percent))
        }
        return L10n.format(
            "%@ 条知识 · %@ 份文件",
            String(progress.factCount),
            String(progress.indexedFileCount)
        )
    }

    var body: some View {
        HStack(spacing: 6) {
            if isIndexing {
                ProgressView().controlSize(.mini)
            } else {
                Circle()
                    .fill(progress.totalFrames == 0 && progress.factCount == 0 ? Color.secondary.opacity(0.4) : Color.green)
                    .frame(width: 6, height: 6)
            }
            Text(statusText)
                .font(.system(size: 11, weight: isIndexing ? .medium : .regular))
                .foregroundStyle(.secondary)
            if !compact {
                Spacer()
            }
        }
        .onAppear { refresh() }
        .onReceive(refreshTimer) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .screenMemoryStoreDidChange)) { _ in
            refresh()
        }
    }

    private func refresh() {
        Task {
            progress = await ScreenMemoryStore.shared.indexProgressAsync()
        }
    }
}
