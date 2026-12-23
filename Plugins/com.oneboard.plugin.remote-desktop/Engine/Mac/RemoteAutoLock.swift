import CoreGraphics
import Foundation

/// Optional display sleep / lock when the last approved viewer disconnects.
/// Never runs synchronously on the main thread and skips locking while a local user is active.
@MainActor
enum RemoteAutoLock {
    static let defaultsKey = "remote.lockOnDisconnect"
    nonisolated static let minimumIdleSeconds: TimeInterval = 3.0
    private static var pendingTask: Task<Void, Never>?

    enum Decision: Equatable {
        case skip
        case lockNow
        case deferCheck(TimeInterval)
    }

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    static func decide(enabled: Bool,
                       wasApprovedHost: Bool,
                       remainingApprovedLinks: Int,
                       idleSeconds: TimeInterval,
                       lastRemoteInputAge: TimeInterval?,
                       minIdleSeconds: TimeInterval = minimumIdleSeconds) -> Decision {
        guard enabled, wasApprovedHost, remainingApprovedLinks == 0 else { return .skip }
        let safeIdle = idleSeconds.isFinite ? max(0, idleSeconds) : 0
        if safeIdle >= minIdleSeconds {
            return .lockNow
        }
        if let age = lastRemoteInputAge, age.isFinite, age >= 0, age < minIdleSeconds {
            let delay = max(0.25, minIdleSeconds - safeIdle + 0.25)
            return .deferCheck(delay)
        }
        return .skip
    }

    static func shouldTriggerLock(enabled: Bool,
                                  wasApprovedHost: Bool,
                                  remainingApprovedLinks: Int,
                                  idleSeconds: @autoclosure () -> TimeInterval,
                                  minIdleSeconds: TimeInterval = minimumIdleSeconds) -> Bool {
        decide(enabled: enabled,
               wasApprovedHost: wasApprovedHost,
               remainingApprovedLinks: remainingApprovedLinks,
               idleSeconds: idleSeconds(),
               lastRemoteInputAge: nil,
               minIdleSeconds: minIdleSeconds) == .lockNow
    }

    static func cancelPendingLock() {
        pendingTask?.cancel()
        pendingTask = nil
    }

    private static var currentIdleSeconds: TimeInterval {
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        return idle.isFinite ? max(0, idle) : 0
    }

    static func triggerIfNeeded(wasApprovedHost: Bool,
                                remainingApprovedLinks: Int,
                                lastRemoteInputAge: TimeInterval? = nil,
                                hasActiveViewers: @escaping @MainActor () -> Bool = { false }) {
        cancelPendingLock()
        switch decide(enabled: isEnabled,
                      wasApprovedHost: wasApprovedHost,
                      remainingApprovedLinks: remainingApprovedLinks,
                      idleSeconds: currentIdleSeconds,
                      lastRemoteInputAge: lastRemoteInputAge) {
        case .skip:
            return
        case .lockNow:
            runDisplaySleep()
        case .deferCheck(let delay):
            pendingTask = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                pendingTask = nil
                guard isEnabled, !hasActiveViewers(), currentIdleSeconds >= minimumIdleSeconds else { return }
                runDisplaySleep()
            }
        }
    }

    private static func runDisplaySleep() {
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["displaysleepnow"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }
}
