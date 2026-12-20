import CoreGraphics
import Foundation

/// Optional display sleep / lock when the last approved viewer disconnects.
/// Never runs synchronously on the main thread and skips locking while a local user is active.
@MainActor
enum RemoteAutoLock {
    static let defaultsKey = "remote.lockOnDisconnect"
    nonisolated static let minimumIdleSeconds: TimeInterval = 3.0

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    static func shouldTriggerLock(enabled: Bool,
                                  wasApprovedHost: Bool,
                                  remainingApprovedLinks: Int,
                                  idleSeconds: @autoclosure () -> TimeInterval,
                                  minIdleSeconds: TimeInterval = minimumIdleSeconds) -> Bool {
        enabled && wasApprovedHost && remainingApprovedLinks == 0 && idleSeconds() >= minIdleSeconds
    }

    private static var currentIdleSeconds: TimeInterval {
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        return idle.isFinite ? max(0, idle) : 0
    }

    static func triggerIfNeeded(wasApprovedHost: Bool, remainingApprovedLinks: Int) {
        guard shouldTriggerLock(enabled: isEnabled,
                                wasApprovedHost: wasApprovedHost,
                                remainingApprovedLinks: remainingApprovedLinks,
                                idleSeconds: currentIdleSeconds) else {
            return
        }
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
