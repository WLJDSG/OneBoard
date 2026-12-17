import AppKit
import Combine
import Foundation
import SwiftUI

@objc(OneBoardLocalIntelligencePluginEntry)
public final class OneBoardLocalIntelligencePluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    private var bridgeCancellables = Set<AnyCancellable>()
    private var hostBridgeWired = false

    public required override init() {
        super.init()
    }

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
        wireHostBridge()
    }

    @MainActor
    public func activate() {
        wireHostBridge()
        ScreenMemoryCaptureScheduler.shared.startIfPermitted()
        ScreenMemoryFileIndexer.shared.startHotspotWatcher()
        ScreenMemoryFileIndexer.shared.startPeriodicBackgroundScan()
        IdleIntelligenceScheduler.shared.start()
        Task { @MainActor in
            await IntelligenceBackendRouter.shared.refreshLocalServiceStatus()
        }
    }

    @MainActor
    public func deactivate() {
        ScreenMemoryCaptureScheduler.shared.stop()
        ScreenMemoryFileIndexer.shared.stopHotspotWatcher()
        ScreenMemoryFileIndexer.shared.stopPeriodicBackgroundScan()
        IdleIntelligenceScheduler.shared.stop()
        bridgeCancellables.removeAll()
    }

    @MainActor
    public func receiveEvent(topic: String, payloadJSON: String?) {
        switch topic {
        case "clipboard.captured":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = dict["text"] as? String else { return }
            let bundleID = dict["sourceAppBundleID"] as? String
            let createdAt = (dict["createdAt"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date()
            ScreenMemoryClipboardBridge.record(
                text: text,
                sourceAppBundleID: bundleID,
                createdAt: createdAt
            )
        case "clipboard.imageOCR":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ocrText = dict["ocrText"] as? String else { return }
            let bundleID = dict["sourceAppBundleID"] as? String
            ScreenMemoryClipboardBridge.recordImageOCR(
                ocrText: ocrText,
                sourceAppBundleID: bundleID
            )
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
        switch action {
        case "openWindow":
            var initialTab: ScreenMemoryWindowTab = .qa
            if let payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rawTab = dict["initialTab"] as? String {
                switch rawTab {
                case "knowledge": initialTab = .knowledge
                case "files": initialTab = .files
                default: initialTab = .qa
                }
            }
            ScreenMemoryWindowManager.shared.show(initialTab: initialTab)
            return "{\"ok\":true}"
        case "triggerArchive":
            WebArchiveHUDController.shared.triggerArchive()
            return "{\"ok\":true}"
        case "searchMemory":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let query = dict["query"] as? String else { return nil }
            let limit = dict["limit"] as? Int ?? 12
            let results = (try? ScreenMemoryStore.shared.search(query: query, limit: limit)) ?? []
            let items: [[String: Any]] = results.map { hit in
                [
                    "id": hit.frame.id,
                    "appName": hit.frame.appName,
                    "windowTitle": hit.frame.windowTitle,
                    "snippet": hit.matchedSnippet ?? String((hit.frame.ocrText ?? "").prefix(160)),
                    "capturedAt": hit.frame.capturedAt,
                ]
            }
            guard let out = try? JSONSerialization.data(withJSONObject: items),
                  let json = String(data: out, encoding: .utf8) else { return nil }
            return json
        case "searchFacts":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let query = dict["query"] as? String else { return nil }
            let limit = dict["limit"] as? Int ?? 10
            let facts = (try? ScreenMemoryStore.shared.searchRelevantFacts(query: query, limit: limit)) ?? []
            let items: [[String: Any]] = facts.map { fact in
                [
                    "id": fact.id,
                    "subject": fact.subject,
                    "fact": fact.fact,
                    "category": fact.category,
                ]
            }
            guard let out = try? JSONSerialization.data(withJSONObject: items),
                  let json = String(data: out, encoding: .utf8) else { return nil }
            return json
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
            try? ScreenMemoryStore.shared.importBackupFacts(facts)
            return "{\"ok\":true}"
        default:
            return nil
        }
    }

    @MainActor
    private func wireHostBridge() {
        guard !hostBridgeWired else { return }
        hostBridgeWired = true
        let bridge = LocalIntelligenceHostBridge.shared
        bridge.isMemoryCaptureEnabled = { ScreenMemoryCaptureScheduler.shared.isEnabled }
        bridge.setMemoryCaptureEnabled = { ScreenMemoryCaptureScheduler.shared.isEnabled = $0 }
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
