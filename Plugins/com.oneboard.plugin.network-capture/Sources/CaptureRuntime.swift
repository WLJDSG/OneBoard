import Foundation

struct CaptureConfiguration: Codable {
    var port = 8899
    var uploadKB = 0
    var downloadKB = 0
    var useSystemProxy = true
    var networkService = "Wi-Fi"
    var automaticallySelectNetworkService: Bool? = true
    var mode = "regular"
    var target = ""
    var domains = ""
    var listenHost = "127.0.0.1"
    var deviceIP = ""
    func arguments(directory: URL, addon: URL) throws -> [String] {
        guard (0...10240).contains(uploadKB), (0...10240).contains(downloadKB) else { throw CaptureFailure(message: "限速范围为 0–10240 KB/s，0 表示不限速") }
        guard (uploadKB == 0 && downloadKB == 0) || mode == "regular" else { throw CaptureFailure(message: "带宽限速当前用于网页 / 系统 / 手机 HTTP 代理接入") }
        guard (1024...65535).contains(port) else { throw CaptureFailure(message: "端口应为 1024–65535") }
        let hosts = domains.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
        guard hosts.allSatisfy({ $0.range(of: "^[A-Za-z0-9.*-]+$", options: .regularExpression) != nil }) else {
            throw CaptureFailure(message: "域名格式无效；留空即可抓取全部，或填写 api.example.com")
        }
        var modeArgument = mode
        switch mode {
        case "regular", "wireguard": break
        case "local":
            guard !target.isEmpty, target.range(of: "^[^,:!\\r\\n]+$", options: .regularExpression) != nil else { throw CaptureFailure(message: "请选择 App 进程或填写 PID") }
            modeArgument += ":" + target
        case "reverse", "upstream":
            guard let url = URL(string: target), ["http", "https", "tcp", "udp", "dns", "http3"].contains(url.scheme ?? ""), url.host != nil, url.user == nil else { throw CaptureFailure(message: "请输入不含凭据的 HTTP(S) 目标地址") }
            if mode == "upstream", let scheme = URL(string: target)?.scheme, !["http", "https"].contains(scheme) { throw CaptureFailure(message: "上游代理只支持 HTTP(S) 地址") }
            modeArgument += ":" + target
        default: throw CaptureFailure(message: "此接入模式尚未通过运行时验证")
        }
        if listenHost != "127.0.0.1" && mode != "wireguard" {
            guard mode == "regular", deviceIP.range(of: "^(?:[0-9]{1,3}\\.){3}[0-9]{1,3}$", options: .regularExpression) != nil,
                  deviceIP.split(separator: ".").allSatisfy({ Int($0).map { (0...255).contains($0) } ?? false }) else { throw CaptureFailure(message: "手机接入请填写唯一允许的设备 IPv4 地址") }
        }
        let regex = hosts.isEmpty ? "" : "(?i)^(?:" + hosts.map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: "\\*", with: ".*") }.joined(separator: "|") + ")(?::[0-9]+)?$"
        return ["-q", "--mode", modeArgument, "--listen-host", mode == "wireguard" ? "0.0.0.0" : listenHost, "--listen-port", String(port),
                "--set", "confdir=" + directory.path, "--set", "allow_hosts=" + regex,
                "--set", "connection_strategy=lazy", "--set", "anticomp=true",
                "--set", "block_global=true", "-s", addon.path]
    }
}

/// Serial decoder bounds transport memory before handing events to the main actor.
final class CaptureEventDecoder: @unchecked Sendable {
    private var buffer = Data()
    private var searchedBytes = 0
    private let lock = NSLock()
    func append(_ data: Data) -> [Data] {
        lock.lock(); defer { lock.unlock() }
        buffer.append(data)
        guard buffer.count <= 2 * 1024 * 1024 else { buffer.removeAll(); searchedBytes = 0; return [] }
        var lines: [Data] = []
        var start = buffer.startIndex
        var search = buffer.index(start, offsetBy: searchedBytes)
        while let end = buffer[search...].firstIndex(of: 10) {
            lines.append(Data(buffer[start..<end]))
            start = buffer.index(after: end); search = start
        }
        buffer.removeSubrange(buffer.startIndex..<start)
        searchedBytes = buffer.count
        return lines
    }
}

final class CaptureEventInbox: @unchecked Sendable {
    private let lock = NSLock()
    private let decoder = CaptureEventDecoder()
    private var messages: [[String: Any]] = []
    private var bytes = 0
    private var dropped = 0
    func append(_ data: Data) {
        let lines = decoder.append(data)
        for line in lines {
            // Check capacity before decoding. Never hold the lock during JSON/base64 work:
            // the main actor must be able to drain immediately even for a large response.
            lock.lock()
            let full = messages.count >= 128 || bytes + line.count > 8 * 1024 * 1024
            if full { dropped += 1 }
            lock.unlock()
            if full { continue }
            struct Envelope: Decodable { let event: String?; let flow: CaptureFlow? }
            let value: [String: Any]
            if let envelope = try? JSONDecoder().decode(Envelope.self, from: line),
               envelope.event == "flow", let flow = envelope.flow {
                value = ["event": "flow", "flow": flow]
            } else if let metadata = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                value = metadata
            } else { continue }
            lock.lock()
            if messages.count >= 128 || bytes + line.count > 8 * 1024 * 1024 { dropped += 1 }
            else { messages.append(value); bytes += line.count }
            lock.unlock()
        }
    }
    func drain() -> ([[String: Any]], Int) {
        lock.lock(); defer { lock.unlock() }
        let result = (messages, dropped); messages = []; bytes = 0; dropped = 0
        return result
    }
}

@MainActor
final class CaptureRuntime {
    private var process: Process?
    private var input: FileHandle?
    private var output: Pipe?
    private var errorPipe: Pipe?
    private var generation = UUID()
    private let writer = DispatchQueue(label: "oneboard.capture.commands")
    private var startup: Task<Void, Never>?
    private var pump: Task<Void, Never>?
    private var inbox: CaptureEventInbox?
    var event: (([String: Any]) -> Void)?
    var isRunning: Bool { process?.isRunning == true }
    var processID: Int32? { process?.processIdentifier }
    static var directory: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["ONEBOARD_CAPTURE_TEST_DIRECTORY"] { return URL(fileURLWithPath: path) }
        #endif
        return (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent("OneBoard/NetworkCapture", isDirectory: true)
    }
    static var rustCaptureExecutable: URL? {
        let pluginBundleURL = OneBoardNetworkCapturePluginEntry.pluginBundleURL
        let pluginDir = pluginBundleURL.deletingLastPathComponent()
        let cwd = FileManager.default.currentDirectoryPath
        let paths = [
            ProcessInfo.processInfo.environment["ONEBOARD_RUST_CAPTURE_ENGINE"] ?? "",
            pluginBundleURL.appendingPathComponent("Contents/Helpers/oneboard-capture").path,
            pluginDir.appendingPathComponent("oneboard-capture").path,
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/oneboard-capture").path,
            (cwd as NSString).appendingPathComponent("CoreRust/target/release/oneboard-capture"),
            (cwd as NSString).appendingPathComponent("CoreRust/target/debug/oneboard-capture"),
        ]
        return paths.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
    static var executable: URL? {
        let pluginBundleURL = OneBoardNetworkCapturePluginEntry.pluginBundleURL
        let pluginDir = pluginBundleURL.deletingLastPathComponent()
        let paths = [
            pluginDir.appendingPathComponent("mitmproxy.app/Contents/MacOS/mitmdump").path,
            pluginBundleURL.appendingPathComponent("Contents/Helpers/mitmproxy.app/Contents/MacOS/mitmdump").path,
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/mitmproxy.app/Contents/MacOS/mitmdump").path,
            ProcessInfo.processInfo.environment["ONEBOARD_CAPTURE_ENGINE"] ?? "",
        ]
        return paths.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
    static var addon: URL? {
        let pluginBundleURL = OneBoardNetworkCapturePluginEntry.pluginBundleURL
        let pluginDir = pluginBundleURL.deletingLastPathComponent()
        let paths = [
            pluginBundleURL.appendingPathComponent("Contents/Resources/oneboard_capture.py").path,
            pluginDir.appendingPathComponent("oneboard_capture.py").path,
            Bundle.main.resourceURL?.appendingPathComponent("Capture/oneboard_capture.py").path ?? "",
            ProcessInfo.processInfo.environment["ONEBOARD_CAPTURE_ADDON"] ?? "",
        ]
        return paths.first { !$0.isEmpty && FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
    static func canUseRustEngine(
        for configuration: CaptureConfiguration,
        certificateOnly: Bool = false,
        replayOnly: Bool = false
    ) -> Bool {
        let preferMitmproxy = ProcessInfo.processInfo.environment["ONEBOARD_PREFER_MITMPROXY"] == "1"
        return !preferMitmproxy
            && !certificateOnly
            && !replayOnly
            && configuration.mode == "regular"
            && configuration.uploadKB == 0
            && configuration.downloadKB == 0
            && rustCaptureExecutable != nil
    }

    func start(_ configuration: CaptureConfiguration, certificateOnly: Bool = false, replayOnly: Bool = false) throws {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        guard !isRunning else { throw CaptureFailure(message: "抓包引擎仍在运行，请先停止") }
        let canUseRustEngine = Self.canUseRustEngine(
            for: configuration,
            certificateOnly: certificateOnly,
            replayOnly: replayOnly
        )

        let directory = Self.directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        var privateDirectory = directory
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try privateDirectory.setResourceValues(values)

        let p = Process()
        if canUseRustEngine, let rustBin = Self.rustCaptureExecutable {
            try? CaptureCertificate.ensureGenerated(directory: directory)
            let certStatus = try? CaptureCertificate.status(directory: directory)
            var args = [
                "--listen", "\(configuration.listenHost):\(configuration.port)",
                "--parent-pid", String(ProcessInfo.processInfo.processIdentifier),
            ]
            if certStatus?.trusted == true {
                let certPath = directory.appendingPathComponent("mitmproxy-ca-cert.cer").path
                let keyPath = directory.appendingPathComponent("mitmproxy-ca-key.pem").path
                if FileManager.default.fileExists(atPath: certPath),
                   FileManager.default.fileExists(atPath: keyPath) {
                    args += ["--mitm-ca-cert", certPath, "--mitm-ca-key", keyPath]
                }
            }
            p.executableURL = rustBin
            p.arguments = args
            p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"]
        } else {
            guard let executable = Self.executable, let addon = Self.addon else {
                throw CaptureFailure(message: "安装包缺少抓包运行时，请重新安装完整版本")
            }
            var args = try configuration.arguments(directory: directory, addon: addon)
            if certificateOnly || replayOnly { args += ["--set", "server=false"] }
            p.executableURL = executable
            p.arguments = args
            p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8",
                             "ONEBOARD_DEVICE_IP": configuration.deviceIP, "PYTHONUNBUFFERED": "1",
                             "ONEBOARD_CERTIFICATE_ONLY": certificateOnly ? "1" : "0"]
        }
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        p.standardInput = stdin; p.standardOutput = stdout; p.standardError = stderr
        let inbox = CaptureEventInbox(); self.inbox = inbox
        let token = UUID(); generation = token
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let bytes = handle.availableData
            guard !bytes.isEmpty else { handle.readabilityHandler = nil; return }
            inbox.append(bytes)
        }
        // Drain stderr without logging captured addresses or user credentials.
        stderr.fileHandleForReading.readabilityHandler = { handle in
            if handle.availableData.isEmpty { handle.readabilityHandler = nil }
        }
        p.terminationHandler = { [weak self] process in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.drainInbox(); self.pump?.cancel(); self.inbox = nil
                self.startup?.cancel(); self.input = nil; self.process = nil
                self.output?.fileHandleForReading.readabilityHandler = nil
                self.errorPipe?.fileHandleForReading.readabilityHandler = nil
                self.output = nil; self.errorPipe = nil
                self.event?(["event": "stopped", "code": process.terminationStatus])
            }
        }
        try p.run()
        process = p; input = stdin.fileHandleForWriting; output = stdout; errorPipe = stderr
        pump = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self, self.generation == token else { return }
                self.drainInbox()
            }
        }
        startup = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.event?(["event": "error", "message": "引擎启动超时，请检查端口占用或系统权限"])
            self.stop()
        }
        #endif
    }
    private func drainInbox() {
        guard let (lines, dropped) = inbox?.drain() else { return }
        var flows: [CaptureFlow] = []
        func publishFlows() {
            guard !flows.isEmpty else { return }
            event?(["event": "flows", "flows": flows])
            flows.removeAll(keepingCapacity: true)
        }
        for value in lines {
            if let flow = value["flow"] as? CaptureFlow, value["event"] as? String == "flow" {
                flows.append(flow)
            } else {
                // Preserve control-event ordering, including stop and breakpoint events.
                publishFlows()
                if value["event"] as? String == "ready" { startup?.cancel() }
                event?(value)
            }
        }
        publishFlows()
        if dropped > 0 { event?(["event": "dropped", "count": dropped]) }
    }
    func send(_ command: [String: Any]) throws {
        guard let input, isRunning else { throw CaptureFailure(message: "请先启动抓包引擎") }
        var bytes = try JSONSerialization.data(withJSONObject: command)
        guard bytes.count < 2 * 1024 * 1024 else { throw CaptureFailure(message: "命令内容超过 2 MB") }
        bytes.append(10)
        // Bounded command writes are serialized. A pipe may block; write away from the UI thread.
        writer.async {
            try? input.write(contentsOf: bytes)
        }
    }
    func stop() {
        startup?.cancel()
        guard let p = process else { return }
        try? send(["action": "stop"])
        try? input?.close(); input = nil
        Task {
            try? await Task.sleep(for: .seconds(3))
            if p.isRunning { p.terminate() }
        }
    }
}
