import Foundation
import AppKit

@MainActor
final class CloudSyncViewModel: ObservableObject {
    static let shared = CloudSyncViewModel()

    @Published private(set) var isSyncing = false
    @Published private(set) var statusMessage = "尚未同步"
    @Published private(set) var errorMessage: String?
    @Published private(set) var lastSync: Date?
    @Published private(set) var backupFolderDisplayPath: String?
    @Published var pendingConflict: PendingCloudSyncConflict?
    private var pollingTask: Task<Void, Never>?

    private static let lastSyncedRemoteModifiedAtKey = "icloud_last_synced_remote_modified_at"

    private let service: ConfigurationSyncService?
    private var observers: [NSObjectProtocol] = []
    private var scheduledTask: Task<Void, Never>?
    private var isApplyingRemote = false
    private var defaultsFingerprint = Data()
    private var needsRestore = false
    private var explicitRestore = false
    private var synchronizationInProgress = false

    init(service: ConfigurationSyncService? = nil) {
        self.service = service
        lastSync = UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.iCloudLastSync) as? Date
        defaultsFingerprint = Self.makeDefaultsFingerprint()
        refreshBackupFolderDisplay()
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.preferencesDidChange() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .oneBoardPrivateConfigurationDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleSynchronization() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .folderAuthorizationChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshBackupFolderDisplay() }
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Constants.UserDefaultsKeys.iCloudSyncEnabled)
    }

    var isAvailable: Bool {
        true
    }

    func refreshBackupFolderDisplay() {
        backupFolderDisplayPath = FolderAccessStore().savedURL(.iCloud).map(ICloudBackupStore.displayPath(for:))
    }

    func disconnectBackupFolder() {
        FolderAccessStore().remove(.iCloud)
        setEnabled(false)
        errorMessage = nil
        refreshBackupFolderDisplay()
        NotificationCenter.default.post(name: .folderAuthorizationChanged, object: nil)
    }

    private func configuredService() throws -> ConfigurationSyncService {
        if let service { return service }
        let access = try FolderAccessStore().resolve(.iCloud)
        let directory = ICloudBackupStore.resolvedBackupDirectory(from: access.url)
        return ConfigurationSyncService(cloud: ICloudBackupStore(directory: directory, authorization: access))
    }

    func restoreBackup() {
        guard !synchronizationInProgress, pendingConflict == nil, !explicitRestore else { return }
        explicitRestore = true
        needsRestore = true
        Task { await synchronize(preferRemote: true) }
    }

    private func completeRestore() {
        guard explicitRestore else { return }
        explicitRestore = false
        UserDefaults.standard.set(true, forKey: Constants.UserDefaultsKeys.iCloudSyncEnabled)
        startPolling()
    }

    func revealBackup() {
        do {
            let access = try FolderAccessStore().resolve(.iCloud)
            let directory = ICloudBackupStore.resolvedBackupDirectory(from: access.url)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            errorMessage = nil
            withExtendedLifetime(access) {
                if !NSWorkspace.shared.open(directory) {
                    errorMessage = "Finder 无法打开备份文件夹：" + directory.path
                    statusMessage = errorMessage!
                }
            }
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = error.localizedDescription
        }
    }

    private func startPolling() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 120_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.synchronize(showProgress: false)
            }
        }
    }

    func folderAuthorizationDidChange() {
        refreshBackupFolderDisplay()
        guard isEnabled else { return }
        startPolling()
        Task { await synchronize(preferRemote: lastSync == nil) }
    }

    func startIfEnabled() {
        // 不再自动扫描尚未授权的 iCloud 目录。重装恢复由用户明确触发。
        guard isEnabled else { return }
        guard service != nil || FolderAccessStore().hasRecord(.iCloud) else {
            statusMessage = FolderAccessError.required("iCloud Drive").localizedDescription
            return
        }
        guard pollingTask == nil else { return }
        startPolling()
        Task { await synchronize(preferRemote: lastSync == nil, showProgress: false) }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Constants.UserDefaultsKeys.iCloudSyncEnabled)
        statusMessage = enabled ? "正在连接 iCloud…" : "同步已关闭，本地配置会保留"
        guard enabled else {
            needsRestore = false
            explicitRestore = false
            scheduledTask?.cancel()
            pollingTask?.cancel()
            pollingTask = nil
            return
        }
        startPolling()
        Task { await synchronize(preferRemote: lastSync == nil) }
    }

    func syncNow() {
        guard isEnabled else { return }
        Task { await synchronize() }
    }

    private func preferencesDidChange() {
        guard isEnabled, !isApplyingRemote else { return }
        let fingerprint = Self.makeDefaultsFingerprint()
        guard fingerprint != defaultsFingerprint else { return }
        defaultsFingerprint = fingerprint
        let now = Date()
        if let previous = UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.iCloudLastLocalChange) as? Date,
           now.timeIntervalSince(previous) < 0.25 { return }
        UserDefaults.standard.set(now, forKey: Constants.UserDefaultsKeys.iCloudLastLocalChange)
        scheduleSynchronization()
    }

    private func scheduleSynchronization() {
        guard isEnabled, !isApplyingRemote else { return }
        scheduledTask?.cancel()
        scheduledTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.synchronize(showProgress: false)
        }
    }

    func synchronize(preferRemote: Bool = false, showProgress: Bool = true) async {
        guard isEnabled || explicitRestore, !synchronizationInProgress, pendingConflict == nil else { return }
        needsRestore = needsRestore || preferRemote
        synchronizationInProgress = true
        if showProgress { isSyncing = true }
        if showProgress { statusMessage = explicitRestore ? "正在恢复配置…" : "正在备份配置…" }
        isApplyingRemote = true
        defer { isApplyingRemote = false; synchronizationInProgress = false; if showProgress { isSyncing = false } }
        do {
            let syncService = try configuredService()
            let mode: ConfigurationSyncService.BackupMode = explicitRestore ? .restore : (needsRestore ? .initial : .save)
            let baselineRemote = UserDefaults.standard.object(forKey: Self.lastSyncedRemoteModifiedAtKey) as? Date
            let lastLocalChange = UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.iCloudLastLocalChange) as? Date

            if let conflict = try await syncService.inspectConflict(
                lastSyncedRemoteModifiedAt: baselineRemote,
                lastLocalChangeAt: lastLocalChange,
                preferRemote: mode != .save
            ) {
                needsRestore = false
                pendingConflict = PendingCloudSyncConflict(
                    local: conflict.local,
                    remote: conflict.remote,
                    localInfo: ConfigurationSyncService.makeConflictInfo(for: conflict.local),
                    remoteInfo: ConfigurationSyncService.makeConflictInfo(for: conflict.remote)
                )
                statusMessage = "检测到云端与本机配置存在差异，等待确认"
                return
            }

            guard isEnabled || explicitRestore else { return }
            let (date, restoring) = try await syncService.backup(mode: mode)
            if service == nil, let access = try? FolderAccessStore().resolve(.iCloud) {
                let backupDir = ICloudBackupStore.resolvedBackupDirectory(from: access.url)
                let localAntigravity = {
                    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
                    let dir = appSupport.appendingPathComponent("OneBoard/antigravity-accounts", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    return dir
                }()
                await Task.detached(priority: .utility) {
                    withExtendedLifetime(access) {
                        if restoring {
                            ICloudBackupStore.restoreAntigravityAccounts(from: backupDir, to: localAntigravity)
                        } else {
                            ICloudBackupStore.mirrorAntigravityAccounts(from: localAntigravity, to: backupDir)
                        }
                    }
                }.value
            }
            needsRestore = false
            completeRestore()
            errorMessage = nil
            defaultsFingerprint = Self.makeDefaultsFingerprint()
            let snapshot = try? await syncService.makeLocalSnapshot()
            UserDefaults.standard.set(snapshot?.modifiedAt ?? date, forKey: Self.lastSyncedRemoteModifiedAtKey)
            if lastSync != date {
                lastSync = date
                UserDefaults.standard.set(date, forKey: Constants.UserDefaultsKeys.iCloudLastSync)
            }
            let message = restoring ? "已恢复 iCloud 配置备份" : "备份已完成"
            if statusMessage != message { statusMessage = message }
        } catch {
            if explicitRestore {
                explicitRestore = false
                needsRestore = false
            }
            errorMessage = error.localizedDescription
            statusMessage = error.localizedDescription
        }
    }

    func resolveConflict(_ choice: ConfigurationConflictChoice) async {
        guard let conflict = pendingConflict, !synchronizationInProgress else { return }
        synchronizationInProgress = true
        isSyncing = true
        isApplyingRemote = true
        defer {
            isApplyingRemote = false
            synchronizationInProgress = false
            isSyncing = false
        }
        do {
            let syncService = try configuredService()
            let resultSnapshot: ConfigurationSnapshot
            switch choice {
            case .smartMerge:
                let merged = ConfigurationSyncService.merge(local: conflict.local, remote: conflict.remote)
                try await syncService.apply(merged)
                try await syncService.saveMerged(merged)
                resultSnapshot = merged
            case .useRemote:
                try await syncService.apply(conflict.remote)
                resultSnapshot = conflict.remote
            case .useLocal:
                try await syncService.saveMerged(conflict.local)
                resultSnapshot = conflict.local
            }

            if service == nil, let access = try? FolderAccessStore().resolve(.iCloud) {
                let backupDir = ICloudBackupStore.resolvedBackupDirectory(from: access.url)
                let localAntigravity = AppStoragePaths.antigravityAccountsDir
                try? FileManager.default.createDirectory(at: localAntigravity, withIntermediateDirectories: true)
                await Task.detached(priority: .utility) {
                    withExtendedLifetime(access) {
                        switch choice {
                        case .smartMerge:
                            ICloudBackupStore.restoreAntigravityAccounts(from: backupDir, to: localAntigravity)
                            ICloudBackupStore.mirrorAntigravityAccounts(from: localAntigravity, to: backupDir)
                        case .useRemote:
                            ICloudBackupStore.restoreAntigravityAccounts(from: backupDir, to: localAntigravity)
                        case .useLocal:
                            ICloudBackupStore.mirrorAntigravityAccounts(from: localAntigravity, to: backupDir)
                        }
                    }
                }.value
            }

            pendingConflict = nil
            completeRestore()
            errorMessage = nil
            defaultsFingerprint = Self.makeDefaultsFingerprint()
            let now = Date()
            lastSync = now
            UserDefaults.standard.set(now, forKey: Constants.UserDefaultsKeys.iCloudLastSync)
            UserDefaults.standard.set(resultSnapshot.modifiedAt, forKey: Self.lastSyncedRemoteModifiedAtKey)
            statusMessage = "已按所选策略完成同步"
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = error.localizedDescription
        }
    }

    func dismissConflict() {
        explicitRestore = false
        pendingConflict = nil
    }

    private static func makeDefaultsFingerprint() -> Data {
        let standard = (try? ConfigurationSnapshotCodec.encodeDefaults(.standard, keys: ConfigurationSnapshotCodec.standardKeys)) ?? Data()
        let shared = (try? ConfigurationSnapshotCodec.encodeDefaults(UserDefaults(suiteName: Constants.appGroupIdentifier) ?? .standard, keys: ConfigurationSnapshotCodec.sharedKeys)) ?? Data()
        return standard + shared
    }
}
