import Foundation
import Darwin

struct ProxySnapshot: Codable, Equatable {
    var enabled: Bool
    var server: String
    var port: Int
}
struct ProxyLease: Codable {
    var service: String
    var port: Int
    var web: ProxySnapshot
    var secure: ProxySnapshot
}
struct GuardianError: Error { var message: String }

func run(_ arguments: [String]) throws -> String {
    let p = Process()
    #if GUARDIAN_TEST
    p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ONEBOARD_TEST_NETWORKSETUP"]!)
    #else
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
    #endif
    p.arguments = arguments
    p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
    #if GUARDIAN_TEST
    p.environment?["ONEBOARD_TEST_STATE"] = ProcessInfo.processInfo.environment["ONEBOARD_TEST_STATE"]
    #endif
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
    try p.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    guard p.terminationStatus == 0, !text.localizedCaseInsensitiveContains("Error:") else { throw GuardianError(message: "系统未允许代理设置变更，请检查网络服务名称及管理员权限") }
    return text
}
func snapshot(_ service: String, secure: Bool) throws -> ProxySnapshot {
    let text = try run([secure ? "-getsecurewebproxy" : "-getwebproxy", service])
    var values: [String: String] = [:]
    for line in text.components(separatedBy: "\n") {
        let parts = line.components(separatedBy: ":")
        if parts.count >= 2 { values[parts[0]] = parts.dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces) }
    }
    guard values["Enabled"] != nil, let port = Int(values["Port"] ?? "") else { throw GuardianError(message: "无法读取当前网络代理，未接管配置") }
    guard values["Authenticated Proxy Enabled"] != "1" else { throw GuardianError(message: "当前代理使用认证，请改用手动代理或上游代理模式") }
    return ProxySnapshot(enabled: values["Enabled"] == "Yes", server: values["Server"] ?? "", port: port)
}
func set(_ value: ProxySnapshot, service: String, secure: Bool) throws {
    let command = secure ? "-setsecurewebproxy" : "-setwebproxy"
    // networksetup accepts an empty server for restoring an unconfigured service.
    _ = try run([command, service, value.server, String(value.port), "off"])
    _ = try run([secure ? "-setsecurewebproxystate" : "-setwebproxystate", service, value.enabled ? "on" : "off"])
}
func emit(_ event: String, _ message: String = "") {
    let bytes = try! JSONSerialization.data(withJSONObject: ["event": event, "message": message])
    FileHandle.standardOutput.write(bytes); FileHandle.standardOutput.write(Data([10]))
}
func restore(_ lease: ProxyLease) -> Bool {
    var restored = true
    for (secure, original) in [(false, lease.web), (true, lease.secure)] {
        do {
            let current = try snapshot(lease.service, secure: secure)
            if current == original { continue }
            guard current.server == "127.0.0.1", current.port == lease.port, current.enabled else {
                emit("conflict", "代理配置已被其他程序更改，保留当前配置；原配置快照仍在本机。")
                restored = false; continue
            }
            try set(original, service: lease.service, secure: secure)
            guard try snapshot(lease.service, secure: secure) == original else { throw GuardianError(message: "系统代理恢复校验失败") }
        } catch { emit("recoveryRequired", (error as? GuardianError)?.message ?? "恢复系统代理失败"); restored = false }
    }
    return restored
}

@main struct Guardian {
    static func main() {
        let args = CommandLine.arguments
        if args.count == 3 && args[1] == "--recover" {
            let file = URL(fileURLWithPath: args[2])
            let fd = open(file.path + ".lock", O_CREAT | O_RDWR, 0o600)
            guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { emit("active", "代理恢复器仍在运行"); exit(0) }
            defer { flock(fd, LOCK_UN); close(fd) }
            do {
                guard FileManager.default.fileExists(atPath: file.path) else { emit("restored", "无需恢复"); return }
                let lease = try JSONDecoder().decode(ProxyLease.self, from: Data(contentsOf: file))
                guard restore(lease) else { exit(2) }
                try FileManager.default.removeItem(at: file); emit("restored", "已恢复上次抓包的系统代理")
            } catch { emit("error", "无法恢复，请核对系统网络设置"); exit(1) }
            return
        }
        guard args.count == 5, let port = Int(args[2]), (1024...65535).contains(port), let engine = Int32(args[3]), engine > 1 else { emit("error", "代理恢复器参数无效"); exit(1) }
        let service = args[1]; let file = URL(fileURLWithPath: args[4])
        // A per-user lock serializes leases across windows and app instances.
        let lockPath = file.path + ".lock"
        let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { emit("error", "另一个抓包会话已接管系统代理"); exit(1) }
        defer { flock(fd, LOCK_UN); close(fd) }
        var lease: ProxyLease?
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                let previous = try JSONDecoder().decode(ProxyLease.self, from: Data(contentsOf: file))
                guard restore(previous) else { throw GuardianError(message: "上次代理恢复存在冲突，请先核对系统网络设置") }
                try FileManager.default.removeItem(at: file)
            }
            let automatic = try run(["-getautoproxyurl", service])
            let discovery = try run(["-getproxyautodiscovery", service])
            guard !automatic.contains("Enabled: Yes"), !discovery.contains(": On") else { throw GuardianError(message: "当前网络启用了 PAC 或自动发现，请使用手动代理或指定 App 模式") }
            let value = ProxyLease(service: service, port: port, web: try snapshot(service, secure: false), secure: try snapshot(service, secure: true))
            try JSONEncoder().encode(value).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            lease = value
            let owned = ProxySnapshot(enabled: true, server: "127.0.0.1", port: port)
            try set(owned, service: service, secure: false); try set(owned, service: service, secure: true)
            guard try snapshot(service, secure: false) == owned, try snapshot(service, secure: true) == owned else { throw GuardianError(message: "系统代理接管未通过校验") }
            emit("ready", "已接管 \(service) 的 HTTP / HTTPS 代理")
            // Closing stdin, host death, or engine death always initiates restoration.
            _ = fcntl(STDIN_FILENO, F_SETFL, O_NONBLOCK)
            while kill(engine, 0) == 0 {
                var byte: UInt8 = 0
                let count = read(STDIN_FILENO, &byte, 1)
                if count == 0 || count > 0 { break }
                Thread.sleep(forTimeInterval: 0.5)
            }
            if restore(value) { try FileManager.default.removeItem(at: file); emit("restored", "系统代理已恢复") }
            else { exit(2) }
        } catch {
            emit("error", (error as? GuardianError)?.message ?? "无法接管系统代理")
            if let lease, restore(lease) { try? FileManager.default.removeItem(at: file) }
            exit(1)
        }
    }
}
