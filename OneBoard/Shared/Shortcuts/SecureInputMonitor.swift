import AppKit
import Carbon.HIToolbox
import Foundation
import IOKit

/// 安全输入（Secure Event Input）锁定状态快照。
struct SecureInputState: Equatable, Sendable {
    let isLocked: Bool
    let ownerPID: pid_t?
    let ownerAppName: String?

    static let unlocked = SecureInputState(isLocked: false, ownerPID: nil, ownerAppName: nil)

    var bannerTitle: String {
        if let appName = ownerAppName, !appName.isEmpty {
            return L10n.format("全局快捷键已暂停：%@ 正在使用安全输入", appName)
        }
        return L10n.tr("全局快捷键已暂停：有应用正在使用安全输入")
    }

    var compactSubtitle: String {
        if let appName = ownerAppName, !appName.isEmpty {
            return L10n.format("%@ 正在使用安全输入", appName)
        }
        return L10n.tr("有应用正在使用安全输入")
    }
}

/// 零权限检测 macOS Secure Event Input 锁定状态与来源应用（通过 Carbon + IOKit IOConsoleUsers）。
/// 采用按需低能耗策略：仅在切换前台应用/唤醒时单次检测，或在设置页/菜单栏可见期间低频刷新。
@MainActor
final class SecureInputMonitor: ObservableObject {
    static let shared = SecureInputMonitor()

    @Published private(set) var state: SecureInputState = .unlocked

    private var activeTokens: Set<String> = []
    private var pollTimer: Timer?
    private var debounceTask: Task<Void, Never>?
    private var workspaceObservers: [NSObjectProtocol] = []

    private init() {
        installWorkspaceObservers()
    }

    /// 面板或设置页可见时注册观察；关闭时务必调用 `endObserving(token:)` 停止定时器。
    func beginObserving(token: String) {
        activeTokens.insert(token)
        refreshNow()
        ensureTimerRunning()
    }

    func endObserving(token: String) {
        activeTokens.remove(token)
        if activeTokens.isEmpty {
            pollTimer?.invalidate()
            pollTimer = nil
        }
    }

    /// 立即同步检测一次当前安全输入锁定状态。
    func refreshNow() {
        let next = Self.inspectSystemState()
        if next != state {
            state = next
            if next.isLocked {
                AppLogger.shared.info("[SecureInputMonitor] 检测到安全输入锁定, pid=\(next.ownerPID ?? -1), app=\(next.ownerAppName ?? "unknown")")
            }
        }
    }

    /// 尝试激活持有安全输入锁定的来源应用，便于用户离开密码输入框或重启该应用。
    func activateOwnerApplication() {
        guard let pid = state.ownerPID,
              let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated else {
            return
        }
        app.activate(options: [.activateIgnoringOtherApps])
    }

    /// 纯静态检测方法，供录屏按键回显或单元测试直接调用。
    nonisolated static func inspectSystemState() -> SecureInputState {
        guard IsSecureEventInputEnabled() else {
            return .unlocked
        }
        let pid = resolveSecureInputPID()
        let appName: String? = pid.flatMap { runningPID in
            NSRunningApplication(processIdentifier: runningPID)?.localizedName
        }
        return SecureInputState(isLocked: true, ownerPID: pid, ownerAppName: appName)
    }

    private nonisolated static func resolveSecureInputPID() -> pid_t? {
        let rootEntry = IORegistryGetRootEntry(kIOMainPortDefault)
        guard rootEntry != 0 else { return nil }
        defer { IOObjectRelease(rootEntry) }

        guard let prop = IORegistryEntryCreateCFProperty(
            rootEntry,
            "IOConsoleUsers" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue(),
              let users = prop as? [[String: Any]] else {
            return nil
        }

        for user in users {
            if let pidNumber = user["kCGSSessionSecureInputPID"] as? NSNumber {
                let pid = pid_t(pidNumber.int32Value)
                if pid > 0 { return pid }
            }
        }
        return nil
    }

    private func installWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let activateObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.scheduleDebouncedRefresh() }
        }
        let wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.scheduleDebouncedRefresh() }
        }
        workspaceObservers = [activateObserver, wakeObserver]
    }

    private func scheduleDebouncedRefresh() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.refreshNow()
        }
    }

    private func ensureTimerRunning() {
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshNow() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }
}
