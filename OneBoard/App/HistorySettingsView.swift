import OneBoardCore
import SwiftUI

/// 剪贴板与截图/录屏历史的保留策略设置页（按已启用插件动态显隐各区块）。
struct HistorySettingsView: View {
    var recordings = false
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    var body: some View {
        let _ = themeManager.revision
        let density = themeManager.resolvedStyle.density
        let layout = themeManager.resolvedLayout.contentLayout

        ScrollView {
            Group {
                if layout == .twoColumn {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 18, alignment: .top),
                            GridItem(.flexible(), spacing: 18, alignment: .top),
                        ],
                        alignment: .leading,
                        spacing: density.sectionSpacing
                    ) {
                        historySections
                    }
                } else {
                    VStack(alignment: .leading, spacing: density.sectionSpacing) {
                        historySections
                    }
                }
            }
            .padding(.horizontal, density.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
    }

    @ViewBuilder
    private var historySections: some View {
        if !recordings && pluginRegistry.isActive(OneBoardPluginID.clipboard) {
            PluginSlotHostView(pluginID: OneBoardPluginID.clipboard, slot: "settings.history.clipboard")
        }

        if recordings && (pluginRegistry.isActive(OneBoardPluginID.screenshot)
            || pluginRegistry.isActive(OneBoardPluginID.screenRecording)) {
            PluginSlotHostView(pluginID: OneBoardPluginID.screenshot, slot: "settings.history.screenshot")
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
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    @AppStorage(Constants.UserDefaultsKeys.iCloudIncludeKnowledgeBase) private var includeKnowledgeBase = false
    @State private var usage = StorageUsageSnapshot(
        databaseBytes: 0,
        screenshotBytes: 0,
        captureBytes: 0,
        screenMemoryFrameBytes: 0,
        localModelBytes: 0,
        cacheBytes: 0
    )
    @State private var isLoading = true
    @State private var isCompacting = false
    @State private var isClearingFrames = false
    @State private var confirmClearFrames = false
    @State private var statusMessage: String?

    private var showRecallStorage: Bool {
        pluginRegistry.isActive(OneBoardPluginID.screenMemory) || usage.screenMemoryFrameBytes > 0
    }

    private var showScreenshotStorage: Bool {
        pluginRegistry.isActive(OneBoardPluginID.screenshot)
            || pluginRegistry.isActive(OneBoardPluginID.screenRecording)
            || usage.screenshotBytes > 0
    }

    private var showCaptureStorage: Bool {
        pluginRegistry.isActive(OneBoardPluginID.networkCapture) || usage.captureBytes > 0
    }

    private var showLocalModelStorage: Bool {
        pluginRegistry.isActive(OneBoardPluginID.localIntelligence) || pluginRegistry.isActive(OneBoardPluginID.screenMemory) || usage.localModelBytes > 0
    }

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
                        if showScreenshotStorage {
                            storageLegend(L10n.tr("截图与录屏"), usage.screenshotBytes, .indigo)
                        }
                        if showCaptureStorage {
                            storageLegend(L10n.tr("抓包数据"), usage.captureBytes, .teal)
                        }
                        if showRecallStorage {
                            storageLegend(L10n.tr("回想原图"), usage.screenMemoryFrameBytes, .orange)
                        }
                        if showLocalModelStorage {
                            storageLegend(L10n.tr("本地模型"), usage.localModelBytes, .purple)
                        }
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
                    Button(L10n.tr("打开目录")) {
                        NSWorkspace.shared.activateFileViewerSelecting([AppStoragePaths.applicationSupportRoot])
                    }
                    .buttonStyle(SettingsActionStyle())

                    Button(L10n.tr("清理缓存")) {
                        clearCaches()
                    }
                    .buttonStyle(SettingsActionStyle())
                    .disabled(isCompacting || isClearingFrames)

                    if showRecallStorage {
                        Button(isClearingFrames ? L10n.tr("清理中…") : L10n.tr("清理回想原图")) {
                            confirmClearFrames = true
                        }
                        .buttonStyle(SettingsActionStyle())
                        .disabled(isClearingFrames || usage.screenMemoryFrameBytes == 0)
                    }

                    Spacer(minLength: 8)

                    Button(isCompacting ? L10n.tr("整理中…") : L10n.tr("整理数据库")) {
                        compactDatabase()
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(isCompacting || isClearingFrames)
                }
            } header: {
                Text(L10n.tr("本机数据"))
            }

            // MARK: - iCloud 备份
            Section {
                CloudSyncSettingsView(embeddedInSettingsForm: true)
            } header: {
                Text(L10n.tr("iCloud 备份"))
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
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("OneBoardScreenMemoryStoreDidChange"))) { _ in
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
        let snapshot = await Task.detached(priority: .utility) {
            StorageManagementService.measureUsage()
        }.value
        usage = snapshot
        isLoading = false
    }

    private func clearCaches() {
        let activePaths: Set<String> = []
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
            if let json = InstalledPluginStore.shared.performAction(
                forPluginID: OneBoardPluginID.screenMemory,
                action: "clearFrames"
            ),
               let data = json.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let deleted = dict["deletedFiles"] as? Int ?? 0
                let freed = dict["freedBytes"] as? Int64 ?? 0
                statusMessage = deleted > 0
                    ? L10n.format("已清理 %@ 张回想原图，释放 %@（知识库与文件索引不受影响）", String(deleted), formatBytes(freed))
                    : L10n.tr("暂无可清理的回想原图")
            } else {
                let dir = AppStoragePaths.screenMemoryFramesDir
                let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
                var deleted = 0
                var freed: Int64 = 0
                for file in files {
                    let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    if (try? FileManager.default.removeItem(at: file)) != nil {
                        deleted += 1
                        freed += size
                    }
                }
                statusMessage = deleted > 0
                    ? L10n.format("已清理 %@ 张回想原图，释放 %@（知识库与文件索引不受影响）", String(deleted), formatBytes(freed))
                    : L10n.tr("暂无可清理的回想原图")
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
