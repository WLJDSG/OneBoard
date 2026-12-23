import AppKit
import Foundation
import SwiftUI

/// 文本与密码工具原生 `.bundle` 插件入口。
@MainActor
@objc(OneBoardTextToolsPluginEntry)
public final class OneBoardTextToolsPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public override init() {
        super.init()
    }

    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    public func activate() {
        PluginHostBridge.log(level: "info", "TextTools native plugin activated")
    }

    private var shortcutTask: Task<Void, Never>?

    public func deactivate() {
        automation.cancelAll()
        shortcutTask?.cancel()
        shortcutTask = nil
        TextToolsWindowManager.shared.close()
        PluginHostBridge.log(level: "info", "TextTools native plugin deactivated")
    }

    private let automation = PluginAutomationTasks()

    public func performAutomation(_ id: String, requestJSON: String, beginCommit: @escaping @Sendable () -> Bool,
                                  completion: @escaping @Sendable (String) -> Void) {
        automation.start(id, completion: completion) {
            try await Self.formatSuppliedJSON(requestJSON)
        }
    }

    public func cancelAutomation(_ id: String) { automation.cancel(id) }

    private struct FormatArguments: Codable, Sendable {
        let text: String
        let compact: Bool
    }

    private nonisolated static func formatSuppliedJSON(_ requestJSON: String) async throws -> String {
        let request = try PluginAutomationRequest<FormatArguments>.decode(requestJSON)
        guard request.actionID == "text.format_json" else { throw PluginAutomationError.denied }
        try Task.checkCancellation()
        return try TextToolsCoreRustBridge.Loader.automation.formatForAutomation(
            text: request.arguments.text, compact: request.arguments.compact)
    }

    private static func resolveTool(_ raw: String) -> TextTool {
        if let direct = TextTool(rawValue: raw) { return direct }
        switch raw {
        case "json": return .json
        case "xml": return .xml
        case "polish": return .polish
        case "summarize": return .summarize
        case "explainError": return .explainError
        case "jwt": return .jwt
        case "timestamp": return .timestamp
        case "crypto": return .crypto
        case "diff": return .diff
        case "regex": return .regex
        case "cron": return .cron
        case "uuidUlid": return .uuidUlid
        case "qrGen": return .qrGen
        case "qrScan": return .qrScan
        case "privacyClean": return .privacyClean
        case "ip", "localIP": return .ip
        default: return .json
        }
    }

    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        let payload: [String: Any] = {
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return obj
        }()

        switch action {
        case "show":
            TextToolsWindowManager.shared.show()
            return "{\"ok\":true}"
        case "localIP":
            TextToolsWindowManager.shared.show(tool: .ip)
            return "{\"ok\":true}"
        case "openTool":
            let rawTool = payload["tool"] as? String ?? ""
            let tool = Self.resolveTool(rawTool)
            let text = payload["text"] as? String ?? ""
            let autoRun = payload["autoRun"] as? Bool ?? false
            if let b64 = payload["imageBase64"] as? String,
               let imageData = Data(base64Encoded: b64) {
                TextToolsWindowManager.shared.show(tool: tool, text: text, autoRun: autoRun, imageSources: [.data(imageData)])
            } else {
                TextToolsWindowManager.shared.show(tool: tool, text: text, autoRun: autoRun)
            }
            return "{\"ok\":true}"
        case "toggleFromShortcut":
            let tool = Self.resolveTool(payload["tool"] as? String ?? "")
            shortcutTask?.cancel()
            shortcutTask = Task { @MainActor in
                guard !Task.isCancelled else { return }
                await TextToolsWindowManager.shared.toggleFromShortcut(tool: tool)
            }
            return "{\"ok\":true}"
        case "showFromShortcut", "showSelected":
            let tool = Self.resolveTool(payload["tool"] as? String ?? "")
            shortcutTask?.cancel()
            shortcutTask = Task { @MainActor in
                guard !Task.isCancelled else { return }
                await TextToolsWindowManager.shared.showFromShortcut(tool: tool)
            }
            return "{\"ok\":true}"
        case "allTools":
            let list = TextTool.allCases.filter { $0 != .ip }.map(\.rawValue)
            if let data = try? JSONSerialization.data(withJSONObject: list),
               let json = String(data: data, encoding: .utf8) {
                return json
            }
            return "[]"
        default:
            return nil
        }
    }
}
