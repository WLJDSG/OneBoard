import Foundation

public struct ProcessRunResult: Sendable {
    public let exitCode: Int32
    public let stdoutData: Data
    public let stderrData: Data
    public let timedOut: Bool

    public init(exitCode: Int32, stdoutData: Data, stderrData: Data, timedOut: Bool) {
        self.exitCode = exitCode
        self.stdoutData = stdoutData
        self.stderrData = stderrData
        self.timedOut = timedOut
    }

    public var stdoutString: String {
        String(data: stdoutData, encoding: .utf8) ?? ""
    }

    public var stderrString: String {
        String(data: stderrData, encoding: .utf8) ?? ""
    }
}

/// 统一外部子进程执行器：异步排空管道避免死锁，并在超时后自动终止子进程。
public enum ProcessRunner {
    public static func run(
        executablePath: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        currentDirectoryURL: URL? = nil,
        timeout: TimeInterval = 10
    ) -> ProcessRunResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        if let currentDirectoryURL {
            process.currentDirectoryURL = currentDirectoryURL
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutBox = LockedDataBox()
        let stderrBox = LockedDataBox()
        let readGroup = DispatchGroup()

        let exitSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exitSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            AppLogger.shared.error("[ProcessRunner] 启动进程失败 \(executablePath, privacy: .public): \(error.localizedDescription, privacy: .public)")
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
            return ProcessRunResult(exitCode: -1, stdoutData: Data(), stderrData: Data(), timedOut: false)
        }

        // A failed launch can close the read ends. Never race that cleanup with a reader.
        // Drain both streams before waiting so neither pipe can block the child.
        for (pipe, box) in [(stdoutPipe, stdoutBox), (stderrPipe, stderrBox)] {
            readGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                defer { readGroup.leave() }
                let handle = pipe.fileHandleForReading
                defer { try? handle.close() }
                do {
                    box.set(try handle.readToEnd() ?? Data())
                } catch {
                    AppLogger.shared.error("[ProcessRunner] 读取子进程管道失败")
                }
            }
        }

        let waitResult = exitSemaphore.wait(timeout: .now() + max(0.1, timeout))
        var timedOut = false
        if waitResult == .timedOut {
            timedOut = true
            AppLogger.shared.warning("[ProcessRunner] 进程超时(\(timeout)s)已终止: \(executablePath, privacy: .public)")
            process.terminate()
            if exitSemaphore.wait(timeout: .now() + 1.0) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = exitSemaphore.wait(timeout: .now() + 0.5)
            }
        }

        _ = readGroup.wait(timeout: .now() + 1.0)
        let finalOut = stdoutBox.get()
        let finalErr = stderrBox.get()

        let status: Int32 = timedOut ? -1 : process.terminationStatus
        return ProcessRunResult(
            exitCode: status,
            stdoutData: finalOut,
            stderrData: finalErr,
            timedOut: timedOut
        )
    }
}

private final class LockedDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ newValue: Data) {
        lock.withLock { data = newValue }
    }

    func get() -> Data {
        lock.withLock { data }
    }
}
