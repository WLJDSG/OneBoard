import AppKit
import Foundation

/// 应用更新协调器：负责手动/定时检查、6 小时后台调度、休眠唤醒补检与安装流程。
@MainActor
public final class AppUpdateCoordinator: ObservableObject {
    public static let shared = AppUpdateCoordinator()
    public static let autoCheckInterval: TimeInterval = 6 * 3600

    @Published public private(set) var state: AppUpdateState = .idle
    @Published public private(set) var releases: [UpdateRelease] = []
    @Published public private(set) var isLoadingChangelog = false
    @Published public private(set) var changelogError: String?
    @Published public private(set) var lastCheckedAt: Date?
    @Published public var autoCheckEnabled: Bool {
        didSet {
            defaults.set(autoCheckEnabled, forKey: Constants.UserDefaultsKeys.updateAutoCheckEnabled)
            if isSchedulerActive {
                rescheduleNextAutoCheck()
            }
        }
    }

    public let currentVersion: AppVersion

    private let client: GitHubReleaseClientProtocol
    private let installer: AppUpdateInstalling
    private let defaults: UserDefaults
    private let now: () -> Date
    private let onPromptUpdate: @MainActor (AppUpdateCoordinator) -> Void

    private var schedulerTimer: Timer?
    private var startupDelayTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var isSchedulerActive = false
    private var activeInstallTask: Task<Void, Never>?
    private var installID: UUID?

    public convenience init() {
        self.init(
            client: GitHubReleaseClient(),
            installer: AppUpdateInstaller(),
            defaults: .standard,
            currentVersion: AppVersion.current,
            now: Date.init,
            onPromptUpdate: { coordinator in
                UpdatePromptWindowController.shared.show(coordinator: coordinator)
            }
        )
    }

    public init(
        client: GitHubReleaseClientProtocol,
        installer: AppUpdateInstalling,
        defaults: UserDefaults = .standard,
        currentVersion: AppVersion = AppVersion.current,
        now: @escaping () -> Date = Date.init,
        onPromptUpdate: @escaping @MainActor (AppUpdateCoordinator) -> Void = { _ in }
    ) {
        self.client = client
        self.installer = installer
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.now = now
        self.onPromptUpdate = onPromptUpdate

        if defaults.object(forKey: Constants.UserDefaultsKeys.updateAutoCheckEnabled) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = defaults.bool(forKey: Constants.UserDefaultsKeys.updateAutoCheckEnabled)
        }
        let savedTimestamp = defaults.double(forKey: Constants.UserDefaultsKeys.updateLastCheckedAt)
        self.lastCheckedAt = savedTimestamp > 0 ? Date(timeIntervalSince1970: savedTimestamp) : nil
    }

    public var skippedVersion: String? {
        let value = defaults.string(forKey: Constants.UserDefaultsKeys.updateSkippedVersion)
        return (value?.isEmpty == false) ? value : nil
    }

    public var availableRelease: UpdateRelease? {
        if case .updateAvailable(let latest, _) = state {
            return latest
        }
        return nil
    }

    public var incrementalReleases: [UpdateRelease] {
        if case .updateAvailable(_, let incremental) = state {
            return incremental
        }
        return []
    }

    // MARK: - 6 小时自动检查调度

    public func startBackgroundScheduler() {
        guard !isSchedulerActive else { return }
        isSchedulerActive = true

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSystemWake()
            }
        }

        startupDelayTask?.cancel()
        startupDelayTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self, self.isSchedulerActive else { return }
            if self.shouldPerformAutoCheck(at: self.now()) {
                await self.checkForUpdates(manual: false)
            } else {
                self.rescheduleNextAutoCheck()
            }
        }
    }

    public func stopBackgroundScheduler() {
        isSchedulerActive = false
        startupDelayTask?.cancel()
        startupDelayTask = nil
        schedulerTimer?.invalidate()
        schedulerTimer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    public func shouldPerformAutoCheck(at date: Date) -> Bool {
        guard autoCheckEnabled else { return false }
        guard let lastCheckedAt else { return true }
        return date.timeIntervalSince(lastCheckedAt) >= Self.autoCheckInterval
    }

    public func nextAutoCheckDelay(at date: Date) -> TimeInterval? {
        guard autoCheckEnabled else { return nil }
        guard let lastCheckedAt else { return 0 }
        let elapsed = date.timeIntervalSince(lastCheckedAt)
        return max(0, Self.autoCheckInterval - elapsed)
    }

    func handleSystemWake() {
        guard isSchedulerActive, shouldPerformAutoCheck(at: now()) else { return }
        Task { @MainActor in
            await checkForUpdates(manual: false)
        }
    }

    private func rescheduleNextAutoCheck() {
        schedulerTimer?.invalidate()
        schedulerTimer = nil
        guard isSchedulerActive, let delay = nextAutoCheckDelay(at: now()) else { return }
        let interval = max(60, delay)
        schedulerTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isSchedulerActive else { return }
                if self.shouldPerformAutoCheck(at: self.now()) {
                    await self.checkForUpdates(manual: false)
                } else {
                    self.rescheduleNextAutoCheck()
                }
            }
        }
    }

    // MARK: - 检查更新

    public func checkForUpdates(manual: Bool) async {
        switch state {
        case .checking:
            return
        case .downloading, .verifying, .installing:
            if manual { onPromptUpdate(self) }
            return
        default:
            break
        }

        let previousState = state
        if manual {
            state = .checking
        }

        do {
            let fetched = try await client.fetchReleases(bypassCache: manual)
            releases = fetched
            changelogError = nil

            let checkedAt = now()
            lastCheckedAt = checkedAt
            defaults.set(checkedAt.timeIntervalSince1970, forKey: Constants.UserDefaultsKeys.updateLastCheckedAt)

            let evaluated = GitHubReleaseClient.evaluate(currentVersion: currentVersion, releases: fetched)
            if let latest = evaluated.latest {
                state = .updateAvailable(latest: latest, incremental: evaluated.incremental)
                if manual || skippedVersion != latest.version.rawString {
                    onPromptUpdate(self)
                }
            } else {
                state = .upToDate(currentVersion)
            }
        } catch is CancellationError {
            if manual {
                state = previousState
            }
        } catch {
            if manual {
                state = .failed(error.localizedDescription)
            } else {
                state = previousState
            }
        }

        if isSchedulerActive {
            rescheduleNextAutoCheck()
        }
    }

    // MARK: - 历史更新日志

    public func loadChangelogIfNeeded(forceRefresh: Bool = false) async {
        if !forceRefresh && !releases.isEmpty {
            return
        }
        isLoadingChangelog = true
        changelogError = nil
        defer { isLoadingChangelog = false }
        do {
            let fetched = try await client.fetchReleases(bypassCache: forceRefresh)
            releases = fetched
        } catch {
            changelogError = error.localizedDescription
        }
    }

    // MARK: - 更新弹窗交互

    public func startUpdate() {
        guard let release = availableRelease else { return }
        guard activeInstallTask == nil else { return }

        let targetVersion = release.version
        let attempt = UUID()
        installID = attempt
        state = .downloading(version: targetVersion, progress: 0, downloadedBytes: 0, totalBytes: max(release.dmgAsset?.size ?? 0, 0))

        activeInstallTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.installID = nil
                self.activeInstallTask = nil
            }
            do {
                try await self.installer.install(release: release) { [weak self] stage in
                    Task { @MainActor [weak self] in
                        guard let self, self.installID == attempt else { return }
                        switch stage {
                        case .downloading(let progress, let downloaded, let total):
                            guard case .downloading(_, _, let previous, _) = self.state, downloaded >= previous else { return }
                            self.state = .downloading(
                                version: targetVersion,
                                progress: progress,
                                downloadedBytes: downloaded,
                                totalBytes: total
                            )
                        case .verifying:
                            guard case .downloading = self.state else { return }
                            self.state = .verifying(targetVersion)
                        case .installing:
                            self.state = .installing(targetVersion)
                        }
                    }
                }
                self.state = .installing(targetVersion)
            } catch AppUpdateInstallError.downloadCancelled {
                let incremental = GitHubReleaseClient.evaluate(currentVersion: self.currentVersion, releases: self.releases).incremental
                self.state = .updateAvailable(latest: release, incremental: incremental.isEmpty ? [release] : incremental)
            } catch {
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    public func cancelDownload() {
        installer.cancelCurrentDownload()
    }

    public func remindLater() {
        // 保持当前可用版本状态，下次 6 小时周期到来时再提醒
        defaults.removeObject(forKey: Constants.UserDefaultsKeys.updateSkippedVersion)
    }

    public func skipAvailableVersion() {
        guard let release = availableRelease else { return }
        defaults.set(release.version.rawString, forKey: Constants.UserDefaultsKeys.updateSkippedVersion)
    }

    public func openReleasePage() {
        let targetURL = availableRelease?.releasePageURL
            ?? releases.first?.releasePageURL
            ?? URL(string: "https://github.com/\(GitHubReleaseClient.defaultRepository)/releases")!
        NSWorkspace.shared.open(targetURL)
    }
}
