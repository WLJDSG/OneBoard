import AppKit
import Foundation
import OSLog
import SwiftUI

enum L10n {
    static var language: String {
        UserDefaults.standard.string(forKey: "app_language") ?? "zh-Hans"
    }

    static func tr(_ key: String) -> String {
        PluginHostBridge.localize(key)
    }

    static func format(_ key: String, _ args: String...) -> String {
        var result = tr(key)
        for arg in args {
            if let range = result.range(of: "%@") {
                result.replaceSubrange(range, with: arg)
            }
        }
        return result
    }
}

enum AppLogger {
    static let shared = Logger(subsystem: "com.oneboard.mac", category: "TextTools")
    static let textTools = shared
}

typealias FeaturePalette = PluginPalette
typealias SettingsPalette = PluginPalette
typealias InterfaceMetrics = PluginMetrics
typealias SettingsPickerOption = PluginPickerOption
typealias SettingsSegmentedPicker = PluginSegmentedPicker
typealias SettingsActionStyle = PluginActionStyle
typealias SettingsForm = PluginSettingsForm
typealias SettingsBackdrop = PluginBackdrop
typealias AIImagePayload = AIImageAttachment

@MainActor
enum OneBoardModuleHooks {
    static let configuredAIModelSelectionKey = "configured_ai_model_selection"

    static var modelPickerView: (Binding<String>) -> AnyView = { _ in
        AnyView(
            HStack(spacing: 6) {
                Image(systemName: "cpu")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(L10n.tr("通过宿主 AI 通道处理（可在 AI 中心配置默认模型）"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .featureCardStyle()
        )
    }

    static var isAISelectionAvailable: (String) -> Bool = { _ in true }
    static var isBuiltInAISelectionTarget: (String) -> Bool = { _ in true }

    static func hasAccessibilityPermission() -> Bool {
        PluginHostBridge.hasAccessibilityPermission()
    }

    static func promptAccessibilityPermission() {
        PluginHostBridge.promptAccessibilityPermission()
    }

    static func readSelectedText() async -> String {
        await PluginHostBridge.readSelectedText() ?? ""
    }

    static func completeWithTranslationService(
        _ providerID: UUID?,
        _ prompt: String,
        _ images: [AIImagePayload]
    ) async throws -> String {
        let selection = providerID?.uuidString ?? ""
        return try await completeWithSelectionService(selection, prompt, images, false)
    }

    static func completeWithSelectionService(
        _ selection: String,
        _ prompt: String,
        _ images: [AIImageAttachment],
        _ bypassProxy: Bool
    ) async throws -> String {
        if images.isEmpty {
            return try await PluginHostBridge.completeAI(selection: selection, prompt: prompt, bypassProxy: bypassProxy)
        }
        let encoded = images.map { item -> [String: String] in
            [
                "name": item.name,
                "mimeType": item.mimeType,
                "base64": item.data.base64EncodedString(),
            ]
        }
        let jsonData = try JSONSerialization.data(withJSONObject: encoded)
        let jsonString = String(data: jsonData, encoding: .utf8)
        return try await PluginHostBridge.completeAIWithAttachments(
            selection: selection,
            prompt: prompt,
            attachmentsJSON: jsonString,
            bypassProxy: bypassProxy
        )
    }
}
