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
    private var statusRefreshTask: Task<Void, Never>?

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
        guard !isSwitching else { return L10n.tr("正在切换，请稍后重试") }
        isSwitching = true
        defer {
            isSwitching = false
            refreshState()
        }
        do {
            let target = service.profiles.first(where: { $0.id == id })
            let isAntigravity = target?.agyHomePath != nil
            try await service.switchAccount(id: id)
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

    /// 任务由账号模型持有，切换设置页不取消网络请求。
    func refreshStatusesInBackground() {
        guard pageStatusRefreshTask == nil else { return }
        pageStatusRefreshTask = Task { [weak self] in
            guard let self else { return }
            defer { pageStatusRefreshTask = nil }
            await refreshAllAccountStatuses()
        }
    }

    func refreshAllAccountStatuses() async {
        guard refreshingAccountIDs.isEmpty else { return }
        for profile in profiles {
            guard !Task.isCancelled else { break }
            await refreshAccountStatus(id: profile.id)
        }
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
        defer { isLoggingInAntigravityCLI = false }
        do {
            let snapshot = try await antigravityCLI.loginWithBrowser(
                homeDirectory: accountDir.path,
                clearKeychainBeforeLogin: true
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
        defer { isLoggingInAntigravityCLI = false }
        do {
            let resolvedHome = agyHomePath.isEmpty ? nil : agyHomePath
            let snapshot = try await antigravityCLI.loginWithBrowser(
                homeDirectory: resolvedHome,
                clearKeychainBeforeLogin: true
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
        defer { isLoggingInAntigravityCLI = false }
        do {
            let snapshot = try await antigravityCLI.loginWithBrowser(homeDirectory: activeProfile?.agyHomePath) { [weak self] url in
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

    func submitAntigravityAuthCode(_ code: String) {
        antigravityCLI.submitAuthorizationCode(code)
    }

    func cancelAntigravityLogin() {
        antigravityCLI.cancelBrowserLogin()
        antigravityAuthorizationURL = nil
        isLoggingInAntigravityCLI = false
    }

    func refreshAccountStatus(id: UUID) async {
        guard refreshingAccountIDs.insert(id).inserted else { return }
        defer {
            refreshingAccountIDs.remove(id)
            refreshState()
        }
        if let profile = profiles.first(where: { $0.id == id }),
           let agyHomePath = profile.agyHomePath {
            do {
                let resolvedHome = agyHomePath.isEmpty ? nil : agyHomePath
                var snapshot = try await antigravityCLI.fetchUsage(homeDirectory: resolvedHome)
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
                await refreshAllAccountStatuses()
            }
        }
    }

    deinit {
        statusRefreshTask?.cancel()
        pageStatusRefreshTask?.cancel()
    }
}
