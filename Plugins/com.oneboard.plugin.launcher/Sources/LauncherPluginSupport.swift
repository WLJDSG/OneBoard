import AppKit
import Foundation
import OSLog
import SwiftUI

typealias SettingsForm = PluginSettingsForm
typealias SettingsPalette = PluginPalette
typealias FeaturePalette = PluginPalette
typealias SettingsActionStyle = PluginActionStyle
typealias SettingsPickerOption = PluginPickerOption
typealias InterfaceMetrics = PluginMetrics
typealias ProcessRunner = PluginProcessRunner
typealias ProcessRunResult = PluginProcessResult

extension PluginProcessResult {
    var timedOut: Bool { exitCode == -1 }
    var stdoutString: String { String(data: stdoutData, encoding: .utf8) ?? "" }
    var stderrString: String { String(data: stderrData, encoding: .utf8) ?? "" }
}

extension Notification.Name {
    static let oneBoardWillActivateAuxiliaryWindow = Notification.Name("OneBoardWillActivateAuxiliaryWindow")
}

enum L10n {
    static func tr(_ key: String) -> String { PluginHostBridge.localize(key) }
    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: PluginHostBridge.localize(key), arguments: args)
    }
}

enum AppLogger {
    static let shared = Logger(subsystem: "com.oneboard.plugin.launcher", category: "shared")
    static let launcher = Logger(subsystem: "com.oneboard.plugin.launcher", category: "launcher")
}

enum Constants {
    enum UserDefaultsKeys {
        static let selectedSettingsTab = "selectedSettingsTab"
        static let mouseScrollingEnabled = "mouseScrollingEnabled"
    }
}

enum OneBoardPluginID {
    static let clipboard = "com.oneboard.plugin.clipboard"
    static let todo = "com.oneboard.plugin.todo"
    static let calendar = "com.oneboard.plugin.calendar"
    static let systemStatus = "com.oneboard.plugin.system-status"
    static let textTools = "com.oneboard.plugin.text-tools"
    static let screenshot = "com.oneboard.plugin.screenshot"
    static let screenRecording = "com.oneboard.plugin.screenshot"
    static let ocr = "com.oneboard.plugin.screenshot"
    static let translation = "com.oneboard.plugin.screenshot"
    static let fileProcessing = "com.oneboard.plugin.file-processing"
    static let fileStaging = "com.oneboard.plugin.file-staging"
    static let gateway = "com.oneboard.plugin.gateway"
    static let networkCapture = "com.oneboard.plugin.network-capture"
    static let mouseScrolling = "com.oneboard.plugin.mouse-scrolling"
    static let aiHub = "com.oneboard.plugin.ai-hub"
    static let aiModels = "com.oneboard.plugin.ai-hub"
    static let aiAccounts = "com.oneboard.plugin.ai-hub"
    static let localIntelligence = "com.oneboard.plugin.local-intelligence"
    static let screenMemory = "com.oneboard.plugin.screen-memory"
    static let launcher = "com.oneboard.plugin.launcher"
    static let updates = "updates"
    static let cloudSync = "cloudSync"
}

final class FeaturePluginRegistry: ObservableObject {
    static let shared = FeaturePluginRegistry()

    @MainActor
    func isEnabled(_ id: String) -> Bool {
        if id == OneBoardPluginID.launcher || id == OneBoardPluginID.updates || id == OneBoardPluginID.cloudSync {
            return true
        }
        return PluginHostBridge.isPluginEnabled(id)
    }
}

final class SystemCapabilityViewModel: ObservableObject {
    static let shared = SystemCapabilityViewModel()
    var hasAccessibilityPermission: Bool { PluginHostBridge.hasAccessibilityPermission() }
    @MainActor func refresh() {}
}

struct InstalledPluginCommand: Identifiable {
    let id: String
    let keyword: String?
    let title: String
    let icon: String?
}

struct InstalledPluginManifest {
    let name: String
    let icon: String?
}

struct InstalledPluginRecord: Identifiable {
    let id: String
    let manifest: InstalledPluginManifest
    let commands: [InstalledPluginCommand]
    let isEnabled: Bool
}

struct InstalledPluginStore {
    static let shared = InstalledPluginStore()
    var installedPlugins: [InstalledPluginRecord] { [] }

    @MainActor
    @discardableResult
    func performAction(forPluginID pluginID: String, action: String, payloadJSON: String? = nil) -> String? {
        PluginHostBridge.performPluginAction(pluginID: pluginID, action: action, payloadJSON: payloadJSON)
    }

    @MainActor
    func invokeCommandAsync(pluginID: String, commandID: String, input: String) async throws -> String? {
        nil
    }
}

struct PermissionManager {
    static let shared = PermissionManager()
    var hasAccessibilityPermission: Bool { PluginHostBridge.hasAccessibilityPermission() }
    @MainActor func promptAccessibilityPermission() { PluginHostBridge.promptAccessibilityPermission() }
}

struct SettingsWindowManager {
    static let shared = SettingsWindowManager()

    @MainActor
    func show(selectedTab: String? = nil) {
        PluginHostBridge.openSettings(tab: selectedTab ?? "plugins")
    }
}

struct QuickLaunchBinding {
    let kind: String
    let target: String
    let title: String
}

enum QuickLaunchBindings {
    static let hiddenAliasIDs: Set<String> = ["shelf"]

    static let tools: [(String, String, String)] = [
        ("appManager", L10n.tr("应用管理"), "square.grid.2x2"),
        ("screenshot", L10n.tr("截图"), "camera.viewfinder"),
        ("screenshotHistory", L10n.tr("截图历史"), "clock.arrow.circlepath"),
        ("screenRecording", L10n.tr("录屏"), "record.circle"),
        ("translate", L10n.tr("划词翻译"), "character.bubble.fill"),
        ("clipboard", L10n.tr("剪贴板"), "doc.on.clipboard.fill"),
        ("todo", L10n.tr("待办"), "checklist"),
        ("addTodo", L10n.tr("新建待办"), "plus.circle.fill"),
        ("calendar", L10n.tr("日历"), "calendar"),
        ("status", L10n.tr("Mac 状态"), "gauge.medium"),
        ("gateway", L10n.tr("网络与网关"), "network"),
        ("networkCapture", L10n.tr("网络抓包"), "waveform.path.ecg"),
        ("polish", L10n.tr("文本工具"), "wand.and.stars"),
        ("fileProcessing", L10n.tr("文件处理"), "doc.badge.gearshape"),
        ("screenMemory", L10n.tr("屏幕时光机"), "clock.arrow.trianglehead.counterclockwise.rotate.90"),
        ("knowledgeBase", L10n.tr("个人知识库"), "books.vertical.fill"),
        ("webArchive", L10n.tr("网页归档"), "doc.richtext.fill"),
    ]

    @MainActor
    static func isToolEnabled(_ id: String) -> Bool {
        switch id {
        case "appManager": return LaunchpadManagerLink.available
        case "screenshot", "screenshotHistory", "screenRecording", "translate":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.screenshot)
        case "clipboard":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.clipboard)
        case "todo", "addTodo":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.todo)
        case "calendar":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.calendar)
        case "status":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.systemStatus)
        case "gateway":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.gateway)
        case "networkCapture":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.networkCapture)
        case "polish":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.textTools)
        case "fileProcessing":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.fileProcessing)
        case "screenMemory": return PluginHostBridge.isPluginEnabled(OneBoardPluginID.screenMemory)
        case "knowledgeBase", "webArchive":
            return PluginHostBridge.isPluginEnabled(OneBoardPluginID.localIntelligence)
        default:
            return true
        }
    }

    @MainActor
    static func register() {
        PluginHostBridge.publishEvent(topic: "shortcuts.refresh")
    }

    @MainActor
    static func run(_ binding: QuickLaunchBinding) {
        switch binding.target {
        case "appManager": _ = PluginHostBridge.performPluginAction(pluginID: LaunchpadManagerLink.plugin, action: "openApplicationManager")
        case "launchpad": LauncherCoordinator.shared.toggleLaunchpad()
        case "settings": PluginHostBridge.openSettings(tab: "plugins")
        case "screenshot": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.screenshot, action: "startAreaCapture")
        case "screenshotHistory": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.screenshot, action: "openHistory")
        case "screenRecording": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.screenshot, action: "startScreenRecording")
        case "translate": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.screenshot, action: "translateSelectedText")
        case "clipboard": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.clipboard, action: "toggleTopClipboard")
        case "todo": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.todo, action: "toggle")
        case "addTodo": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.todo, action: "addTodo")
        case "calendar": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.calendar, action: "toggle")
        case "status": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.systemStatus, action: "toggle")
        case "gateway": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.gateway, action: "toggle")
        case "networkCapture": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.networkCapture, action: "show")
        case "polish": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.textTools, action: "show")
        case "fileProcessing": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.fileProcessing, action: "openFileProcessing")
        case "screenMemory": ScreenMemoryWindowManager.shared.show(initialTab: .qa)
        case "knowledgeBase": ScreenMemoryWindowManager.shared.show(initialTab: .knowledge)
        case "webArchive": _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.localIntelligence, action: "triggerArchive")
        default: break
        }
    }
}

struct ScreenMemoryFrameRecord: Codable, Identifiable, Sendable {
    let id: String
    let capturedAt: TimeInterval
    let appBundleID: String
    let appName: String
    let windowTitle: String
    let urlOrPath: String?
    let ocrText: String?
    let imageRelPath: String
    let sourceType: Int
    let isEncrypted: Int
}

struct ScreenMemorySearchHit: Codable, Sendable {
    let frame: ScreenMemoryFrameRecord
    let matchedSnippet: String?
    let sessionSummary: String?
    let snippet: String?
    let score: Double
}

struct ScreenMemoryFactCategory: Sendable {
    let displayName: String
    let symbolName: String
}

struct ScreenMemoryFactRecord: Codable, Identifiable, Sendable {
    let id: String
    let subject: String
    let fact: String
    let category: String
    let evidenceCount: Int
    let updatedAt: TimeInterval

    var categoryEnum: ScreenMemoryFactCategory {
        switch category {
        case "person": return ScreenMemoryFactCategory(displayName: "人物", symbolName: "person.fill")
        case "project": return ScreenMemoryFactCategory(displayName: "项目", symbolName: "folder.fill")
        case "preference": return ScreenMemoryFactCategory(displayName: "偏好", symbolName: "heart.fill")
        default: return ScreenMemoryFactCategory(displayName: "知识", symbolName: "book.fill")
        }
    }
}

enum ScreenMemoryQueryParser {
    struct Parsed {
        let keywords: [String]
    }
    static func parse(_ query: String) -> Parsed {
        let tokens = query
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map(String.init)
            .filter { !$0.isEmpty }
        return Parsed(keywords: tokens)
    }
}

enum ScreenMemoryStore {
    static var framesDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("OneBoard/screen-memory/frames", isDirectory: true)
    }
}

/// 插件之间只通过宿主定向传递请求和结果，旧版知识库不支持时跳过内联补充。
@MainActor
struct PaletteRecall {
    struct Reply: Decodable {
        let id: UUID
        let hits: [ScreenMemorySearchHit]
        let facts: [ScreenMemoryFactRecord]
    }

    private(set) var activeID: UUID?
    var send: (String, String) -> String? = { action, payload in
        PluginHostBridge.performPluginAction(
            pluginID: OneBoardPluginID.localIntelligence, action: action, payloadJSON: payload
        )
    }

    mutating func start(query: String) {
        cancel()
        let id = UUID()
        guard let data = try? JSONSerialization.data(withJSONObject: ["id": id.uuidString, "query": query]),
              let payload = String(data: data, encoding: .utf8),
              send("searchPaletteAsync", payload) == id.uuidString else { return }
        activeID = id
    }

    mutating func cancel() {
        guard let id = activeID else { return }
        activeID = nil
        _ = send("cancelPaletteSearch", id.uuidString)
    }

    mutating func accept(_ json: String) -> Reply? {
        guard let activeID,
              let reply = try? JSONDecoder().decode(Reply.self, from: Data(json.utf8)),
              reply.id == activeID else { return nil }
        self.activeID = nil
        return reply
    }
}

struct ScreenMemoryWindowManager {
    static let shared = ScreenMemoryWindowManager()

    enum Tab: String { case qa, knowledge, files }

    @MainActor
    func show(initialQuery: String = "", initialTab: Tab = .qa, autoAsk: Bool = false, focusFrameID: String? = nil) {
        var payload: [String: Any] = [
            "query": initialQuery,
            "initialTab": initialTab.rawValue,
            "tab": initialTab.rawValue, // Legacy knowledge plugins.
            "autoAsk": autoAsk
        ]
        if let focusFrameID { payload["focusFrameID"] = focusFrameID }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        if initialTab == .qa && PluginHostBridge.isPluginEnabled(OneBoardPluginID.screenMemory) {
            _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.screenMemory, action: "openWindow", payloadJSON: json)
        } else {
            _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.localIntelligence, action: "openWindow", payloadJSON: json)
        }
    }
}

struct WebArchiveHUDController {
    static let shared = WebArchiveHUDController()

    @MainActor
    func triggerArchive(explicitURL: String? = nil, explicitTitle: String? = nil) {
        var payload: [String: Any] = [:]
        if let explicitURL { payload["url"] = explicitURL }
        if let explicitTitle { payload["title"] = explicitTitle }
        let json = (try? JSONSerialization.data(withJSONObject: payload)).flatMap { String(data: $0, encoding: .utf8) }
        _ = PluginHostBridge.performPluginAction(pluginID: OneBoardPluginID.localIntelligence, action: "triggerArchive", payloadJSON: json)
    }
}

struct AcrylicVisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}
