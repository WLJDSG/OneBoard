import AppKit
import Foundation
import SwiftUI

// 文件扫描在后台队列读取开关，生命周期只在主线程变更。
enum IntelligenceServices {
    private static let lock = NSLock()
    private static var knowledgeActive = false
    private static var memoryActive = false
    private static var memoryGeneration: UInt64 = 0
    static var knowledge: Bool { lock.withLock { knowledgeActive } }
    static var memory: Bool { lock.withLock { memoryActive } }
    @MainActor static func setKnowledge(_ value: Bool) { lock.withLock { knowledgeActive = value } }
    static var memoryLease: UInt64? { lock.withLock { memoryActive ? memoryGeneration : nil } }
    @MainActor static func setMemory(_ value: Bool) {
        lock.withLock {
            if memoryActive != value { memoryGeneration &+= 1 }
            memoryActive = value
        }
    }

    @MainActor static func updateIndexing() {
        let indexer = ScreenMemoryFileIndexer.shared
        if ScreenMemoryFileIndexer.isEnabled {
            indexer.startHotspotWatcher()
            indexer.startPeriodicBackgroundScan()
        } else {
            indexer.stopHotspotWatcher()
            indexer.stopPeriodicBackgroundScan()
        }
    }

    @MainActor static func refreshIdle() {
        if knowledge || memory { IdleIntelligenceScheduler.shared.start() }
    }

    @MainActor static func didStop() {
        ScreenMemoryWindowManager.shared.close()
        IdleIntelligenceScheduler.shared.stop()
        if knowledge || memory {
            refreshIdle()
        } else {
            IntelligenceHostBindings.bridgeCancellables.removeAll()
            Task {
                guard !knowledge && !memory else { return }
                await LocalMLXLLMRunner.shared.unload()
                guard !knowledge && !memory else { return }
                await ScreenMemorySemanticEmbedder.shared.unload()
            }
        }
    }
}

@objc(OneBoardScreenMemoryPluginEntry)
public final class OneBoardScreenMemoryPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    @MainActor private var active = false
    public required override init() { super.init() }

    @MainActor public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor public func activate() {
        guard !active else { return }
        active = true
        IntelligenceServices.setMemory(true)
        IntelligenceHostBindings.connect()
        ScreenMemoryCaptureScheduler.shared.startIfPermitted()
        IntelligenceServices.refreshIdle()
    }

    @MainActor public func deactivate() {
        guard active else { return }
        IntelligenceServices.setMemory(false)
        active = false
        ScreenMemoryCaptureScheduler.shared.stop()
        IntelligenceServices.didStop()
    }

    @MainActor public func receiveEvent(topic: String, payloadJSON: String?) {
        guard active else { return }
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
        default: break
        }
    }

    @MainActor public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "settings.screenMemory":
            return makePluginSettingsHostingController(LocalIntelligenceSettingsView(memoryOnly: true), fullHeight: true)
        default: return nil
        }
    }

    @MainActor public func performAction(_ action: String, payloadJSON: String?) -> String? {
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
            return #"{"ok":true}"#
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
            return #"{"ok":true}"#
        case "searchMemory":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let query = dict["query"] as? String else { return nil }
            let limit = dict["limit"] as? Int ?? 12
            do {
                let results = try ScreenMemoryStore.shared.search(query: query, limit: max(1, min(100, limit)), sourceTypes: [0, 2])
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
                      let json = String(data: out, encoding: .utf8) else { return #"{"error":"ENCODE_FAILED"}"# }
                return json
            } catch {
                AppLogger.shared.error("[ScreenMemory] Memory search failed")
                return #"{"error":"STORAGE_ERROR"}"#
            }
        default: return nil
        }
    }
}
