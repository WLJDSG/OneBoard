import AppKit
import Foundation
import SwiftUI

@objc(OneBoardAIHubPluginEntry)
public final class OneBoardAIHubPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public required override init() {
        super.init()
    }

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor
    public func activate() {
        AIModelSwitcherViewModel.shared.reload()
        CodexAccountViewModel.shared.refreshState()
        GeminiAccountViewModel.shared.refreshState()
    }

    @MainActor
    public func deactivate() {
        AntigravityGeminiProxyServer.shared.stop()
        CodexTextBridge.cancel()
        Task.detached(priority: .userInitiated) {
            AIProxyCoordinator.shared.stop()
        }
    }

    @MainActor
    public func receiveEvent(topic: String, payloadJSON: String?) {
        switch topic {
        case "config.synced":
            AIModelSwitcherViewModel.shared.reload()
            CodexAccountViewModel.shared.refreshState()
            GeminiAccountViewModel.shared.refreshState()
        default:
            break
        }
    }

    @MainActor
    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "settings.aiModels":
            return makePluginSettingsHostingController(AIModelSettingsView(), fullHeight: true)
        case "settings.aiAccounts":
            return makePluginSettingsHostingController(AIAccountsHubView(), fullHeight: true)
        default:
            return nil
        }
    }

    @MainActor
    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "openModels":
            PluginHostBridge.openSettings(tab: "aiModels")
            return "{\"ok\":true}"
        case "openAccounts":
            PluginHostBridge.openSettings(tab: "aiAccounts")
            return "{\"ok\":true}"
        case "listModels":
            let selection = UserDefaults.standard.string(forKey: ConfiguredAITranslationService.selectionKey) ?? ""
            let items: [[String: String]] = AIProviderStore.shared.profiles.map { profile in
                [
                    "id": profile.id.uuidString,
                    "title": profile.title,
                    "subtitle": "\(profile.client.title) · \(profile.model)",
                ]
            }
            let payload: [String: Any] = [
                "selection": selection,
                "items": items,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            return json
        case "listPaletteItems":
            let items: [[String: String]] = AIProviderStore.shared.profiles.map { profile in
                [
                    "id": profile.id.uuidString,
                    "title": profile.title,
                    "subtitle": "\(profile.client.title) · \(profile.model)",
                ]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: items),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            return json
        case "switchPaletteItem", "switchAIProfile":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawID = obj["id"] as? String,
                  let uuid = UUID(uuidString: rawID) else { return nil }
            Task { @MainActor in
                _ = await AIModelSwitcherViewModel.shared.switchProfile(id: uuid)
            }
            return "{\"ok\":true}"
        case "switchCodexAccount":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawID = obj["id"] as? String,
                  let uuid = UUID(uuidString: rawID) else { return nil }
            Task { @MainActor in
                _ = await CodexAccountViewModel.shared.requestSwitch(id: uuid)
            }
            return "{\"ok\":true}"
        case "switchGeminiAccount":
            guard let payloadJSON,
                  let data = payloadJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawID = obj["id"] as? String,
                  let uuid = UUID(uuidString: rawID) else { return nil }
            if GeminiAccountViewModel.shared.requiresAntigravityLogin(id: uuid) {
                PluginHostBridge.openSettings(tab: "aiAccounts")
                return "{\"ok\":false,\"requiresLogin\":true}"
            }
            Task { @MainActor in
                _ = await GeminiAccountViewModel.shared.switchAccount(id: uuid)
            }
            return "{\"ok\":true}"
        case "syncAntigravity":
            Task { @MainActor in
                _ = await GeminiAccountViewModel.shared.syncExternalAntigravityAccount()
            }
            return "{\"ok\":true}"
        case "resumeProxyIfNeeded":
            AIModelSwitcherViewModel.shared.resumeProxyIfNeeded()
            return "{\"ok\":true}"
        case "listSubmenuData":
            let store = AIProviderStore.shared
            let codexStore = CodexAccountStore.shared
            let geminiVM = GeminiAccountViewModel.shared
            let clients: [[String: Any]] = AIClient.allCases.map { client in
                let activeID = store.activeID(for: client)?.uuidString ?? ""
                let profiles = store.profiles.filter { $0.client == client }.map { profile -> [String: Any] in
                    [
                        "id": profile.id.uuidString,
                        "title": profile.title,
                        "model": profile.model,
                        "isActive": profile.id.uuidString == activeID,
                    ]
                }
                return [
                    "client": client.rawValue,
                    "title": client.title,
                    "profiles": profiles,
                ]
            }
            let codexAccounts: [[String: Any]] = codexStore.profiles.map { profile in
                [
                    "id": profile.id.uuidString,
                    "title": profile.displayTitle,
                    "isActive": codexStore.activeAccountID == profile.id,
                    "isPending": codexStore.pendingAccountID == profile.id,
                ]
            }
            let geminiAccounts: [[String: Any]] = geminiVM.profiles.map { profile in
                [
                    "id": profile.id.uuidString,
                    "title": profile.primaryDisplayTitle,
                    "isActive": geminiVM.activeAccountID == profile.id,
                ]
            }
            let payload: [String: Any] = [
                "clients": clients,
                "codexAccounts": codexAccounts,
                "geminiAccounts": geminiAccounts,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            return json
        default:
            return nil
        }
    }

    @MainActor
    public func completeAIAsync(
        selection: String,
        prompt: String,
        attachmentsJSON: String?,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    ) {
        let resolvedSelection = selection.isEmpty
            ? (UserDefaults.standard.string(forKey: ConfiguredAITranslationService.selectionKey) ?? "")
            : selection
        var images: [AIImageAttachment] = []
        if let attachmentsJSON, let data = attachmentsJSON.data(using: .utf8) {
            if let decoded = try? JSONDecoder().decode([AIImageAttachment].self, from: data) {
                images = decoded
            } else if let rawItems = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                for item in rawItems {
                    if let name = item["name"] as? String,
                       let b64 = item["base64"] as? String,
                       let rawData = Data(base64Encoded: b64) {
                        let mime = item["mimeType"] as? String ?? "image/png"
                        images.append(AIImageAttachment(id: UUID(), name: name, data: rawData, mimeType: mime))
                    }
                }
            }
        }
        Task.detached(priority: .userInitiated) {
            do {
                let result = try await ConfiguredAISelectionService(selection: resolvedSelection)
                    .complete(prompt: prompt, images: images)
                completion(result, nil)
            } catch {
                completion(nil, error.localizedDescription)
            }
        }
    }
}
