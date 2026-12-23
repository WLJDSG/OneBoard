import AppKit
import Combine
import Foundation
import SwiftUI

@objc(OneBoardLocalIntelligencePluginEntry)
public final class OneBoardLocalIntelligencePluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    @MainActor private var active = false
    @MainActor private var paletteWorker: Task<Void, Never>?
    @MainActor private var activePaletteID: UUID?
    @MainActor private var pendingPaletteRequest: PaletteRequest?

    private struct PaletteRequest: Decodable, Sendable {
        let id: UUID
        let query: String
    }

    public required override init() {
        super.init()
    }

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor
    public func activate() {
        guard !active else { return }
        active = true
        IntelligenceServices.setKnowledge(true)
        IntelligenceHostBindings.connect()
        IntelligenceServices.updateIndexing()
        IntelligenceServices.refreshIdle()
        Task { @MainActor in
            await IntelligenceBackendRouter.shared.refreshLocalServiceStatus()
        }
    }

    @MainActor
    public func deactivate() {
        guard active else { return }
        active = false
        IntelligenceServices.setKnowledge(false)
        pendingPaletteRequest = nil
        paletteWorker?.cancel()
        IntelligenceServices.updateIndexing()
        WebArchiveHUDController.shared.dismiss()
        IntelligenceServices.didStop()
    }

    @MainActor
    public func receiveEvent(topic: String, payloadJSON: String?) {
        guard active else { return }
        switch topic {
        case "config.synced":
            Task { @MainActor in
                await IntelligenceBackendRouter.shared.refreshLocalServiceStatus()
            }
        default:
            break
        }
    }

    @MainActor
    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "settings.intelligence":
            return makePluginSettingsHostingController(LocalIntelligenceSettingsView(), fullHeight: true)
        default:
            return nil
        }
    }

    @MainActor
    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        guard active else { return nil }
        switch action {
        case "toggleWindow":
            var initialTab: ScreenMemoryWindowTab = .qa
            if let payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let rawTab = (dict["initialTab"] as? String) ?? (dict["tab"] as? String)
                switch rawTab {
                case "knowledge": initialTab = .knowledge
                case "files": initialTab = .files
                default: initialTab = .qa
                }
            }
            ScreenMemoryWindowManager.shared.toggleFromShortcut(initialTab: initialTab)
            return "{\"ok\":true}"
        case "openWindow":
            var query = ""
            var autoAsk = false
            var focusFrameID: String?
            var initialTab: ScreenMemoryWindowTab = .qa
            if let payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                query = (dict["query"] as? String) ?? (dict["initialQuery"] as? String) ?? ""
                autoAsk = dict["autoAsk"] as? Bool ?? false
                focusFrameID = dict["focusFrameID"] as? String
                let rawTab = (dict["initialTab"] as? String) ?? (dict["tab"] as? String)
                switch rawTab {
                case "knowledge": initialTab = .knowledge
                case "files": initialTab = .files
                default: initialTab = .qa
                }
            }
            ScreenMemoryWindowManager.shared.show(
                initialQuery: query,
                focusFrameID: focusFrameID,
                autoAsk: autoAsk,
                initialTab: initialTab
            )
            return "{\"ok\":true}"
        case "triggerArchive":
            WebArchiveHUDController.shared.triggerArchive()
            return "{\"ok\":true}"
        case "searchPaletteAsync":
            guard let payloadJSON,
                  let request = try? JSONDecoder().decode(PaletteRequest.self, from: Data(payloadJSON.utf8)),
                  request.query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return nil }
            // 最多一次数据库读取在途。取消尚未退出时，只保留最新一次请求。
            paletteWorker?.cancel()
            pendingPaletteRequest = request
            startPendingPaletteSearch()
            return request.id.uuidString
        case "cancelPaletteSearch":
            guard let payloadJSON, let id = UUID(uuidString: payloadJSON) else { return nil }
            if pendingPaletteRequest?.id == id { pendingPaletteRequest = nil }
            if activePaletteID == id { paletteWorker?.cancel() }
            return nil
        case "searchFacts":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let query = dict["query"] as? String else { return nil }
            let limit = max(1, min(100, dict["limit"] as? Int ?? 10))
            do {
                let facts = try ScreenMemoryStore.shared.searchRelevantFacts(query: query, limit: limit)
                let items: [[String: Any]] = facts.map { fact in
                    [
                        "id": fact.id,
                        "subject": fact.subject,
                        "fact": fact.fact,
                        "category": fact.category,
                    ]
                }
                guard let out = try? JSONSerialization.data(withJSONObject: items),
                      let json = String(data: out, encoding: .utf8) else { return #"{"error":"ENCODE_FAILED"}"# }
                return json
            } catch {
                AppLogger.shared.error("[Knowledge] Fact search failed")
                return #"{"error":"STORAGE_ERROR"}"#
            }
        case "rewriteSearchQuery":
            return "{\"ok\":true}"
        case "addFileIndexFromFinder":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let paths = dict["paths"] as? [String] else { return nil }
            let autoIndex = dict["autoIndex"] as? Bool ?? true
            ScreenMemoryFileIndexer.addFromFinder(
                urls: paths.map { URL(fileURLWithPath: $0) },
                autoIndex: autoIndex
            )
            return "{\"ok\":true}"
        case "exportFacts":
            guard let facts = try? ScreenMemoryStore.shared.exportActiveFacts(),
                  let data = try? JSONEncoder().encode(facts),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            return json
        case "importFacts":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let facts = try? JSONDecoder().decode([ScreenMemoryFactRecord].self, from: data) else { return nil }
            do {
                try ScreenMemoryStore.shared.importBackupFacts(facts)
                return #"{"ok":true}"#
            } catch {
                AppLogger.shared.error("[Knowledge] Fact import rolled back")
                return #"{"ok":false}"#
            }
        default:
            return nil
        }
    }

    @MainActor
    private func startPendingPaletteSearch() {
        guard paletteWorker == nil, let request = pendingPaletteRequest else { return }
        pendingPaletteRequest = nil
        activePaletteID = request.id
        paletteWorker = Task { [weak self] in
            let reply = await Self.paletteResults(for: request)
            guard let self else { return }
            self.paletteWorker = nil
            self.activePaletteID = nil
            if !Task.isCancelled, let reply {
                // 定向回传，避免将个人检索结果广播给其他插件。
                _ = PluginHostBridge.performPluginAction(
                    pluginID: "com.oneboard.plugin.launcher", action: "receivePaletteResults", payloadJSON: reply
                )
            }
            self.startPendingPaletteSearch()
        }
    }

    // Swift 5 非隔离 async 在通用执行器上运行，数据库查询和结果裁剪均不占用主线程。
    private nonisolated static func paletteResults(for request: PaletteRequest) async -> String? {
        guard !Task.isCancelled else { return nil }
        let store = ScreenMemoryStore.shared
        let hits = (try? store.search(query: request.query, limit: 6, sourceTypes: [1])) ?? []
        guard !Task.isCancelled else { return nil }
        let facts = (try? store.searchRelevantFacts(query: request.query, limit: 3)) ?? []
        guard !Task.isCancelled else { return nil }

        // 只传面板展示所需的文件摘要，不跨插件传递全文、向量或知识来源。
        let files: [[String: Any]] = hits.filter { $0.frame.sourceType == 1 }.map { hit in
            let frame = hit.frame
            var file: [String: Any] = [
                "id": frame.id, "capturedAt": frame.capturedAt, "appBundleID": frame.appBundleID,
                "appName": frame.appName, "windowTitle": frame.windowTitle, "sourceType": frame.sourceType,
                "imageRelPath": "", "isEncrypted": frame.isEncrypted
            ]
            file["urlOrPath"] = frame.urlOrPath
            let snippet = hit.matchedSnippet ?? frame.ocrText ?? ""
            return ["frame": file, "matchedSnippet": String(snippet.prefix(320)), "score": hit.score]
        }
        let knowledge: [[String: Any]] = facts.map { fact in
            ["id": fact.id, "subject": fact.subject, "fact": String(fact.fact.prefix(320)),
             "category": fact.category, "evidenceCount": fact.evidenceCount, "updatedAt": fact.lastConfirmedAt]
        }
        let reply: [String: Any] = ["id": request.id.uuidString, "hits": files, "facts": knowledge]
        guard let data = try? JSONSerialization.data(withJSONObject: reply) else { return nil }
        return String(data: data, encoding: .utf8)
    }

}

@MainActor
enum IntelligenceHostBindings {
    static var bridgeCancellables = Set<AnyCancellable>()

    static func connect() {
        guard bridgeCancellables.isEmpty else { return }
        let bridge = LocalIntelligenceHostBridge.shared
        bridge.isMemoryCaptureEnabled = { ScreenMemoryCaptureScheduler.shared.isEnabled }
        bridge.setMemoryCaptureEnabled = { if IntelligenceServices.memory { ScreenMemoryCaptureScheduler.shared.isEnabled = $0 } }
        bridge.isIdleOrganizeEnabled = { IdleIntelligenceScheduler.shared.isEnabled }
        bridge.setIdleOrganizeEnabled = { IdleIntelligenceScheduler.shared.isEnabled = $0 }

        bridge.makeIndexStatusView = { AnyView(ScreenMemoryIndexStatusView()) }
        bridge.openKnowledgeBase = { ScreenMemoryWindowManager.shared.show(initialTab: .knowledge) }
        bridge.openRecallWindow = { ScreenMemoryWindowManager.shared.show() }

        bridge.fileIndexEnabledDefaultsKey = ScreenMemoryFileIndexer.enabledDefaultsKey
        bridge.fileIndexScopeModeDefaultsKey = ScreenMemoryFileIndexer.scopeModeDefaultsKey
        bridge.defaultFileIndexScopeRawValue = ScreenMemoryFileIndexScopeMode.fullHome.rawValue
        bridge.customFileIndexScopeRawValue = ScreenMemoryFileIndexScopeMode.custom.rawValue
        bridge.fileIndexScopeOptions = ScreenMemoryFileIndexScopeMode.allCases.map {
            LocalIntelligenceScopeOption(rawValue: $0.rawValue, displayName: $0.displayName)
        }
        bridge.clipboardMemoryEnabledDefaultsKey = ScreenMemoryClipboardBridge.enabledDefaultsKey
        bridge.blacklistDefaultsKey = ScreenMemoryCaptureScheduler.blacklistDefaultsKey

        bridge.getCustomDirectories = { ScreenMemoryFileIndexer.customDirectories }
        bridge.setCustomDirectories = { ScreenMemoryFileIndexer.customDirectories = $0 }
        bridge.getNetworkDirectories = { ScreenMemoryFileIndexer.networkDirectories }
        bridge.setNetworkDirectories = { ScreenMemoryFileIndexer.networkDirectories = $0 }
        bridge.mountedNetworkVolumes = { ScreenMemoryFileIndexer.mountedNetworkVolumes() }
        bridge.isNetworkDirectoryOnline = { dir in ScreenMemoryFileIndexer.isNetworkDirectoryOnline(dir) }
        bridge.triggerIncrementalScan = { urls, limit in
            Task.detached(priority: .utility) {
                _ = try? ScreenMemoryFileIndexer.shared.scanIncremental(dirs: urls, limit: limit)
            }
        }
        bridge.setWebArchiveDirectory = { url in
            WebArchiveService.setArchiveDirectory(url)
        }
        bridge.installedApps = {
            let roots = [
                URL(fileURLWithPath: "/Applications"),
                URL(fileURLWithPath: "/System/Applications"),
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
            ]
            var results: [LocalIntelligenceAppEntry] = []
            var seen = Set<String>()
            for root in roots {
                guard let urls = try? FileManager.default.contentsOfDirectory(
                    at: root,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for url in urls where url.pathExtension == "app" {
                    guard let bundle = Bundle(url: url),
                          let bundleID = bundle.bundleIdentifier,
                          seen.insert(bundleID).inserted else { continue }
                    let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                        ?? url.deletingPathExtension().lastPathComponent
                    results.append(LocalIntelligenceAppEntry(
                        bundleID: bundleID,
                        localizedName: name,
                        englishName: url.deletingPathExtension().lastPathComponent,
                        appURL: url
                    ))
                }
            }
            return results.sorted { $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending }
        }
        bridge.refreshInstalledAppsIfStale = { }
        bridge.appIcon = { url in NSWorkspace.shared.icon(forFile: url.path) }

        ScreenMemoryCaptureScheduler.shared.objectWillChange
            .sink { _ in bridge.notifyStateChanged() }
            .store(in: &bridgeCancellables)
        IdleIntelligenceScheduler.shared.objectWillChange
            .sink { _ in bridge.notifyStateChanged() }
            .store(in: &bridgeCancellables)
    }
}
