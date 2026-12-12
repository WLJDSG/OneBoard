import Combine
import Foundation
import OneBoardCore
import SwiftUI

@MainActor
enum OneBoardModuleHooksBootstrap {
    private static var registered = false
    private static var bridgeCancellables = Set<AnyCancellable>()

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
        OneBoardModuleHooks.hasFullDiskAccessPermission = {
            PermissionManager.shared.hasFullDiskAccessPermission
        }
        OneBoardModuleHooks.openFullDiskAccessSettings = {
            PermissionManager.shared.openFullDiskAccessSettings()
        }
        OneBoardModuleHooks.readSelectedText = {
            await SelectedTextReader.readSelectedText()
        }

        MouseScrollService.isExternalRuntimeActive = {
            BasicInteractionRuntime.role != nil
        }
        MouseScrollService.onConfigureExternalHost = { config in
            BasicInteractionHost.shared.configureMouse(config)
        }
        MouseScrollService.onStopExternalHost = {
            BasicInteractionHost.shared.stop(.scroll)
        }

        registerLocalIntelligenceHostBridge()
    }

    private static func registerLocalIntelligenceHostBridge() {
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
            InstalledAppIndex.shared.apps.map {
                LocalIntelligenceAppEntry(
                    bundleID: $0.bundleID,
                    localizedName: $0.localizedName,
                    englishName: $0.englishName,
                    appURL: $0.appURL
                )
            }
        }
        bridge.refreshInstalledAppsIfStale = { InstalledAppIndex.shared.refreshIfStale() }
        bridge.appIcon = { url in InstalledAppIndex.shared.icon(for: url) }

        ScreenMemoryCaptureScheduler.shared.objectWillChange
            .sink { _ in bridge.notifyStateChanged() }
            .store(in: &bridgeCancellables)
        IdleIntelligenceScheduler.shared.objectWillChange
            .sink { _ in bridge.notifyStateChanged() }
            .store(in: &bridgeCancellables)
        InstalledAppIndex.shared.objectWillChange
            .sink { _ in bridge.notifyStateChanged() }
            .store(in: &bridgeCancellables)
    }
}
