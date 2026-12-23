import AppKit
import Foundation

/// 本机 TCP 监听端口及其对应进程信息。
struct ListeningPortProcess: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(pid):\(port)" }
    let port: Int
    let pid: Int32
    let processName: String
    let listenAddress: String
    let user: String
    let command: String
    let cwd: String
    let isProtected: Bool
}

enum PortInspectorError: LocalizedError {
    case protectedProcess(String)
    case signalFailed(Int32, Int32)
    case missingCommand

    var errorDescription: String? {
        switch self {
        case .protectedProcess(let name):
            return L10n.format("「%@」为系统或受保护进程，已禁止直接结束", name)
        case .signalFailed(let pid, let code):
            return L10n.format("结束进程 PID %@ 失败（errno %@）", String(pid), String(code))
        case .missingCommand:
            return L10n.tr("无法获取原始启动命令，无法重启该进程")
        }
    }
}

/// 端口与进程急救箱服务：基于带超时的 ProcessRunner 查询本机监听端口、启动参数与工作目录。
enum PortInspectorService {
    private static let cacheLock = NSLock()
    private static var cachedAt: Date = .distantPast
    private static var cachedEntries: [ListeningPortProcess] = []

    private static let protectedNames: Set<String> = [
        "launchd", "windowserver", "loginwindow", "kernel_task",
        "mds", "mds_stores", "oneboard", "oneboard-ai-proxy", "oneboard-capture-guardian"
    ]

    /// 判断进程是否受系统或自身保护，防止误杀。
    static func isProtectedProcess(pid: Int32, user: String, processName: String) -> Bool {
        if pid <= 100 || pid == ProcessInfo.processInfo.processIdentifier {
            return true
        }
        if user.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "root" {
            return true
        }
        return protectedNames.contains(processName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// 解析 `lsof -nP -iTCP -sTCP:LISTEN -F pcn` 输出，纯函数便于单元测试。
    static func parseLsofListeningOutput(_ output: String) -> [(pid: Int32, processName: String, port: Int, listenAddress: String)] {
        var currentPID: Int32?
        var currentName = ""
        var seen: Set<String> = []
        var items: [(pid: Int32, processName: String, port: Int, listenAddress: String)] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let prefix = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())
            switch prefix {
            case "p":
                currentPID = Int32(value)
                currentName = ""
            case "c":
                currentName = value
            case "n":
                guard let pid = currentPID else { continue }
                let cleaned = value.replacingOccurrences(of: " (LISTEN)", with: "")
                guard let colon = cleaned.lastIndex(of: ":") else { continue }
                let portStr = String(cleaned[cleaned.index(after: colon)...])
                guard let port = Int(portStr), port > 0 else { continue }
                let address = String(cleaned[..<colon])
                let key = "\(pid):\(port)"
                guard seen.insert(key).inserted else { continue }
                items.append((pid: pid, processName: currentName, port: port, listenAddress: address))
            default:
                continue
            }
        }
        return items.sorted { lhs, rhs in
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.pid < rhs.pid
        }
    }

    /// 解析 `ps -p ... -o pid=,user=,command=` 输出。
    static func parsePsOutput(_ output: String) -> [Int32: (user: String, command: String)] {
        var map: [Int32: (user: String, command: String)] = [:]
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count >= 3, let pid = Int32(parts[0]) else { continue }
            map[pid] = (user: String(parts[1]), command: String(parts[2]))
        }
        return map
    }

    /// 解析 `lsof -a -p ... -d cwd -Fn` 输出。
    static func parseCwdOutput(_ output: String) -> [Int32: String] {
        var map: [Int32: String] = [:]
        var currentPID: Int32?
        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let prefix = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())
            if prefix == "p" {
                currentPID = Int32(value)
            } else if prefix == "n", let pid = currentPID, !value.isEmpty {
                map[pid] = value
            }
        }
        return map
    }

    /// 异步获取本机监听端口列表（带 2 秒缓存与过滤）。
    static func fetchListeningPorts(filter: String = "", forceRefresh: Bool = false) async -> [ListeningPortProcess] {
        let all: [ListeningPortProcess]
        let cached: [ListeningPortProcess]? = cacheLock.withLock {
            if !forceRefresh, Date().timeIntervalSince(cachedAt) < 2.0, !cachedEntries.isEmpty {
                return cachedEntries
            }
            return nil
        }
        if let cached {
            all = cached
        } else {
            let loaded = await Task.detached(priority: .userInitiated) {
                Self.loadListeningPortsSync()
            }.value
            cacheLock.withLock {
                cachedAt = Date()
                cachedEntries = loaded
            }
            all = loaded
        }

        let keyword = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return all }
        return all.filter { entry in
            String(entry.port).contains(keyword)
                || entry.processName.lowercased().contains(keyword)
                || entry.command.lowercased().contains(keyword)
                || entry.cwd.lowercased().contains(keyword)
                || String(entry.pid).contains(keyword)
        }
    }

    static func fetchListeningPortsSyncForPlugin(filter: String = "") -> [ListeningPortProcess] {
        let all = loadListeningPortsSync()
        let keyword = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return all }
        return all.filter { entry in
            String(entry.port).contains(keyword)
                || entry.processName.lowercased().contains(keyword)
                || entry.command.lowercased().contains(keyword)
                || entry.cwd.lowercased().contains(keyword)
                || String(entry.pid).contains(keyword)
        }
    }

    private static func loadListeningPortsSync() -> [ListeningPortProcess] {
        let lsofResult = ProcessRunner.run(
            executablePath: "/usr/sbin/lsof",
            arguments: ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"],
            timeout: 3.0
        )
        guard !lsofResult.timedOut else { return [] }
        let rawItems = parseLsofListeningOutput(lsofResult.stdoutString)
        guard !rawItems.isEmpty else { return [] }

        let uniquePIDs = Array(Set(rawItems.prefix(30).map(\.pid))).sorted()
        let pidCSV = uniquePIDs.map(String.init).joined(separator: ",")

        let psResult = ProcessRunner.run(
            executablePath: "/bin/ps",
            arguments: ["-p", pidCSV, "-o", "pid=,user=,command="],
            timeout: 2.0
        )
        let psMap = parsePsOutput(psResult.stdoutString)

        let cwdResult = ProcessRunner.run(
            executablePath: "/usr/sbin/lsof",
            arguments: ["-a", "-p", pidCSV, "-d", "cwd", "-Fn"],
            timeout: 2.0
        )
        let cwdMap = parseCwdOutput(cwdResult.stdoutString)

        return rawItems.map { item in
            let meta = psMap[item.pid]
            let user = meta?.user ?? ""
            let command = meta?.command ?? item.processName
            let cwd = cwdMap[item.pid] ?? ""
            let protected = isProtectedProcess(pid: item.pid, user: user, processName: item.processName)
            return ListeningPortProcess(
                port: item.port,
                pid: item.pid,
                processName: item.processName,
                listenAddress: item.listenAddress,
                user: user,
                command: command,
                cwd: cwd,
                isProtected: protected
            )
        }
    }

    /// 结束目标进程（默认先发 SIGTERM，可选 SIGKILL）。
    static func terminateProcess(_ process: ListeningPortProcess, force: Bool = false) throws {
        guard !process.isProtected else {
            throw PortInspectorError.protectedProcess(process.processName)
        }
        let signal: Int32 = force ? SIGKILL : SIGTERM
        if kill(process.pid, signal) != 0 {
            throw PortInspectorError.signalFailed(process.pid, errno)
        }
        cacheLock.withLock { cachedAt = .distantPast }
    }

    /// 终止旧进程并在原工作目录重新拉起。
    static func restartProcess(_ process: ListeningPortProcess) async throws {
        guard !process.isProtected else {
            throw PortInspectorError.protectedProcess(process.processName)
        }
        let command = process.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { throw PortInspectorError.missingCommand }

        try terminateProcess(process, force: false)
        // 最多等待 1.5s 让原进程释放端口
        for _ in 0..<15 {
            if kill(process.pid, 0) != 0 { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if kill(process.pid, 0) == 0 {
            try terminateProcess(process, force: true)
            try? await Task.sleep(nanoseconds: 150_000_000)
        }

        let workDir = process.cwd.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser
            : URL(fileURLWithPath: process.cwd)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/zsh")
        task.arguments = ["-lc", command]
        task.currentDirectoryURL = workDir
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        cacheLock.withLock { cachedAt = .distantPast }
    }

    /// 弹出端口进程快捷处置面板（复制命令 / 打开启动目录 / 重启 / 结束）。
    @MainActor
    static func presentActionDialog(for entry: ListeningPortProcess) {
        let alert = NSAlert()
        alert.messageText = L10n.format("端口 :%@ · %@ (PID %@)", String(entry.port), entry.processName, String(entry.pid))
        var lines = [L10n.format("命令行：%@", entry.command)]
        if !entry.cwd.isEmpty {
            lines.append(L10n.format("启动目录：%@", entry.cwd))
        }
        if entry.isProtected {
            lines.append(L10n.tr("此进程为系统或 OneBoard 受保护进程，仅支持查看与复制。"))
        }
        alert.informativeText = lines.joined(separator: "\n")

        if !entry.isProtected {
            alert.addButton(withTitle: L10n.tr("结束进程"))
            alert.addButton(withTitle: L10n.tr("重启进程"))
        }
        alert.addButton(withTitle: L10n.tr("复制命令"))
        if !entry.cwd.isEmpty {
            alert.addButton(withTitle: L10n.tr("打开目录"))
        }
        alert.addButton(withTitle: L10n.tr("取消"))

        PluginAuxiliaryWindowFocus.beginPermissionFlow(originWindow: NSApp.keyWindow)
        let response = alert.runModal()
        let clickedIndex = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard clickedIndex >= 0, clickedIndex < alert.buttons.count else {
            PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
            return
        }
        let title = alert.buttons[clickedIndex].title

        if title == L10n.tr("结束进程") {
            do {
                try terminateProcess(entry, force: false)
                AppLogger.shared.info("[PortInspector] 已发送 SIGTERM 结束 PID \(entry.pid)")
            } catch {
                showError(error)
            }
            PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
        } else if title == L10n.tr("重启进程") {
            Task {
                do {
                    try await restartProcess(entry)
                    AppLogger.shared.info("[PortInspector] 已重启端口 :\(entry.port) 进程")
                } catch {
                    await MainActor.run { showError(error) }
                }
            }
            PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
        } else if title == L10n.tr("复制命令") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.command, forType: .string)
            PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
        } else if title == L10n.tr("打开目录"), !entry.cwd.isEmpty {
            PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: false)
            NSWorkspace.shared.open(URL(fileURLWithPath: entry.cwd))
        } else {
            PluginAuxiliaryWindowFocus.completePermissionFlow(restoreOrigin: true)
        }
    }

    @MainActor
    private static func showError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("端口进程操作失败")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
