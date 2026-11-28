import Foundation
import Darwin

struct AntigravityQuotaBucket: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let groupName: String
    let windowName: String
    let window: String
    let remainingPercent: Int
    let resetAt: Date?
    let detail: String?
    let isDisabled: Bool

    init(
        id: String,
        groupName: String,
        windowName: String,
        window: String,
        remainingPercent: Int,
        resetAt: Date?,
        detail: String?,
        isDisabled: Bool = false
    ) {
        self.id = id
        self.groupName = groupName
        self.windowName = windowName
        self.window = window
        self.remainingPercent = remainingPercent
        self.resetAt = resetAt
        self.detail = detail
        self.isDisabled = isDisabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        groupName = try container.decode(String.self, forKey: .groupName)
        windowName = try container.decode(String.self, forKey: .windowName)
        window = try container.decode(String.self, forKey: .window)
        remainingPercent = try container.decode(Int.self, forKey: .remainingPercent)
        resetAt = try container.decodeIfPresent(Date.self, forKey: .resetAt)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        isDisabled = try container.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false
    }

    var displayTitle: String {
        let groupLabel: String
        switch groupName {
        case "Gemini Models":
            groupLabel = L10n.tr("Gemini 模型")
        case "Claude and GPT models":
            groupLabel = "Claude & GPT"
        default:
            groupLabel = groupName
        }

        let windowLabel: String
        switch window.lowercased() {
        case "5h":
            windowLabel = L10n.tr("5 小时")
        case "weekly":
            windowLabel = L10n.tr("每周")
        default:
            windowLabel = windowName
        }

        return "\(groupLabel) · \(windowLabel)"
    }
}

struct AntigravityQuotaSnapshot: Codable, Equatable, Sendable {
    let buckets: [AntigravityQuotaBucket]
    let fetchedAt: Date
}

enum AntigravityCLIError: LocalizedError, Equatable {
    case notInstalled
    case authenticationRequired
    case installFailed(String)
    case loginCancelled
    case loginTimedOut
    case commandFailed(String)
    case invalidOutput

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return L10n.tr("未检测到官方 Antigravity CLI（agy），请先点击安装。")
        case .authenticationRequired:
            return L10n.tr("Antigravity CLI 尚未登录，请在浏览器中完成登录后刷新。")
        case .installFailed(let reason):
            return L10n.format("安装 Antigravity CLI 失败：%@", reason)
        case .loginCancelled:
            return L10n.tr("已取消 Antigravity CLI 登录。")
        case .loginTimedOut:
            return L10n.tr("Antigravity CLI 登录超时（60 秒）。请在浏览器完成授权后，复制页面上的授权码粘贴到输入框并提交。")
        case .commandFailed(let reason):
            return L10n.format("读取 Antigravity CLI 额度失败：%@", reason)
        case .invalidOutput:
            return L10n.tr("Antigravity CLI 返回的额度数据格式无效。")
        }
    }
}

protocol AntigravityCLIProviding: Sendable {
    func locateBinary() -> String?
    func installCLI() async throws -> String
    func fetchUsage(homeDirectory: String?) async throws -> AntigravityQuotaSnapshot
    func loginWithBrowser(
        homeDirectory: String?,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot
    func submitAuthorizationCode(_ code: String)
    func cancelBrowserLogin()
}

extension AntigravityCLIProviding {
    func fetchUsage() async throws -> AntigravityQuotaSnapshot {
        try await fetchUsage(homeDirectory: nil)
    }

    func loginWithBrowser(
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot {
        try await loginWithBrowser(homeDirectory: nil, onAuthorizationURL: onAuthorizationURL)
    }
}

/// 通过官方 `agy` CLI（`--print /usage --output-format json`）读取个人额度与驱动浏览器登录。
final class AntigravityCLIService: AntigravityCLIProviding, @unchecked Sendable {
    private static let installScriptCommand = "curl -fsSL https://antigravity.google/cli/install.sh | bash"

    static func accountsRootDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let localDir = appSupport.appendingPathComponent("OneBoard/antigravity-accounts", isDirectory: true)
        try? fileManager.createDirectory(at: localDir, withIntermediateDirectories: true)
        return localDir
    }

    static func prepareAccountDirectory(
        accountID: UUID,
        customRoot: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let root = customRoot ?? accountsRootDirectory(fileManager: fileManager)
        let dir = root.appendingPathComponent(accountID.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        ensureKeychainsLink(in: dir, fileManager: fileManager)
        return dir
    }

    private static func ensureKeychainsLink(in homeDirectory: URL, fileManager: FileManager = .default) {
        let realHome = fileManager.homeDirectoryForCurrentUser.standardizedFileURL
        guard homeDirectory.standardizedFileURL != realHome else { return }
        let realKeychains = realHome.appendingPathComponent("Library/Keychains", isDirectory: true)
        guard fileManager.fileExists(atPath: realKeychains.path) else { return }
        let isolatedLibrary = homeDirectory.appendingPathComponent("Library", isDirectory: true)
        try? fileManager.createDirectory(at: isolatedLibrary, withIntermediateDirectories: true)
        let isolatedKeychains = isolatedLibrary.appendingPathComponent("Keychains", isDirectory: true)
        if (try? fileManager.attributesOfItem(atPath: isolatedKeychains.path)) == nil {
            try? fileManager.createSymbolicLink(at: isolatedKeychains, withDestinationURL: realKeychains)
        }
    }

    private let now: @Sendable () -> Date
    private let fileManager: FileManager
    private let extraSearchPaths: [String]
    private let lock = NSLock()
    private var activeLoginSession: ActiveLoginSession?

    private final class ActiveLoginSession: @unchecked Sendable {
        let process: Process
        private let lock = NSLock()
        private let stdinPipe: Pipe?
        private var masterFD: Int32
        var isCancelled = false

        init(process: Process, stdinPipe: Pipe? = nil, masterFD: Int32 = -1) {
            self.process = process
            self.stdinPipe = stdinPipe
            self.masterFD = masterFD
        }

        func write(_ data: Data) {
            if let stdinPipe {
                try? stdinPipe.fileHandleForWriting.write(contentsOf: data)
                return
            }
            lock.withLock {
                guard masterFD >= 0 else { return }
                data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    _ = Darwin.write(masterFD, base, raw.count)
                }
            }
        }

        func closeMaster() {
            lock.withLock {
                if masterFD >= 0 {
                    Darwin.close(masterFD)
                    masterFD = -1
                }
            }
        }
    }

    init(
        fileManager: FileManager = .default,
        extraSearchPaths: [String] = [],
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fileManager = fileManager
        self.extraSearchPaths = extraSearchPaths
        self.now = now
    }

    func locateBinary() -> String? {
        let home = fileManager.homeDirectoryForCurrentUser.path
        var candidates = extraSearchPaths + [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":").map(String.init) where !dir.isEmpty {
                candidates.append("\(dir)/agy")
            }
        }
        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if fileManager.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    func installCLI() async throws -> String {
        let result = try await runShellCommand(
            executablePath: "/bin/bash",
            arguments: ["-c", Self.installScriptCommand],
            timeout: 120
        )
        guard result.exitCode == 0 else {
            let detail = Self.cleanErrorOutput(result.stderrData, fallback: result.stdoutData)
                ?? "exit code \(result.exitCode)"
            throw AntigravityCLIError.installFailed(detail)
        }
        guard let installedPath = locateBinary() else {
            throw AntigravityCLIError.installFailed(L10n.tr("安装脚本已执行，但未找到 agy 可执行文件。"))
        }
        return installedPath
    }

    func fetchUsage(homeDirectory: String? = nil) async throws -> AntigravityQuotaSnapshot {
        guard let binaryPath = locateBinary() else {
            throw AntigravityCLIError.notInstalled
        }
        let result = try await runUsageCommand(
            binaryPath: binaryPath,
            homeDirectory: homeDirectory,
            timeout: 20,
            terminateOnAuthPrompt: true,
            onAuthorizationURL: nil,
            registerLoginSession: false
        )
        if result.authRequired {
            throw AntigravityCLIError.authenticationRequired
        }
        if result.timedOut {
            throw AntigravityCLIError.commandFailed(L10n.tr("读取额度超时，请重试。"))
        }
        guard result.exitCode == 0 else {
            let detail = Self.cleanErrorOutput(result.stderrData, fallback: result.stdoutData)
                ?? "exit code \(result.exitCode)"
            throw AntigravityCLIError.commandFailed(detail)
        }
        return try Self.parseUsageJSON(result.stdoutData, now: now())
    }

    func loginWithBrowser(
        homeDirectory: String? = nil,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot {
        guard let binaryPath = locateBinary() else {
            throw AntigravityCLIError.notInstalled
        }
        cancelBrowserLogin()
        let result = try await runUsageCommand(
            binaryPath: binaryPath,
            homeDirectory: homeDirectory,
            timeout: 90,
            terminateOnAuthPrompt: false,
            onAuthorizationURL: onAuthorizationURL,
            registerLoginSession: true
        )
        if result.cancelled {
            throw AntigravityCLIError.loginCancelled
        }
        if result.timedOut || Self.isTimedOutOutput(stderr: result.stderrData, stdout: result.stdoutData) {
            throw AntigravityCLIError.loginTimedOut
        }
        guard result.exitCode == 0 else {
            let detail = Self.cleanErrorOutput(result.stderrData, fallback: result.stdoutData)
                ?? "exit code \(result.exitCode)"
            throw AntigravityCLIError.commandFailed(detail)
        }
        return try Self.parseUsageJSON(result.stdoutData, now: now())
    }

    func submitAuthorizationCode(_ code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let session = lock.withLock { activeLoginSession }
        guard let session, let data = "\(trimmed)\n".data(using: .utf8) else { return }
        session.write(data)
    }

    func cancelBrowserLogin() {
        let session = lock.withLock { () -> ActiveLoginSession? in
            guard let session = activeLoginSession else { return nil }
            session.isCancelled = true
            return session
        }
        if let session, session.process.isRunning {
            session.process.terminate()
        }
    }

    // MARK: - Subprocess Execution

    private struct UsageCommandResult {
        let exitCode: Int32
        let stdoutData: Data
        let stderrData: Data
        let authRequired: Bool
        let timedOut: Bool
        let cancelled: Bool
    }

    private final class UsageRunState: @unchecked Sendable {
        let lock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()
        var authRequired = false
        var timedOut = false
        var didEmitAuthURL = false
        var finished = false
    }

    private func runUsageCommand(
        binaryPath: String,
        homeDirectory: String?,
        timeout: TimeInterval,
        terminateOnAuthPrompt: Bool,
        onAuthorizationURL: (@Sendable (URL) -> Void)?,
        registerLoginSession: Bool
    ) async throws -> UsageCommandResult {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binaryPath)
            process.arguments = ["--print", "/usage", "--output-format", "json"]
            process.environment = Self.enrichedEnvironment(homeDirectory: homeDirectory)

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe

            let state = UsageRunState()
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
                    let hasPrompt = text.contains("Authentication required.")
                        || Self.extractAuthorizationURL(from: text) != nil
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
                    state.lock.withLock {
                        state.stdoutData.append(chunk)
                    }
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

            process.terminationHandler = { terminated in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                let remainingOut = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
                let remainingErr = ptyReadSource == nil ? ((try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()) : Data()

                ioQueue.async {
                    ptyReadSource?.cancel()
                    if let loginSession {
                        self.lock.withLock {
                            if self.activeLoginSession === loginSession {
                                self.activeLoginSession = nil
                            }
                        }
                    }
                    let result = state.lock.withLock { () -> UsageCommandResult in
                        state.finished = true
                        state.stdoutData.append(remainingOut)
                        state.stderrData.append(remainingErr)
                        let cancelled = loginSession?.isCancelled ?? false
                        return UsageCommandResult(
                            exitCode: terminated.terminationStatus,
                            stdoutData: state.stdoutData,
                            stderrData: state.stderrData,
                            authRequired: state.authRequired,
                            timedOut: state.timedOut,
                            cancelled: cancelled
                        )
                    }
                    continuation.resume(returning: result)
                }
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
    }

    private struct ShellCommandResult {
        let exitCode: Int32
        let stdoutData: Data
        let stderrData: Data
        let timedOut: Bool
    }

    private final class ShellRunState: @unchecked Sendable {
        let lock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()
        var timedOut = false
        var finished = false
    }

    private func runShellCommand(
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

    // MARK: - Pure Parsing Helpers

    static func extractAuthorizationURL(from text: String, requireTerminator: Bool = false) -> URL? {
        guard let range = text.range(of: "https://accounts.google.com/o/oauth2/") else {
            return nil
        }
        let tail = text[range.lowerBound...]
        let end: String.Index
        if let terminator = tail.firstIndex(where: { $0.isWhitespace }) {
            end = terminator
        } else if requireTerminator {
            return nil
        } else {
            end = tail.endIndex
        }
        let candidate = String(tail[..<end])
        return URL(string: candidate)
    }

    static func parseUsageJSON(_ data: Data, now: Date = Date()) throws -> AntigravityQuotaSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let dataNode = command["data"] as? [String: Any],
              let groups = dataNode["groups"] as? [[String: Any]] else {
            throw AntigravityCLIError.invalidOutput
        }

        var buckets: [AntigravityQuotaBucket] = []
        for group in groups {
            let groupName = (group["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !groupName.isEmpty,
                  let rawBuckets = group["buckets"] as? [[String: Any]] else { continue }
            for raw in rawBuckets {
                let id = (raw["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let windowName = (raw["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let window = (raw["window"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !id.isEmpty else { continue }

                let isDisabled = (raw["disabled"] as? Bool) ?? false
                let fraction: Double
                if isDisabled {
                    fraction = 0
                } else if let n = raw["remaining_fraction"] as? NSNumber {
                    fraction = n.doubleValue
                } else if let s = raw["remaining_fraction"] as? String, let parsed = Double(s) {
                    fraction = parsed
                } else {
                    fraction = 0
                }
                let clamped = max(0, min(1, fraction))
                let percent = Int((clamped * 100).rounded())
                let resetAt = (raw["reset_time"] as? String).flatMap(Self.parseISO8601)
                let detail = (raw["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

                buckets.append(AntigravityQuotaBucket(
                    id: id,
                    groupName: groupName,
                    windowName: windowName.isEmpty ? window : windowName,
                    window: window,
                    remainingPercent: percent,
                    resetAt: resetAt,
                    detail: detail,
                    isDisabled: isDisabled
                ))
            }
        }

        guard !buckets.isEmpty else {
            throw AntigravityCLIError.invalidOutput
        }

        buckets.sort { lhs, rhs in
            let lp = groupPriority(lhs.groupName)
            let rp = groupPriority(rhs.groupName)
            if lp != rp { return lp < rp }
            if lhs.groupName != rhs.groupName { return lhs.groupName < rhs.groupName }
            let lw = windowPriority(lhs.window)
            let rw = windowPriority(rhs.window)
            if lw != rw { return lw < rw }
            return lhs.id < rhs.id
        }

        return AntigravityQuotaSnapshot(buckets: buckets, fetchedAt: now)
    }

    private static func groupPriority(_ groupName: String) -> Int {
        switch groupName {
        case "Gemini Models": return 0
        case "Claude and GPT models": return 1
        default: return 2
        }
    }

    private static func windowPriority(_ window: String) -> Int {
        switch window.lowercased() {
        case "5h": return 0
        case "weekly": return 1
        default: return 2
        }
    }

    private static func parseISO8601(_ string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    private static func enrichedEnvironment(homeDirectory: String? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let realHome = FileManager.default.homeDirectoryForCurrentUser.path
        let requiredPaths = [
            "\(realHome)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        var parts = (env["PATH"] ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        for path in requiredPaths where !parts.contains(path) {
            parts.append(path)
        }
        env["PATH"] = parts.joined(separator: ":")
        if let homeDirectory = homeDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
           !homeDirectory.isEmpty {
            ensureKeychainsLink(in: URL(fileURLWithPath: homeDirectory, isDirectory: true))
            env["HOME"] = homeDirectory
            env["XDG_CONFIG_HOME"] = "\(homeDirectory)/.config"
        }
        return env
    }

    static func isTimedOutOutput(stderr: Data, stdout: Data) -> Bool {
        let combined = [stderr, stdout]
            .compactMap { String(data: $0, encoding: .utf8)?.lowercased() }
            .joined(separator: "\n")
        if combined.contains("run 'agy' to log in") {
            return false
        }
        return combined.contains("authentication timed out")
    }

    private static func cleanErrorOutput(_ primary: Data, fallback: Data) -> String? {
        for data in [primary, fallback] {
            if let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                let singleLine = text
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                return String(singleLine.prefix(240))
            }
        }
        return nil
    }
}
