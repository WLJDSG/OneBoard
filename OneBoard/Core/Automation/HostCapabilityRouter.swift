import AppKit
import CryptoKit
import Foundation
import Vision

/// 宿主侧 MCP 能力路由器：覆盖全部非 `signedNative` 的宿主与 19 个官方插件能力。
/// 所有返回均经过 `AutomationContract` schema 校验；禁止泄露密钥、凭据或越界路径。
@MainActor
public enum HostCapabilityRouter {
    /// 由 `OneBoardToolAccess.start()` 注入，用于在不引入 `OneBoardKit` 依赖的前提下打开设置页或切换外观。
    public static var uiAction: (@MainActor @Sendable (String, [String: Any]) -> Bool)?

    static func execute(
        tool: AutomationTool,
        prepared: AutomationContract.Prepared,
        store: InstalledPluginStore,
        items: ToolAccessController.Items,
        subject: UUID,
        domain: UUID
    ) async throws -> String {
        guard let envelope = try? JSONSerialization.jsonObject(with: Data(prepared.request.utf8)) as? [String: Any],
              let args = envelope["arguments"] as? [String: Any] else {
            throw AutomationFailure(.invalidInput)
        }
        let action = tool.descriptor.actionId
        if let required = tool.descriptor.requiredPlugin, !store.canRunFeature(required) {
            throw AutomationFailure(.pluginDisabled)
        }

        let result: [String: Any]
        switch action {
        case "host.status":
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
            let enabledCount = store.installedPlugins.filter { !$0.isDeveloperLink && store.canRunFeature($0.id) }.count
            result = [
                "version": version,
                "build": build,
                "screenCount": min(16, NSScreen.screens.count),
                "enabledPluginCount": min(100, enabledCount),
            ]
        case "host.open":
            let target = args["target"] as? String ?? "settings"
            let ok = uiAction?("host.open", ["target": target]) ?? false
            result = ["opened": ok, "target": target]
        case "host.set_appearance":
            let mode = args["mode"] as? String ?? "system"
            let ok = uiAction?("host.set_appearance", ["mode": mode]) ?? false
            result = ["applied": ok, "mode": mode]
        case "text.transform":
            result = ["text": try transformText(op: args["op"] as? String ?? "",
                                                text: args["text"] as? String ?? "",
                                                secondary: args["secondary"] as? String ?? "")]
        case "text.open_tool":
            let toolName = args["tool"] as? String ?? ""
            let payload: [String: Any] = toolName.isEmpty ? [:] : ["tool": toolName]
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.text-tools",
                                         action: toolName.isEmpty ? "show" : "openTool",
                                         payloadJSON: jsonString(payload)) != nil
            result = ["opened": ok, "target": toolName.isEmpty ? "text-tools" : toolName]
        case "todo.list":
            let filterCompleted = args["completed"] as? Bool
            let records = try await items(subject, domain, nil)
            let filtered = records.filter { filterCompleted == nil || $0.completed == filterCompleted }
            result = ["items": filtered.prefix(50).map {
                ["id": $0.id, "text": $0.title, "completed": $0.completed, "revision": $0.revision]
            }]
        case "calendar.info":
            result = calendarInfo(dateString: args["date"] as? String)
        case "calendar.open":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.calendar", action: "show", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "calendar"]
        case "clipboard.search":
            let query = args["query"] as? String ?? ""
            let limit = args["limit"] as? Int ?? 10
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.clipboard",
                                          action: "search",
                                          payloadJSON: jsonString(["query": query, "limit": limit]))
            let entries = parseStringList(raw, limit: limit)
            result = ["items": entries, "note": entries.isEmpty ? "无匹配记录或剪贴板需本机授权。" : "已脱敏，不含密码来源。"]
        case "clipboard.open":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.clipboard", action: "openBrowser", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "clipboard"]
        case "screenshot.ocr":
            let path = try validatedLocalPath(args["path"] as? String ?? "", mustBeDirectory: false)
            result = ["text": try await recognizeText(at: path)]
        case "screenshot.capture":
            let mode = args["mode"] as? String ?? "area"
            let actionMap = [
                "area": "startAreaCapture",
                "window": "startWindowCapture",
                "fullscreen": "startFullScreenCapture",
                "long": "startLongScreenshot",
                "ocr": "startOCR",
                "recording": "startScreenRecording",
            ]
            guard let mapped = actionMap[mode] else { throw AutomationFailure(.invalidInput) }
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.screenshot", action: mapped, payloadJSON: nil) != nil
            result = ["opened": ok, "target": mode]
        case "screenshot.translate":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.screenshot", action: "openTranslationPanel", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "translate"]
        case "file.archive_list":
            let path = try validatedLocalPath(args["path"] as? String ?? "", mustBeDirectory: nil)
            result = ["entries": try listLocalPath(path)]
        case "file.process_open":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.file-processing", action: "openFileProcessing", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "file-processing"]
        case "staging.open":
            var payload: [String: Any] = [:]
            if let paths = args["paths"] as? [String], !paths.isEmpty {
                let safe = try paths.map { try validatedLocalPath($0, mustBeDirectory: nil).path }
                payload["paths"] = safe
                _ = store.performAction(forPluginID: "com.oneboard.plugin.file-staging",
                                        action: "stageFiles",
                                        payloadJSON: jsonString(payload))
            }
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.file-staging", action: "openShelf", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "file-staging"]
        case "transfer.open":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.file-staging", action: "openLanDrop", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "lan-drop"]
        case "finder.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.finder-enhancements", detail: "访达增强已就绪")
        case "launcher.search":
            let query = (args["query"] as? String ?? "").lowercased()
            let limit = args["limit"] as? Int ?? 15
            let apps = installedApps(limit: 200)
                .filter { $0.name.lowercased().contains(query) || ($0.bundleID?.lowercased().contains(query) == true) }
                .prefix(limit)
            result = ["results": apps.map { app in
                var item: [String: Any] = ["name": app.name]
                if let bid = app.bundleID { item["bundleID"] = bid }
                return item
            }]
        case "launcher.open":
            let mode = args["mode"] as? String ?? "palette"
            let mapped = mode == "launchpad" ? "openLaunchpad" : "openCommandPalette"
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.launcher", action: mapped, payloadJSON: nil) != nil
            result = ["opened": ok, "target": mode]
        case "knowledge.search":
            let query = args["query"] as? String ?? ""
            let limit = args["limit"] as? Int ?? 10
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.local-intelligence",
                                          action: "searchFacts",
                                          payloadJSON: jsonString(["query": query, "limit": limit]))
            var entries = parseStringList(raw, limit: limit)
            if entries.count < limit, store.canRunFeature("com.oneboard.plugin.screen-memory") {
                let remaining = limit - entries.count
                let memRaw = store.performAction(forPluginID: "com.oneboard.plugin.screen-memory",
                                                 action: "searchMemory",
                                                 payloadJSON: jsonString(["query": query, "limit": remaining]))
                for item in parseStringList(memRaw, limit: remaining) where !entries.contains(item) {
                    entries.append(item)
                }
            }
            result = ["items": entries, "note": entries.isEmpty ? "本地知识库暂无匹配或需在插件内索引。" : "来源：本地知识库。"]
        case "knowledge.open":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.local-intelligence",
                                         action: "openWindow",
                                         payloadJSON: jsonString(["tab": "knowledge"])) != nil
            result = ["opened": ok, "target": "knowledge"]
        case "screen_memory.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.screen-memory", detail: "屏幕记忆插件状态（未触发采集）")
        case "screen_memory.open":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.screen-memory", action: "openWindow", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "screen-memory"]
        case "ai.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.ai-hub", detail: "AI 中心状态（不含账号凭据）")
        case "ai.open":
            let section = args["section"] as? String ?? "models"
            let mapped = section == "accounts" ? "openAccounts" : "openModels"
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.ai-hub", action: mapped, payloadJSON: nil) != nil
            result = ["opened": ok, "target": section]
        case "system.status":
            let info = ProcessInfo.processInfo
            let memGB = max(1, Int(info.physicalMemory / (1024 * 1024 * 1024)))
            let uptimeMin = max(0, Int(info.systemUptime / 60))
            let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/")
            let freeBytes = (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
            let freeGB = max(0, Int(freeBytes / (1024 * 1024 * 1024)))
            result = [
                "cpuCount": max(1, info.activeProcessorCount),
                "memoryGB": memGB,
                "uptimeMinutes": uptimeMin,
                "diskFreeGB": min(1_000_000, freeGB),
            ]
        case "theme.list":
            result = ["themes": ["system", "light", "dark"]]
        case "theme.open":
            let ok = uiAction?("host.open", ["target": "appearance"]) ?? false
            result = ["opened": ok, "target": "appearance"]
        case "apps.list":
            let limit = args["limit"] as? Int ?? 50
            result = ["apps": installedApps(limit: limit).map(\.name)]
        case "apps.open":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.app-uninstaller", action: "openApplicationManager", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "apps"]
        case "gateway.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.gateway", detail: "网关状态（未修改系统路由）")
        case "gateway.open":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.gateway", action: "show", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "gateway"]
        case "capture.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.network-capture", detail: "网络抓包状态（未开始拦截）")
        case "capture.open":
            let ok = store.performAction(forPluginID: "com.oneboard.plugin.network-capture", action: "show", payloadJSON: nil) != nil
            result = ["opened": ok, "target": "network-capture"]
        case "remote.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.remote-desktop", detail: "远程桌面状态（未开启会话）")
        case "remote.open":
            let ok = uiAction?("host.open", ["target": "network"]) ?? false
            result = ["opened": ok, "target": "remote-desktop"]
        case "scrolling.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.mouse-scrolling", detail: "滚轮增强插件状态")
        case "scrolling.set_enabled":
            let enabled = args["enabled"] as? Bool ?? false
            _ = FeaturePluginRegistry.shared.setEnabled(enabled, for: "com.oneboard.plugin.mouse-scrolling")
            result = ["enabled": store.canRunFeature("com.oneboard.plugin.mouse-scrolling")]
        default:
            throw AutomationFailure(.denied)
        }

        let payload: [String: Any] = ["result": result]
        let data = try JSONSerialization.data(withJSONObject: payload, options: .withoutEscapingSlashes)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Helpers

    private static func jsonString(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes) else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func pluginSummary(_ store: InstalledPluginStore, id: String, detail: String) -> [String: Any] {
        let plugin = store.installedPlugins.first { $0.id == id }
        let version = plugin?.manifest.version ?? "builtin"
        return [
            "plugin": id,
            "enabled": store.canRunFeature(id),
            "summary": "\(detail) · v\(version)",
        ]
    }

    private static func transformText(op: String, text: String, secondary: String) throws -> String {
        switch op {
        case "base64_encode":
            return Data(text.utf8).base64EncodedString()
        case "base64_decode":
            guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let decoded = String(data: data, encoding: .utf8) else {
                throw AutomationFailure(.invalidInput)
            }
            return decoded
        case "url_encode":
            return text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        case "url_decode":
            return text.removingPercentEncoding ?? text
        case "sha256":
            return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        case "uuid":
            return UUID().uuidString
        case "timestamp_now":
            let now = Date()
            return "\(Int(now.timeIntervalSince1970)) (\(ISO8601DateFormatter().string(from: now)))"
        case "redact":
            return redactBasic(text)
        case "markdown_table":
            return text.split(separator: "\n", omittingEmptySubsequences: true)
                .map { "| " + $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " | ") + " |" }
                .joined(separator: "\n")
        case "word_count":
            let chars = text.count
            let bytes = text.utf8.count
            let lines = text.isEmpty ? 0 : text.components(separatedBy: "\n").count
            let words = text.split { $0.isWhitespace || $0.isNewline }.count
            return "chars=\(chars) words=\(words) lines=\(lines) bytes=\(bytes)"
        case "regex_test":
            guard let regex = try? NSRegularExpression(pattern: secondary) else {
                throw AutomationFailure(.invalidInput)
            }
            let range = NSRange(text.startIndex..., in: text)
            let matches = regex.matches(in: text, range: range).prefix(50).compactMap { m -> String? in
                Range(m.range, in: text).map { String(text[$0]) }
            }
            return matches.joined(separator: "\n")
        case "diff_lines":
            let a = Set(text.components(separatedBy: "\n"))
            let b = Set(secondary.components(separatedBy: "\n"))
            let removed = a.subtracting(b).sorted().map { "- \($0)" }
            let added = b.subtracting(a).sorted().map { "+ \($0)" }
            return (removed + added).prefix(200).joined(separator: "\n")
        default:
            throw AutomationFailure(.invalidInput)
        }
    }

    private static func redactBasic(_ input: String) -> String {
        let patterns = [
            #"(?i)(sk-[A-Za-z0-9_-]{12,})"#,
            #"(?i)(api[_-]?key\s*[:=]\s*["']?)[^\s"']+"#,
            #"(?i)(bearer\s+)[A-Za-z0-9._-]+"#,
        ]
        var output = input
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(output.startIndex..., in: output)
                output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: "[REDACTED]")
            }
        }
        return output
    }

    private static func calendarInfo(dateString: String?) -> [String: Any] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let date: Date
        if let raw = dateString, !raw.isEmpty, let parsed = formatter.date(from: raw) {
            date = parsed
        } else {
            date = Date()
        }
        let cal = Calendar(identifier: .iso8601)
        let weekdayFmt = DateFormatter()
        weekdayFmt.dateFormat = "EEEE"
        weekdayFmt.locale = Locale(identifier: "zh_CN")
        let lunarCal = Calendar(identifier: .chinese)
        let lunarComp = lunarCal.dateComponents([.month, .day], from: date)
        let lunarText = "农历\(lunarComp.month ?? 1)月\(lunarComp.day ?? 1)日"
        return [
            "date": formatter.string(from: date),
            "weekday": weekdayFmt.string(from: date),
            "weekOfYear": max(1, min(53, cal.component(.weekOfYear, from: date))),
            "lunar": lunarText,
        ]
    }

    private static func validatedLocalPath(_ raw: String, mustBeDirectory: Bool?) throws -> URL {
        guard !raw.isEmpty, !raw.contains("\0") else { throw AutomationFailure(.invalidInput) }
        let expanded = (raw as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        let resolved = url.resolvingSymlinksInPath()
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        guard resolved.path.hasPrefix(home + "/") || resolved.path.hasPrefix(temp + "/") else {
            throw AutomationFailure(.denied)
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir) else {
            throw AutomationFailure(.invalidInput)
        }
        if let mustBeDirectory, isDir.boolValue != mustBeDirectory {
            throw AutomationFailure(.invalidInput)
        }
        return resolved
    }

    private static func listLocalPath(_ url: URL) throws -> [String] {
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if isDir.boolValue {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            return Array(names.sorted().prefix(100))
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return ["\(url.lastPathComponent) (\(size) bytes)"]
    }

    private static func parseStringList(_ raw: String?, limit: Int) -> [String] {
        guard let raw, let data = raw.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return []
        }
        return arr.prefix(limit).compactMap { item -> String? in
            if let s = item as? String { return String(s.prefix(256)) }
            if let dict = item as? [String: Any], let title = (dict["title"] ?? dict["text"] ?? dict["content"]) as? String {
                return String(title.prefix(256))
            }
            return nil
        }
    }

    private static func installedApps(limit: Int) -> [(name: String, bundleID: String?)] {
        let dir = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return urls
            .filter { $0.pathExtension == "app" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .prefix(limit)
            .map { url in
                let name = url.deletingPathExtension().lastPathComponent
                let bid = Bundle(url: url)?.bundleIdentifier
                return (name, bid)
            }
    }

    @concurrent nonisolated private static func recognizeText(at url: URL) async throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        let handler = VNImageRequestHandler(url: url, options: [:])
        try handler.perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return String(lines.joined(separator: "\n").prefix(64 * 1024))
    }
}
