import AppKit
import Combine
import SwiftUI

/// 按应用批量遗忘弹窗（级联清理该应用的全部画面、FTS、向量、实体与会话）。
struct EraseByAppSheet: View {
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
struct FactDraftSeed: Identifiable {
    let id = UUID().uuidString
    let category: ScreenMemoryFactCategory
    let subject: String
    let fact: String
}

/// 手动添加 / 编辑个人知识条目弹窗。
struct FactEditorSheet: View {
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
struct EvidenceThumbView: View {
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
struct MemoryPreviewImage: View {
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
struct MemoryCardView: View {
    let hit: ScreenMemorySearchHit
    let isFocused: Bool
    let onPreview: () -> Void
    let onCopyText: (String) -> Void
    let onOpenPrimary: () -> Void
    let onForget: () -> Void

    @State private var thumbnail: NSImage?
    @State private var isHovered = false
    @State private var loadedArchiveOriginalURL: URL?

    private var imageURL: URL {
        ScreenMemoryStore.framesDirectory.appendingPathComponent(hit.frame.imageRelPath)
    }

    private var isWebArchive: Bool {
        guard hit.frame.sourceType == 1, let path = hit.frame.urlOrPath else { return false }
        return WebArchiveService.isArchivedFilePath(path)
    }

    private var archiveOriginalURL: URL? {
        guard isWebArchive else { return nil }
        if let ocr = hit.frame.ocrText,
           let fm = WebArchiveService.parseFrontmatter(from: ocr),
           let url = URL(string: fm.url) {
            return url
        }
        return loadedArchiveOriginalURL
    }

    private var primaryActionLabel: String {
        if isWebArchive { return L10n.tr("离线版") }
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
                if isWebArchive {
                    Text(L10n.tr("网页归档"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.teal.opacity(0.12), in: Capsule())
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
            .task(id: hit.frame.id) {
                guard isWebArchive,
                      loadedArchiveOriginalURL == nil,
                      WebArchiveService.parseFrontmatter(from: hit.frame.ocrText ?? "") == nil,
                      let path = hit.frame.urlOrPath else { return }
                let resolved = await Task.detached(priority: .utility) { () -> URL? in
                    guard let content = try? String(contentsOfFile: path, encoding: .utf8),
                          let fm = WebArchiveService.parseFrontmatter(from: content) else { return nil }
                    return URL(string: fm.url)
                }.value
                loadedArchiveOriginalURL = resolved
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

                if let originalURL = archiveOriginalURL {
                    Button(L10n.tr("原网页")) {
                        NSWorkspace.shared.open(originalURL)
                    }
                    .buttonStyle(MemoryCardGhostButtonStyle())
                }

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

struct MemoryCardGhostButtonStyle: ButtonStyle {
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

/// 回想窗口和设置页同时显示时，共用一个轮询和一条在途查询。
@MainActor
private final class ScreenMemoryIndexStatusSource: ObservableObject {
    static let shared = ScreenMemoryIndexStatusSource()
    @Published private(set) var progress = ScreenMemoryStore.ScreenMemoryIndexProgress()
    @Published private(set) var isScanningFiles = ScreenMemoryFileIndexer.shared.scanning.value
    private var visibleViews = Set<UUID>()
    private var updates: AnyCancellable?
    private var scanUpdates: AnyCancellable?
    private var refreshTask: Task<Void, Never>?
    private var refreshPending = false

    func appear(_ id: UUID) {
        guard visibleViews.insert(id).inserted, visibleViews.count == 1 else { return }
        isScanningFiles = ScreenMemoryFileIndexer.shared.scanning.value
        let timer = Timer.publish(every: 5, tolerance: 1, on: .main, in: .common)
            .autoconnect()
            .map { _ in () }
        // 存储变更也会从后台队列发出，在主线程合并首次加载、轮询和批量写入通知。
        updates = NotificationCenter.default.publisher(for: .screenMemoryStoreDidChange)
            .map { @Sendable _ in () }
            .merge(with: timer)
            .prepend(())
            .throttle(for: .milliseconds(750), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.refresh() }
        scanUpdates = ScreenMemoryFileIndexer.shared.scanning
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] active in
                guard let self else { return }
                let finished = self.isScanningFiles && !active
                self.isScanningFiles = active
                if finished { self.refresh() }
            }
    }

    func disappear(_ id: UUID) {
        guard visibleViews.remove(id) != nil, visibleViews.isEmpty else { return }
        updates?.cancel()
        updates = nil
        scanUpdates?.cancel()
        scanUpdates = nil
        refreshPending = false
        // ioQueue 已接收的查询仍会返回。保留任务占位，防止快速重开时并发排队。
        refreshTask?.cancel()
    }

    private func refresh() {
        guard !visibleViews.isEmpty else { return }
        guard refreshTask == nil else {
            refreshPending = true
            return
        }
        refreshTask = Task { @MainActor in
            defer {
                refreshTask = nil
                if refreshPending {
                    refreshPending = false
                    refresh()
                }
            }
            guard !Task.isCancelled else { return }
            let snapshot = await ScreenMemoryStore.shared.indexProgressAsync()
            guard !Task.isCancelled else { return }
            progress = snapshot
        }
    }
}

/// 索引状态行：回想窗口与设置页共用（记忆数、文件数、个人知识数、后台索引进度）。
@MainActor
struct ScreenMemoryIndexStatusView: View {
    var hitCount: Int? = nil
    var compact: Bool = false
    @ObservedObject private var idleScheduler = IdleIntelligenceScheduler.shared
    @ObservedObject private var source = ScreenMemoryIndexStatusSource.shared
    @State private var viewID = UUID()

    private var progress: ScreenMemoryStore.ScreenMemoryIndexProgress { source.progress }
    private var isScanningFiles: Bool { source.isScanningFiles }

    private var isIndexing: Bool {
        isScanningFiles || idleScheduler.isRunningBatch || progress.hasPendingWork
    }

    private var statusText: String {
        if hitCount == nil && isScanningFiles {
            if progress.vectorPending > 0 {
                let percent = min(99, Int((progress.vectorRatio * 100).rounded()))
                return L10n.format(
                    "%@ 条知识 · %@ 份文件 · 扫描文件中 · 已入库向量 %@",
                    String(progress.factCount),
                    String(progress.indexedFileCount),
                    "\(percent)%"
                )
            }
            return L10n.format(
                "%@ 条知识 · %@ 份文件 · 扫描文件中…",
                String(progress.factCount),
                String(progress.indexedFileCount)
            )
        }
        if hitCount == nil && progress.vectorPending > 0 {
            let percent = min(99, Int((progress.vectorRatio * 100).rounded()))
            return L10n.format(
                "%@ 条知识 · %@ 份文件 · 已入库向量索引 %@",
                String(progress.factCount),
                String(progress.indexedFileCount),
                "\(percent)%"
            )
        }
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
        .onAppear { source.appear(viewID) }
        .onDisappear { source.disappear(viewID) }
    }
}
