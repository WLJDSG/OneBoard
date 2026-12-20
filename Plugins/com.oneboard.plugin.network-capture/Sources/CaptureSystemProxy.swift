import Foundation
import SystemConfiguration

@MainActor
final class CaptureSystemProxy {
    private var process: Process?
    private var input: Pipe?
    private var output: Pipe?
    var event: ((String, String) -> Void)?
    static func currentNetworkService() -> String? {
        for family in ["IPv4", "IPv6"] {
            guard let global = SCDynamicStoreCopyValue(nil, "State:/Network/Global/\(family)" as CFString) as? [String: Any],
                  let id = global["PrimaryService"] as? String,
                  let service = SCDynamicStoreCopyValue(nil, "Setup:/Network/Service/\(id)" as CFString) as? [String: Any],
                  let name = service["UserDefinedName"] as? String else { continue }
            return name
        }
        return nil
    }
    static func networkServices() async -> [String] {
        (try? await Task.detached {
            let text = try CaptureCodingAgent.command("/usr/sbin/networksetup", ["-listallnetworkservices"], at: URL(fileURLWithPath: "/"))
            return text.split(separator: "\n").dropFirst().map(String.init).filter { !$0.hasPrefix("*") }
        }.value) ?? []
    }
    static func recoverIfNeeded() async -> String? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        let directory = CaptureRuntime.directory
        let file = directory.appendingPathComponent("proxy-lease.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let executable = OneBoardNetworkCapturePluginEntry.pluginBundleURL.appendingPathComponent("Contents/Helpers/oneboard-capture-guardian")
        do {
            let result = try await Task.detached { try CaptureCodingAgent.command(executable.path, ["--recover", file.path], at: directory) }.value
            return result.contains("restored") || result.contains("active") ? nil : "代理恢复仍需处理，请查看系统网络设置"
        } catch { return "代理恢复失败，请查看系统网络设置；原配置快照仍保留在本机" }
        #endif
    }
    func start(service: String, port: Int, enginePID: Int32) throws {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        guard process == nil else { throw CaptureFailure(message: "系统代理仍在接管或恢复中") }
        let url = OneBoardNetworkCapturePluginEntry.pluginBundleURL.appendingPathComponent("Contents/Helpers/oneboard-capture-guardian")
        guard FileManager.default.isExecutableFile(atPath: url.path) else { throw CaptureFailure(message: "安装包缺少系统代理恢复器") }
        let p = Process(); p.executableURL = url
        p.arguments = [service, String(port), String(enginePID), CaptureRuntime.directory.appendingPathComponent("proxy-lease.json").path]
        let input = Pipe(), output = Pipe(); p.standardInput = input; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        let decoder = CaptureEventDecoder()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let bytes = handle.availableData
            if bytes.isEmpty { handle.readabilityHandler = nil; return }
            let lines = decoder.append(bytes)
            Task { @MainActor [weak self] in
                for line in lines {
                    guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: String] else { continue }
                    self?.event?(object["event"] ?? "error", object["message"] ?? "")
                }
            }
        }
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in self?.process = nil; self?.input = nil; self?.output = nil }
        }
        try p.run(); self.process = p; self.input = input; self.output = output
        #endif
    }
    func stop() { try? input?.fileHandleForWriting.close(); input = nil }
    func waitForRestore() async {
        stop()
        for _ in 0..<20 {
            if process?.isRunning != true { return }
            try? await Task.sleep(for: .milliseconds(250))
        }
        // Keep the independent guardian alive to finish restoration after host exit.
    }
}
