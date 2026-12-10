import Foundation
import OneBoardCore
import SwiftUI

@MainActor
enum OneBoardModuleHooksBootstrap {
    private static var registered = false

    static func registerAll() {
        guard !registered else { return }
        registered = true

        OneBoardModuleHooks.configuredAIModelSelectionKey = ConfiguredAITranslationService.selectionKey
        OneBoardModuleHooks.modelPickerView = { selection in
            AnyView(AIConfiguredModelPicker(selection: selection))
        }
        OneBoardModuleHooks.isAISelectionAvailable = { selection in
            ConfiguredAISelectionService.isAvailable(
                selection,
                profiles: AIModelSwitcherViewModel.shared.configuredToolProfiles
            )
        }
        OneBoardModuleHooks.isBuiltInAISelectionTarget = { selection in
            BuiltInAISelectionTarget(rawValue: selection) != nil
        }
        OneBoardModuleHooks.completeWithTranslationService = { providerID, prompt, images in
            let attachments = images.map {
                AIImageAttachment(id: $0.id, name: $0.name, data: $0.data, mimeType: $0.mimeType)
            }
            return try await ConfiguredAITranslationService(providerID: providerID).complete(
                prompt: prompt,
                images: attachments
            )
        }
        OneBoardModuleHooks.completeWithSelectionService = { selection, prompt, images, bypassProxy in
            let attachments = images.map {
                AIImageAttachment(id: $0.id, name: $0.name, data: $0.data, mimeType: $0.mimeType)
            }
            if bypassProxy {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.connectionProxyDictionary = [:]
                let network = URLSession(configuration: configuration)
                defer { network.invalidateAndCancel() }
                let service = ConfiguredAISelectionService(selection: selection, session: network)
                return try await service.complete(prompt: prompt, images: attachments)
            }
            let service = ConfiguredAISelectionService(selection: selection)
            return try await service.complete(prompt: prompt, images: attachments)
        }
        OneBoardModuleHooks.completeWithCloudSelection = { selection, prompt in
            if !selection.isEmpty, BuiltInAISelectionTarget(rawValue: selection) != nil {
                return try await ConfiguredAISelectionService(selection: selection).complete(prompt: prompt, images: [])
            }
            let uuid = UUID(uuidString: selection)
            return try await ConfiguredAITranslationService(providerID: uuid).complete(prompt: prompt)
        }
        OneBoardModuleHooks.onSemanticEmbeddingModelChanged = {
            await ScreenMemorySemanticEmbedder.shared.reloadForActiveModelChange()
        }
        OneBoardModuleHooks.migrateLegacySemanticEmbeddingModel = {
            ScreenMemorySemanticEmbedder.migrateLegacyModelIfNeeded()
        }
        OneBoardModuleHooks.hasAccessibilityPermission = {
            PermissionManager.shared.hasAccessibilityPermission
        }
        OneBoardModuleHooks.promptAccessibilityPermission = {
            PermissionManager.shared.promptAccessibilityPermission()
        }
        OneBoardModuleHooks.readSelectedText = {
            await SelectedTextReader.readSelectedText()
        }
    }
}
