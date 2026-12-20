import Foundation
import Darwin

/// 仅负责一次 nettop 子进程；结果返回前完成自己的进程和管道清理。
struct MacStatusAppUsageSampler: Sendable {
    struct Sample: Sendable {
        enum Outcome: String, Sendable {
            case success, launchFailed, timedOut, cancelled, outputLimitExceeded, failed, invalidOutput
        }
        let outcome: Outcome
        let output: String
        let processIdentifier: Int32?
        let exitStatus: Int32?
    }

    var executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
    var arguments = ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]
    var timeout: TimeInterval = 3
    var outputLimit = 262_144

    func sample() async -> Sample {
        let operation = Operation(configuration: self)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: operation.run())
                }
            }
        } onCancel: {
            operation.cancel()
        }
    }

    // 配置不可变，cancelled 仅在锁内访问；Process/pipe/data 限同一 worker。
    private final class Operation: @unchecked Sendable {
        private let configuration: MacStatusAppUsageSampler
        private let lock = NSLock()
        private var cancelled = false

        init(configuration: MacStatusAppUsageSampler) { self.configuration = configuration }
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        private var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }

        func run() -> Sample {
            #if ONEBOARD_MAC_APP_STORE
            return Sample(outcome: .failed, output: "", processIdentifier: nil, exitStatus: nil)
            #else
            if isCancelled { return Sample(outcome: .cancelled, output: "", processIdentifier: nil, exitStatus: nil) }
            let process = Process()
            let pipe = Pipe()
            defer {
                try? pipe.fileHandleForReading.close()
                try? pipe.fileHandleForWriting.close()
            }
            let descriptor = pipe.fileHandleForReading.fileDescriptor
            let flags = fcntl(descriptor, F_GETFL)
            guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
                return Sample(outcome: .failed, output: "", processIdentifier: nil, exitStatus: nil)
            }
            process.executableURL = configuration.executableURL
            process.arguments = configuration.arguments
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch {
                return Sample(outcome: .launchFailed, output: "", processIdentifier: nil, exitStatus: nil)
            }
            try? pipe.fileHandleForWriting.close()
            let identifier = process.processIdentifier
            let deadline = ProcessInfo.processInfo.systemUptime + configuration.timeout
            var data = Data()
            var bytes = [UInt8](repeating: 0, count: 8192)
            var failure: Sample.Outcome?
            var terminateDeadline: TimeInterval?
            while true {
                let now = ProcessInfo.processInfo.systemUptime
                if process.isRunning {
                    if isCancelled { failure = failure ?? .cancelled }
                    if now >= deadline { failure = failure ?? .timedOut }
                }
                let count = bytes.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
                if count > 0, failure == nil {
                    if count > configuration.outputLimit - data.count { failure = .outputLimitExceeded }
                    else { data.append(contentsOf: bytes.prefix(count)) }
                } else if count < 0, errno != EAGAIN, errno != EWOULDBLOCK, errno != EINTR {
                    failure = failure ?? .failed
                }
                if !process.isRunning {
                    // 已退出的子进程仍可能有缓冲输出，读完当前可用字节即可；不等其他写端。
                    if count > 0, failure == nil { continue }
                    break
                }
                if failure != nil {
                    if let terminateDeadline {
                        if now >= terminateDeadline { _ = Darwin.kill(identifier, SIGKILL) }
                    } else {
                        process.terminate()
                        terminateDeadline = now + 0.1
                    }
                }
                if count <= 0 || failure != nil { Thread.sleep(forTimeInterval: 0.01) }
            }
            process.waitUntilExit()
            if let failure { return Sample(outcome: failure, output: "", processIdentifier: identifier, exitStatus: process.terminationStatus) }
            guard process.terminationStatus == 0 else {
                return Sample(outcome: .failed, output: "", processIdentifier: identifier, exitStatus: process.terminationStatus)
            }
            guard let output = String(data: data, encoding: .utf8) else {
                return Sample(outcome: .invalidOutput, output: "", processIdentifier: identifier, exitStatus: process.terminationStatus)
            }
            return Sample(outcome: .success, output: output, processIdentifier: identifier, exitStatus: process.terminationStatus)
            #endif
        }
    }
}
