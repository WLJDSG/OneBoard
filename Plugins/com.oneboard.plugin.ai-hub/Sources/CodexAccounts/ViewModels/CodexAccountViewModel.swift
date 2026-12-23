import Foundation

@MainActor
final class CodexAccountViewModel: ObservableObject {
    static let shared = CodexAccountViewModel(startsAutomaticStatusRefresh: true)

    @Published private(set) var profiles: [CodexAccountProfile] = []
    @Published private(set) var activeAccountID: UUID?
    @Published private(set) var pendingAccountID: UUID?
    @Published private(set) var isCodexRunning = false
    @Published private(set) var hasCurrentAuthCache = false
    @Published private(set) var isSwitching = false
    @Published private(set) var isAuthorizing = false
    @Published private(set) var refreshingAccountIDs: Set<UUID> = []
    @Published private(set) var authorizationURL: URL?
    @Published var statusMessage: String?

    private let service: CodexAccountService
    private let oauthAuthorizer: CodexOAuthAuthorizing
    private let browserOpener: CodexOAuthBrowserOpening
    private var pageStatusRefreshTask: Task<Void, Never>?
    private var statusRefreshTask: Task<Void, Never>?

    init(
        service: CodexAccountService? = nil,
        oauthAuthorizer: CodexOAuthAuthorizing? = nil,
        browserOpener: CodexOAuthBrowserOpening? = nil,
        startsAutomaticStatusRefresh: Bool = false
    ) {
        self.service = service ?? CodexAccountService()
        self.oauthAuthorizer = oauthAuthorizer ?? SystemCodexOAuthAuthorizer()
        self.browserOpener = browserOpener ?? SystemCodexOAuthBrowserOpener()
        refreshState()
        if startsAutomaticStatusRefresh {
            statusRefreshTask = Task { [weak self] in
                await self?.runAccountStatusRefreshLoop()
            }
        }
    }

    var activeProfile: CodexAccountProfile? {
        profiles.first { $0.id == activeAccountID }
    }

    var pendingProfile: CodexAccountProfile? {
        profiles.first { $0.id == pendingAccountID }
    }

    private(set) var lastAuthorizedAccountID: UUID?

    @discardableResult
    func authorizeAccount(email: String? = nil) async -> Bool {
        guard !isAuthorizing else { return false }
        let trimmedEmail = email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedEmail.isEmpty && !trimmedEmail.contains("@") {
            statusMessage = CodexAccountError.invalidEmail.localizedDescription
            return false
        }

        isAuthorizing = true
        authorizationURL = nil
        statusMessage = "正在准备 Codex 官方授权页…"
        defer { isAuthorizing = false }
        do {
            let oauthSession = try await oauthAuthorizer.beginAuthorization()
            authorizationURL = oauthSession.authorizationURL
            statusMessage = "请在浏览器中完成 Codex 授权"
            guard browserOpener.open(oauthSession.authorizationURL) else {
                throw CodexAccountError.oauthAuthorizationFailed("无法打开默认浏览器")
            }
            let credential = try await oauthAuthorizer.waitForAuthorization(session: oauthSession)
            let profile = try service.saveAuthorizedAccount(
                requestedEmail: trimmedEmail.isEmpty ? nil : trimmedEmail,
                credential: credential
            )
            lastAuthorizedAccountID = profile.id
            authorizationURL = nil
            statusMessage = "已授权并保存 \(profile.title)"
            refreshState()
            await refreshAccountStatus(id: profile.id)
            return true
        } catch {
            oauthAuthorizer.cancel()
            statusMessage = error.localizedDescription
            return false
        }
    }

    func cancelAuthorization() {
        oauthAuthorizer.cancel()
        authorizationURL = nil
        isAuthorizing = false
        statusMessage = "已取消 Codex 授权"
    }

    func updateProfile(id: UUID, title: String) {
        do {
            try service.updateProfile(id: id, title: title)
            statusMessage = "账号名称已更新"
            refreshState()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func refreshActiveAuthCache() {
        do {
            try service.refreshActiveAuthCache()
            statusMessage = "已更新当前账号的登录凭据"
            refreshState()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    /// 页面只触发刷新；任务由账号模型持有，切换设置页不会取消网络请求。
    func refreshStatusesInBackground(skipFreshSeconds: TimeInterval = 60) {
        guard pageStatusRefreshTask == nil else { return }
        let now = Date()
        let dueProfiles = profiles.filter { profile in
            guard skipFreshSeconds > 0 else { return true }
            guard let status = profile.status else { return true }
            if let r5 = status.fiveHour?.resetAt, r5 <= now, status.fetchedAt < r5 { return true }
            if let rw = status.weekly?.resetAt, rw <= now, status.fetchedAt < rw { return true }
            return now.timeIntervalSince(status.fetchedAt) >= skipFreshSeconds
        }
        guard !dueProfiles.isEmpty else { return }
        pageStatusRefreshTask = Task { [weak self] in
            guard let self else { return }
            defer { pageStatusRefreshTask = nil }
            for profile in dueProfiles {
                guard !Task.isCancelled else { return }
                await refreshAccountStatus(id: profile.id)
            }
        }
    }

    func refreshAllAccountStatuses() async {
        guard refreshingAccountIDs.isEmpty else { return }
        for profile in profiles {
            guard !Task.isCancelled else { return }
            await refreshAccountStatus(id: profile.id)
        }
    }

    func refreshAccountStatus(id: UUID) async {
        guard refreshingAccountIDs.insert(id).inserted else { return }
        defer {
            refreshingAccountIDs.remove(id)
            refreshState()
        }
        do {
            _ = try await service.refreshAccountStatus(id: id)
        } catch {
            // 取消静默返回；真实错误已保存在对应账号行，不能污染页面操作状态。
        }
    }

    func runAccountStatusRefreshLoop() async {
        while !Task.isCancelled {
            await refreshAllAccountStatuses()
            try? await Task.sleep(for: .seconds(900))
        }
    }

    deinit {
        statusRefreshTask?.cancel()
        pageStatusRefreshTask?.cancel()
    }

    func deleteAccount(id: UUID) {
        do {
            try service.deleteAccount(id: id)
            statusMessage = "账号及其数据库凭据已删除"
            refreshState()
            AIModelSwitcherViewModel.shared.removeCodexOfficialProfiles(forAccountID: id)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func reorderAccounts(_ ids: [UUID]) {
        service.reorderAccounts(ids)
        refreshState()
    }

    func moveAccount(_ sourceID: UUID, before targetID: UUID) {
        service.moveAccount(sourceID, before: targetID)
        refreshState()
    }

    @discardableResult
    func requestSwitch(id: UUID) async -> String {
        guard !isSwitching else { return statusMessage ?? "Codex 账号正在切换" }
        isSwitching = true
        pendingAccountID = id
        statusMessage = "正在退出 Codex 并切换账号…"
        do {
            let outcome = try await service.requestSwitch(to: id)
            apply(outcome)
            refreshState()
        } catch {
            statusMessage = error.localizedDescription
            refreshState()
        }
        isSwitching = false
        return statusMessage ?? "Codex 账号状态已更新"
    }

    func refreshState() {
        profiles = service.profiles
        activeAccountID = service.activeAccountID
        pendingAccountID = service.pendingAccountID
        isCodexRunning = service.isCodexRunning
        hasCurrentAuthCache = service.hasCurrentAuthCache
        if NSClassFromString("XCTestCase") == nil {
            WidgetSnapshotPublisher.shared.publishQuotas()
        }
    }

    private func apply(_ outcome: CodexAccountSwitchOutcome) {
        switch outcome {
        case .alreadyActive:
            statusMessage = "已经是当前账号"
        case .switched:
            statusMessage = "账号已切换，Codex 已重新打开"
        }
    }
}
