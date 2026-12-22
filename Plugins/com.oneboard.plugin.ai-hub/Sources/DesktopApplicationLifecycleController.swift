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
        let childPIDs = await captureBundleDescendantPIDs(of: applications)
        let allPIDs = Array(Set(rootPIDs + childPIDs))

        for application in applications {
            _ = application.terminate()
        }

        let gracefulDeadline = DispatchTime.now().uptimeNanoseconds + gracefulWaitNanoseconds
        let rootsExited = await waitUntilExited(rootPIDs, deadline: gracefulDeadline)
        if rootsExited {
            let childGraceDeadline = DispatchTime.now().uptimeNanoseconds + 500_000_000
            if await waitUntilExited(childPIDs, deadline: childGraceDeadline) {
                return
            }
        }

        for pid in allPIDs where isProcessRunning(pid) {
            _ = Darwin.kill(pid, SIGTERM)
        }

        let termDeadline = DispatchTime.now().uptimeNanoseconds + 5_000_000_000
        if await waitUntilExited(allPIDs, deadline: termDeadline) {
            return
        }

        for pid in allPIDs where isProcessRunning(pid) {
            _ = Darwin.kill(pid, SIGKILL)
        }

        let finalDeadline = DispatchTime.now().uptimeNanoseconds + 3_000_000_000
        guard await waitUntilExited(allPIDs, deadline: finalDeadline) else {
            throw DesktopApplicationLifecycleError.closeFailed(displayName)
        }
    }

    private func captureBundleDescendantPIDs(of applications: [NSRunningApplication]) async -> [pid_t] {
        let rootPIDs = Set(applications.map(\.processIdentifier))
        let bundlePaths = applications.compactMap { $0.bundleURL?.standardizedFileURL.path }
        let psResult = await Task.detached(priority: .userInitiated) {
            ProcessRunner.run(
                executablePath: "/bin/ps",
                arguments: ["-axo", "pid=,ppid=,command="],
                timeout: 3
            )
        }.value
        guard !psResult.timedOut,
              psResult.exitCode == 0,
              let text = String(data: psResult.stdoutData, encoding: .utf8) else {
            return []
        }
        return Self.parseBundleDescendantPIDs(text, rootPIDs: rootPIDs, bundlePaths: bundlePaths)
    }

    static func parseBundleDescendantPIDs(
        _ psOutput: String,
        rootPIDs: Set<pid_t>,
        bundlePaths: [String]
    ) -> [pid_t] {
        guard !rootPIDs.isEmpty else { return [] }
        let currentPID = getpid()
        let normalizedBundlePrefixes = bundlePaths
            .map { $0.hasSuffix("/") ? $0 : "\($0)/" }
            .filter { !$0.isEmpty }

        struct ProcessRow {
            let pid: pid_t
            let ppid: pid_t
            let command: String
        }

        var rows: [ProcessRow] = []
        var childrenByParent: [pid_t: [pid_t]] = [:]
        for line in psOutput.split(separator: "\n") {
            let fields = line.split(maxSplits: 2, whereSeparator: \Character.isWhitespace)
            guard fields.count == 3,
                  let pid = pid_t(fields[0]),
                  let ppid = pid_t(fields[1]) else { continue }
            let command = String(fields[2])
            rows.append(ProcessRow(pid: pid, ppid: ppid, command: command))
            childrenByParent[ppid, default: []].append(pid)
        }

        var descendants = Set<pid_t>()
        var queue = Array(rootPIDs)
        while let parent = queue.popLast() {
            for child in childrenByParent[parent] ?? [] {
                if !rootPIDs.contains(child), descendants.insert(child).inserted {
                    queue.append(child)
                }
            }
        }

        return rows.compactMap { row in
            guard row.pid != currentPID,
                  !rootPIDs.contains(row.pid),
                  descendants.contains(row.pid) else { return nil }
            if normalizedBundlePrefixes.isEmpty {
                return row.pid
            }
            return normalizedBundlePrefixes.contains(where: { row.command.contains($0) }) ? row.pid : nil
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
