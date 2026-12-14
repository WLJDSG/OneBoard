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
            refreshState()
            let profile = profiles.first(where: { $0.id == id })
            if tokenUpdated || profile?.status == nil || profile?.statusError != nil {
                Task { @MainActor [weak self] in
                    await self?.refreshAccountStatus(id: id)
                }
            }
        case .importedNew(let id):
            refreshState()
            Task { @MainActor [weak self] in
                await self?.refreshAccountStatus(id: id)
            }
        }
        return result
    }

    /// 任务由账号模型持有，切换设置页不取消网络请求。
    func refreshStatusesInBackground() {
        guard pageStatusRefreshTask == nil else { return }
        pageStatusRefreshTask = Task { [weak self] in
            guard let self else { return }
            defer { pageStatusRefreshTask = nil }
            await refreshAllAccountStatuses(includeInactiveAntigravity: false, skipFreshAntigravity: true)
        }
    }

    func refreshAllAccountStatuses(
        includeInactiveAntigravity: Bool = true,
        skipFreshAntigravity: Bool = false
    ) async {
        if includeInactiveAntigravity {
            guard !isRefreshingAll else { return }
            isRefreshingAll = true
            defer {
                isRefreshingAll = false
                manualBatchRefreshTask = nil
            }
            let batchTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await syncExternalAntigravityAccount(force: true)
                let snapshotProfiles = profiles
                for profile in snapshotProfiles {
                    guard !Task.isCancelled else { break }
                    await refreshAccountStatus(id: profile.id)
                }
            }
            manualBatchRefreshTask = batchTask
            await batchTask.value
            return
        }

        await syncExternalAntigravityAccount()
        let activeAntigravityID = primaryQuotaAccountID
        let snapshotProfiles = profiles
        for profile in snapshotProfiles {
            guard !Task.isCancelled else { break }
            if profile.agyHomePath != nil {
                // 自动/后台批量刷新仅刷新当前“使用中”的 Antigravity 账号，避免临时覆写系统钥匙串导致桌面端串号。
                guard profile.id == activeAntigravityID else { continue }
                if skipFreshAntigravity,
                   profile.statusError == nil,
                   let fetchedAt = profile.status?.fetchedAt,
                   Date().timeIntervalSince(fetchedAt) < 60 {
                    continue
                }
            }
            await refreshAccountStatus(id: profile.id)
        }
    }

    private func cancelAllInFlightRefreshes() {
        pageStatusRefreshTask?.cancel()
        pageStatusRefreshTask = nil
        manualBatchRefreshTask?.cancel()
        manualBatchRefreshTask = nil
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

        isLoggingInAntigravityCLI = true
        antigravityAuthorizationURL = nil
        antigravityStatusError = nil
        startAuthCodeAutoFill()
        defer {
            isLoggingInAntigravityCLI = false
            stopAuthCodeAutoFill()
        }
        do {
            let snapshot = try await antigravityCLI.loginWithBrowser(
                homeDirectory: accountDir.path,
                clearKeychainBeforeLogin: true,
                expectedEmail: nil
            ) { [weak self] url in
                Task { @MainActor [weak self] in
                    self?.antigravityAuthorizationURL = url
                }
            }
            let fallbackTitle = profiles.isEmpty
                ? "Gemini"
                : L10n.format("Gemini 账号 %@", String(describing: profiles.count + 1))
            let defaultTitle = GeminiAccountProfile.clean(snapshot.accountEmail) ?? fallbackTitle
            let profile = service.saveAntigravityAccount(
                id: accountID,
                title: defaultTitle,
                agyHomePath: accountDir.path,
                snapshot: snapshot
            )
            if profile.id != accountID {
                try? FileManager.default.removeItem(at: accountDir)
            }
            suppressedAutoImportEmail = nil
            suppressedAutoImportToken = nil
            lastAuthorizedAccountID = profile.id
            antigravityAuthRequired = false
            antigravityAuthorizationURL = nil
            antigravityStatusError = nil
            statusMessage = L10n.tr("已登录并更新个人实时额度")
            refreshState()
            return true
        } catch let error as AntigravityCLIError where error == .loginCancelled {
            try? FileManager.default.removeItem(at: accountDir)
            antigravityAuthorizationURL = nil
            return false
        } catch {
            try? FileManager.default.removeItem(at: accountDir)
            antigravityAuthorizationURL = nil
            antigravityStatusError = error.localizedDescription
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
        do {
            let snapshot = try await antigravityCLI.fetchUsage(homeDirectory: nil)
            let existing = profiles.first { $0.agyHomePath == "" }
            let profile = service.saveAntigravityAccount(
                id: existing?.id ?? UUID(),
                title: GeminiAccountProfile.clean(snapshot.accountEmail)
                    ?? existing?.title ?? L10n.tr("本机 Antigravity"),
                agyHomePath: "",
                snapshot: snapshot
            )
            suppressedAutoImportEmail = nil
            suppressedAutoImportToken = nil
            lastAuthorizedAccountID = profile.id
            antigravityAuthRequired = false
            antigravityStatusError = nil
            if !silentIfUnauthenticated {
                statusMessage = L10n.tr("已导入本机 Antigravity 账号")
            }
            refreshState()
            return true
        } catch is CancellationError {
            return false
        } catch {
            if !silentIfUnauthenticated {
                antigravityStatusError = error.localizedDescription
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
        antigravityCLIPath = antigravityCLI.locateBinary()
        guard antigravityCLIPath != nil else {
            antigravityStatusError = AntigravityCLIError.notInstalled.localizedDescription
            return false
        }
        isLoggingInAntigravityCLI = true
        antigravityAuthorizationURL = nil
        antigravityStatusError = nil
        startAuthCodeAutoFill()
        defer {
            isLoggingInAntigravityCLI = false
            stopAuthCodeAutoFill()
        }
        do {
            let resolvedHome = agyHomePath.isEmpty ? nil : agyHomePath
            let shouldRestoreOriginal = (activeAccountID != nil && activeAccountID != id)
            let snapshot = try await antigravityCLI.loginWithBrowser(
                homeDirectory: resolvedHome,
                clearKeychainBeforeLogin: true,
                expectedEmail: profile.email,
                restoreOriginalKeychainAfterSuccess: shouldRestoreOriginal
            ) { [weak self] url in
                Task { @MainActor [weak self] in
                    self?.antigravityAuthorizationURL = url
                }
            }
            service.updateAntigravityAccountStatus(id: id, snapshot: snapshot, error: nil)
            antigravityAuthRequired = false
            antigravityAuthorizationURL = nil
            antigravityStatusError = nil
            statusMessage = L10n.tr("已登录并更新个人实时额度")
            refreshState()
            return true
        } catch let error as AntigravityCLIError where error == .loginCancelled {
            antigravityAuthorizationURL = nil
            return false
        } catch {
            antigravityAuthorizationURL = nil
            service.updateAntigravityAccountStatus(id: id, snapshot: nil, error: error.localizedDescription)
            antigravityStatusError = error.localizedDescription
            refreshState()
            return false
        }
    }

    @discardableResult
    func loginAntigravityCLI() async -> Bool {
        guard !isLoggingInAntigravityCLI else { return false }
        antigravityCLIPath = antigravityCLI.locateBinary()
        guard antigravityCLIPath != nil else {
            antigravityStatusError = AntigravityCLIError.notInstalled.localizedDescription
            return false
        }
        isLoggingInAntigravityCLI = true
        antigravityAuthorizationURL = nil
        antigravityStatusError = nil
        startAuthCodeAutoFill()
        defer {
            isLoggingInAntigravityCLI = false
            stopAuthCodeAutoFill()
        }
        do {
            let snapshot = try await antigravityCLI.loginWithBrowser(
                homeDirectory: activeProfile?.agyHomePath,
                clearKeychainBeforeLogin: false,
                expectedEmail: activeProfile?.email
            ) { [weak self] url in
                Task { @MainActor [weak self] in
                    self?.antigravityAuthorizationURL = url
                }
            }
            if let active = activeProfile, active.agyHomePath != nil {
                service.updateAntigravityAccountStatus(id: active.id, snapshot: snapshot, error: nil)
            } else {
                store.antigravityQuota = snapshot
                antigravityQuota = snapshot
            }
            antigravityAuthRequired = false
            antigravityAuthorizationURL = nil
            antigravityStatusError = nil
            statusMessage = L10n.tr("已登录并更新个人实时额度")
            refreshState()
            return true
        } catch let error as AntigravityCLIError where error == .loginCancelled {
            antigravityAuthorizationURL = nil
            return false
        } catch {
            antigravityAuthorizationURL = nil
            antigravityStatusError = error.localizedDescription
            return false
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
        stopAuthCodeAutoFill()
        antigravityCLI.submitAuthorizationCode(code)
    }

    func cancelAntigravityLogin() {
        stopAuthCodeAutoFill()
        antigravityCLI.cancelBrowserLogin()
        antigravityAuthorizationURL = nil
        isLoggingInAntigravityCLI = false
    }

    /// 授权回调页出现后自动点“复制到剪贴板”，读取并提交授权码；
    /// 只在登录进行中轮询，浏览器不支持辅助功能或页面改版时回退到手动粘贴。
    private func startAuthCodeAutoFill() {
        stopAuthCodeAutoFill()
        authCodeAutoFillTask = Task.detached(priority: .utility) { [weak self] in
            let deadline = Date().addingTimeInterval(55)
            var pressAttempts = 0
            while !Task.isCancelled && Date() < deadline {
                let outcome = AntigravityOAuthCodeAutoFill.captureCodeIfAvailable()
                if let code = outcome.code {
                    await MainActor.run { [weak self] in
                        self?.submitAntigravityAuthCode(code)
                    }
                    return
                }
                if outcome.pressedCopyButton {
                    pressAttempts += 1
                    if pressAttempts >= 3 { return }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                } else {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }
    }

    private func stopAuthCodeAutoFill() {
        authCodeAutoFillTask?.cancel()
        authCodeAutoFillTask = nil
    }

    func refreshAccountStatus(id: UUID) async {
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
            do {
                let resolvedHome = agyHomePath.isEmpty ? nil : agyHomePath
                var snapshot = try await antigravityCLI.fetchUsage(
                    homeDirectory: resolvedHome,
                    expectedEmail: profile.email.isEmpty ? nil : profile.email
                )
                // 身份校验：AGY CLI 从共享系统钥匙串读取登录态，可能返回另一个账号的额度。
                // 若快照邮箱与目标账号不符，拒绝把这份串号额度写入该账号，并给出明确提示。
                if let returnedEmail = GeminiAccountProfile.clean(snapshot.accountEmail),
                   !profile.email.isEmpty,
                   returnedEmail.caseInsensitiveCompare(profile.email) != .orderedSame {
                    service.updateAntigravityAccountStatus(
                        id: id,
                        snapshot: nil,
                        error: L10n.format(
                            "登录账号不符：读取到的是 %@，而此账号是 %@。AGY CLI 使用共享系统钥匙串，请改用该账号自身的隔离凭据重新登录，或删除后重新添加。",
                            returnedEmail,
                            profile.email
                        )
                    )
                    return
                }
                // 目标账号尚无邮箱时，用 CLI 返回的邮箱补全（仅补空，不覆盖）。
                if profile.email.isEmpty, let returnedEmail = GeminiAccountProfile.clean(snapshot.accountEmail) {
                    snapshot = AntigravityQuotaSnapshot(
                        buckets: snapshot.buckets,
                        fetchedAt: snapshot.fetchedAt,
                        accountEmail: returnedEmail
                    )
                }
                service.updateAntigravityAccountStatus(id: id, snapshot: snapshot, error: nil)
                antigravityAuthRequired = false
                antigravityStatusError = nil
            } catch let error as AntigravityCLIError where error == .authenticationRequired {
                antigravityAuthRequired = true
                service.updateAntigravityAccountStatus(id: id, snapshot: nil, error: error.localizedDescription)
            } catch let error as AntigravityCLIError {
                if case let .sessionAccountMismatch(expected, actual) = error {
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
        // 启动时不立即拉起外部 CLI，避免启动弹框或拉起浏览器；仅在定期后台周期刷新。
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(900))
            guard !Task.isCancelled else { break }
            if !profiles.isEmpty {
                await refreshAllAccountStatuses(includeInactiveAntigravity: false, skipFreshAntigravity: false)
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
        if let appActivationObserver {
            NotificationCenter.default.removeObserver(appActivationObserver)
        }
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            wsCenter.removeObserver(observer)
        }
    }
}
