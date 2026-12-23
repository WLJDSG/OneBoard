import AppKit
import Foundation

@MainActor
final class GeminiAccountViewModel: ObservableObject {
    static let shared = GeminiAccountViewModel(startsAutomaticStatusRefresh: true)

    @Published private(set) var profiles: [GeminiAccountProfile] = []
    @Published private(set) var activeAccountID: UUID?
    @Published private(set) var hasLocalCLICredentials = false
    @Published private(set) var isSwitching = false
    @Published private(set) var isAuthorizing = false
    @Published private(set) var refreshingAccountIDs: Set<UUID> = []
    @Published private(set) var authorizationURL: URL?
    @Published var statusMessage: String?

    @Published private(set) var antigravityCLIPath: String?
    @Published private(set) var antigravityQuota: AntigravityQuotaSnapshot?
    @Published private(set) var antigravityAuthRequired = false
    @Published private(set) var antigravityStatusError: String?
    @Published private(set) var isInstallingAntigravityCLI = false
    @Published private(set) var isLoggingInAntigravityCLI = false
    @Published private(set) var isRefreshingAntigravityQuota = false
    @Published private(set) var isRefreshingAll = false
    @Published private(set) var antigravityAuthorizationURL: URL?

    var isAntigravityCLIInstalled: Bool { antigravityCLIPath != nil }
    var hasImportedLocalAntigravityAccount: Bool { profiles.contains { $0.agyHomePath == "" } }
    var primaryQuotaAccountID: UUID? { activeAccountID ?? profiles.first?.id }

    private let service: GeminiAccountService
    private let oauthAuthorizer: GeminiOAuthAuthorizing
    private let browserOpener: GeminiOAuthBrowserOpening
    private let antigravityCLI: AntigravityCLIProviding
    private let store: GeminiAccountStore
    private let antigravityAccountsRoot: (() -> URL)?
    private var pageStatusRefreshTask: Task<Void, Never>?
    private var manualBatchRefreshTask: Task<Void, Never>?
    private var accountRefreshTasks: [UUID: Task<Void, Never>] = [:]
    private var statusRefreshTask: Task<Void, Never>?
    private var quotaResetRefreshTask: Task<Void, Never>?
    private var resetTriggeredMarks: [UUID: Date] = [:]
    private var authFailedAccountIDs: Set<UUID> = []
    private let startsAutomaticStatusRefresh: Bool
    private var loginTask: Task<String, Error>?
    private var loginID: UUID?
    private weak var loginWindow: NSWindow?
    private var loginTab: AntigravityOAuthCodeAutoFill.LoginTab?
    private var authCodeAutoFillTask: Task<Void, Never>?
    private var isSyncingExternalAntigravity = false
    private var lastExternalSyncAt: Date = .distantPast
    private var lastSyncedExternalSession: AntigravityKeychainSession?
    private var suppressedAutoImportEmail: String?
    private var suppressedAutoImportToken: String?
    private var appActivationObserver: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []

    init(
        service: GeminiAccountService? = nil,
        oauthAuthorizer: GeminiOAuthAuthorizing? = nil,
        browserOpener: GeminiOAuthBrowserOpening? = nil,
        antigravityCLI: AntigravityCLIProviding = AntigravityCLIService(),
        store: GeminiAccountStore = .shared,
        antigravityAccountsRoot: (() -> URL)? = nil,
        startsAutomaticStatusRefresh: Bool = false
    ) {
        self.service = service ?? GeminiAccountService(store: store, antigravityCLI: antigravityCLI)
        self.oauthAuthorizer = oauthAuthorizer ?? SystemGeminiOAuthAuthorizer()
        self.browserOpener = browserOpener ?? SystemGeminiOAuthBrowserOpener()
        self.antigravityCLI = antigravityCLI
        self.store = store
        self.antigravityAccountsRoot = antigravityAccountsRoot
        self.startsAutomaticStatusRefresh = startsAutomaticStatusRefresh
        refreshState()
        if startsAutomaticStatusRefresh {
            setupExternalSyncObservers()
            if !profiles.isEmpty {
                Task { @MainActor [weak self] in
                    _ = await self?.syncExternalAntigravityAccount(force: true)
                }
            }
            statusRefreshTask = Task { [weak self] in
                await self?.runAccountStatusRefreshLoop()
            }
            scheduleNextQuotaResetRefresh()
        }
    }

    var activeProfile: GeminiAccountProfile? {
        profiles.first { $0.id == activeAccountID }
    }

    private(set) var lastAuthorizedAccountID: UUID?

    @discardableResult
    func authorizeAccount(email: String = "") async -> Bool {
        guard !isAuthorizing else { return false }
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedEmail.isEmpty && !trimmedEmail.contains("@") {
            statusMessage = GeminiAccountError.invalidEmail.localizedDescription
            return false
        }

        isAuthorizing = true
        authorizationURL = nil
        statusMessage = L10n.tr("正在准备 Google 官方授权页…")
        defer { isAuthorizing = false }
        do {
            let oauthSession = try await oauthAuthorizer.beginAuthorization(loginHint: trimmedEmail.isEmpty ? nil : trimmedEmail)
            authorizationURL = oauthSession.authorizationURL
            statusMessage = L10n.tr("请在浏览器中完成 Google 账号授权")
            guard browserOpener.open(oauthSession.authorizationURL) else {
                throw GeminiAccountError.oauthAuthorizationFailed(L10n.tr("无法打开默认浏览器"))
            }
            let result = try await oauthAuthorizer.waitForAuthorization(session: oauthSession)
            let profile = try service.saveAuthorizedAccount(
                requestedEmail: trimmedEmail.isEmpty ? nil : trimmedEmail,
                result: result
            )
            suppressedAutoImportEmail = nil
            suppressedAutoImportToken = nil
            lastAuthorizedAccountID = profile.id
            authorizationURL = nil
            statusMessage = L10n.format("已授权并保存 %@", profile.title)
            refreshState()
            await refreshAccountStatus(id: profile.id)
            return true
        } catch {
            oauthAuthorizer.cancel()
            authorizationURL = nil
            statusMessage = error.localizedDescription
            return false
        }
    }

    func cancelAuthorization() {
        oauthAuthorizer.cancel()
        authorizationURL = nil
        isAuthorizing = false
        statusMessage = L10n.tr("已取消 Gemini 授权")
    }

    func importLocalCLIAccount() async {
        do {
            let profile = try await service.importLocalCLIAccount()
            statusMessage = L10n.format("已导入本机 Gemini 账号 %@", profile.title)
            refreshState()
            await refreshAccountStatus(id: profile.id)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @discardableResult
    func switchAccount(id: UUID) async -> String {
        guard !isSwitching, !isLoggingInAntigravityCLI else {
            return L10n.tr("正在切换，请稍后重试")
        }
        isSwitching = true
        defer {
            isSwitching = false
            refreshState()
        }
        do {
            let target = service.profiles.first(where: { $0.id == id })
            let isAntigravity = target?.agyHomePath != nil
            if isAntigravity {
                cancelAllInFlightRefreshes()
            }
            do {
                try await service.switchAccount(id: id)
            } catch let error as AntigravityCLIError
                where error == .authenticationRequired && isAntigravity {
                // 目标账号没有独立 AGY 凭据时，直接改 activeID 只会让界面显示“使用中”，
                // 实际钥匙串仍是上一个账号。用户已明确点击切换，这里补一次显式登录后重试。
                statusMessage = L10n.tr("该账号缺少独立登录凭据，正在打开浏览器登录…")
                let loggedIn = await reloginAccount(id: id)
                guard loggedIn else {
                    let message = antigravityStatusError ?? L10n.tr("重新登录未完成，账号未切换")
                    statusMessage = message
                    return message
                }
                try await service.switchAccount(id: id)
            }
            if isAntigravity {
                AIModelSwitcherViewModel.shared.clearAntigravityCustomSelection()
                authFailedAccountIDs.remove(id)
                Task { @MainActor [weak self] in
                    await self?.refreshAccountStatus(id: id)
                }
            }
            let title = service.profiles.first(where: { $0.id == id })?.displayTitle ?? ""
            let message = isAntigravity
                ? L10n.format("已切换为 %@", title)
                : L10n.format("已切换本机 Gemini CLI 凭据为 %@", title)
            statusMessage = message
            return message
        } catch {
            let message = error.localizedDescription
            statusMessage = message
            return message
        }
    }

    func updateProfile(id: UUID, title: String, projectID: String? = nil) {
        do {
            try service.updateProfile(id: id, title: title, projectID: projectID)
            statusMessage = L10n.tr("账号名称已更新")
            refreshState()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func deleteAccount(id: UUID) {
        if let target = profiles.first(where: { $0.id == id }) {
            let email = target.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !email.isEmpty {
                suppressedAutoImportEmail = email
                if let lastSession = lastSyncedExternalSession,
                   lastSession.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == email {
                    suppressedAutoImportToken = lastSession.token
                } else {
                    suppressedAutoImportToken = nil
                }
            }
        }
        do {
            try service.deleteAccount(id: id)
            if service.profiles.isEmpty {
                antigravityQuota = nil
                antigravityAuthRequired = false
                antigravityStatusError = nil
            }
            statusMessage = L10n.tr("已删除 Gemini 账号")
            refreshState()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func reorderAccounts(_ ids: [UUID]) {
        service.reorderAccounts(ids)
        refreshState()
    }

    /// 同步 Antigravity 当前实际登录账号：以系统钥匙串会话为唯一实时登录态来源，
    /// 并在切换账号重启桌面端的保护窗口期内抑制外部同步以免回写旧会话。
    @discardableResult
    func syncExternalAntigravityAccount(force: Bool = false) async -> ExternalAntigravitySyncResult {
        guard !isSwitching, !isLoggingInAntigravityCLI, !isSyncingExternalAntigravity else {
            return .unchanged
        }
        if !force, Date().timeIntervalSince(lastExternalSyncAt) < 2 {
            return .unchanged
        }
        isSyncingExternalAntigravity = true
        defer { isSyncingExternalAntigravity = false }

        if await antigravityCLI.remainingKeychainProtection() > 0 {
            return .unchanged
        }

        let session = await antigravityCLI.currentKeychainSession()
        lastExternalSyncAt = Date()
        guard !isSwitching, !isLoggingInAntigravityCLI else {
            return .unchanged
        }

        guard let session else {
            return .unchanged
        }

        let normalizedEmail = session.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let suppressedEmail = suppressedAutoImportEmail,
           suppressedEmail == normalizedEmail {
            if let suppressedToken = suppressedAutoImportToken {
                if suppressedToken == session.token {
                    return .unchanged
                }
                suppressedAutoImportEmail = nil
                suppressedAutoImportToken = nil
            } else {
                suppressedAutoImportToken = session.token
                return .unchanged
            }
        } else if suppressedAutoImportEmail != nil {
            suppressedAutoImportEmail = nil
            suppressedAutoImportToken = nil
        }

        lastSyncedExternalSession = session
        let result = service.syncExternalAntigravitySession(session, customRoot: antigravityAccountsRoot?())
        switch result {
        case .unchanged:
            break
        case .activatedExisting(let id, let tokenUpdated):
            if tokenUpdated {
                authFailedAccountIDs.remove(id)
            }
            refreshState()
            let profile = profiles.first(where: { $0.id == id })
            if tokenUpdated || profile?.status == nil || (profile?.statusError != nil && !authFailedAccountIDs.contains(id)) {
                Task { @MainActor [weak self] in
                    await self?.refreshAccountStatus(id: id)
                }
            }
        case .importedNew(let id):
            authFailedAccountIDs.remove(id)
            refreshState()
            Task { @MainActor [weak self] in
                await self?.refreshAccountStatus(id: id)
            }
        }
        return result
    }

    // MARK: - Freshness & Reset Scheduling

    /// 判断账号是否需要刷新额度：
    /// 1. 从未获取过额度；
    /// 2. 任意额度桶已跨过 `resetAt` 且重置后尚未刷新；
    /// 3. 距上次成功获取已超过 `maxAge`（默认 60 秒）；
    /// 4. 存在非凭据失效错误。
    static func needsQuotaRefresh(
        _ profile: GeminiAccountProfile,
        maxAge: TimeInterval = 60,
        now: Date = Date(),
        skipAuthFailed: Bool = false,
        authFailedIDs: Set<UUID> = []
    ) -> Bool {
        if skipAuthFailed, authFailedIDs.contains(profile.id) {
            return false
        }
        guard let status = profile.status,
              let buckets = status.antigravityBuckets,
              !buckets.isEmpty else {
            return profile.agyHomePath != nil ? !(skipAuthFailed && authFailedIDs.contains(profile.id)) : true
        }
        if buckets.contains(where: { bucket in
            guard let resetAt = bucket.resetAt else { return false }
            return resetAt <= now && status.fetchedAt < resetAt
        }) {
            return true
        }
        if now.timeIntervalSince(status.fetchedAt) >= maxAge {
            return true
        }
        if profile.statusError != nil && !authFailedIDs.contains(profile.id) {
            return true
        }
        return false
    }

    /// 找出所有账号中最早尚未补刷的 `resetAt` 时间点（忽略已被 `triggeredMarks` 标记过的同一重置点）。
    static func earliestPendingResetDate(
        in profiles: [GeminiAccountProfile],
        triggeredMarks: [UUID: Date] = [:],
        authFailedIDs: Set<UUID> = []
    ) -> Date? {
        var earliest: Date?
        for profile in profiles where !authFailedIDs.contains(profile.id) {
            guard let status = profile.status,
                  let buckets = status.antigravityBuckets else { continue }
            for bucket in buckets {
                guard let resetAt = bucket.resetAt,
                      resetAt > status.fetchedAt else { continue }
                if let marked = triggeredMarks[profile.id], marked >= resetAt {
                    continue
                }
                if let current = earliest {
                    if resetAt < current { earliest = resetAt }
                } else {
                    earliest = resetAt
                }
            }
        }
        return earliest
    }

    /// 任务由账号模型持有，切换设置页不取消网络请求。
    /// 使用独立文件凭据后，可安全刷新全部超过 60 秒或已过重置点的账号，不再跳过非当前账号。
    func refreshStatusesInBackground() {
        guard pageStatusRefreshTask == nil else { return }
        pageStatusRefreshTask = Task { [weak self] in
            guard let self else { return }
            defer { pageStatusRefreshTask = nil }
            await refreshAllAccountStatuses(includeInactiveAntigravity: true, skipFreshAntigravity: true)
        }
    }

    func refreshAllAccountStatuses(
        includeInactiveAntigravity: Bool = true,
        skipFreshAntigravity: Bool = false,
        retryAuthFailed: Bool = true
    ) async {
        let isManualFull = includeInactiveAntigravity && !skipFreshAntigravity
        if isManualFull {
            guard !isRefreshingAll else { return }
            isRefreshingAll = true
            if retryAuthFailed {
                authFailedAccountIDs.removeAll()
            }
            defer {
                isRefreshingAll = false
                manualBatchRefreshTask = nil
                scheduleNextQuotaResetRefresh()
            }
            let batchTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await syncExternalAntigravityAccount(force: true)
                let targetIDs = profiles
                    .filter { retryAuthFailed || !self.authFailedAccountIDs.contains($0.id) }
                    .map(\.id)
                guard !targetIDs.isEmpty else { return }
                await refreshProfilesConcurrently(targetIDs, maxConcurrency: 3)
            }
            manualBatchRefreshTask = batchTask
            await batchTask.value
            return
        }

        await syncExternalAntigravityAccount()
        let now = Date()
        let activeAntigravityID = primaryQuotaAccountID
        let snapshotProfiles = profiles
        var targetIDs: [UUID] = []
        for profile in snapshotProfiles {
            guard !Task.isCancelled else { break }
            if profile.agyHomePath != nil {
                if !includeInactiveAntigravity, profile.id != activeAntigravityID {
                    continue
                }
                if skipFreshAntigravity,
                   !Self.needsQuotaRefresh(
                       profile,
                       maxAge: 60,
                       now: now,
                       skipAuthFailed: true,
                       authFailedIDs: authFailedAccountIDs
                   ) {
                    continue
                }
            }
            if authFailedAccountIDs.contains(profile.id) && skipFreshAntigravity {
                continue
            }
            targetIDs.append(profile.id)
        }
        guard !targetIDs.isEmpty else { return }
        await refreshProfilesConcurrently(targetIDs, maxConcurrency: 3)
        scheduleNextQuotaResetRefresh()
    }

    private func refreshProfilesConcurrently(_ ids: [UUID], maxConcurrency: Int) async {
        let limit = max(1, maxConcurrency)
        await withTaskGroup(of: Void.self) { group in
            var iterator = ids.makeIterator()
            var running = 0
            while running < limit, let id = iterator.next() {
                running += 1
                group.addTask { [weak self] in
                    await self?.refreshAccountStatus(id: id)
                }
            }
            while await group.next() != nil {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    break
                }
                if let nextID = iterator.next() {
                    group.addTask { [weak self] in
                        await self?.refreshAccountStatus(id: nextID)
                    }
                }
            }
        }
    }

    private func scheduleNextQuotaResetRefresh() {
        guard startsAutomaticStatusRefresh else { return }
        quotaResetRefreshTask?.cancel()
        quotaResetRefreshTask = nil
        guard let nextReset = Self.earliestPendingResetDate(
            in: profiles,
            triggeredMarks: resetTriggeredMarks,
            authFailedIDs: authFailedAccountIDs
        ) else { return }
        let delay = max(0, nextReset.addingTimeInterval(5).timeIntervalSinceNow)
        quotaResetRefreshTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(5))
            }
            guard !Task.isCancelled, let self else { return }
            await self.refreshDueResetAccounts()
        }
    }

    func refreshDueResetAccounts(now: Date = Date()) async {
        var dueIDs: [UUID] = []
        for profile in profiles where !authFailedAccountIDs.contains(profile.id) {
            guard let status = profile.status,
                  let buckets = status.antigravityBuckets else { continue }
            let dueResets = buckets.compactMap { bucket -> Date? in
                guard let resetAt = bucket.resetAt,
                      resetAt <= now,
                      status.fetchedAt < resetAt else { return nil }
                if let marked = resetTriggeredMarks[profile.id], marked >= resetAt {
                    return nil
                }
                return resetAt
            }
            if let latestDue = dueResets.max() {
                resetTriggeredMarks[profile.id] = latestDue
                dueIDs.append(profile.id)
            }
        }
        guard !dueIDs.isEmpty else {
            scheduleNextQuotaResetRefresh()
            return
        }
        await refreshProfilesConcurrently(dueIDs, maxConcurrency: 3)
        scheduleNextQuotaResetRefresh()
    }

    private func cancelAllInFlightRefreshes() {
        pageStatusRefreshTask?.cancel()
        pageStatusRefreshTask = nil
        manualBatchRefreshTask?.cancel()
        manualBatchRefreshTask = nil
        quotaResetRefreshTask?.cancel()
        quotaResetRefreshTask = nil
        for task in accountRefreshTasks.values {
            task.cancel()
        }
        accountRefreshTasks.removeAll()
    }

    func refreshAntigravityQuota() async {
        antigravityCLIPath = antigravityCLI.locateBinary()
        guard antigravityCLIPath != nil else {
            antigravityAuthRequired = false
            return
        }
        guard !isRefreshingAntigravityQuota else { return }
        isRefreshingAntigravityQuota = true
        defer { isRefreshingAntigravityQuota = false }
        do {
            let snapshot = try await antigravityCLI.fetchUsage(homeDirectory: activeProfile?.agyHomePath)
            store.antigravityQuota = snapshot
            antigravityQuota = snapshot
            antigravityAuthRequired = false
            antigravityStatusError = nil
        } catch let error as AntigravityCLIError where error == .authenticationRequired {
            antigravityAuthRequired = true
            antigravityStatusError = nil
        } catch is CancellationError {
            return
        } catch {
            antigravityStatusError = error.localizedDescription
        }
    }

    func installAntigravityCLI(refreshQuota: Bool = true) async {
        guard !isInstallingAntigravityCLI else { return }
        isInstallingAntigravityCLI = true
        antigravityStatusError = nil
        defer { isInstallingAntigravityCLI = false }
        do {
            let path = try await antigravityCLI.installCLI()
            antigravityCLIPath = path
            statusMessage = L10n.tr("已安装官方 Antigravity CLI")
            if refreshQuota && !profiles.isEmpty {
                await refreshAntigravityQuota()
            }
        } catch {
            antigravityStatusError = error.localizedDescription
        }
    }

    @discardableResult
    func addAccountWithAntigravityCLI() async -> Bool {
        guard !isLoggingInAntigravityCLI, !isInstallingAntigravityCLI else { return false }
        statusMessage = nil
        antigravityStatusError = nil
        antigravityCLIPath = antigravityCLI.locateBinary()
        if antigravityCLIPath == nil {
            await installAntigravityCLI(refreshQuota: false)
            antigravityCLIPath = antigravityCLI.locateBinary()
        }
        guard antigravityCLIPath != nil else {
            antigravityStatusError = antigravityStatusError ?? AntigravityCLIError.notInstalled.localizedDescription
            return false
        }

        let accountID = UUID()
        let accountDir: URL
        do {
            accountDir = try AntigravityCLIService.prepareAccountDirectory(
                accountID: accountID,
                customRoot: antigravityAccountsRoot?()
            )
        } catch {
            antigravityStatusError = error.localizedDescription
            return false
        }

        do {
            let email = try await authorizeAntigravity(home: accountDir.path, expectedEmail: nil)
            let profile = service.saveAntigravityAccount(
                id: accountID, title: email, agyHomePath: accountDir.path, authenticatedEmail: email
            )
            if profile.id != accountID {
                try? FileManager.default.removeItem(at: accountDir)
            }
            suppressedAutoImportEmail = nil
            suppressedAutoImportToken = nil
            lastAuthorizedAccountID = profile.id
            finishAntigravityLogin(accountID: profile.id)
            return true
        } catch {
            try? FileManager.default.removeItem(at: accountDir)
            reportLoginError(error)
            return false
        }
    }

    @discardableResult
    func importLocalAntigravityAccount(silentIfUnauthenticated: Bool = false) async -> Bool {
        guard !isLoggingInAntigravityCLI, !isInstallingAntigravityCLI, !isRefreshingAntigravityQuota else {
            return false
        }
        antigravityCLIPath = antigravityCLI.locateBinary()
        guard antigravityCLIPath != nil else {
            if !silentIfUnauthenticated {
                antigravityStatusError = AntigravityCLIError.notInstalled.localizedDescription
            }
            return false
        }

        isRefreshingAntigravityQuota = true
        defer { isRefreshingAntigravityQuota = false }
        let syncResult = await syncExternalAntigravityAccount(force: true)
        switch syncResult {
        case .importedNew(let id), .activatedExisting(let id, _):
            authFailedAccountIDs.remove(id)
            antigravityAuthRequired = false
            antigravityStatusError = nil
            if !silentIfUnauthenticated {
                statusMessage = L10n.tr("已导入本机 Antigravity 账号")
            }
            await refreshAccountStatus(id: id)
            return true
        case .unchanged:
            if let activeID = activeAccountID,
               let active = profiles.first(where: { $0.id == activeID }),
               let home = active.agyHomePath, !home.isEmpty {
                antigravityAuthRequired = false
                antigravityStatusError = nil
                await refreshAccountStatus(id: activeID)
                return true
            }
            if !silentIfUnauthenticated {
                antigravityStatusError = AntigravityCLIError.authenticationRequired.localizedDescription
            }
            return false
        }
    }

    @discardableResult
    func reloginAccount(id: UUID) async -> Bool {
        guard let profile = profiles.first(where: { $0.id == id }),
              let agyHomePath = profile.agyHomePath else {
            return await loginAntigravityCLI()
        }
        guard !isLoggingInAntigravityCLI else { return false }
        do {
            _ = try await authorizeAntigravity(
                home: agyHomePath.isEmpty ? nil : agyHomePath,
                expectedEmail: profile.email,
                restoreOriginal: activeAccountID != nil && activeAccountID != id
            )
            service.updateAntigravityAccountStatus(id: id, snapshot: nil, error: nil)
            finishAntigravityLogin(accountID: id)
            return true
        } catch {
            reportLoginError(error)
            if let error = antigravityStatusError {
                service.updateAntigravityAccountStatus(id: id, snapshot: nil, error: error)
                refreshState()
            }
            return false
        }
    }

    @discardableResult
    func loginAntigravityCLI() async -> Bool {
        guard !isLoggingInAntigravityCLI else { return false }
        if let active = activeProfile, active.agyHomePath != nil {
            return await reloginAccount(id: active.id)
        }
        do {
            _ = try await authorizeAntigravity(home: nil, expectedEmail: activeProfile?.email)
            finishAntigravityLogin(accountID: nil)
            return true
        } catch {
            reportLoginError(error)
            return false
        }
    }

    private func authorizeAntigravity(
        home: String?, expectedEmail: String?, restoreOriginal: Bool = false
    ) async throws -> String {
        let id = UUID()
        loginID = id
        loginWindow = NSApp?.keyWindow ?? NSApp?.mainWindow
        antigravityStatusError = nil
        statusMessage = nil
        isLoggingInAntigravityCLI = true
        cancelAllInFlightRefreshes()
        defer {
            authCodeAutoFillTask?.cancel()
            authCodeAutoFillTask = nil
            loginTask = nil
            loginID = nil
            loginWindow = nil
            loginTab = nil
            antigravityAuthorizationURL = nil
            isLoggingInAntigravityCLI = false
        }
        let task = Task { [antigravityCLI, weak self] in
            try await antigravityCLI.loginWithBrowser(
                homeDirectory: home, expectedEmail: expectedEmail, restoreOriginalKeychainAfterSuccess: restoreOriginal
            ) { [weak self] url in
                Task { @MainActor [weak self] in
                    guard let self, self.loginID == id else { return }
                    self.antigravityAuthorizationURL = url
                    self.openAntigravityAuthorization()
                }
            }
        }
        loginTask = task
        let email = try await task.value
        if let tab = loginTab {
            Task.detached(priority: .userInitiated) { tab.closeAfterSuccess() }
        }
        return email
    }

    private func reportLoginError(_ error: Error) {
        guard !(error is CancellationError), (error as? AntigravityCLIError) != .loginCancelled else { return }
        // 只在用户主动登录结束后处理二次验证，不在额度刷新或取消登录时打开浏览器。
        if case let .verificationRequired(url?) = error as? AntigravityCLIError, !Task.isCancelled {
            antigravityStatusError = browserOpener.open(url)
                ? L10n.tr("请在浏览器中完成 Google 账号验证，然后回到 OneBoard 重新登录。")
                : L10n.tr("无法打开 Google 验证页，请在 Antigravity 中验证账号后重试。")
            return
        }
        antigravityStatusError = error.localizedDescription
    }

    private func finishAntigravityLogin(accountID: UUID?) {
        if let accountID {
            authFailedAccountIDs.remove(accountID)
            resetTriggeredMarks.removeValue(forKey: accountID)
        }
        antigravityAuthRequired = false
        antigravityStatusError = nil
        statusMessage = L10n.tr("已授权")
        refreshState()
        Task { @MainActor [weak self] in
            guard let self, !isLoggingInAntigravityCLI else { return }
            if let accountID {
                await refreshAccountStatus(id: accountID)
            } else {
                await refreshAntigravityQuota()
            }
        }
    }

    /// 菜单栏等没有登录授权弹层宿主的入口，可先判断是否需要补登录并打开设置页。
    func requiresAntigravityLogin(id: UUID) -> Bool {
        guard let profile = profiles.first(where: { $0.id == id }),
              let home = profile.agyHomePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !home.isEmpty else { return false }
        return AntigravityCLIService.readKeychainToken(homeDirectory: home) == nil
    }

    func submitAntigravityAuthCode(_ code: String) {
        guard loginID != nil, let url = antigravityAuthorizationURL else { return }
        guard let code = AntigravityOAuthCodeAutoFill.normalizedCode(code, authorizationURL: url) else {
            antigravityStatusError = L10n.tr("请粘贴本次 Antigravity 授权页上的完整授权码。")
            return
        }
        antigravityStatusError = nil
        authCodeAutoFillTask?.cancel()
        authCodeAutoFillTask = nil
        antigravityCLI.submitAuthorizationCode(code)
    }

    func cancelAntigravityLogin() {
        loginID = nil
        antigravityStatusError = nil
        authCodeAutoFillTask?.cancel()
        loginTask?.cancel()
        antigravityCLI.cancelBrowserLogin()
        antigravityAuthorizationURL = nil
    }

    func openAntigravityAuthorization() {
        guard let id = loginID, let url = antigravityAuthorizationURL else { return }
        authCodeAutoFillTask?.cancel()
        loginTab = nil
        guard browserOpener.open(url) else {
            antigravityStatusError = L10n.tr("无法打开浏览器，请复制授权链接后打开")
            return
        }
        guard loginID == id else { return }
        antigravityStatusError = nil
        authCodeAutoFillTask = Task.detached(priority: .userInitiated) { [weak self] in
            let code = await AntigravityOAuthCodeAutoFill.waitForCode(authorizationURL: url) { [weak self] tab in
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled, self.loginID == id else { return }
                    self.loginTab = tab
                }
            }
            guard let code else { return }
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.loginID == id else { return }
                let window = self.loginWindow
                NSApp.activate(ignoringOtherApps: true)
                window?.makeKeyAndOrderFront(nil)
                window?.attachedSheet?.makeKeyAndOrderFront(nil)
                self.submitAntigravityAuthCode(code)
            }
        }
    }

    func refreshAccountStatus(id: UUID) async {
        guard !isLoggingInAntigravityCLI else { return }
        if let existingTask = accountRefreshTasks[id] {
            await existingTask.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            refreshingAccountIDs.insert(id)
            defer {
                refreshingAccountIDs.remove(id)
                accountRefreshTasks.removeValue(forKey: id)
                refreshState()
            }
            await performRefreshAccountStatus(id: id)
        }
        accountRefreshTasks[id] = task
        await task.value
    }

    private func performRefreshAccountStatus(id: UUID) async {
        if let profile = profiles.first(where: { $0.id == id }),
           let agyHomePath = profile.agyHomePath {
            let trimmedHome = agyHomePath.trimmingCharacters(in: .whitespacesAndNewlines)
            // 禁止回退到共享系统钥匙串查询：缺少独立目录凭据时保留旧额度并提示重新登录。
            guard !trimmedHome.isEmpty else {
                authFailedAccountIDs.insert(id)
                antigravityAuthRequired = true
                service.updateAntigravityAccountStatus(
                    id: id,
                    snapshot: nil,
                    error: AntigravityCLIError.authenticationRequired.localizedDescription
                )
                return
            }
            do {
                var snapshot = try await antigravityCLI.fetchUsage(
                    homeDirectory: trimmedHome,
                    expectedEmail: profile.email.isEmpty ? nil : profile.email
                )
                if let returnedEmail = GeminiAccountProfile.clean(snapshot.accountEmail),
                   !profile.email.isEmpty,
                   returnedEmail.caseInsensitiveCompare(profile.email) != .orderedSame {
                    authFailedAccountIDs.insert(id)
                    service.updateAntigravityAccountStatus(
                        id: id,
                        snapshot: nil,
                        error: L10n.format(
                            "独立凭据账号不符：读取到的是 %@，而此账号是 %@。请点击该账号的“重新登录”以更新凭据。",
                            returnedEmail,
                            profile.email
                        )
                    )
                    return
                }
                // 目标账号尚无邮箱时，用返回的邮箱补全（仅补空，不覆盖）。
                if profile.email.isEmpty, let returnedEmail = GeminiAccountProfile.clean(snapshot.accountEmail) {
                    snapshot = AntigravityQuotaSnapshot(
                        buckets: snapshot.buckets,
                        fetchedAt: snapshot.fetchedAt,
                        accountEmail: returnedEmail
                    )
                }
                authFailedAccountIDs.remove(id)
                service.updateAntigravityAccountStatus(id: id, snapshot: snapshot, error: nil)
                antigravityAuthRequired = false
                antigravityStatusError = nil
            } catch let error as AntigravityCLIError where error == .authenticationRequired {
                authFailedAccountIDs.insert(id)
                antigravityAuthRequired = true
                service.updateAntigravityAccountStatus(id: id, snapshot: nil, error: error.localizedDescription)
            } catch let error as AntigravityCLIError {
                if case let .sessionAccountMismatch(expected, actual) = error {
                    authFailedAccountIDs.insert(id)
                    service.updateAntigravityAccountStatus(
                        id: id,
                        snapshot: nil,
                        error: L10n.format(
                            "本地隔离凭据已串号（当前为 %@，应为 %@），请点击该账号的“重新登录”以重新保存该账号的凭据。",
                            actual,
                            expected
                        )
                    )
                } else {
                    service.updateAntigravityAccountStatus(id: id, snapshot: nil, error: error.localizedDescription)
                }
            } catch is CancellationError {
                return
            } catch {
                service.updateAntigravityAccountStatus(id: id, snapshot: nil, error: error.localizedDescription)
            }
            return
        }

        let shouldRefreshAntigravity = (id == primaryQuotaAccountID && isAntigravityCLIInstalled)
        if shouldRefreshAntigravity {
            async let agy: Void = refreshAntigravityQuota()
            do {
                _ = try await service.refreshAccountStatus(id: id)
            } catch {
                // 取消静默返回；真实错误已保存在对应账号行，不污染页面全局状态。
            }
            await agy
            return
        }
        do {
            _ = try await service.refreshAccountStatus(id: id)
        } catch {
            // 取消静默返回；真实错误已保存在对应账号行，不污染页面全局状态。
        }
    }

    func refreshState() {
        profiles = service.profiles
        activeAccountID = service.activeAccountID
        hasLocalCLICredentials = service.hasLocalCLICredentials
        antigravityCLIPath = antigravityCLI.locateBinary()
        antigravityQuota = profiles.isEmpty ? nil : store.antigravityQuota
        if NSClassFromString("XCTestCase") == nil {
            WidgetSnapshotPublisher.shared.publishQuotas()
        }
    }

    private func runAccountStatusRefreshLoop() async {
        // 启动时不立即拉起外部 CLI，避免启动弹框或拉起浏览器；每 15 分钟使用独立文件凭据刷新全部账号（跳过已失效凭据）。
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(900), tolerance: .seconds(30))
            guard !Task.isCancelled else { break }
            if !profiles.isEmpty {
                await refreshAllAccountStatuses(
                    includeInactiveAntigravity: true,
                    skipFreshAntigravity: false,
                    retryAuthFailed: false
                )
            }
        }
    }

    private func setupExternalSyncObservers() {
        appActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.profiles.isEmpty else { return }
                _ = await self.syncExternalAntigravityAccount()
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ]
        workspaceObservers = names.map { name in
            wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == Constants.antigravityDesktopBundleIdentifier else {
                    return
                }
                Task { @MainActor [weak self] in
                    guard let self, !self.profiles.isEmpty else { return }
                    _ = await self.syncExternalAntigravityAccount(force: true)
                }
            }
        }
    }

    deinit {
        statusRefreshTask?.cancel()
        pageStatusRefreshTask?.cancel()
        quotaResetRefreshTask?.cancel()
        if let appActivationObserver {
            NotificationCenter.default.removeObserver(appActivationObserver)
        }
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            wsCenter.removeObserver(observer)
        }
    }
}
