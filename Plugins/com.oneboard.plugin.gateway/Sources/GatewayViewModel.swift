import AppKit
import Foundation

enum GatewayStatusKind: Equatable {
    case info
    case success
    case error
}

@MainActor
final class GatewayViewModel: ObservableObject {
    static let shared = GatewayViewModel()

    @Published private(set) var snapshot = NetworkSnapshot(
        gateway: nil,
        interfaceName: nil,
        serviceName: nil,
        localIPv4: nil,
        dnsServers: []
    )
    @Published private(set) var profiles: [GatewayProfile] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var isSwitching = false
    @Published private(set) var switchingProfileID: UUID?
    @Published private(set) var isHelperInstalled = false
    @Published private(set) var isOperatingHelper = false
    @Published var statusMessage: String?
    @Published private(set) var statusKind: GatewayStatusKind = .info

    private let service: any GatewayServicing
    private let profileStore: GatewayProfileStore
    private let authorizer: PluginSensitiveAuthorizing
    private var refreshTimer: Timer?
    private var statusDismissTask: Task<Void, Never>?

    init(
        service: any GatewayServicing = GatewayService(),
        profileStore: GatewayProfileStore = .shared,
        authorizer: PluginSensitiveAuthorizing = PluginBiometricAuthorizer()
    ) {
        self.service = service
        self.profileStore = profileStore
        self.authorizer = authorizer
        loadProfiles()
        refresh()
        refreshHelperStatus()
    }

    var activeProfile: GatewayProfile? {
        snapshot.activeProfile(from: profiles)
    }

    var displayGateway: String {
        activeProfile.map { "\($0.title) \($0.gateway)" }
            ?? snapshot.gateway
            ?? "未知网关"
    }

    var displayService: String {
        [snapshot.serviceName, snapshot.localIPv4]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    func loadProfiles() {
        profiles = profileStore.initializeDefaultsIfNeeded()
    }

    func addProfile(_ profile: GatewayProfile) {
        profileStore.add(profile)
        profiles = profileStore.profiles
        syncWhitelistIfNeeded()
    }

    func updateProfile(_ profile: GatewayProfile) {
        profileStore.update(profile)
        profiles = profileStore.profiles
        syncWhitelistIfNeeded()
    }

    func deleteProfile(id: UUID) {
        profileStore.delete(id: id)
        profiles = profileStore.profiles
        syncWhitelistIfNeeded()
    }

    func refresh() {
        guard !isRefreshing, !isSwitching else { return }
        isRefreshing = true
        Task.detached(priority: .userInitiated) { [service] in
            let nextSnapshot = service.currentSnapshot()
            let helperInstalled = service.isHelperInstalled()
            await MainActor.run {
                self.snapshot = nextSnapshot
                self.isHelperInstalled = helperInstalled
                self.isRefreshing = false
            }
        }
    }

    func refreshHelperStatus() {
        Task.detached(priority: .utility) { [service] in
            let helperInstalled = service.isHelperInstalled()
            await MainActor.run {
                self.isHelperInstalled = helperInstalled
            }
        }
    }

    /// 启动网关变化轮询（面板显示时调用）
    func startPolling(interval: TimeInterval = 5.0) {
        stopPolling()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    /// 停止网关变化轮询（面板关闭时调用）
    func stopPolling() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func setStatus(_ message: String, kind: GatewayStatusKind, autoDismissAfter: TimeInterval? = nil) {
        statusDismissTask?.cancel()
        statusDismissTask = nil
        statusKind = kind
        statusMessage = message
        guard let autoDismissAfter, autoDismissAfter > 0 else { return }
        statusDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(autoDismissAfter * 1_000_000_000))
            guard !Task.isCancelled, let self, self.statusMessage == message else { return }
            self.statusMessage = nil
            self.statusDismissTask = nil
        }
    }

    func clearStatus() {
        statusDismissTask?.cancel()
        statusDismissTask = nil
        statusMessage = nil
    }

    func clearTransientStatus() {
        guard statusKind != .error else { return }
        clearStatus()
    }

    func switchGateway(to profile: GatewayProfile) {
        guard !isSwitching else { return }
        isSwitching = true
        switchingProfileID = profile.id
        setStatus("正在切换到 \(profile.title)...", kind: .info)

        let ips = Array(Set(whitelistIPs + profile.dnsServers + [profile.gateway])).filter(GatewayProfile.isValidIPv4)
        Task { [service] in
            do {
                let installed = await Task.detached { service.isHelperInstalled() }.value
                if !installed {
                    self.setStatus("请先授权安装网关 Helper…", kind: .info)
                    PluginAuxiliaryWindowFocus.beginPermissionFlow(originWindow: NSApp.keyWindow)
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            try service.installHelper(allowedIPs: ips)
                        }.value
                        PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
                    } catch {
                        PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
                        throw error
                    }
                    self.isHelperInstalled = await Task.detached { service.isHelperInstalled() }.value
                    guard self.isHelperInstalled else {
                        throw GatewayError.commandFailed("Helper 尚未启用，请完成系统管理员授权后重试")
                    }
                    NotificationCenter.default.post(name: Notification.Name("OneBoardSystemCapabilityStatusDidChange"), object: nil)
                }
                self.setStatus("正在切换到 \(profile.title)...", kind: .info)
                let result = try await Task.detached(priority: .userInitiated) {
                    try service.switchGateway(to: profile, snapshot: service.currentSnapshot())
                    return (service.currentSnapshot(), service.isHelperInstalled())
                }.value
                self.snapshot = result.0
                self.isHelperInstalled = result.1
                self.isSwitching = false
                self.switchingProfileID = nil
                self.setStatus("已切换到 \(profile.title)", kind: .success, autoDismissAfter: 2.2)
            } catch {
                self.isSwitching = false
                self.switchingProfileID = nil
                self.setStatus(error.localizedDescription, kind: .error)
                self.refreshHelperStatus()
            }
        }
    }

    func installHelper() {
        guard !isOperatingHelper else { return }
        isOperatingHelper = true
        setStatus("正在安装 OneBoard 网关免密 Helper...", kind: .info)
        PluginAuxiliaryWindowFocus.beginPermissionFlow(originWindow: NSApp.keyWindow)
        let ips = whitelistIPs
        Task.detached(priority: .userInitiated) { [service, ips] in
            do {
                try service.installHelper(allowedIPs: ips)
                await MainActor.run {
                    self.isOperatingHelper = false
                    self.isHelperInstalled = service.isHelperInstalled()
                    self.setStatus("网关免密 Helper 已启用", kind: .success, autoDismissAfter: 2.2)
                    NotificationCenter.default.post(name: Notification.Name("OneBoardSystemCapabilityStatusDidChange"), object: nil)
                    PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
                }
            } catch {
                await MainActor.run {
                    self.isOperatingHelper = false
                    if Self.isUserCancellation(error) {
                        self.clearStatus()
                    } else {
                        self.setStatus(error.localizedDescription, kind: .error)
                    }
                    self.refreshHelperStatus()
                    PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
                }
            }
        }
    }

    func uninstallHelper() {
        guard !isOperatingHelper else { return }
        isOperatingHelper = true
        setStatus("正在卸载 OneBoard 网关免密 Helper...", kind: .info)
        PluginAuxiliaryWindowFocus.beginPermissionFlow(originWindow: NSApp.keyWindow)
        Task { [service, authorizer] in
            do {
                try await authorizer.authorize(reason: "确认卸载 OneBoard 网关 Helper")
                let installed = try await Task.detached(priority: .userInitiated) {
                    try service.uninstallHelper()
                    return service.isHelperInstalled()
                }.value
                self.isOperatingHelper = false
                self.isHelperInstalled = installed
                self.setStatus("网关免密 Helper 已卸载", kind: .success, autoDismissAfter: 2.2)
                NotificationCenter.default.post(name: Notification.Name("OneBoardSystemCapabilityStatusDidChange"), object: nil)
                PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
            } catch {
                self.isOperatingHelper = false
                if Self.isUserCancellation(error) {
                    self.clearStatus()
                } else {
                    self.setStatus(error.localizedDescription, kind: .error)
                }
                self.refreshHelperStatus()
                PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
            }
        }
    }

    private static func isUserCancellation(_ error: Error) -> Bool {
        let message = error.localizedDescription
        if message.contains("User canceled") || message.contains("(-128)") || message.contains("已取消") {
            return true
        }
        let nsError = error as NSError
        return nsError.domain == "com.apple.LocalAuthentication"
            && [-2, -4, -9].contains(nsError.code)
    }

    private var whitelistIPs: [String] {
        profiles.map(\.gateway).filter { !$0.isEmpty } + profiles.flatMap(\.dnsServers)
    }

    private func syncWhitelistIfNeeded() {
        guard isHelperInstalled else { return }
        let ips = whitelistIPs
        Task.detached(priority: .utility) { [service, ips] in
            try? service.syncWhitelist(ips: ips)
        }
    }
}
