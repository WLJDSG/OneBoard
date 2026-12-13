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

    final class UsageRunState: @unchecked Sendable {
        let lock = NSLock()
        let process = Process()
        var stdoutData = Data()
        var stderrData = Data()
        var authRequired = false
        var timedOut = false
        var didEmitAuthURL = false
        var started = false
        var cancelledByTask = false
        var finished = false
    }

    /// 额度查询子进程的浏览器隔离：在 PATH 前置一个只含 `open`/`xdg-open` 空实现的临时目录。
    /// 这是 `BROWSER` 环境变量之外的兜底；显式登录流程不会创建它。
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

    func runUsageCommand(
        binaryPath: String,
        homeDirectory: String?,
        timeout: TimeInterval,
        terminateOnAuthPrompt: Bool,
        onAuthorizationURL: (@Sendable (URL) -> Void)?,
        registerLoginSession: Bool
    ) async throws -> UsageCommandResult {
        let browserGuard = terminateOnAuthPrompt ? BrowserLaunchGuard(fileManager: fileManager) : nil
        defer { browserGuard?.cleanup() }
        let state = UsageRunState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let process = state.process
                process.executableURL = URL(fileURLWithPath: binaryPath)
                process.arguments = ["--print", "/usage", "--output-format", "json"]
                var env = Self.enrichedEnvironment(homeDirectory: homeDirectory)
                if terminateOnAuthPrompt {
                    // 额度查询时禁止 agy 自动拉起默认浏览器打开登录页。
                    env["BROWSER"] = "/usr/bin/true"
                    if let guardDirectory = browserGuard?.directory {
                        env["PATH"] = "\(guardDirectory.path):\(env["PATH"] ?? "")"
                    }
                }
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe

                let ioQueue = DispatchQueue(label: "com.oneboard.antigravity-cli.io")

            func handleStderrChunk(_ chunk: Data) {
                enum Action {
                    case none
                    case terminateAuth
                    case emitURL(URL)
                }
                let action: Action = state.lock.withLock {
                    state.stderrData.append(chunk)
                    guard let text = String(data: state.stderrData, encoding: .utf8) else {
                        return .none
                    }
                    let hasPrompt = Self.containsAuthenticationPrompt(text)
                    if terminateOnAuthPrompt, hasPrompt {
                        state.authRequired = true
                        return .terminateAuth
                    }
                    if !terminateOnAuthPrompt,
                       let url = Self.extractAuthorizationURL(from: text, requireTerminator: true),
                       !state.didEmitAuthURL {
                        state.didEmitAuthURL = true
                        return .emitURL(url)
                    }
                    return .none
                }
                switch action {
                case .none:
                    break
                case .terminateAuth:
                    if process.isRunning { process.terminate() }
                case .emitURL(let url):
                    onAuthorizationURL?(url)
                }
            }

            let loginSession: ActiveLoginSession?
            var ptySlaveHandle: FileHandle?
            var ptyReadSource: DispatchSourceRead?

            if registerLoginSession {
                var masterFD: Int32 = -1
                var slaveFD: Int32 = -1
                if Darwin.openpty(&masterFD, &slaveFD, nil, nil, nil) == 0 {
                    let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
                    ptySlaveHandle = slaveHandle
                    process.standardInput = slaveHandle
                    process.standardError = slaveHandle

                    let session = ActiveLoginSession(process: process, masterFD: masterFD)
                    lock.withLock {
                        activeLoginSession = session
                    }
                    loginSession = session

                    let source = DispatchSource.makeReadSource(fileDescriptor: masterFD, queue: ioQueue)
                    source.setEventHandler {
                        var buffer = [UInt8](repeating: 0, count: 4096)
                        let n = Darwin.read(masterFD, &buffer, buffer.count)
                        if n > 0 {
                            handleStderrChunk(Data(bytes: buffer, count: n))
                        } else {
                            source.cancel()
                        }
                    }
                    source.setCancelHandler {
                        session.closeMaster()
                    }
                    source.resume()
                    ptyReadSource = source
                } else {
                    process.standardError = stderrPipe
                    let stdinPipe = Pipe()
                    process.standardInput = stdinPipe
                    let session = ActiveLoginSession(process: process, stdinPipe: stdinPipe)
                    lock.withLock {
                        activeLoginSession = session
                    }
                    loginSession = session
                }
            } else {
                process.standardInput = FileHandle.nullDevice
                process.standardError = stderrPipe
                loginSession = nil
            }

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                ioQueue.async {
                    let text: String? = state.lock.withLock {
                        state.stdoutData.append(chunk)
                        return String(data: state.stdoutData, encoding: .utf8)
                    }
                    guard terminateOnAuthPrompt, let text, Self.containsAuthenticationPrompt(text) else {
                        return
                    }
                    let shouldTerminate = state.lock.withLock { () -> Bool in
                        guard !state.finished else { return false }
                        state.authRequired = true
                        return true
                    }
                    if shouldTerminate, process.isRunning { process.terminate() }
                }
            }

            if ptyReadSource == nil {
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    ioQueue.async {
                        handleStderrChunk(chunk)
                    }
                }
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

            let activePtySource = ptyReadSource
            process.terminationHandler = { terminated in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                let remainingOut = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
                let remainingErr = activePtySource == nil ? ((try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()) : Data()

                ioQueue.async {
                    activePtySource?.cancel()
                    if let loginSession {
                        self.lock.withLock {
                            if self.activeLoginSession === loginSession {
                                self.activeLoginSession = nil
                            }
                        }
                    }
                    let (result, cancelledByTask) = state.lock.withLock { () -> (UsageCommandResult, Bool) in
                        state.finished = true
                        state.stdoutData.append(remainingOut)
                        state.stderrData.append(remainingErr)
                        let cancelled = loginSession?.isCancelled ?? false
                        let commandResult = UsageCommandResult(
                            exitCode: terminated.terminationStatus,
                            stdoutData: state.stdoutData,
                            stderrData: state.stderrData,
                            authRequired: state.authRequired,
                            timedOut: state.timedOut,
                            cancelled: cancelled
                        )
                        return (commandResult, state.cancelledByTask)
                    }
                    if cancelledByTask {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(returning: result)
                    }
                }
            }

            let cancelledBeforeStart = state.lock.withLock { () -> Bool in
                if state.cancelledByTask {
                    state.finished = true
                    return true
                }
                state.started = true
                return false
            }
            if cancelledBeforeStart {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                ptyReadSource?.cancel()
                try? ptySlaveHandle?.close()
                if let loginSession {
                    lock.withLock {
                        if activeLoginSession === loginSession {
                            activeLoginSession = nil
                        }
                    }
                }
                continuation.resume(throwing: CancellationError())
                return
            }

            do {
                try process.run()
                try? ptySlaveHandle?.close()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                ptyReadSource?.cancel()
                try? ptySlaveHandle?.close()
                if let loginSession {
                    lock.withLock {
                        if activeLoginSession === loginSession {
                            activeLoginSession = nil
                        }
                    }
                }
                continuation.resume(throwing: AntigravityCLIError.commandFailed(error.localizedDescription))
            }
        }
        } onCancel: {
            let shouldTerminate = state.lock.withLock { () -> Bool in
                state.cancelledByTask = true
                return state.started && !state.finished
            }
            if shouldTerminate, state.process.isRunning {
                state.process.terminate()
            }
        }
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
    }
}
