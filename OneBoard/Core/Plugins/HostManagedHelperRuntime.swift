import Foundation

/// 已安装或开发者挂载的外部插件记录。
public struct InstalledPluginRecord: Identifiable, Hashable, Sendable {
    public var id: String { manifest.id }
    public let manifest: OneBoardPluginManifest
    public let directoryURL: URL
    public let isDeveloperLink: Bool
    public let commands: [OneBoardPluginCommandManifest]
    public let lastError: String?

    public init(
        manifest: OneBoardPluginManifest,
        directoryURL: URL,
        isDeveloperLink: Bool,
        commands: [OneBoardPluginCommandManifest] = [],
        lastError: String? = nil
    ) {
        self.manifest = manifest
        self.directoryURL = directoryURL
        self.isDeveloperLink = isDeveloperLink
        self.commands = commands
        self.lastError = lastError
    }
}

/// 宿主托管型外部二进制 Helper 插件运行时（P5-D 双轨架构）：
/// 不依赖 SMAppService，由宿主通过 Foundation.Process 统一拉起、采集日志并在停用或退出时优雅终止。
@MainActor
public final class HostManagedHelperRuntime {
    public let manifest: OneBoardPluginManifest
    public let executableURL: URL
    public private(set) var isRunning = false

    private let onLog: @MainActor @Sendable (OneBoardPluginLogEntry) -> Void
    private var process: Process?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?

    public init(
        manifest: OneBoardPluginManifest,
        executableURL: URL,
        onLog: @escaping @MainActor @Sendable (OneBoardPluginLogEntry) -> Void = { _ in }
    ) {
        self.manifest = manifest
        self.executableURL = executableURL
        self.onLog = onLog
    }

    public func start(arguments: [String] = [], environment: [String: String]? = nil) throws {
        guard !isRunning else { return }
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw OneBoardPluginValidationError.missingEntryFile(manifest.entry)
        }
        let proc = Process()
        proc.executableURL = executableURL
        proc.arguments = arguments
        if let environment {
            proc.environment = environment
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        let pluginID = manifest.id
        let logCallback = onLog
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                Task { @MainActor in
                    logCallback(OneBoardPluginLogEntry(pluginID: pluginID, level: "info", message: text))
                }
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                Task { @MainActor in
                    logCallback(OneBoardPluginLogEntry(pluginID: pluginID, level: "warn", message: text))
                }
            }
        }
        proc.terminationHandler = { [weak self] terminated in
            Task { @MainActor [weak self] in
                self?.isRunning = false
                self?.process = nil
                self?.stdoutPipe?.fileHandleForReading.readabilityHandler = nil
                self?.stderrPipe?.fileHandleForReading.readabilityHandler = nil
                self?.stdoutPipe = nil
                self?.stderrPipe = nil
                logCallback(OneBoardPluginLogEntry(pluginID: pluginID, level: "info", message: "Helper exited (code \(terminated.terminationStatus))"))
            }
        }
        try proc.run()
        self.process = proc
        self.stdoutPipe = outPipe
        self.stderrPipe = errPipe
        self.isRunning = true
        onLog(OneBoardPluginLogEntry(pluginID: pluginID, level: "info", message: "Started helper \(manifest.name)"))
    }

    public func stop() {
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        stdoutPipe = nil
        stderrPipe = nil
        isRunning = false
    }
}
