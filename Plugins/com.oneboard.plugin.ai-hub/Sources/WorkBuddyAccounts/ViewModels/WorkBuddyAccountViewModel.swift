import Foundation
import AppKit

@MainActor
final class WorkBuddyAccountViewModel: ObservableObject {
    static let shared = WorkBuddyAccountViewModel(startsAutoCheckinLoop: true)

    @Published private(set) var profiles: [WorkBuddyAccountProfile] = []
    @Published private(set) var activeAccountID: UUID?
    @Published var autoCheckinEnabled: Bool = true {
        didSet {
            if service.autoCheckinEnabled != autoCheckinEnabled {
                service.autoCheckinEnabled = autoCheckinEnabled
            }
        }
    }
    @Published private(set) var isAdding = false
    @Published private(set) var isSwitching = false
    @Published private(set) var checkingInIDs: Set<UUID> = []
    @Published var statusMessage: String?
    @Published var toastMessage: String?
    @Published private(set) var isDeviceLoggingIn = false
    @Published private(set) var deviceLoginMessage: String?
    @Published private(set) var deviceLoginURL: URL?

    private let service: WorkBuddyAccountService
    private let browserOpener: @Sendable (URL) -> Bool
    private let deviceLoginCancellation = DeviceLoginCancellation()
    private var autoCheckinTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var lastStatusesRefreshAt: Date?

    init(
        service: WorkBuddyAccountService? = nil,
        browserOpener: (@Sendable (URL) -> Bool)? = nil,
        startsAutoCheckinLoop: Bool = false
    ) {
        self.service = service ?? WorkBuddyAccountService()
        self.browserOpener = browserOpener ?? { NSWorkspace.shared.open($0) }
        refreshState()
        if startsAutoCheckinLoop {
            autoCheckinTask = Task { [weak self] in
                await self?.runDailyAutoCheckinLoop()
            }
        }
    }

    var activeProfile: WorkBuddyAccountProfile? {
        profiles.first { $0.id == activeAccountID } ?? profiles.first
    }

    @discardableResult
    func addAccount(title: String, credentialInput: String, baseURL: String) async -> Bool {
        guard !isAdding else { return false }
        isAdding = true
        statusMessage = nil
        defer { isAdding = false }
        do {
            let profile = try await service.addAccount(
                title: title,
                credentialInput: credentialInput,
                baseURL: baseURL
            )
            refreshState()
            if autoCheckinEnabled, profile.checkinStatus?.todayCheckedIn != true {
                await checkInAccount(id: profile.id)
            }
            statusMessage = L10n.format("已保存 WorkBuddy 账号 %@", profile.displayTitle)
            return true
        } catch {
            statusMessage = error.localizedDescription
            return false
        }
    }

    /// 网页授权登录（设备码）：打开官方登录页，等待用户在浏览器完成登录后自动保存凭据。
    /// 这是长时间挂起的操作（等用户扫码），调用方应在 sheet 中展示进度并允许取消。
    @discardableResult
    func addAccountWithDeviceLogin(title: String = "") async -> Bool {
        guard !isDeviceLoggingIn else { return false }
        isDeviceLoggingIn = true
        deviceLoginCancellation.reset()
        statusMessage = nil
        deviceLoginMessage = L10n.tr("正在准备 WorkBuddy 登录页…")
        defer {
            isDeviceLoggingIn = false
            deviceLoginMessage = nil
            deviceLoginURL = nil
        }

        do {
            let session = try await service.beginDeviceLogin()
            deviceLoginURL = session.authorizationURL
            guard browserOpener(session.authorizationURL) else {
                throw WorkBuddyDeviceAuthError.loginFailed(L10n.tr("无法打开默认浏览器"))
            }
            deviceLoginMessage = L10n.tr("请在浏览器中完成登录，完成后将自动添加账号…")

            let profile = try await service.completeDeviceLogin(
                session: session,
                title: title,
                isCancelled: { [cancellation = deviceLoginCancellation] in
                    Task.isCancelled || cancellation.isCancelled
                },
                onProgress: { [weak self] message in
                    Task { @MainActor [weak self] in
                        self?.deviceLoginMessage = message
                    }
                }
            )
            refreshState()
            if autoCheckinEnabled, profile.checkinStatus?.todayCheckedIn != true {
                await checkInAccount(id: profile.id)
            }
            statusMessage = L10n.format("已通过网页登录添加 %@", profile.displayTitle)
            return true
        } catch is CancellationError {
            statusMessage = L10n.tr("已取消 WorkBuddy 网页登录")
            return false
        } catch {
            statusMessage = error.localizedDescription
            return false
        }
    }

    func cancelDeviceLogin() {
        deviceLoginCancellation.cancel()
        statusMessage = L10n.tr("正在取消 WorkBuddy 网页登录…")
    }

    func resetDeviceLoginState() {
        deviceLoginCancellation.reset()
    }

    func updateProfile(id: UUID, title: String) {
        do {
            try service.updateProfile(id: id, title: title)
            refreshState()
            statusMessage = L10n.tr("账号名称已更新")
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func deleteAccount(id: UUID) {
        do {
            try service.deleteAccount(id: id)
            refreshState()
            statusMessage = L10n.tr("已删除 WorkBuddy 账号")
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func reorderAccounts(_ ids: [UUID]) {
        service.reorderAccounts(ids)
        refreshState()
    }

    @discardableResult
    func switchAccount(id: UUID) async -> String {
        guard !isSwitching else { return L10n.tr("正在切换，请稍后重试") }
        isSwitching = true
        defer {
            isSwitching = false
            refreshState()
        }
        do {
            try await service.switchAccount(id: id)
            let name = service.profiles.first(where: { $0.id == id })?.displayTitle ?? "WorkBuddy"
            let message = L10n.format("已切换为 %@", name)
            statusMessage = message
            return message
        } catch {
            let message = error.localizedDescription
            statusMessage = message
            return message
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    func checkInAccount(id: UUID) async {
        guard checkingInIDs.insert(id).inserted else { return }
        defer {
            checkingInIDs.remove(id)
            refreshState()
        }
        do {
            let updated = try await service.performCheckin(id: id)
            let credit = updated.checkinStatus?.todayCredit ?? 100
            showToast(L10n.format("签到成功 +%@ 积分", String(credit)))
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func refreshStatus(id: UUID) async {
        guard checkingInIDs.insert(id).inserted else { return }
        defer {
            checkingInIDs.remove(id)
            refreshState()
        }
        _ = try? await service.refreshCheckinStatus(id: id)
    }

    func refreshAllStatuses() async {
        lastStatusesRefreshAt = Date()
        for profile in profiles {
            await refreshStatus(id: profile.id)
        }
    }

    func refreshStatusesIfStale(maxAge: TimeInterval = 300) async {
        guard !profiles.isEmpty else { return }
        if maxAge > 0, let last = lastStatusesRefreshAt, Date().timeIntervalSince(last) < maxAge {
            return
        }
        await refreshAllStatuses()
    }

    @discardableResult
    func importLocalDesktopAccount() async -> Bool {
        guard !isAdding else { return false }
        isAdding = true
        statusMessage = nil
        defer { isAdding = false }
        do {
            let profile = try await service.importLocalDesktopAccount()
            refreshState()
            statusMessage = L10n.format("已导入本机 WorkBuddy 账号 %@", profile.displayTitle)
            return true
        } catch {
            statusMessage = error.localizedDescription
            return false
        }
    }

    func runDailyAutoCheckinIfNeeded() async {
        guard autoCheckinEnabled, !profiles.isEmpty else { return }
        let todayKey = WorkBuddyAccountProfile.todayDateKey()
        for profile in profiles {
            guard !Task.isCancelled else { break }
            if profile.checkinStatus?.checkedInDateKey == todayKey,
               profile.checkinStatus?.todayCheckedIn == true {
                continue
            }
            await checkInAccount(id: profile.id)
        }
    }

    /// 用户手动点击「立即签到」：无论自动签到开关与今日状态，始终以 Toast 给出明确结果。
    func manualCheckInAll() async {
        guard !profiles.isEmpty else {
            showToast(L10n.tr("请先添加 WorkBuddy 账号"))
            return
        }
        let todayKey = WorkBuddyAccountProfile.todayDateKey()
        var performedAny = false
        for profile in profiles {
            guard !Task.isCancelled else { break }
            if profile.checkinStatus?.checkedInDateKey == todayKey,
               profile.checkinStatus?.todayCheckedIn == true {
                continue
            }
            performedAny = true
            await checkInAccount(id: profile.id)
        }
        if !performedAny {
            await refreshAllStatuses()
            showToast(L10n.tr("今日已签到，无需重复签到"))
        }
    }

    func refreshState() {
        profiles = service.profiles
        activeAccountID = service.activeAccountID
        autoCheckinEnabled = service.autoCheckinEnabled
        if NSClassFromString("XCTestCase") == nil {
            WidgetSnapshotPublisher.shared.publishQuotas()
        }
    }

    private func runDailyAutoCheckinLoop() async {
        try? await Task.sleep(for: .seconds(5))
        while !Task.isCancelled {
            // 保持原有签到时机，再刷新签到/额度状态；小组件依赖这次刷新写入最新额度快照。
            await runDailyAutoCheckinIfNeeded()
            await refreshAllStatuses()
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    deinit {
        autoCheckinTask?.cancel()
    }
}

/// 跨 actor 共享的取消标志：waitForToken 的 @Sendable 闭包每轮轮询检查它。
private final class DeviceLoginCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    func cancel() {
        lock.withLock { cancelled = true }
    }

    func reset() {
        lock.withLock { cancelled = false }
    }
}
