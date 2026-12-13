import Foundation
import OneBoardCore
import SwiftUI

@MainActor
enum OneBoardModuleHooksBootstrap {
    private static var registered = false

    static func registerAll() {
        guard !registered else { return }
        registered = true

        OneBoardModuleHooks.configuredAIModelSelectionKey = "translation_ai_provider_id"
        OneBoardModuleHooks.modelPickerView = { _ in
            AnyView(EmptyView())
        }
        OneBoardModuleHooks.isAISelectionAvailable = { selection in
            !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && FeaturePluginRegistry.shared.isActive(OneBoardPluginID.aiHub)
        }
        OneBoardModuleHooks.isBuiltInAISelectionTarget = { selection in
            selection.hasPrefix("codex:")
                || selection.hasPrefix("gemini:")
                || selection.hasPrefix("claudeOfficial:")
                || selection.hasPrefix("workbuddy:")
                || selection.hasPrefix("providerModel:")
                || selection.hasPrefix("deepSeekModel:")
        }
        OneBoardModuleHooks.completeWithTranslationService = { providerID, prompt, images in
            try await completeViaAIHubPlugin(
                selection: providerID?.uuidString ?? "",
                prompt: prompt,
                images: images,
                bypassProxy: false
            )
        }
        OneBoardModuleHooks.completeWithSelectionService = { selection, prompt, images, bypassProxy in
            try await completeViaAIHubPlugin(
                selection: selection,
                prompt: prompt,
                images: images,
                bypassProxy: bypassProxy
            )
        }
        OneBoardModuleHooks.completeWithCloudSelection = { selection, prompt in
            try await completeViaAIHubPlugin(
                selection: selection,
                prompt: prompt,
                images: [],
                bypassProxy: false
            )
        }
        OneBoardModuleHooks.readSelectedText = {
            await SelectedTextReader.readSelectedText()
        }
        OneBoardModuleHooks.promptAccessibilityPermission = {
            PermissionManager.shared.promptAccessibilityPermission()
        }
        OneBoardModuleHooks.hasFullDiskAccessPermission = {
            PermissionManager.shared.hasFullDiskAccessPermission
        }
        OneBoardModuleHooks.openFullDiskAccessSettings = {
            PermissionManager.shared.openFullDiskAccessSettings()
        }
    }

    private static func completeViaAIHubPlugin(
        selection: String,
        prompt: String,
        images: [AIImagePayload],
        bypassProxy: Bool
    ) async throws -> String {
        let attachmentsJSON: String?
        if images.isEmpty {
            attachmentsJSON = nil
        } else {
            let items: [[String: String]] = images.map {
                [
                    "name": $0.name,
                    "base64": $0.data.base64EncodedString(),
                    "mimeType": $0.mimeType,
                ]
            }
            if let data = try? JSONSerialization.data(withJSONObject: items) {
                attachmentsJSON = String(data: data, encoding: .utf8)
            } else {
                attachmentsJSON = nil
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                let handled = InstalledPluginStore.shared.completeAIAsync(
                    forPluginID: OneBoardPluginID.aiHub,
                    selection: selection,
                    prompt: prompt,
                    attachmentsJSON: attachmentsJSON,
                    bypassProxy: bypassProxy
                ) { text, errorMessage in
                    if let text {
                        continuation.resume(returning: text)
                    } else {
                        continuation.resume(throwing: NSError(
                            domain: "OneBoardAIHub",
                            code: -1,
                            userInfo: [NSLocalizedDescriptionKey: errorMessage ?? L10n.tr("AI 调用失败")]
                        ))
                    }
                }
                if !handled {
                    continuation.resume(throwing: NSError(
                        domain: "OneBoardAIHub",
                        code: -2,
                        userInfo: [NSLocalizedDescriptionKey: L10n.tr("请先在插件市场安装并启用「AI 模型与账号中心」插件")]
                    ))
                }
            }
        }
    }
}
