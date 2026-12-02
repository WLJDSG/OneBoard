import AppKit
import XCTest
@testable import OneBoardKit

@MainActor
final class Batch9FeatureTests: XCTestCase {
    func testInstantWindowHitAtTriggerLocation() {
        let candidates = [
            RecordingWindowCandidate(windowID: 11, frame: CGRect(x: 120, y: 120, width: 640, height: 480)),
            RecordingWindowCandidate(windowID: 22, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)),
        ]
        let hit = ScreenRecordingOverlayController.hitWindowCandidate(at: CGPoint(x: 300, y: 300), in: candidates)
        XCTAssertEqual(hit?.windowID, 11)
        XCTAssertNil(ScreenRecordingOverlayController.hitWindowCandidate(at: CGPoint(x: 2000, y: 2000), in: candidates))
    }

    func testQuickLaunchUnbindsLegacyBNDefaultsAndPreservesCustomBindings() throws {
        let suiteName = "Batch9FeatureTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Failed to allocate isolated UserDefaults")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initial: [String: QuickLaunchBinding] = [
            "B": QuickLaunchBinding(kind: "tool", target: "addTodo", title: "快速待办"),
            "N": QuickLaunchBinding(kind: "tool", target: "todo", title: "待办列表"),
            "V": QuickLaunchBinding(kind: "tool", target: "clipboard", title: "剪贴板"),
        ]
        defaults.set(try JSONEncoder().encode(initial), forKey: "quickLaunch.bindings")

        QuickLaunchBindings.migrateUnbindBNDefaults(defaults: defaults)
        let migrated = QuickLaunchBindings.load(defaults: defaults)
        XCTAssertNil(migrated["B"])
        XCTAssertNil(migrated["N"])
        XCTAssertEqual(migrated["V"]?.target, "clipboard")

        // Custom user bindings on B/N should not be cleared if user rebinds them later.
        var rebound = migrated
        rebound["B"] = QuickLaunchBinding(kind: "app", target: "/Applications/Safari.app", title: "Safari")
        defaults.set(try JSONEncoder().encode(rebound), forKey: "quickLaunch.bindings")
        QuickLaunchBindings.migrateUnbindBNDefaults(defaults: defaults)
        XCTAssertEqual(QuickLaunchBindings.load(defaults: defaults)["B"]?.kind, "app")
    }

    func testQuickLaunchRemovesShelfShortcutAndPreservesCustomDBindings() throws {
        let suiteName = "QuickLaunchShelfRemovalTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Failed to allocate isolated UserDefaults")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initial: [String: QuickLaunchBinding] = [
            "D": QuickLaunchBinding(kind: "tool", target: "shelf", title: "暂存区"),
            "V": QuickLaunchBinding(kind: "tool", target: "clipboard", title: "剪贴板"),
        ]
        defaults.set(try JSONEncoder().encode(initial), forKey: "quickLaunch.bindings")

        QuickLaunchBindings.migrateRemoveShelfShortcut(defaults: defaults)
        let migrated = QuickLaunchBindings.load(defaults: defaults)
        XCTAssertNil(migrated["D"])
        XCTAssertEqual(migrated["V"]?.target, "clipboard")

        // Custom user bindings on D should not be cleared if user rebinds D later.
        var rebound = migrated
        rebound["D"] = QuickLaunchBinding(kind: "app", target: "/Applications/Safari.app", title: "Safari")
        defaults.set(try JSONEncoder().encode(rebound), forKey: "quickLaunch.bindings")
        QuickLaunchBindings.migrateRemoveShelfShortcut(defaults: defaults)
        XCTAssertEqual(QuickLaunchBindings.load(defaults: defaults)["D"]?.kind, "app")

        XCTAssertFalse(QuickLaunchBindings.tools.contains(where: { $0.0 == "shelf" }))
        XCTAssertFalse(QuickLaunchBindings.captureAndHistoryIDs.contains("shelf"))
    }

    func testQuickLaunchAppDisplayInfoOmitsFolderSubtitleAndUsesBundleDescription() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("Batch9Apps-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let plainApp = tempRoot.appendingPathComponent("TestApp.app", isDirectory: true)
        try FileManager.default.createDirectory(at: plainApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plainPlist: [String: Any] = [
            "CFBundleName": "My Cool App",
            "CFBundleGetInfoString": "My Cool App",
        ]
        try PropertyListSerialization.data(fromPropertyList: plainPlist, format: .xml, options: 0)
            .write(to: plainApp.appendingPathComponent("Contents/Info.plist"))

        let plainInfo = QuickLaunchBindings.appDisplayInfo(for: plainApp)
        XCTAssertFalse(plainInfo.title.hasSuffix(".app"))
        XCTAssertEqual(plainInfo.subtitle, "")

        let describedApp = tempRoot.appendingPathComponent("Described.app", isDirectory: true)
        try FileManager.default.createDirectory(at: describedApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let descPlist: [String: Any] = [
            "CFBundleDisplayName": "Described Studio",
            "NSHumanReadableDescription": "Fast screen recording workspace",
        ]
        try PropertyListSerialization.data(fromPropertyList: descPlist, format: .xml, options: 0)
            .write(to: describedApp.appendingPathComponent("Contents/Info.plist"))

        let descInfo = QuickLaunchBindings.appDisplayInfo(for: describedApp)
        XCTAssertEqual(descInfo.subtitle, "Fast screen recording workspace")
    }

    func testCodexTextBridgeResolvesChatGPTCodexCLIAndModernVersions() {
        let resolved = CodexTextBridge.resolveExecutable(
            from: CodexTextBridge.executableCandidates,
            isExecutable: { $0 == "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex" }
        )
        XCTAssertEqual(resolved?.path, "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")

        XCTAssertTrue(CodexTextBridge.isSupportedUserAgent("oneboard_text/0.171.0-alpha.13.2 (Mac OS 27.2.1; arm64) dumb (oneboard_text; 1)"))
        XCTAssertTrue(CodexTextBridge.isSupportedUserAgent("oneboard_text/0.153.4 (mock)"))
        XCTAssertTrue(CodexTextBridge.isSupportedUserAgent("codex/0.153.4 macos"))
        XCTAssertFalse(CodexTextBridge.isSupportedUserAgent(nil))
        XCTAssertFalse(CodexTextBridge.isSupportedUserAgent("unknown-agent/1.0"))
    }

    func testScreenshotHistoryRetainsRecordingCopyWhenOriginalDeleted() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("Batch9History-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let desktopMP4 = tempRoot.appendingPathComponent("desktop-recording.mp4")
        try Data("fake-mp4-bytes".utf8).write(to: desktopMP4)

        let thumb = NSImage(size: NSSize(width: 40, height: 30))
        thumb.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 40, height: 30).fill()
        thumb.unlockFocus()

        let store = ScreenshotHistoryStore(
            rootDirectory: tempRoot.appendingPathComponent("store", isDirectory: true),
            observeDistributedChanges: false
        )
        let record = try XCTUnwrap(
            store.appendRecording(
                videoURL: desktopMP4,
                thumbnailImage: thumb,
                durationSeconds: 3.5,
                pixelWidth: 800,
                pixelHeight: 600
            )
        )

        // Delete original exported Desktop copy; internal recording.mp4 should remain playable.
        try FileManager.default.removeItem(at: desktopMP4)
        let resolvedURL = try XCTUnwrap(store.videoURL(for: record))
        XCTAssertTrue(FileManager.default.fileExists(atPath: resolvedURL.path))
        XCTAssertEqual(resolvedURL.lastPathComponent, "recording.mp4")
        XCTAssertEqual(try Data(contentsOf: resolvedURL), Data("fake-mp4-bytes".utf8))
    }

    func testCodexPersonalVsOrganizationAndSupplierAdaptation() {
        let personal = CodexAccountProfile(title: "Personal Account", planType: "plus", workspaceName: "Personal")
        let org = CodexAccountProfile(title: "Work Account", planType: "enterprise", workspaceName: "Acme Corp")
        XCTAssertTrue(personal.isPersonalWorkspace)
        XCTAssertFalse(org.isPersonalWorkspace)

        let adaptedClaude = AIModelSwitcherViewModel.adaptedEndpointAndFormat(
            from: "https://api.deepseek.com/v1",
            presetID: "deepseek",
            fallbackFormat: nil,
            targetClient: .claude
        )
        XCTAssertEqual(adaptedClaude.baseURL, "https://api.deepseek.com/anthropic")
        XCTAssertEqual(adaptedClaude.format, .anthropic)

        let adaptedCodex = AIModelSwitcherViewModel.adaptedEndpointAndFormat(
            from: "https://api.deepseek.com/anthropic",
            presetID: "deepseek",
            fallbackFormat: nil,
            targetClient: .codex
        )
        XCTAssertEqual(adaptedCodex.baseURL, "https://api.deepseek.com/v1")
        XCTAssertEqual(adaptedCodex.format, .openAIChat)
    }

    func testVendorAndAgentClientNamingAndBrands() {
        XCTAssertEqual(SettingsTab.aiModels.title, "Agent 客户端")
        XCTAssertEqual(SettingsTab.aiAccounts.title, "供应商")
        XCTAssertEqual(AIAccountPlatform.codex.title, "OpenAI")
        XCTAssertEqual(AIAccountPlatform.claude.title, "Anthropic")
        XCTAssertEqual(AIAccountPlatform.gemini.title, "Google")
        XCTAssertEqual(AIAccountPlatform.deepseek.title, "DeepSeek")

        XCTAssertEqual(AIVendorBrand.from(presetID: "openai"), .codex)
        XCTAssertEqual(AIVendorBrand.from(presetID: "anthropic"), .claude)
        XCTAssertEqual(AIVendorBrand.from(presetID: "gemini"), .gemini)
        XCTAssertEqual(AIVendorBrand.from(presetID: "antigravity"), .antigravity)
        XCTAssertEqual(AIVendorBrand.from(presetID: "deepseek"), .deepseek)
    }

    func testDeepSeekSupplierGroupClassification() {
        let deepSeek = AIModelSwitcherViewModel.ReusableAPISupplierGroup(
            id: "deepseek",
            title: "DeepSeek",
            host: "api.deepseek.com",
            presetID: "deepseek",
            profilesByClient: [:],
            representative: makeDeepSeekProfile(),
            deepSeekAccount: nil
        )
        XCTAssertTrue(deepSeek.isDeepSeek)

        let other = AIModelSwitcherViewModel.ReusableAPISupplierGroup(
            id: "openrouter",
            title: "OpenRouter",
            host: "openrouter.ai",
            presetID: "openrouter",
            profilesByClient: [:],
            representative: AIProviderProfile(
                client: .codex,
                kind: .custom,
                title: "OpenRouter",
                baseURL: "https://openrouter.ai/api/v1",
                model: "openai/gpt-4o-mini",
                presetID: "openrouter"
            ),
            deepSeekAccount: nil
        )
        XCTAssertFalse(other.isDeepSeek)
    }

    func testBuiltInAISelectionEncodingAndDirectSupplierResolution() throws {
        let profileID = UUID()
        let deepSeekID = UUID()

        let providerSelection = BuiltInAISelectionTarget.providerModel(profileID: profileID, model: "deepseek-reasoner")
        XCTAssertEqual(BuiltInAISelectionTarget(rawValue: providerSelection.rawValue), providerSelection)

        let deepSeekSelection = BuiltInAISelectionTarget.deepSeekModel(accountID: deepSeekID, model: "deepseek-chat")
        XCTAssertEqual(BuiltInAISelectionTarget(rawValue: deepSeekSelection.rawValue), deepSeekSelection)

        let legacyUUID = UUID()
        XCTAssertEqual(BuiltInAISelectionTarget(rawValue: legacyUUID.uuidString), .legacyProfile(profileID: legacyUUID))
        XCTAssertNil(BuiltInAISelectionTarget(rawValue: ""))

        let dsProfile = DeepSeekAccountProfile(id: deepSeekID, title: "My DeepSeek", maskedKey: "sk-****")
        let resolvedDS = try ConfiguredAITranslationService.resolveCustomTarget(
            selection: deepSeekSelection.rawValue,
            profiles: [],
            loadProfileKey: { _ in XCTFail("Should not query profile vault"); return "" },
            deepSeekAccounts: [dsProfile],
            loadDeepSeekKey: { id in
                XCTAssertEqual(id, deepSeekID)
                return "sk-live-ds"
            }
        )
        XCTAssertEqual(resolvedDS.profile.model, "deepseek-chat")
        XCTAssertEqual(resolvedDS.apiKey, "sk-live-ds")

        let customProfile = AIProviderProfile(
            id: profileID,
            client: .codex,
            kind: .custom,
            title: "OpenRouter",
            baseURL: "https://openrouter.ai/api/v1",
            model: "openai/gpt-4o-mini"
        )
        let resolvedCustom = try ConfiguredAITranslationService.resolveCustomTarget(
            selection: providerSelection.rawValue,
            profiles: [customProfile],
            loadProfileKey: { _ in "sk-live-or" },
            deepSeekAccounts: [],
            loadDeepSeekKey: { _ in "" }
        )
        XCTAssertEqual(resolvedCustom.profile.model, "deepseek-reasoner")
        XCTAssertEqual(resolvedCustom.apiKey, "sk-live-or")

        XCTAssertTrue(
            ConfiguredAISelectionService.isAvailable(
                deepSeekSelection.rawValue,
                profiles: [],
                codexAccounts: [],
                deepSeekAccounts: [dsProfile],
                hasDeepSeekKey: { $0 == deepSeekID },
                hasCodexCLI: { false }
            )
        )
    }

    // MARK: - 模型切换浮窗：常用模型兜底与目录错误透传

    private func makeDeepSeekProfile() -> AIProviderProfile {
        AIProviderProfile(
            client: .codex,
            kind: .custom,
            title: "DeepSeek",
            baseURL: "https://api.deepseek.com/v1",
            model: "deepseek-flash",
            presetID: "deepseek"
        )
    }

    func testQuickModelFallbackPreservesCurrentAndDeepSeekPresets() {
        XCTAssertEqual(
            AIUsageViewModel.fallbackModels(for: makeDeepSeekProfile()),
            ["deepseek-flash", "deepseek-v4-pro"]
        )

        let other = AIProviderProfile(
            client: .claude,
            kind: .custom,
            title: "OpenRouter",
            baseURL: "https://openrouter.ai/api/v1",
            model: "openai/gpt-4o-mini"
        )
        XCTAssertEqual(AIUsageViewModel.fallbackModels(for: other), ["openai/gpt-4o-mini"])

        let blank = AIProviderProfile(
            client: .codex,
            kind: .custom,
            title: "Blank",
            baseURL: "https://example.com/v1",
            model: "   "
        )
        XCTAssertTrue(AIUsageViewModel.fallbackModels(for: blank).isEmpty)
    }

    func testQuickModelMergeDeduplicatesCatalogWithoutLosingFallback() {
        let merged = AIUsageViewModel.mergeQuickModels(
            ["deepseek-chat", "deepseek-reasoner", "deepseek-chat", "  ", "custom-model"],
            for: makeDeepSeekProfile()
        )
        // 旧别名 chat/reasoner 归一化为 deepseek-flash 后与兜底去重。
        XCTAssertEqual(merged, ["deepseek-flash", "deepseek-v4-pro", "custom-model"])
        XCTAssertEqual(Set(merged).count, merged.count)
    }

    func testQuickModelFailureSurfacesReadableErrorAndKeepsFallback() {
        struct CatalogFailure: LocalizedError {
            var errorDescription: String? { "模型目录 HTTP 504：网关超时" }
        }
        let failure: Result<[String], Error> = .failure(CatalogFailure())
        let resolved = AIUsageViewModel.applyQuickModels(
            failure,
            current: ["custom-model"],
            for: makeDeepSeekProfile()
        )
        XCTAssertEqual(resolved.error, "模型目录 HTTP 504：网关超时 · 已显示常用模型")
        XCTAssertEqual(resolved.models, ["deepseek-flash", "deepseek-v4-pro", "custom-model"])
    }

    func testQuickModelResultPublishesErrorAndClearsItOnSuccess() {
        struct CatalogFailure: LocalizedError {
            var errorDescription: String? { "模型目录 HTTP 504：网关超时" }
        }
        let viewModel = AIUsageViewModel()
        let profile = makeDeepSeekProfile()

        let failure: Result<[String], Error> = .failure(CatalogFailure())
        viewModel.applyQuickModelResult(failure, for: profile)
        XCTAssertEqual(viewModel.quickModelErrors[profile.id], "模型目录 HTTP 504：网关超时 · 已显示常用模型")
        XCTAssertEqual(viewModel.quickModels[profile.id], ["deepseek-flash", "deepseek-v4-pro"])

        let success: Result<[String], Error> = .success(["deepseek-reasoner", "deepseek-flash", "new-model"])
        viewModel.applyQuickModelResult(success, for: profile)
        XCTAssertNil(viewModel.quickModelErrors[profile.id])
        XCTAssertEqual(
            viewModel.quickModels[profile.id],
            ["deepseek-flash", "deepseek-v4-pro", "new-model"]
        )
    }
}
