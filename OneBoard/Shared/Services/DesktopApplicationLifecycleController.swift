import AppKit
import Darwin
import Foundation

@MainActor
protocol DesktopApplicationLifecycleControlling {
    var isRunning: Bool { get }
    func closeAndWait() async throws
    func launch() async throws
}

enum DesktopApplicationLifecycleError: LocalizedError {
    case closeFailed(String)
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .closeFailed(let name):
            return L10n.format("无法关闭正在运行的 %@，请先手动退出后重试", name)
        case .launchFailed(let name):
            return L10n.format("账号已切换，但未能自动重启 %@", name)
        }
    }
}

/// 通用的 macOS 桌面应用生命周期控制器（退出、等待进程完全结束、重新启动）。
@MainActor
final class SystemDesktopApplicationLifecycleController: DesktopApplicationLifecycleControlling {
    private let bundleIdentifier: String
    private let displayName: String
    private let gracefulWaitNanoseconds: UInt64 = 2_000_000_000
    private let totalWaitNanoseconds: UInt64 = 15_000_000_000
    private let pollNanoseconds: UInt64 = 120_000_000

    init(bundleIdentifier: String, displayName: String) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
    }

    var isRunning: Bool {
        !runningApplications.isEmpty
    }

    func closeAndWait() async throws {
        let applications = runningApplications
        guard !applications.isEmpty else { return }

        let rootPIDs = applications.map(\.processIdentifier)
        for application in applications {
            _ = application.terminate()
        }

        let gracefulDeadline = DispatchTime.now().uptimeNanoseconds + gracefulWaitNanoseconds
        if await waitUntilExited(rootPIDs, deadline: gracefulDeadline) {
            return
        }

        for pid in rootPIDs where isProcessRunning(pid) {
            _ = Darwin.kill(pid, SIGTERM)
        }

        let finalDeadline = DispatchTime.now().uptimeNanoseconds + totalWaitNanoseconds
        guard await waitUntilExited(rootPIDs, deadline: finalDeadline) else {
            throw DesktopApplicationLifecycleError.closeFailed(displayName)
        }
    }

    func launch() async throws {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            throw DesktopApplicationLifecycleError.launchFailed(displayName)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
                if error == nil {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: DesktopApplicationLifecycleError.launchFailed(self.displayName))
                }
            }
        }
    }

    private var runningApplications: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
    }

    private func waitUntilExited(_ pids: [pid_t], deadline: UInt64) async -> Bool {
        while pids.contains(where: isProcessRunning) {
            if DispatchTime.now().uptimeNanoseconds >= deadline {
                return false
            }
            try? await Task.sleep(nanoseconds: pollNanoseconds)
        }
        return true
    }

    private func isProcessRunning(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if Darwin.kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }
}
