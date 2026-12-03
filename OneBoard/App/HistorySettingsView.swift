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

// MARK: - 本机数据与存储管理（设置 → 应用 → 数据与存储）

struct StorageUsageSnapshot: Equatable, Sendable {
    let databaseBytes: Int64
    let screenshotBytes: Int64
    let captureBytes: Int64
    let cacheBytes: Int64

    var totalBytes: Int64 {
        databaseBytes + screenshotBytes + captureBytes + cacheBytes
    }
}

enum StorageManagementService {
    static func measureUsage() -> StorageUsageSnapshot {
        let dbBytes = DatabaseManager.databaseTotalBytes()
        let screenshotBytes = directoryByteSize(at: AppStoragePaths.screenshotHistoryDir)
        let captureBytes = directoryByteSize(at: AppStoragePaths.networkCaptureDir)
        let cacheBytes = directoryByteSize(at: AppStoragePaths.stagedOutputsDir)
            + directoryByteSize(at: AppStoragePaths.updateDownloadsDir)
        return StorageUsageSnapshot(
            databaseBytes: dbBytes,
            screenshotBytes: screenshotBytes,
            captureBytes: captureBytes,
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
    @State private var usage = StorageUsageSnapshot(databaseBytes: 0, screenshotBytes: 0, captureBytes: 0, cacheBytes: 0)
    @State private var isLoading = true
    @State private var isCompacting = false
    @State private var statusMessage: String?

    private func formatBytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.tr("本机数据"))
                                    .font(.system(size: 14, weight: .semibold))
                                Text(L10n.format("共占用 %@", formatBytes(usage.totalBytes)))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isLoading {
                                ProgressView().controlSize(.small)
                            }
                        }

                        usageBar

                        HStack(spacing: 14) {
                            storageLegend(L10n.tr("主数据库"), usage.databaseBytes, .blue)
                            storageLegend(L10n.tr("截图与录屏"), usage.screenshotBytes, .indigo)
                            storageLegend(L10n.tr("抓包数据"), usage.captureBytes, .teal)
                            storageLegend(L10n.tr("临时缓存"), usage.cacheBytes, .gray)
                        }

                        Divider().opacity(0.45)

                        HStack(spacing: 8) {
                            if let statusMessage {
                                Text(statusMessage)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            Button(L10n.tr("在 Finder 中显示")) {
                                NSWorkspace.shared.activateFileViewerSelecting([AppStoragePaths.applicationSupportRoot])
                            }
                            .buttonStyle(SettingsActionStyle())

                            Button(L10n.tr("清理临时缓存")) {
                                clearCaches()
                            }
                            .buttonStyle(SettingsActionStyle())
                            .disabled(isCompacting)

                            Button(isCompacting ? L10n.tr("正在整理…") : L10n.tr("压缩整理数据库")) {
                                compactDatabase()
                            }
                            .buttonStyle(SettingsActionStyle(prominent: true))
                            .disabled(isCompacting)
                        }
                    }
                    .padding(16)
                }

                SettingsCard {
                    CloudSyncSettingsView()
                }

                Text(L10n.tr("备份只包含设置与配置，不含截图、录屏和抓包内容。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .task { await reloadUsage() }
    }

    private var usageBar: some View {
        let total = max(1.0, Double(usage.totalBytes))
        return GeometryReader { geo in
            HStack(spacing: 2) {
                if usage.databaseBytes > 0 {
                    RoundedRectangle(cornerRadius: 4).fill(Color.blue)
                        .frame(width: max(6, geo.size.width * (Double(usage.databaseBytes) / total)))
                }
                if usage.screenshotBytes > 0 {
                    RoundedRectangle(cornerRadius: 4).fill(Color.indigo)
                        .frame(width: max(6, geo.size.width * (Double(usage.screenshotBytes) / total)))
                }
                if usage.captureBytes > 0 {
                    RoundedRectangle(cornerRadius: 4).fill(Color.teal)
                        .frame(width: max(6, geo.size.width * (Double(usage.captureBytes) / total)))
                }
                if usage.cacheBytes > 0 {
                    RoundedRectangle(cornerRadius: 4).fill(Color.gray.opacity(0.6))
                        .frame(width: max(6, geo.size.width * (Double(usage.cacheBytes) / total)))
                }
                if usage.totalBytes == 0 {
                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08))
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
    }

    private func storageLegend(_ title: String, _ value: Int64, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary)
            Text(formatBytes(value)).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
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
