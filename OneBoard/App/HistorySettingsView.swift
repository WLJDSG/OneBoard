import SwiftUI

/// 剪贴板与截图/录屏历史的统一保留策略设置页。
struct HistorySettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.maxClipboardItems) private var maxClipboardItems = Constants.defaultMaxClipboardItems
    @AppStorage(Constants.UserDefaultsKeys.retentionDays) private var clipboardRetentionDays = Constants.defaultRetentionDays
    @AppStorage(Constants.UserDefaultsKeys.screenshotHistoryRetentionDays) private var screenshotHistoryRetentionDays = Constants.defaultScreenshotHistoryRetentionDays
    @AppStorage(Constants.UserDefaultsKeys.screenshotHistoryMaxCount) private var screenshotHistoryMaxCount = Constants.defaultScreenshotHistoryMaxCount

    var body: some View {
        SettingsForm {
            Section {
                SettingsDropdownPicker(
                    title: L10n.tr("历史记录容量"),
                    selection: $maxClipboardItems,
                    options: [
                        SettingsPickerOption(100, L10n.tr("100 条")),
                        SettingsPickerOption(200, L10n.tr("200 条（默认）")),
                        SettingsPickerOption(500, L10n.tr("500 条")),
                        SettingsPickerOption(1000, L10n.tr("1000 条")),
                    ]
                )
                SettingsDropdownPicker(
                    title: L10n.tr("保留时长"),
                    selection: $clipboardRetentionDays,
                    options: [
                        SettingsPickerOption(7, L10n.tr("7 天")),
                        SettingsPickerOption(14, L10n.tr("14 天")),
                        SettingsPickerOption(30, L10n.tr("30 天（默认）")),
                        SettingsPickerOption(90, L10n.tr("90 天")),
                        SettingsPickerOption(-1, L10n.tr("永久")),
                    ]
                )
            } header: {
                Text(L10n.tr("剪贴板历史"))
            } footer: {
                Text(L10n.tr("超出容量或保留时长的普通记录会自动清理；收藏内容不受影响。"))
            }

            Section {
                SettingsDropdownPicker(
                    title: L10n.tr("保留时长"),
                    selection: $screenshotHistoryRetentionDays,
                    options: [
                        SettingsPickerOption(7, L10n.tr("7 天")),
                        SettingsPickerOption(30, L10n.tr("30 天（默认）")),
                        SettingsPickerOption(90, L10n.tr("90 天")),
                        SettingsPickerOption(-1, L10n.tr("永久保留")),
                    ]
                )
                SettingsDropdownPicker(
                    title: L10n.tr("最多保留条数"),
                    selection: $screenshotHistoryMaxCount,
                    options: [
                        SettingsPickerOption(50, L10n.tr("50 条")),
                        SettingsPickerOption(100, L10n.tr("100 条（默认）")),
                        SettingsPickerOption(200, L10n.tr("200 条")),
                        SettingsPickerOption(500, L10n.tr("500 条")),
                    ]
                )
            } header: {
                Text(L10n.tr("截图与录屏历史"))
            } footer: {
                Text(L10n.tr("修改后立即按新规则清理超出的截图与录屏记录。"))
            }
        }
        .onChange(of: maxClipboardItems) { _, _ in applyClipboardRetention() }
        .onChange(of: clipboardRetentionDays) { _, _ in applyClipboardRetention() }
        .onChange(of: screenshotHistoryRetentionDays) { _, _ in
            ScreenshotHistoryStore.shared.applyRetentionPolicy()
        }
        .onChange(of: screenshotHistoryMaxCount) { _, _ in
            ScreenshotHistoryStore.shared.applyRetentionPolicy()
        }
    }

    private func applyClipboardRetention() {
        Task {
            await ClipboardRepository().applyRetentionPolicy()
        }
    }
}

// MARK: - 本机数据与存储管理（设置 → 应用 → 数据与备份）

struct StorageUsageSnapshot: Equatable, Sendable {
    let databaseBytes: Int64
    let screenshotBytes: Int64
    let captureBytes: Int64
    let screenMemoryFrameBytes: Int64
    let localModelBytes: Int64
    let cacheBytes: Int64

    var totalBytes: Int64 {
        databaseBytes + screenshotBytes + captureBytes + screenMemoryFrameBytes + localModelBytes + cacheBytes
    }
}

enum StorageManagementService {
    static func measureUsage() -> StorageUsageSnapshot {
        let dbBytes = DatabaseManager.databaseTotalBytes()
        let screenshotBytes = directoryByteSize(at: AppStoragePaths.screenshotHistoryDir)
        let captureBytes = directoryByteSize(at: AppStoragePaths.networkCaptureDir)
        let screenMemoryFrameBytes = screenMemoryFramesByteSize(at: AppStoragePaths.screenMemoryFramesDir)
        let localModelBytes = directoryByteSize(at: AppStoragePaths.localModelsDir)
        let cacheBytes = directoryByteSize(at: AppStoragePaths.stagedOutputsDir)
            + directoryByteSize(at: AppStoragePaths.updateDownloadsDir)
        return StorageUsageSnapshot(
            databaseBytes: dbBytes,
            screenshotBytes: screenshotBytes,
            captureBytes: captureBytes,
            screenMemoryFrameBytes: screenMemoryFrameBytes,
            localModelBytes: localModelBytes,
            cacheBytes: cacheBytes
        )
    }

    static func clearTemporaryCaches(excluding activePaths: Set<String> = []) -> Int64 {
        let fm = FileManager.default
        var freed: Int64 = 0
        for root in [AppStoragePaths.stagedOutputsDir, AppStoragePaths.updateDownloadsDir] {
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey], options: []) else {
                continue
            }
            for item in items {
                let standardized = item.standardizedFileURL.path
                if activePaths.contains(standardized) { continue }
                let size = itemByteSize(at: item)
                if (try? fm.removeItem(at: item)) != nil {
                    freed += size
                }
            }
        }
        return freed
    }

    /// 仅统计 L1 回想画面原图体积（排除历史遗留的 model/ 子目录，避免与本地 AI 模型重复统计）。
    private static func screenMemoryFramesByteSize(at root: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return 0 }
        guard let items = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for item in items {
            guard let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
    }

    private static func directoryByteSize(at root: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return 0 }
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
    }

    private static func itemByteSize(at url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if isDir.boolValue { return directoryByteSize(at: url) }
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
    }
}

struct StorageManagementSettingsView: View {
    @AppStorage(Constants.UserDefaultsKeys.iCloudIncludeKnowledgeBase) private var includeKnowledgeBase = false
    @AppStorage(ScreenMemoryCaptureScheduler.retentionDaysDefaultsKey) private var frameRetentionDays = 7
    @AppStorage(ScreenMemoryCaptureScheduler.sessionRetentionDaysDefaultsKey) private var sessionRetentionDays = 180
    @State private var usage = StorageUsageSnapshot(
        databaseBytes: 0,
        screenshotBytes: 0,
        captureBytes: 0,
        screenMemoryFrameBytes: 0,
        localModelBytes: 0,
        cacheBytes: 0
    )
    @State private var factCount = 0
    @State private var isLoading = true
    @State private var isCompacting = false
    @State private var isClearingFrames = false
    @State private var confirmClearFrames = false
    @State private var statusMessage: String?

    private func formatBytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }

    var body: some View {
        SettingsForm {
            // MARK: - 本机数据
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L10n.tr("已占用空间"))
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        if isLoading {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(formatBytes(usage.totalBytes))
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        }
                    }

                    usageBar

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), alignment: .leading),
                            GridItem(.flexible(), alignment: .leading),
                            GridItem(.flexible(), alignment: .leading),
                        ],
                        alignment: .leading,
                        spacing: 8
                    ) {
                        storageLegend(L10n.tr("主数据库"), usage.databaseBytes, .blue)
                        storageLegend(L10n.tr("截图与录屏"), usage.screenshotBytes, .indigo)
                        storageLegend(L10n.tr("抓包数据"), usage.captureBytes, .teal)
                        storageLegend(L10n.tr("回想原图"), usage.screenMemoryFrameBytes, .orange)
                        storageLegend(L10n.tr("本地模型"), usage.localModelBytes, .purple)
                        storageLegend(L10n.tr("临时缓存"), usage.cacheBytes, .gray)
                    }
                }

                HStack(spacing: 8) {
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button(L10n.tr("打开目录")) {
                        NSWorkspace.shared.activateFileViewerSelecting([AppStoragePaths.applicationSupportRoot])
                    }
                    .buttonStyle(SettingsActionStyle())

                    Button(L10n.tr("清理缓存")) {
                        clearCaches()
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(isCompacting || isClearingFrames)

                    Button(isCompacting ? L10n.tr("整理中…") : L10n.tr("整理数据库")) {
                        compactDatabase()
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(isCompacting || isClearingFrames)
                }
            } header: {
                Text(L10n.tr("本机数据"))
            }

            // MARK: - 回想存储
            Section {
                SettingsDropdownPicker(
                    title: L10n.tr("原图保留"),
                    selection: $frameRetentionDays,
                    options: [
                        SettingsPickerOption(3, L10n.tr("3 天")),
                        SettingsPickerOption(7, L10n.tr("7 天")),
                        SettingsPickerOption(14, L10n.tr("14 天")),
                        SettingsPickerOption(30, L10n.tr("30 天")),
                    ],
                    width: 108
                )

                SettingsDropdownPicker(
                    title: L10n.tr("摘要保留"),
                    selection: $sessionRetentionDays,
                    options: [
                        SettingsPickerOption(90, L10n.tr("90 天")),
                        SettingsPickerOption(180, L10n.tr("180 天")),
                        SettingsPickerOption(365, L10n.tr("365 天")),
                    ],
                    width: 108
                )

                HStack(spacing: 10) {
                    Text(L10n.tr("回想原图"))
                        .font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 8)
                    Text(formatBytes(usage.screenMemoryFrameBytes))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button(isClearingFrames ? L10n.tr("清理中…") : L10n.tr("清理")) {
                        confirmClearFrames = true
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(isClearingFrames || usage.screenMemoryFrameBytes == 0)
                }

                HStack(spacing: 10) {
                    Text(L10n.tr("本地模型"))
                        .font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 8)
                    Text(formatBytes(usage.localModelBytes))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button(L10n.tr("打开目录")) {
                        revealModelsDirectory()
                    }
                    .buttonStyle(SettingsActionStyle())
                }

                Button {
                    ScreenMemoryWindowManager.shared.show(initialTab: .knowledge)
                } label: {
                    HStack(spacing: 8) {
                        Text(L10n.tr("个人知识库"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(L10n.format("%@ 条", String(factCount)))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } header: {
                Text(L10n.tr("回想存储"))
            }

            // MARK: - iCloud 备份
            Section {
                CloudSyncSettingsView(embeddedInSettingsForm: true)
            } header: {
                Text(L10n.tr("iCloud 备份"))
            } footer: {
                Text(L10n.tr("备份不含截图、录屏与回想原图。"))
            }
        }
        .confirmationDialog(
            L10n.tr("清理全部回想原图？"),
            isPresented: $confirmClearFrames,
            titleVisibility: .visible
        ) {
            Button(L10n.tr("清理回想原图"), role: .destructive) {
                clearScreenMemoryFrames()
            }
            Button(L10n.tr("取消"), role: .cancel) {}
        } message: {
            Text(L10n.tr("删除已保存的回想原图以释放空间。"))
        }
        .task { await reloadUsage() }
        .onReceive(NotificationCenter.default.publisher(for: .screenMemoryStoreDidChange)) { _ in
            Task { await reloadUsage() }
        }
    }

    private var usageBar: some View {
        let total = max(1.0, Double(usage.totalBytes))
        return GeometryReader { geo in
            HStack(spacing: 1.5) {
                if usage.databaseBytes > 0 {
                    Rectangle().fill(Color.blue.opacity(0.85))
                        .frame(width: max(4, geo.size.width * (Double(usage.databaseBytes) / total)))
                }
                if usage.screenshotBytes > 0 {
                    Rectangle().fill(Color.indigo.opacity(0.8))
                        .frame(width: max(4, geo.size.width * (Double(usage.screenshotBytes) / total)))
                }
                if usage.captureBytes > 0 {
                    Rectangle().fill(Color.teal.opacity(0.8))
                        .frame(width: max(4, geo.size.width * (Double(usage.captureBytes) / total)))
                }
                if usage.screenMemoryFrameBytes > 0 {
                    Rectangle().fill(Color.orange.opacity(0.85))
                        .frame(width: max(4, geo.size.width * (Double(usage.screenMemoryFrameBytes) / total)))
                }
                if usage.localModelBytes > 0 {
                    Rectangle().fill(Color.purple.opacity(0.8))
                        .frame(width: max(4, geo.size.width * (Double(usage.localModelBytes) / total)))
                }
                if usage.cacheBytes > 0 {
                    Rectangle().fill(Color.gray.opacity(0.45))
                        .frame(width: max(4, geo.size.width * (Double(usage.cacheBytes) / total)))
                }
                if usage.totalBytes == 0 {
                    Rectangle().fill(Color.primary.opacity(0.08))
                }
            }
        }
        .frame(height: 7)
        .clipShape(Capsule())
    }

    private func storageLegend(_ title: String, _ value: Int64, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color.opacity(0.85)).frame(width: 7, height: 7)
            Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            Text(formatBytes(value)).font(.system(size: 11.5, weight: .medium, design: .monospaced))
        }
    }

    private func reloadUsage() async {
        isLoading = true
        async let snapshotTask = Task.detached(priority: .utility) {
            StorageManagementService.measureUsage()
        }.value
        async let progressTask = ScreenMemoryStore.shared.indexProgressAsync()
        let (snapshot, progress) = await (snapshotTask, progressTask)
        usage = snapshot
        factCount = progress.factCount
        isLoading = false
    }

    private func clearCaches() {
        let activePaths = Set(FileStagingViewModel.shared.stagedFiles.map {
            URL(fileURLWithPath: $0.fileURL).standardizedFileURL.path
        })
        Task {
            let freed = await Task.detached(priority: .utility) {
                StorageManagementService.clearTemporaryCaches(excluding: activePaths)
            }.value
            statusMessage = freed > 0
                ? L10n.format("已清理临时缓存 %@", formatBytes(freed))
                : L10n.tr("暂无可清理的临时缓存")
            await reloadUsage()
        }
    }

    private func clearScreenMemoryFrames() {
        isClearingFrames = true
        Task {
            do {
                let result = try await ScreenMemoryStore.shared.clearL1FramesOnlyAsync()
                ScreenMemoryCaptureScheduler.refreshDirectoryBytes()
                statusMessage = result.deletedFiles > 0
                    ? L10n.format("已清理 %@ 张回想原图，释放 %@（知识库与文件索引不受影响）", String(result.deletedFiles), formatBytes(result.freedBytes))
                    : L10n.tr("暂无可清理的回想原图")
            } catch {
                statusMessage = L10n.format("清理回想原图失败：%@", error.localizedDescription)
            }
            isClearingFrames = false
            await reloadUsage()
        }
    }

    private func revealModelsDirectory() {
        let dir = AppStoragePaths.localModelsDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    private func compactDatabase() {
        isCompacting = true
        Task {
            do {
                let result = try await Task.detached(priority: .utility) {
                    try DatabaseManager.shared.vacuumAndCheckpoint()
                }.value
                statusMessage = L10n.format("已完成数据库整理：%@ → %@", formatBytes(result.beforeBytes), formatBytes(result.afterBytes))
            } catch {
                statusMessage = L10n.format("数据库整理失败：%@", error.localizedDescription)
            }
            isCompacting = false
            await reloadUsage()
        }
    }
}
