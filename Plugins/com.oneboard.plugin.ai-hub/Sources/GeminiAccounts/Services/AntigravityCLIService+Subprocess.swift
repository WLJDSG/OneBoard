import Foundation
import Darwin


extension AntigravityCLIService {
    // MARK: - Subprocess Execution

    struct UsageCommandResult: Sendable {
        let exitCode: Int32
        let stdoutData: Data
        let stderrData: Data
        let authRequired: Bool
        let timedOut: Bool
        let cancelled: Bool
    }

    #if ONEBOARD_MAC_APP_STORE
    #else
    final class UsageRunState: @unchecked Sendable {
        let lock = NSLock()
        let process = Process()
        var stdoutData = Data()
        var stderrData = Data()
        var authRequired = false
        var timedOut = false
        var didEmitAuthURL = false
        var finished = false

        func terminate() {
            guard process.isRunning else { return }
            process.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, process.isRunning else { return }
                Darwin.kill(process.processIdentifier, SIGKILL)
            }
        }
    }

    /// 额度查询子进程的浏览器隔离：在 PATH 前置一个只含 `open`/`xdg-open` 空实现的临时目录。
    /// 这是 `BROWSER` 环境变量之外的兜底，登录和刷新都由宿主控制是否开网页。
    final class BrowserLaunchGuard: @unchecked Sendable {
        let directory: URL?
        private let fileManager: FileManager

        init(fileManager: FileManager) {
            self.fileManager = fileManager
            let dir = fileManager.temporaryDirectory
                .appendingPathComponent("oneboard-agy-no-browser-\(UUID().uuidString)", isDirectory: true)
            do {
                try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
                let script = "#!/bin/sh\nexit 0\n"
                for name in ["open", "xdg-open"] {
                    let url = dir.appendingPathComponent(name)
                    try script.write(to: url, atomically: true, encoding: .utf8)
                    try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
                directory = dir
            } catch {
                directory = nil
            }
        }

        func cleanup() {
            guard let directory else { return }
            try? fileManager.removeItem(at: directory)
        }

        deinit { cleanup() }
    }

    /// 显式登录通过管道收发链接和授权码，额度查询无交互、无浏览器。
    #endif
    func runCLICommand(
        binaryPath: String,
        homeDirectory: String?,
        timeout: TimeInterval,
        onAuthorizationURL: (@Sendable (URL) -> Void)?
    ) async throws -> UsageCommandResult {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        let isLogin = onAuthorizationURL != nil
        let browserGuard = BrowserLaunchGuard(fileManager: fileManager)
        defer { browserGuard.cleanup() }
        let state = UsageRunState()
        let process = state.process
        process.executableURL = URL(fileURLWithPath: binaryPath)
        process.arguments = isLogin ? ["login", "--no-browser"] : ["usage", "--json"]
        var env = Self.enrichedEnvironment(homeDirectory: homeDirectory)
        env["BROWSER"] = "/usr/bin/true"
        if let directory = browserGuard.directory {
            env["PATH"] = "\(directory.path):\(env["PATH"] ?? "")"
        }
        process.environment = env
        let session = isLogin ? ActiveLoginSession(process: process) : nil
        if let session {
            process.standardInput = session.stdinPipe
            lock.withLock { activeLoginSession = session }
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        defer {
            lock.withLock {
                if activeLoginSession === session { activeLoginSession = nil }
            }
        }
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result: UsageCommandResult = try await withCheckedThrowingContinuation { continuation in
                let readers = DispatchGroup()
                let queue = DispatchQueue.global(qos: .userInitiated)
                process.terminationHandler = { terminated in
                    state.lock.withLock { state.finished = true }
                    readers.notify(queue: queue) {
                        let (cancelled, submitted, writeFailed) = self.lock.withLock {
                            (session?.isCancelled ?? false, session?.submitted ?? false, session?.writeFailed ?? false)
                        }
                        if isLogin, !cancelled {
                            // 两个管道都可能输出错误。只向上层传递分类结果，不保留授权链接或回显。
                            let failure = state.lock.withLock {
                                Self.loginFailure(
                                    stdout: state.stdoutData, stderr: state.stderrData,
                                    exitCode: terminated.terminationStatus, submitted: submitted,
                                    timedOut: state.timedOut, writeFailed: writeFailed
                                )
                            }
                            if let failure {
                                AppLogger.app.warning("[Antigravity] submitted=\(submitted) exit=\(terminated.terminationStatus) \(failure.localizedDescription)")
                                continuation.resume(throwing: failure)
                                return
                            }
                        }
                        let result = state.lock.withLock {
                            UsageCommandResult(
                                exitCode: terminated.terminationStatus,
                                stdoutData: isLogin ? Data() : state.stdoutData,
                                stderrData: isLogin ? Data() : state.stderrData,
                                authRequired: state.authRequired,
                                timedOut: state.timedOut,
                                cancelled: cancelled
                            )
                        }
                        continuation.resume(returning: result)
                    }
                }

                // 退出很快时也要等两个管道读到 EOF，避免漏掉末尾的登录提示。
                readers.enter()
                defer { readers.leave() }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: isLogin
                        ? AntigravityCLIError.loginFailed(L10n.format("无法启动 Antigravity CLI（错误 %@）。", String((error as NSError).code)))
                        : AntigravityCLIError.commandFailed(error.localizedDescription))
                    return
                }
                if Task.isCancelled || lock.withLock({ session?.isCancelled == true }) {
                    state.terminate()
                }
                for pipe in [stdout, stderr] {
                    queue.async(group: readers) {
                        let handle = pipe.fileHandleForReading
                        var buffer = [UInt8](repeating: 0, count: 8192)
                        while true {
                            let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
                            if count < 0, errno == EINTR { continue }
                            guard count > 0 else { break }
                            var url: URL?
                            var stop = false
                            state.lock.withLock {
                                let isOutput = pipe === stdout
                                let limit = 1024 * 1024
                                guard state.stdoutData.count + state.stderrData.count + count <= limit else {
                                    stop = true
                                    return
                                }
                                if isOutput {
                                    state.stdoutData.append(buffer, count: count)
                                } else {
                                    state.stderrData.append(buffer, count: count)
                                }
                                let data = isOutput ? state.stdoutData : state.stderrData
                                let text = String(decoding: data, as: UTF8.self)
                                if !isLogin, Self.containsAuthenticationPrompt(text) {
                                    state.authRequired = true
                                    stop = true
                                } else if isLogin, !state.didEmitAuthURL, !state.finished,
                                          let link = Self.extractAuthorizationURL(from: text, requireTerminator: true) {
                                    state.didEmitAuthURL = true
                                    url = link
                                }
                            }
                            if stop { state.terminate(); break }
                            if let url { onAuthorizationURL?(url) }
                        }
                    }
                }
                queue.asyncAfter(deadline: .now() + timeout) { [weak state] in
                    guard let state else { return }
                    let stop = state.lock.withLock {
                        guard !state.finished else { return false }
                        state.timedOut = true
                        return true
                    }
                    if stop { state.terminate() }
                }
            }
            if !isLogin { try Task.checkCancellation() }
            return result
        } onCancel: {
            state.terminate()
        }
        #endif
    }

    struct ShellCommandResult {
        let exitCode: Int32
        let stdoutData: Data
        let stderrData: Data
        let timedOut: Bool
    }

    final class ShellRunState: @unchecked Sendable {
        let lock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()
        var timedOut = false
        var finished = false
    }

    func runShellCommand(
        executablePath: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> ShellCommandResult {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.environment = Self.enrichedEnvironment()

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let state = ShellRunState()
            let ioQueue = DispatchQueue(label: "com.oneboard.antigravity-install.io")

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                ioQueue.async { state.lock.withLock { state.stdoutData.append(chunk) } }
            }
            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                ioQueue.async { state.lock.withLock { state.stderrData.append(chunk) } }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                let shouldTerminate = state.lock.withLock { () -> Bool in
                    guard !state.finished else { return false }
                    state.timedOut = true
                    return true
                }
                if shouldTerminate, process.isRunning {
                    process.terminate()
                }
            }

            process.terminationHandler = { terminated in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                let remOut = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
                let remErr = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
                ioQueue.async {
                    let result = state.lock.withLock { () -> ShellCommandResult in
                        state.finished = true
                        state.stdoutData.append(remOut)
                        state.stderrData.append(remErr)
                        return ShellCommandResult(
                            exitCode: terminated.terminationStatus,
                            stdoutData: state.stdoutData,
                            stderrData: state.stderrData,
                            timedOut: state.timedOut
                        )
                    }
                    continuation.resume(returning: result)
                }
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: AntigravityCLIError.installFailed(error.localizedDescription))
            }
        }
        #endif
    }
}
