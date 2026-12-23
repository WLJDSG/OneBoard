import AppKit
import CryptoKit
import Foundation
import IOKit.ps
import SQLite3
import Vision

/// 宿主侧 MCP 能力路由器：覆盖全部非 `signedNative` 的宿主与 19 个官方插件能力。
/// 所有返回均经过 `AutomationContract` schema 校验；禁止泄露密钥、凭据或越界路径。
@MainActor
public enum HostCapabilityRouter {
    /// 由 `OneBoardToolAccess.start()` 注入，用于在不引入 `OneBoardKit` 依赖的前提下打开设置页或切换外观。
    public static var uiAction: (@MainActor @Sendable (String, [String: Any]) -> Bool)?
    /// 由 `OneBoardToolAccess.start()` 注入，用于在不引入 `OneBoardKit` 依赖的前提下调用主题、小组件、访达模板、菜单与设置等宿主服务。
    public static var hostBridge: (@MainActor @Sendable (String, [String: Any]) throws -> [String: Any])?

    static func execute(
        tool: AutomationTool,
        prepared: AutomationContract.Prepared,
        store: InstalledPluginStore,
        items: ToolAccessController.Items,
        itemsFiltered: ToolAccessController.FilteredItems? = nil,
        subject: UUID,
        domain: UUID,
        beginCommit: @escaping @Sendable () -> Bool = { true },
        pinnedItem: AccessItem? = nil,
        sessionScopes: [String] = [],
        sessionExpiresIn: Int = 0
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
            guard beginCommit() else { throw AutomationFailure(.denied) }
            let ok = uiAction?("host.set_appearance", ["mode": mode]) ?? false
            result = ["applied": ok, "mode": mode]
        case "access.self":
            result = [
                "scopes": Array(sessionScopes.prefix(100)),
                "paused": ToolAccessController.shared.status == .paused,
                "expiresInSeconds": max(0, min(86_400, sessionExpiresIn)),
            ]
        case "host.settings_pages":
            let knownPages: [(String, String, String?)] = [
                ("general", "通用", nil), ("appearance", "外观与主题", nil), ("menuLayout", "菜单栏布局", nil),
                ("hotkeys", "快捷键", nil), ("authorization", "授权", nil), ("plugins", "插件", nil),
                ("storage", "存储", nil), ("iCloud", "iCloud 同步", nil), ("about", "关于", nil),
                ("schedule", "日程", "com.oneboard.plugin.calendar"),
                ("history", "剪贴板历史", "com.oneboard.plugin.clipboard"),
                ("screenshotHistory", "截图历史", "com.oneboard.plugin.screenshot"),
                ("translation", "翻译", "com.oneboard.plugin.screenshot"),
                ("files", "文件", "com.oneboard.plugin.file-staging"),
                ("gateway", "网关", "com.oneboard.plugin.gateway"),
                ("aiModels", "AI 模型", "com.oneboard.plugin.ai-hub"),
                ("aiAccounts", "AI 账号", "com.oneboard.plugin.ai-hub"),
                ("intelligence", "本地知识库", "com.oneboard.plugin.local-intelligence"),
                ("mouseScrolling", "滚轮增强", "com.oneboard.plugin.mouse-scrolling"),
                ("macStatus", "Mac 状态", "com.oneboard.plugin.system-status"),
                ("launcher", "启动器", "com.oneboard.plugin.launcher"),
                ("appManager", "应用管理", "com.oneboard.plugin.app-uninstaller"),
            ]
            result = ["pages": knownPages.map { id, title, plugin in
                ["id": id, "title": title, "visible": plugin.map { store.canRunFeature($0) } ?? true]
            }]
        case "host.shortcuts_list":
            let slots: [(String, String)] = [
                ("clipboard", "com.oneboard.plugin.clipboard"),
                ("screenshot", "com.oneboard.plugin.screenshot"),
                ("translate", "com.oneboard.plugin.screenshot"),
                ("textTools", "com.oneboard.plugin.text-tools"),
                ("json", "com.oneboard.plugin.text-tools"),
                ("todo", "com.oneboard.plugin.todo"),
                ("calendar", "com.oneboard.plugin.calendar"),
                ("commandPalette", "com.oneboard.plugin.launcher"),
                ("launchpad", "com.oneboard.plugin.launcher"),
                ("status", "com.oneboard.plugin.system-status"),
                ("fileProcessing", "com.oneboard.plugin.file-processing"),
                ("appManager", "com.oneboard.plugin.app-uninstaller"),
                ("lanDrop", "com.oneboard.plugin.file-staging"),
                ("gateway", "com.oneboard.plugin.gateway"),
                ("networkCapture", "com.oneboard.plugin.network-capture"),
                ("knowledgeBase", "com.oneboard.plugin.local-intelligence"),
                ("screenMemory", "com.oneboard.plugin.screen-memory"),
            ]
            result = ["shortcuts": slots.map { id, plugin in
                ["id": id, "provider": plugin, "enabled": store.canRunFeature(plugin)]
            }]
        case "host.menu_layout":
            let menuIDs: [(String, String)] = [
                ("apps", "com.oneboard.plugin.app-uninstaller"),
                ("transfer", "com.oneboard.plugin.file-staging"),
                ("remote", "com.oneboard.plugin.remote-desktop"),
                ("clipboard", "com.oneboard.plugin.clipboard"),
                ("todo", "com.oneboard.plugin.todo"),
                ("tools", "com.oneboard.plugin.text-tools"),
                ("files", "com.oneboard.plugin.file-processing"),
                ("capture", "com.oneboard.plugin.network-capture"),
                ("newFile", "com.oneboard.plugin.finder-enhancements"),
                ("history", "com.oneboard.plugin.screenshot"),
                ("search", "com.oneboard.plugin.launcher"),
                ("launchpad", "com.oneboard.plugin.launcher"),
                ("gateway", "com.oneboard.plugin.gateway"),
                ("staging", "com.oneboard.plugin.file-staging"),
                ("knowledge", "com.oneboard.plugin.local-intelligence"),
                ("memory", "com.oneboard.plugin.screen-memory"),
            ]
            result = ["entries": menuIDs.map { id, plugin in
                ["id": id, "visible": store.canRunFeature(plugin)]
            }]
        case "host.services_health":
            let pressure: String
            switch ResourceManager.shared.memory.pressureLevel {
            case .normal: pressure = "normal"
            case .warning: pressure = "warning"
            case .critical: pressure = "critical"
            }
            let enabledCount = store.installedPlugins.filter { !$0.isDeveloperLink && store.canRunFeature($0.id) }.count
            result = [
                "memoryPressure": pressure,
                "enabledPluginCount": min(100, enabledCount),
                "pendingRestartCount": min(100, store.pendingRestartPluginIDs.count),
                "safeMode": store.isSafeMode,
            ]
        case "host.storage_summary":
            let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/")
            let freeBytes = (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
            let freeGB = max(0, min(1_000_000, Int(freeBytes / (1024 * 1024 * 1024))))
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            let exists = appSupport.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("OneBoard").path) } ?? false
            result = [
                "appSupportExists": exists,
                "diskFreeGB": freeGB,
                "note": "仅返回摘要，不读取原始数据库或备份内容，不执行自动清理。",
            ]
        case "host.updates_state":
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
            result = [
                "currentVersion": version,
                "currentBuild": build,
                "checkStatus": "unchecked",
            ]
        case "host.sync_state":
            let enabled = UserDefaults.standard.bool(forKey: "cloudSync.enabled")
            result = [
                "enabled": enabled,
                "queueCount": 0,
                "errorCategory": enabled ? "idle" : "disabled",
            ]
        case "host.plugin_detail":
            let pid = args["id"] as? String ?? ""
            let plugin = store.installedPlugins.first { $0.id == pid }
            let installed = plugin != nil
            let enabled = installed && store.canRunFeature(pid)
            let pending = installed && store.pendingRestartPluginIDs.contains(pid)
            let restriction = !installed ? "not_installed" : (pending ? "pending_restart" : (enabled ? "none" : "disabled"))
            result = [
                "id": pid,
                "installed": installed,
                "version": plugin?.manifest.version ?? "none",
                "enabled": enabled,
                "pendingRestart": pending,
                "restriction": restriction,
            ]
        case "host.shortcut_check":
            let sid = args["shortcutId"] as? String ?? ""
            let map: [String: String] = [
                "clipboard": "com.oneboard.plugin.clipboard",
                "screenshot": "com.oneboard.plugin.screenshot",
                "translate": "com.oneboard.plugin.screenshot",
                "textTools": "com.oneboard.plugin.text-tools",
                "json": "com.oneboard.plugin.text-tools",
                "todo": "com.oneboard.plugin.todo",
                "calendar": "com.oneboard.plugin.calendar",
                "commandPalette": "com.oneboard.plugin.launcher",
                "launchpad": "com.oneboard.plugin.launcher",
                "status": "com.oneboard.plugin.system-status",
                "fileProcessing": "com.oneboard.plugin.file-processing",
                "appManager": "com.oneboard.plugin.app-uninstaller",
                "lanDrop": "com.oneboard.plugin.file-staging",
                "gateway": "com.oneboard.plugin.gateway",
                "networkCapture": "com.oneboard.plugin.network-capture",
                "knowledgeBase": "com.oneboard.plugin.local-intelligence",
                "screenMemory": "com.oneboard.plugin.screen-memory",
            ]
            if let provider = map[sid] {
                result = ["shortcutId": sid, "registered": true, "provider": provider, "enabled": store.canRunFeature(provider)]
            } else {
                result = ["shortcutId": sid, "registered": false, "provider": "none", "enabled": false]
            }
        case "job.status":
            let ref = args["jobRef"] as? String ?? ""
            guard let status = AutomationJobRegistry.shared.status(ref: ref, subject: subject, domain: domain) else {
                throw AutomationFailure(.denied)
            }
            result = status
        case "job.cancel":
            let ref = args["jobRef"] as? String ?? ""
            guard beginCommit() else { throw AutomationFailure(.denied) }
            let cancelled = AutomationJobRegistry.shared.cancel(ref: ref, subject: subject, domain: domain)
            result = ["jobRef": ref, "cancelled": cancelled]
        case "text.transform":
            result = ["text": try transformText(op: args["op"] as? String ?? "",
                                                text: args["text"] as? String ?? "",
                                                secondary: args["secondary"] as? String ?? "")]
        case "text.capabilities":
            result = [
                "operations": [
                    "base64_encode", "base64_decode", "url_encode", "url_decode",
                    "sha256", "uuid", "ulid", "timestamp_now", "timestamp_convert",
                    "redact", "markdown_table", "table_convert", "word_count", "regex_test",
                    "diff_lines", "xml_format", "xml_validate", "cron_parse"
                ],
                "maxInputBytes": 64 * 1024,
            ]
        case "text.qr":
            let path = try validatedLocalPath(args["path"] as? String ?? "", mustBeDirectory: false)
            result = ["payloads": try await decodeQRCodes(at: path)]
        case "text.open_tool":
            let toolName = args["tool"] as? String ?? ""
            let payload: [String: Any] = toolName.isEmpty ? [:] : ["tool": toolName]
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.text-tools",
                                          action: toolName.isEmpty ? "show" : "openTool",
                                          payloadJSON: jsonString(payload))
            let ok = try parseActionReceipt(raw)
            result = ["opened": ok, "target": toolName.isEmpty ? "text-tools" : toolName]
        case "todo.list":
            let filterCompleted = args["completed"] as? Bool
            let records: [AccessItem]
            if let itemsFiltered {
                records = try await itemsFiltered(subject, domain, pinnedItem?.id, filterCompleted, 50, 0)
            } else {
                let all = try await items(subject, domain, pinnedItem?.id)
                records = Array(all.filter { filterCompleted == nil || $0.completed == filterCompleted }.prefix(50))
            }
            let scoped = pinnedItem.map { pin in records.filter { $0.id == pin.id } } ?? records
            result = ["items": scoped.prefix(50).map {
                ["id": $0.id, "text": $0.title, "completed": $0.completed, "revision": $0.revision]
            }]
        case "calendar.info":
            result = try calendarInfo(dateString: args["date"] as? String)
        case "calendar.open":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.calendar", action: "show", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "calendar"]
        case "clipboard.search":
            let query = args["query"] as? String ?? ""
            let limit = max(1, min(20, args["limit"] as? Int ?? 10))
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.clipboard",
                                          action: "search",
                                          payloadJSON: jsonString(["query": query, "limit": limit]))
            let entries = try parseClipboardSearchResult(raw, limit: limit)
            result = ["items": entries, "note": entries.isEmpty ? "无匹配记录或剪贴板需本机授权。" : "已脱敏，不含原文、OCR 与密码来源。"]
        case "clipboard.open":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.clipboard", action: "openBrowser", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "clipboard"]
        case "screenshot.ocr":
            let path = try validatedLocalPath(args["path"] as? String ?? "", mustBeDirectory: false)
            result = ["text": try await recognizeText(at: path)]
        case "screenshot.capture":
            let mode = args["mode"] as? String ?? "area"
            if mode == "recording" && !CGPreflightScreenCaptureAccess() {
                throw AutomationFailure(.permissionRequired)
            }
            let actionMap = [
                "area": "startAreaCapture",
                "window": "startWindowCapture",
                "fullscreen": "startFullScreenCapture",
                "long": "startLongScreenshot",
                "ocr": "startOCR",
                "recording": "startScreenRecording",
            ]
            guard let mapped = actionMap[mode] else { throw AutomationFailure(.invalidInput) }
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.screenshot", action: mapped, payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": mode]
        case "screenshot.translate":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.screenshot", action: "openTranslationPanel", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "translate"]
        case "screenshot.begin":
            let mode = args["mode"] as? String ?? "area"
            let actionMap = [
                "area": "startAreaCapture",
                "window": "startWindowCapture",
                "fullscreen": "startFullScreenCapture",
                "long": "startLongScreenshot",
                "ocr": "startOCR",
            ]
            guard let mapped = actionMap[mode] else { throw AutomationFailure(.invalidInput) }
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.screenshot", action: mapped, payloadJSON: nil)
            guard try parseActionReceipt(raw) else { throw AutomationFailure(.denied) }
            guard let ref = AutomationJobRegistry.shared.create(
                subject: subject, domain: domain, kind: "screenshot.\(mode)",
                state: .waitingForUser, message: "等待用户完成交互截图", ttl: 300
            ) else { throw AutomationFailure(.busy) }
            result = ["sessionRef": ref, "mode": mode, "state": "waitingForUser"]
        case "screenshot.result":
            let ref = args["sessionRef"] as? String ?? ""
            guard let status = AutomationJobRegistry.shared.status(ref: ref, subject: subject, domain: domain) else {
                throw AutomationFailure(.denied)
            }
            result = status
        case "screenshot.history":
            let limit = max(1, min(50, args["limit"] as? Int ?? 20))
            result = try screenshotHistoryMetadata(limit: limit)
        case "screenshot.edit":
            let path = try validatedLocalPath(args["path"] as? String ?? "", mustBeDirectory: false)
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.screenshot",
                                          action: "openImageFile",
                                          payloadJSON: jsonString(["path": path.path, "translate": false]))
            result = ["opened": try parseActionReceipt(raw), "target": "screenshot-edit"]
        case "screenshot.translate_preview":
            let path = try validatedLocalPath(args["path"] as? String ?? "", mustBeDirectory: false)
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.screenshot",
                                          action: "openImageFile",
                                          payloadJSON: jsonString(["path": path.path, "translate": true]))
            result = ["opened": try parseActionReceipt(raw), "target": "translate-preview"]
        case "file.archive_list":
            let path = try validatedLocalPath(args["path"] as? String ?? "", mustBeDirectory: nil)
            result = ["entries": try await listLocalPathOrArchive(path)]
        case "file.process_open":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.file-processing", action: "openFileProcessing", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "file-processing"]
        case "file.operations":
            result = [
                "operations": ["pack_zip", "copy_rename", "archive_list"],
                "archiveFormats": ["zip", "tar", "tgz", "tar.gz", "tbz2", "txz"],
            ]
        case "file.plan":
            let op = args["op"] as? String ?? ""
            guard op == "pack_zip" || op == "copy_rename",
                  let paths = args["paths"] as? [String], !paths.isEmpty,
                  let outputName = args["outputName"] as? String else {
                throw AutomationFailure(.invalidInput)
            }
            let safeName = (outputName as NSString).lastPathComponent
            guard !safeName.isEmpty, safeName == outputName, !safeName.contains(".."), !safeName.contains("/") else {
                throw AutomationFailure(.invalidInput)
            }
            let resolved = try paths.map { try validatedLocalPath($0, mustBeDirectory: nil) }
            result = try createFilePlan(op: op, urls: resolved, outputName: safeName, subject: subject, domain: domain)
        case "file.run":
            let planRef = args["planRef"] as? String ?? ""
            guard beginCommit() else { throw AutomationFailure(.denied) }
            result = try await executeFilePlan(planRef: planRef, subject: subject, domain: domain)
        case "staging.open":
            if let paths = args["paths"] as? [String], !paths.isEmpty {
                let safe = try paths.map { try validatedLocalPath($0, mustBeDirectory: nil).path }
                let stageRaw = store.performAction(forPluginID: "com.oneboard.plugin.file-staging",
                                                   action: "stageFiles",
                                                   payloadJSON: jsonString(["paths": safe]))
                guard try parseActionReceipt(stageRaw) else {
                    throw AutomationFailure(.invalidInput)
                }
            }
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.file-staging", action: "openShelf", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "file-staging"]
        case "staging.add":
            guard let paths = args["paths"] as? [String], !paths.isEmpty else {
                throw AutomationFailure(.invalidInput)
            }
            let safe = try paths.map { try validatedLocalPath($0, mustBeDirectory: nil).path }
            guard beginCommit() else { throw AutomationFailure(.denied) }
            let stageRaw = store.performAction(forPluginID: "com.oneboard.plugin.file-staging",
                                               action: "stageFiles",
                                               payloadJSON: jsonString(["paths": safe]))
            result = ["results": try parseStageFilesResult(stageRaw)]
        case "transfer.open":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.file-staging", action: "openLanDrop", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "lan-drop"]
        case "transfer.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.file-staging", detail: "局域网互传（不含设备令牌）")
        case "finder.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.finder-enhancements", detail: "访达增强")
        case "finder.state":
            let enabled = store.canRunFeature("com.oneboard.plugin.finder-enhancements")
            let extRegistered = (try? hostBridge?("finder.extensionRegistered", [:])["registered"] as? Bool) ?? false
            result = ["pluginEnabled": enabled, "extensionRegistered": extRegistered]
        case "finder.templates":
            if let bridged = try? hostBridge?("finder.templates", [:]) {
                result = bridged
            } else {
                result = ["templates": [["id": "txt", "title": "文本文档 (.txt)"], ["id": "md", "title": "Markdown (.md)"], ["id": "json", "title": "JSON (.json)"]]]
            }
        case "finder.preview":
            let actionName = args["action"] as? String ?? ""
            let paths = args["paths"] as? [String] ?? []
            var validCount = 0
            var invalidCount = 0
            for raw in paths {
                if (try? validatedLocalPath(raw, mustBeDirectory: nil)) != nil { validCount += 1 }
                else { invalidCount += 1 }
            }
            result = [
                "action": actionName,
                "validCount": validCount,
                "invalidCount": invalidCount,
                "summary": "预览 \(actionName)：有效 \(validCount) 项，无效 \(invalidCount) 项（未执行副作用）。",
            ]
        case "launcher.search":
            let query = (args["query"] as? String ?? "").lowercased()
            let limit = max(1, min(30, args["limit"] as? Int ?? 15))
            let apps = installedApps(query: query, limit: limit)
            result = ["results": apps.map { app in
                var item: [String: Any] = ["name": app.name]
                if let bid = app.bundleID { item["bundleID"] = bid }
                return item
            }]
        case "launcher.open":
            let mode = args["mode"] as? String ?? "palette"
            let mapped = mode == "launchpad" ? "openLaunchpad" : "openCommandPalette"
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.launcher", action: mapped, payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": mode]
        case "launcher.commands":
            let query = (args["query"] as? String ?? "").lowercased()
            let limit = max(1, min(30, args["limit"] as? Int ?? 15))
            let allApps = installedApps(query: query.isEmpty ? nil : query, limit: nil)
            let page = Array(allApps.prefix(limit))
            let commands = page.map { app -> [String: Any] in
                let token = issueScopedRef(prefix: "cmd", value: app.name, subject: subject, domain: domain)
                return ["commandRef": token, "title": String(app.name.prefix(256)), "kind": "app", "provider": "launcher"]
            }
            result = ["commands": commands, "hasMore": allApps.count > limit]
        case "launcher.reveal":
            let ref = args["commandRef"] as? String ?? ""
            guard let title = resolveScopedRef(ref, subject: subject, domain: domain) else {
                throw AutomationFailure(.denied)
            }
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.launcher", action: "openCommandPalette", payloadJSON: nil)
            result = ["revealed": try parseActionReceipt(raw), "title": title]
        case "launcher.layout":
            let defaults = UserDefaults.standard
            let pageCount = max(0, min(100, defaults.integer(forKey: "launcher.launchpadPageCount")))
            let itemCount = max(0, min(5000, defaults.integer(forKey: "launcher.launchpadItemCount")))
            result = ["available": true, "pageCount": pageCount, "itemCount": itemCount]
        case "knowledge.search":
            let query = args["query"] as? String ?? ""
            let limit = max(1, min(20, args["limit"] as? Int ?? 10))
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.local-intelligence",
                                          action: "searchFacts",
                                          payloadJSON: jsonString(["query": query, "limit": limit]))
            let entries = try parseKnowledgeFactsResult(raw, limit: limit)
            result = ["items": entries, "note": entries.isEmpty ? "本地知识库暂无匹配事实或尚未建立索引。" : "来源：本地知识库（已隔离屏幕记忆）。"]
        case "knowledge.open":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.local-intelligence",
                                          action: "openWindow",
                                          payloadJSON: jsonString(["tab": "knowledge"]))
            result = ["opened": try parseActionReceipt(raw), "target": "knowledge"]
        case "knowledge.index_status":
            result = try knowledgeIndexStatus()
        case "knowledge.files":
            let query = args["query"] as? String ?? ""
            let limit = max(1, min(30, args["limit"] as? Int ?? 10))
            result = try knowledgeSearchFiles(query: query, limit: limit)
        case "knowledge.index_preview":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.local-intelligence",
                                          action: "openWindow",
                                          payloadJSON: jsonString(["tab": "files"]))
            result = ["opened": try parseActionReceipt(raw), "target": "knowledge-files"]
        case "screen_memory.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.screen-memory", detail: "屏幕记忆（未触发采集）")
        case "screen_memory.state":
            let enabled = store.canRunFeature("com.oneboard.plugin.screen-memory")
            let authorized = CGPreflightScreenCaptureAccess()
            result = [
                "pluginEnabled": enabled,
                "captureAuthorized": authorized,
                "searchAllowed": false,
                "reason": "searchMemory 维持策略禁止，待独立授权设计批准后另行评审。",
            ]
        case "screen_memory.open":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.screen-memory", action: "openWindow", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "screen-memory"]
        case "ai.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.ai-hub", detail: "AI 中心（不含账号凭据）")
        case "ai.open":
            let section = args["section"] as? String ?? "models"
            let mapped = section == "accounts" ? "openAccounts" : "openModels"
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.ai-hub", action: mapped, payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": section]
        case "ai.models":
            let limit = max(1, min(50, args["limit"] as? Int ?? 20))
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.ai-hub", action: "listModels", payloadJSON: nil)
            result = ["models": Self.parseWhitelistedAIModels(raw, limit: limit)]
        case "ai.quota":
            if let bridged = try? hostBridge?("ai.quota", [:]) {
                result = bridged
            } else {
                result = ["available": false, "stale": true, "items": []]
            }
        case "ai.proxy_state":
            let enabled = store.canRunFeature("com.oneboard.plugin.ai-hub")
            result = ["pluginEnabled": enabled, "status": enabled ? "available" : "disabled"]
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
        case "system.metrics":
            let info = ProcessInfo.processInfo
            let memGB = max(1, Int(info.physicalMemory / (1024 * 1024 * 1024)))
            let uptimeMin = max(0, Int(info.systemUptime / 60))
            let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/")
            let freeBytes = (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
            let freeGB = max(0, Int(freeBytes / (1024 * 1024 * 1024)))
            let battery = readBatteryPercentage()
            var snapshot: [String: Any] = [
                "sampledAt": ISO8601DateFormatter().string(from: Date()),
                "cpuCount": max(1, info.activeProcessorCount),
                "memoryTotalGB": memGB,
                "diskFreeGB": min(1_000_000, freeGB),
                "uptimeMinutes": uptimeMin,
                "hasBattery": battery != nil,
            ]
            if let battery { snapshot["batteryPct"] = battery }
            result = snapshot
        case "system.panel":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.system-status", action: "show", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "system-status"]
        case "theme.list":
            result = ["themes": ["system", "light", "dark"]]
        case "theme.open":
            let ok = uiAction?("host.open", ["target": "appearance"]) ?? false
            result = ["opened": ok, "target": "appearance"]
        case "theme.catalog":
            guard let bridged = try hostBridge?("theme.catalog", [:]) else { throw AutomationFailure(.denied) }
            result = bridged
        case "theme.preview":
            guard let bridged = try hostBridge?("theme.preview", args) else { throw AutomationFailure(.denied) }
            result = bridged
        case "theme.apply":
            guard beginCommit() else { throw AutomationFailure(.denied) }
            guard let bridged = try hostBridge?("theme.apply", args) else { throw AutomationFailure(.denied) }
            result = bridged
        case "theme.validate":
            let path = try validatedLocalPath(args["path"] as? String ?? "", mustBeDirectory: false)
            guard let bridged = try hostBridge?("theme.validate", ["path": path.path]) else { throw AutomationFailure(.denied) }
            result = bridged
        case "theme.get":
            guard let bridged = try hostBridge?("theme.get", args) else { throw AutomationFailure(.denied) }
            result = bridged
        case "theme.schema":
            guard let bridged = try hostBridge?("theme.schema", [:]) else { throw AutomationFailure(.denied) }
            result = bridged
        case "theme.draft_patch":
            guard let bridged = try hostBridge?("theme.draft_patch", args) else { throw AutomationFailure(.denied) }
            result = bridged
        case "theme.save":
            guard beginCommit() else { throw AutomationFailure(.denied) }
            guard let bridged = try hostBridge?("theme.save", args) else { throw AutomationFailure(.denied) }
            result = bridged
        case "theme.import_asset":
            let sourcePath = try validatedLocalPath(args["sourcePath"] as? String ?? "", mustBeDirectory: false)
            guard beginCommit() else { throw AutomationFailure(.denied) }
            var forward = args
            forward["sourcePath"] = sourcePath.path
            guard let bridged = try hostBridge?("theme.import_asset", forward) else { throw AutomationFailure(.denied) }
            result = bridged
        case "apps.list":
            let limit = max(1, min(100, args["limit"] as? Int ?? 50))
            result = ["apps": installedApps(query: nil, limit: limit).map(\.name)]
        case "apps.open":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.app-uninstaller", action: "openApplicationManager", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "apps"]
        case "apps.query":
            let query = args["query"] as? String
            let limit = max(1, min(50, args["limit"] as? Int ?? 20))
            let offset = max(0, min(2000, args["offset"] as? Int ?? 0))
            let all = installedApps(query: query, limit: nil)
            let page = Array(all.dropFirst(offset).prefix(limit))
            let items = page.map { app -> [String: Any] in
                let bid = app.bundleID ?? ""
                let token = issueScopedRef(prefix: "app", value: bid.isEmpty ? app.name : bid, subject: subject, domain: domain)
                var obj: [String: Any] = ["appRef": token, "name": String(app.name.prefix(256))]
                if !bid.isEmpty { obj["bundleID"] = String(bid.prefix(256)) }
                return obj
            }
            result = ["apps": items, "totalCount": all.count, "hasMore": all.count > offset + limit]
        case "apps.residue_preview":
            let ref = args["appRef"] as? String ?? ""
            guard let bundleID = resolveScopedRef(ref, subject: subject, domain: domain), !bundleID.isEmpty else {
                throw AutomationFailure(.denied)
            }
            result = Self.previewAppResidue(bundleID: bundleID)
        case "apps.helper_status":
            let enabled = store.canRunFeature("com.oneboard.plugin.app-uninstaller")
            let installed = FileManager.default.fileExists(atPath: "/Library/PrivilegedHelperTools/com.oneboard.uninstaller.helper")
            result = ["pluginEnabled": enabled, "helperInstalled": installed]
        case "gateway.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.gateway", detail: "网关（未修改系统路由）")
        case "gateway.health":
            let enabled = store.canRunFeature("com.oneboard.plugin.gateway")
            let raw = enabled ? store.performAction(forPluginID: "com.oneboard.plugin.gateway", action: "helperStatus", payloadJSON: nil) : nil
            let available = Self.parseGatewayHelperAvailable(raw)
            result = [
                "pluginEnabled": enabled,
                "helperAvailable": available,
                "state": !enabled ? "disabled" : (available ? "ready" : "unavailable"),
            ]
        case "gateway.open":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.gateway", action: "show", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "gateway"]
        case "capture.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.network-capture", detail: "网络抓包（未开始拦截）")
        case "capture.state":
            let enabled = store.canRunFeature("com.oneboard.plugin.network-capture")
            let raw = enabled ? store.performAction(forPluginID: "com.oneboard.plugin.network-capture", action: "isActive", payloadJSON: nil) : nil
            let active = Self.parseCaptureActive(raw)
            result = ["pluginEnabled": enabled, "isActive": active]
        case "capture.open":
            let raw = store.performAction(forPluginID: "com.oneboard.plugin.network-capture", action: "show", payloadJSON: nil)
            result = ["opened": try parseActionReceipt(raw), "target": "network-capture"]
        case "capture.summary":
            result = Self.captureOfflineSummary()
        case "remote.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.remote-desktop", detail: "远程桌面（未开启会话）")
        case "remote.state":
            let enabled = store.canRunFeature("com.oneboard.plugin.remote-desktop")
            result = [
                "pluginEnabled": enabled,
                "controlAllowed": false,
                "phase": enabled ? "idle_restricted" : "disabled",
            ]
        case "remote.open":
            let ok = uiAction?("host.open", ["target": "remoteDesktop"]) ?? false
            result = ["opened": ok, "target": "remote-desktop"]
        case "scrolling.status":
            result = pluginSummary(store, id: "com.oneboard.plugin.mouse-scrolling", detail: "滚轮增强")
        case "scrolling.set_enabled":
            let enabled = args["enabled"] as? Bool ?? false
            guard beginCommit() else { throw AutomationFailure(.denied) }
            _ = FeaturePluginRegistry.shared.setEnabled(enabled, for: "com.oneboard.plugin.mouse-scrolling")
            result = ["enabled": store.canRunFeature("com.oneboard.plugin.mouse-scrolling")]
        case "scrolling.settings":
            result = Self.readScrollingSettings()
        case "scrolling.update":
            guard beginCommit() else { throw AutomationFailure(.denied) }
            result = try Self.updateScrollingSettings(args: args, store: store)
        case "host.settings_read":
            guard let bridged = try hostBridge?("host.settings_read", args) else { throw AutomationFailure(.denied) }
            result = bridged
        case "host.settings_patch":
            guard beginCommit() else { throw AutomationFailure(.denied) }
            guard let bridged = try hostBridge?("host.settings_patch", args) else { throw AutomationFailure(.denied) }
            result = bridged
        case "host.menu_update":
            guard beginCommit() else { throw AutomationFailure(.denied) }
            guard let bridged = try hostBridge?("host.menu_update", args) else { throw AutomationFailure(.denied) }
            result = bridged
        case "host.widget_snapshot":
            let kind = args["kind"] as? String ?? ""
            guard let bridged = try hostBridge?("host.widget_snapshot", ["kind": kind]) else { throw AutomationFailure(.denied) }
            result = bridged
        default:
            throw AutomationFailure(.denied)
        }

        let payload: [String: Any] = ["result": result]
        let data = try JSONSerialization.data(withJSONObject: payload, options: .withoutEscapingSlashes)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Scoped Refs & Deep Business Helpers

    private struct ScopedRefEntry {
        let subject: UUID
        let domain: UUID
        let value: String
        let expiresAt: Date
    }

    private struct FilePlanEntry {
        let subject: UUID
        let domain: UUID
        let op: String
        let urls: [URL]
        let outputName: String
        let expiresAt: Date
    }

    private static var scopedRefs: [String: ScopedRefEntry] = [:]
    private static var filePlans: [String: FilePlanEntry] = [:]
    private static var scrollingRevision: Int = 0

    static func issueScopedRef(prefix: String, value: String, subject: UUID, domain: UUID, ttl: TimeInterval = 600) -> String {
        let now = Date()
        scopedRefs = scopedRefs.filter { $0.value.expiresAt > now }
        let token = "\(prefix)_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)
        scopedRefs[token] = ScopedRefEntry(subject: subject, domain: domain, value: value, expiresAt: now.addingTimeInterval(ttl))
        if scopedRefs.count > 512, let oldest = scopedRefs.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
            scopedRefs.removeValue(forKey: oldest)
        }
        return token
    }

    static func resolveScopedRef(_ token: String, subject: UUID, domain: UUID) -> String? {
        guard let entry = scopedRefs[token], entry.expiresAt > Date(),
              entry.subject == subject, entry.domain == domain else { return nil }
        return entry.value
    }

    static func parseWhitelistedAIModels(_ raw: String?, limit: Int) -> [[String: String]] {
        guard let raw, let data = raw.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        // 白名单仅保留模型名与分组名，严禁透传 id / profile / accountID / key / endpoint。
        return arr.prefix(max(1, min(50, limit))).compactMap { item in
            guard let name = item["title"] as? String, !name.isEmpty else { return nil }
            let group = (item["group"] as? String) ?? ""
            return ["name": String(name.prefix(128)), "group": String(group.prefix(128))]
        }
    }

    static func previewAppResidue(bundleID: String) -> [String: Any] {
        let fm = FileManager.default
        let lib = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        let categories = ["Preferences", "Caches", "Application Support", "Saved Application State", "Logs"]
        var results: [[String: Any]] = []
        var grandTotal: Int64 = 0
        for cat in categories {
            let dir = lib.appendingPathComponent(cat, isDirectory: true)
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]) else {
                continue
            }
            let matching = entries.filter { $0.lastPathComponent.localizedCaseInsensitiveContains(bundleID) }
            guard !matching.isEmpty else { continue }
            var bytes: Int64 = 0
            for item in matching {
                let vals = try? item.resourceValues(forKeys: [.fileSizeKey])
                bytes += Int64(vals?.fileSize ?? 0)
            }
            grandTotal += bytes
            results.append(["category": cat, "itemCount": matching.count, "totalBytes": max(0, bytes)])
        }
        return ["bundleID": String(bundleID.prefix(256)), "categories": results, "totalBytes": max(0, grandTotal)]
    }

    private struct ScrollingConfigDTO: Codable {
        var enabled: Bool = false
        var smooth: Bool = true
        var reverse: Bool = false
        var minimumStep: Double = 25.0
        var speed: Double = 1.0
        var duration: Double = 0.35
    }

    static func readScrollingSettings(defaults: UserDefaults = .standard) -> [String: Any] {
        let cfg: ScrollingConfigDTO
        if let data = defaults.data(forKey: "mouseScrollConfiguration"),
           let decoded = try? JSONDecoder().decode(ScrollingConfigDTO.self, from: data) {
            cfg = decoded
        } else {
            cfg = ScrollingConfigDTO()
        }
        return [
            "enabled": cfg.enabled,
            "smooth": cfg.smooth,
            "reverse": cfg.reverse,
            "minimumStep": max(1, min(100, Int(cfg.minimumStep.rounded()))),
            "speedTenths": max(1, min(50, Int((cfg.speed * 10.0).rounded()))),
            "durationMs": max(100, min(2000, Int((cfg.duration * 1000.0).rounded()))),
            "revision": scrollingRevision,
        ]
    }

    static func updateScrollingSettings(args: [String: Any], store: InstalledPluginStore,
                                        defaults: UserDefaults = .standard) throws -> [String: Any] {
        guard let expected = args["expectedRevision"] as? Int, expected == scrollingRevision else {
            throw AutomationFailure(.conflict)
        }
        var cfg: ScrollingConfigDTO
        if let data = defaults.data(forKey: "mouseScrollConfiguration"),
           let decoded = try? JSONDecoder().decode(ScrollingConfigDTO.self, from: data) {
            cfg = decoded
        } else {
            cfg = ScrollingConfigDTO()
        }
        if let v = args["smooth"] as? Bool { cfg.smooth = v }
        if let v = args["reverse"] as? Bool { cfg.reverse = v }
        if let v = args["minimumStep"] as? Int { cfg.minimumStep = Double(max(1, min(100, v))) }
        if let v = args["speedTenths"] as? Int { cfg.speed = Double(max(1, min(50, v))) / 10.0 }
        if let v = args["durationMs"] as? Int { cfg.duration = Double(max(100, min(2000, v))) / 1000.0 }
        if let data = try? JSONEncoder().encode(cfg) {
            defaults.set(data, forKey: "mouseScrollConfiguration")
        }
        scrollingRevision += 1
        _ = store.performAction(forPluginID: "com.oneboard.plugin.mouse-scrolling", action: "refresh", payloadJSON: nil)
        return readScrollingSettings(defaults: defaults)
    }

    private static func createFilePlan(op: String, urls: [URL], outputName: String,
                                       subject: UUID, domain: UUID) throws -> [String: Any] {
        let now = Date()
        filePlans = filePlans.filter { $0.value.expiresAt > now }
        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoardMCPOutputs", isDirectory: true)
        let targetURL = outDir.appendingPathComponent(outputName)
        let conflict = FileManager.default.fileExists(atPath: targetURL.path)
        let ref = "plan_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)
        filePlans[ref] = FilePlanEntry(subject: subject, domain: domain, op: op, urls: urls,
                                       outputName: outputName, expiresAt: now.addingTimeInterval(300))
        return ["planRef": ref, "op": op, "inputCount": urls.count, "outputName": outputName, "conflict": conflict]
    }

    private static func executeFilePlan(planRef: String, subject: UUID, domain: UUID) async throws -> [String: Any] {
        guard let plan = filePlans.removeValue(forKey: planRef),
              plan.expiresAt > Date(), plan.subject == subject, plan.domain == domain else {
            throw AutomationFailure(.denied)
        }
        let fm = FileManager.default
        let outDir = fm.temporaryDirectory.appendingPathComponent("OneBoardMCPOutputs/\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        guard let jobRef = AutomationJobRegistry.shared.create(
            subject: subject, domain: domain, kind: "file.\(plan.op)",
            state: .running, message: "正在执行 \(plan.op)", tempDirectory: outDir, ttl: 600
        ) else { throw AutomationFailure(.busy) }

        let destURL = outDir.appendingPathComponent(plan.outputName)
        if plan.op == "pack_zip" {
            let args = ["-j", destURL.path] + plan.urls.map(\.path)
            let res = ProcessRunner.run(executablePath: "/usr/bin/zip", arguments: args, timeout: 10)
            if res.exitCode == 0 && fm.fileExists(atPath: destURL.path) {
                AutomationJobRegistry.shared.update(ref: jobRef, state: .succeeded, progress: 100, message: "打包完成")
                return ["jobRef": jobRef, "state": "succeeded", "outputFile": plan.outputName]
            }
            AutomationJobRegistry.shared.update(ref: jobRef, state: .failed, progress: 0, message: "打包失败")
            return ["jobRef": jobRef, "state": "failed"]
        } else if plan.op == "copy_rename", let first = plan.urls.first {
            do {
                try fm.copyItem(at: first, to: destURL)
                AutomationJobRegistry.shared.update(ref: jobRef, state: .succeeded, progress: 100, message: "复制重命名完成")
                return ["jobRef": jobRef, "state": "succeeded", "outputFile": plan.outputName]
            } catch {
                AutomationJobRegistry.shared.update(ref: jobRef, state: .failed, progress: 0, message: "复制重命名失败")
                return ["jobRef": jobRef, "state": "failed"]
            }
        }
        AutomationJobRegistry.shared.update(ref: jobRef, state: .failed, progress: 0, message: "不支持的操作")
        return ["jobRef": jobRef, "state": "failed"]
    }

    private static func knowledgeIndexStatus() throws -> [String: Any] {
        let dbURL = AppStoragePaths.applicationSupportRoot.appendingPathComponent("ScreenMemory/screen_memory.db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return ["factCount": 0, "indexedFileCount": 0, "databaseAvailable": false, "status": "uninitialized"]
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return ["factCount": 0, "indexedFileCount": 0, "databaseAvailable": false, "status": "error"]
        }
        defer { sqlite3_close(db) }
        func count(_ sql: String) -> Int {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
        // 严格仅统计事实表与文件索引（sourceType=1），零读取屏幕记忆帧（sourceType=0/2）。
        let factCount = count("SELECT COUNT(*) FROM memory_facts WHERE isActive = 1")
        let fileCount = count("SELECT COUNT(*) FROM memory_frames WHERE sourceType = 1")
        return ["factCount": factCount, "indexedFileCount": fileCount, "databaseAvailable": true, "status": "ready"]
    }

    private static func knowledgeSearchFiles(query: String, limit: Int) throws -> [String: Any] {
        let dbURL = AppStoragePaths.applicationSupportRoot.appendingPathComponent("ScreenMemory/screen_memory.db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return ["files": [], "status": "uninitialized"]
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return ["files": [], "status": "error"]
        }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT windowTitle, urlOrPath, substr(COALESCE(ocrText, ''), 1, 240)
            FROM memory_frames
            WHERE sourceType = 1 AND (windowTitle LIKE ? OR urlOrPath LIKE ? OR ocrText LIKE ?)
            ORDER BY capturedAt DESC LIMIT ?
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return ["files": [], "status": "error"]
        }
        defer { sqlite3_finalize(stmt) }
        let pattern = "%\(query)%"
        for idx in Int32(1)...Int32(3) {
            sqlite3_bind_text(stmt, idx, pattern, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        sqlite3_bind_int(stmt, 4, Int32(max(1, min(30, limit))))
        var files: [[String: Any]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let title = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let path = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let snippet = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            files.append([
                "title": String(title.prefix(256)),
                "pathName": String((path as NSString).lastPathComponent.prefix(256)),
                "snippet": String(snippet.prefix(320)),
            ])
        }
        return ["files": files, "status": "ready"]
    }

    private static func screenshotHistoryMetadata(limit: Int) throws -> [String: Any] {
        let indexURL = AppStoragePaths.applicationSupportRoot.appendingPathComponent("ScreenshotHistory/index.json")
        guard FileManager.default.fileExists(atPath: indexURL.path) else {
            return ["items": [], "status": "uninitialized"]
        }
        guard let data = try? Data(contentsOf: indexURL),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return ["items": [], "status": "error"]
        }
        let iso = ISO8601DateFormatter()
        let items: [[String: Any]] = arr.prefix(max(1, min(50, limit))).compactMap { rec in
            guard let id = rec["id"] as? String else { return nil }
            let ts = (rec["createdAt"] as? NSNumber).map { iso.string(from: Date(timeIntervalSinceReferenceDate: $0.doubleValue)) }
                ?? (rec["createdAt"] as? String) ?? ""
            let w = (rec["pixelWidth"] as? NSNumber)?.intValue ?? 0
            let h = (rec["pixelHeight"] as? NSNumber)?.intValue ?? 0
            let isLong = (rec["isLongScreenshot"] as? Bool) ?? false
            let mediaType = (rec["mediaType"] as? String) ?? "screenshot"
            let layers = (rec["layers"] as? [Any]) ?? []
            return [
                "id": String(id.prefix(128)),
                "createdAt": String(ts.prefix(64)),
                "width": max(0, min(50000, w)),
                "height": max(0, min(50000, h)),
                "isLongScreenshot": isLong,
                "mediaType": String(mediaType.prefix(32)),
                "hasAnnotations": !layers.isEmpty,
            ]
        }
        return ["items": items, "status": "ready"]
    }

    private static func captureOfflineSummary() -> [String: Any] {
        let dbURL = AppStoragePaths.applicationSupportRoot.appendingPathComponent("NetworkCapture/capture.db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return ["sessionCount": 0, "requestCount": 0, "status": "uninitialized"]
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return ["sessionCount": 0, "requestCount": 0, "status": "error"]
        }
        defer { sqlite3_close(db) }
        func count(_ sql: String) -> Int {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
        return [
            "sessionCount": count("SELECT COUNT(*) FROM capture_sessions"),
            "requestCount": count("SELECT COUNT(*) FROM capture_records"),
            "status": "ready",
        ]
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
        let installed = plugin != nil
        let version = plugin?.manifest.version ?? "builtin"
        let enabled = store.canRunFeature(id)
        let pendingRestart = store.pendingRestartPluginIDs.contains(id)
        let stateLabel: String
        if !installed {
            stateLabel = "未安装"
        } else if pendingRestart {
            stateLabel = "待重启生效"
        } else if !enabled {
            stateLabel = "已停用"
        } else {
            stateLabel = "已启用"
        }
        return [
            "plugin": id,
            "enabled": enabled && !pendingRestart,
            "summary": "\(detail) · \(stateLabel) · v\(version)",
        ]
    }

    static func transformText(op: String, text: String, secondary: String) throws -> String {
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
        case "markdown_table", "table_convert":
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
            return lcsLineDiff(a: text.components(separatedBy: "\n"), b: secondary.components(separatedBy: "\n"))
        case "xml_format":
            guard let doc = try? XMLDocument(xmlString: text, options: []) else {
                throw AutomationFailure(.invalidInput)
            }
            return doc.xmlString(options: [.nodePrettyPrint])
        case "xml_validate":
            do {
                _ = try XMLDocument(xmlString: text, options: [])
                return "valid=true"
            } catch {
                return "valid=false"
            }
        case "timestamp_convert":
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let seconds = Double(trimmed) {
                let date = Date(timeIntervalSince1970: seconds > 10_000_000_000 ? seconds / 1000.0 : seconds)
                return ISO8601DateFormatter().string(from: date)
            }
            let iso = ISO8601DateFormatter()
            if let parsed = iso.date(from: trimmed) {
                return String(Int64(parsed.timeIntervalSince1970))
            }
            throw AutomationFailure(.invalidInput)
        case "ulid":
            return generateULID()
        case "cron_parse":
            let fields = text.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0.isWhitespace })
            guard fields.count == 5 || fields.count == 6 else {
                throw AutomationFailure(.invalidInput)
            }
            if fields.count == 5 {
                return "minute=\(fields[0]) hour=\(fields[1]) dom=\(fields[2]) month=\(fields[3]) dow=\(fields[4])"
            } else {
                return "second=\(fields[0]) minute=\(fields[1]) hour=\(fields[2]) dom=\(fields[3]) month=\(fields[4]) dow=\(fields[5])"
            }
        default:
            throw AutomationFailure(.invalidInput)
        }
    }

    private static func lcsLineDiff(a: [String], b: [String]) -> String {
        let m = min(a.count, 300)
        let n = min(b.count, 300)
        let lhs = Array(a.prefix(m))
        let rhs = Array(b.prefix(n))
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                if lhs[i] == rhs[j] {
                    dp[i][j] = dp[i + 1][j + 1] + 1
                } else {
                    dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        var out: [String] = []
        var i = 0, j = 0
        while i < m && j < n {
            if lhs[i] == rhs[j] {
                out.append("  \(lhs[i])")
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                out.append("- \(lhs[i])")
                i += 1
            } else {
                out.append("+ \(rhs[j])")
                j += 1
            }
        }
        while i < m { out.append("- \(lhs[i])"); i += 1 }
        while j < n { out.append("+ \(rhs[j])"); j += 1 }
        return out.prefix(200).joined(separator: "\n")
    }

    private static func generateULID() -> String {
        let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
        var timeMs = UInt64(Date().timeIntervalSince1970 * 1000)
        var chars = Array(repeating: Character("0"), count: 26)
        for idx in stride(from: 9, through: 0, by: -1) {
            chars[idx] = alphabet[Int(timeMs & 0x1F)]
            timeMs >>= 5
        }
        var rng = SystemRandomNumberGenerator()
        for idx in 10..<26 {
            chars[idx] = alphabet[Int.random(in: 0..<32, using: &rng)]
        }
        return String(chars)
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

    static func calendarInfo(dateString: String?) throws -> [String: Any] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.isLenient = false
        let date: Date
        if let raw = dateString, !raw.isEmpty {
            guard let parsed = formatter.date(from: raw),
                  formatter.string(from: parsed) == raw else {
                throw AutomationFailure(.invalidInput)
            }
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

    static func parseStageFilesResult(_ raw: String?) throws -> [[String: String]] {
        guard let raw, let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = dict["results"] as? [[String: Any]] else {
            throw AutomationFailure(.denied)
        }
        let allowed: Set<String> = ["added", "duplicate", "failed"]
        return results.prefix(20).compactMap { item in
            guard let path = item["path"] as? String,
                  let status = item["status"] as? String,
                  allowed.contains(status) else { return nil }
            return ["path": String(path.prefix(256)), "status": status]
        }
    }

    static func parseActionReceipt(_ raw: String?) throws -> Bool {
        guard let raw else {
            throw AutomationFailure(.denied)
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "ok" {
            return true
        }
        guard let data = trimmed.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AutomationFailure(.denied)
        }
        if dict["error"] is String {
            throw AutomationFailure(.denied)
        }
        guard let ok = dict["ok"] as? Bool else {
            throw AutomationFailure(.denied)
        }
        return ok
    }

    static func parseCaptureActive(_ raw: String?) -> Bool {
        guard let raw, let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let active = dict["active"] as? Bool else {
            return false
        }
        return active
    }

    static func parseGatewayHelperAvailable(_ raw: String?) -> Bool {
        guard let raw, let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        if let installed = dict["installed"] as? Bool { return installed }
        if let ready = dict["ready"] as? Bool { return ready }
        if let status = dict["status"] as? String {
            return status == "installed" || status == "ready" || status == "running"
        }
        return false
    }

    private static let passwordManagerBundleIDs: Set<String> = [
        "com.apple.Passwords", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.Dashlane",
        "org.keepassxc.keepassxc", "com.apple.keychainaccess",
    ]

    static func parseClipboardSearchResult(_ raw: String?, limit: Int) throws -> [String] {
        guard let raw, let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AutomationFailure(.denied)
        }
        if dict["error"] is String {
            throw AutomationFailure(.denied)
        }
        guard let items = dict["items"] as? [[String: Any]] else {
            throw AutomationFailure(.denied)
        }
        let iso = ISO8601DateFormatter()
        return items.filter { item in
            guard let source = item["sourceAppBundleId"] as? String, !source.isEmpty else { return true }
            return !passwordManagerBundleIDs.contains(source)
        }.prefix(max(0, limit)).map { item in
            let id = (item["id"] as? NSNumber)?.int64Value ?? 0
            let type = (item["contentType"] as? String) ?? "unknown"
            let pinned = (item["isPinned"] as? Bool) == true ? "pinned" : "unpinned"
            let ts = (item["createdAt"] as? NSNumber).map { iso.string(from: Date(timeIntervalSince1970: $0.doubleValue)) } ?? ""
            let plainLen = (item["plainText"] as? String)?.count ?? 0
            let ocrLen = (item["ocrText"] as? String)?.count ?? 0
            // 仅投影脱敏元数据，严禁透传 plainText、ocrText、sourceAppBundleId。
            return String("ref=\(id) type=\(type) \(pinned) len=\(plainLen) ocrLen=\(ocrLen) at=\(ts)".prefix(256))
        }
    }

    static func parseKnowledgeFactsResult(_ raw: String?, limit: Int) throws -> [String] {
        guard let raw, let data = raw.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            throw AutomationFailure(.denied)
        }
        if let dict = parsed as? [String: Any], dict["error"] is String {
            throw AutomationFailure(.denied)
        }
        guard let arr = parsed as? [[String: Any]] else {
            throw AutomationFailure(.denied)
        }
        return arr.prefix(max(0, limit)).compactMap { dict in
            guard let subject = dict["subject"] as? String,
                  let fact = dict["fact"] as? String else {
                return nil
            }
            let category = (dict["category"] as? String).map { "[\($0)] " } ?? ""
            return String("\(category)\(subject): \(fact)".prefix(512))
        }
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

    @concurrent nonisolated static func listLocalPathOrArchive(_ url: URL) async throws -> [String] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw AutomationFailure(.invalidInput)
        }
        if isDir.boolValue {
            do {
                let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
                return Array(names.sorted().prefix(100).map { String($0.prefix(512)) })
            } catch {
                throw AutomationFailure(.denied)
            }
        }
        let ext = url.pathExtension.lowercased()
        let lowerName = url.lastPathComponent.lowercased()
        if ["zip", "cbz", "jar", "whl", "obplugin"].contains(ext) {
            let res = ProcessRunner.run(executablePath: "/usr/bin/zipinfo", arguments: ["-1", url.path], timeout: 5)
            guard !res.timedOut else { throw AutomationFailure(.timeout) }
            guard res.exitCode == 0 else { throw AutomationFailure(.invalidInput) }
            let lines = res.stdoutString.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if lines.contains(where: { $0.hasPrefix("/") || $0.split(separator: "/").contains("..") }) {
                throw AutomationFailure(.denied)
            }
            return Array(lines.prefix(100).map { String($0.prefix(512)) })
        }
        if ["tar", "tgz", "tbz2", "txz"].contains(ext) || lowerName.hasSuffix(".tar.gz") || lowerName.hasSuffix(".tar.bz2") || lowerName.hasSuffix(".tar.xz") {
            let res = ProcessRunner.run(executablePath: "/usr/bin/tar", arguments: ["-tf", url.path], timeout: 5)
            guard !res.timedOut else { throw AutomationFailure(.timeout) }
            guard res.exitCode == 0 else { throw AutomationFailure(.invalidInput) }
            let lines = res.stdoutString.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if lines.contains(where: { $0.hasPrefix("/") || $0.split(separator: "/").contains("..") }) {
                throw AutomationFailure(.denied)
            }
            return Array(lines.prefix(100).map { String($0.prefix(512)) })
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return [String("\(url.lastPathComponent) (\(size) bytes)".prefix(512))]
    }

    static func installedApps(query: String?, limit: Int?) -> [(name: String, bundleID: String?)] {
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ]
        var seen = Set<String>()
        var all: [(name: String, bundleID: String?)] = []
        let normalizedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        for dir in roots {
            guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                continue
            }
            for url in urls where url.pathExtension == "app" {
                let name = url.deletingPathExtension().lastPathComponent
                let bid = Bundle(url: url)?.bundleIdentifier
                let key = bid ?? url.standardizedFileURL.path
                guard seen.insert(key).inserted else { continue }
                if !normalizedQuery.isEmpty {
                    let matchName = name.lowercased().contains(normalizedQuery)
                    let matchBid = bid?.lowercased().contains(normalizedQuery) == true
                    guard matchName || matchBid else { continue }
                }
                all.append((name, bid))
            }
        }
        all.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if let limit {
            return Array(all.prefix(max(0, limit)))
        }
        return all
    }

    private static func readBatteryPercentage() -> Int? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  let type = desc[kIOPSTypeKey] as? String, type == kIOPSInternalBatteryType,
                  let current = desc[kIOPSCurrentCapacityKey] as? Int,
                  let maxCap = desc[kIOPSMaxCapacityKey] as? Int, maxCap > 0 else {
                continue
            }
            return max(0, min(100, (current * 100) / maxCap))
        }
        return nil
    }

    @concurrent nonisolated private static func decodeQRCodes(at url: URL) async throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(url: url, options: [:])
        try handler.perform([request])
        let payloads = (request.results ?? [])
            .compactMap(\.payloadStringValue)
            .prefix(20)
            .map { String($0.prefix(2048)) }
        return payloads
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
