import AppKit
import Foundation
import SwiftUI

private struct ScreenshotRetentionSettingsSection: View {
    @AppStorage(Constants.UserDefaultsKeys.screenshotHistoryRetentionDays) private var screenshotHistoryRetentionDays = Constants.defaultScreenshotHistoryRetentionDays
    @AppStorage(Constants.UserDefaultsKeys.screenshotHistoryMaxCount) private var screenshotHistoryMaxCount = Constants.defaultScreenshotHistoryMaxCount

    var body: some View {
        PluginSectionCard {
            SettingsDropdownPicker(
                title: L10n.tr("保留时长"),
                selection: $screenshotHistoryRetentionDays,
                options: [
                    PluginPickerOption(7, L10n.tr("7 天")),
                    PluginPickerOption(30, L10n.tr("30 天（默认）")),
                    PluginPickerOption(90, L10n.tr("90 天")),
                    PluginPickerOption(-1, L10n.tr("永久保留")),
                ]
            )
            SettingsDropdownPicker(
                title: L10n.tr("最多保留条数"),
                selection: $screenshotHistoryMaxCount,
                options: [
                    PluginPickerOption(50, L10n.tr("50 条")),
                    PluginPickerOption(100, L10n.tr("100 条（默认）")),
                    PluginPickerOption(200, L10n.tr("200 条")),
                    PluginPickerOption(500, L10n.tr("500 条")),
                ]
            )
        } header: {
            Text(L10n.tr("截图与录屏历史"))
        }
        .onChange(of: screenshotHistoryRetentionDays) { _, _ in
            ScreenshotHistoryStore.shared.applyRetentionPolicy()
        }
        .onChange(of: screenshotHistoryMaxCount) { _, _ in
            ScreenshotHistoryStore.shared.applyRetentionPolicy()
        }
    }
}

@objc(OneBoardScreenshotPluginEntry)
public final class OneBoardScreenshotPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public required override init() {
        super.init()
    }

    @MainActor
    private var captureTask: Task<Void, Never>?
    @MainActor
    private var translationTask: Task<Void, Never>?

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor
    public func activate() {
        PluginAuxiliaryWindowFocus.startTracking()
        // 只在专用截图进程空闲时做一次布局，不让主程序、设置页或翻译窗口承担开销。
        guard CommandLine.arguments.suffix(2).elementsEqual(["--interaction-runtime", "screenshot"]) else { return }
        RunLoop.main.perform(inModes: [.default]) {
            MainActor.assumeIsolated { ScreenshotToolbarHostingView.prepareFirstLayout() }
        }
    }

    @MainActor
    public func deactivate() {
        captureTask?.cancel()
        translationTask?.cancel()
        ScreenRecordingEngine.shared.deactivate()
        ScreenRecordingOverlayController.shared.cleanupWindows()
        RecordingPreviewWindowManager.shared.close()
        ScreenshotHistoryTimelineWindowManager.shared.close()
        TranslationPanelWindowManager.shared.closePanel(restoreFocus: false)
        StepGuideRecorder.shared.stopRecording()
        ScreenshotViewModel.shared.closeActiveScreenshotSession(restoreFocus: false)
    }

    @MainActor
    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "settings.history.screenshot":
            return NSHostingController(rootView: ScreenshotRetentionSettingsSection())
        case "settings.translation":
            return makePluginSettingsHostingController(TranslationSettingsView(), fullHeight: true)
        default:
            return nil
        }
    }

    @MainActor
    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        let payloadData = payloadJSON?.data(using: .utf8)
        let dict = (payloadData.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]

        switch action {
        case "startAreaCapture", "startWindowCapture", "startFullScreenCapture", "startLongScreenshot", "startOCR":
            captureTask?.cancel()
            captureTask = Task { @MainActor in
                guard !Task.isCancelled else { return }
                await ScreenshotViewModel.shared.startCapture()
            }
            return "{\"ok\":true}"
        case "startScreenRecording":
            ScreenRecordingOverlayController.shared.toggleOrStart()
            return "{\"ok\":true}"
        case "stopRecording":
            Task { @MainActor in
                await ScreenRecordingOverlayController.shared.stopAndCleanup()
            }
            return "{\"ok\":true}"
        case "isStepGuideRecording":
            return String(StepGuideRecorder.shared.isRecording)
        case "stepGuideCount":
            return StepGuideRecorder.shared.isRecording ? String(StepGuideRecorder.shared.steps.count) : nil
        case "stepGuideShelfChanged":
            StepGuideRecorder.shared.updateShelf(windowNumber: dict["window"] as? Int)
            return "{\"ok\":true}"
        case "startStepGuide":
            StepGuideRecorder.shared.startRecording()
            return StepGuideRecorder.shared.isRecording ? "{\"ok\":true}" : "{\"ok\":false}"
        case "stopStepGuideAndOpenEditor":
            StepGuideRecorder.shared.stopRecordingAndOpenEditor()
            return "{\"ok\":true}"
        case "translateSelectedText":
            translationTask?.cancel()
            translationTask = Task { @MainActor in
                guard !Task.isCancelled else { return }
                await ScreenshotViewModel.shared.translateSelectedText()
            }
            return "{\"ok\":true}"
        case "openTranslationPanel":
            let text = dict["text"] as? String ?? ""
            TranslationPanelWindowManager.shared.show(sourceText: text)
            return "{\"ok\":true}"
        case "toggleTranslationPanel":
            let text = dict["text"] as? String ?? ""
            TranslationPanelWindowManager.shared.toggle(sourceText: text)
            return "{\"ok\":true}"
        case "openHistory":
            ScreenshotHistoryTimelineWindowManager.shared.toggle()
            return "{\"ok\":true}"
        case "openImageFile":
            if let path = dict["path"] as? String, !path.isEmpty {
                let translate = dict["translate"] as? Bool ?? false
                ScreenshotViewModel.shared.openImageFileFromFinder(URL(fileURLWithPath: path), translate: translate)
            }
            return "{\"ok\":true}"
        case "applyRetentionPolicy":
            ScreenshotHistoryStore.shared.applyRetentionPolicy()
            return "{\"ok\":true}"
        case "closeActiveSession":
            ScreenshotViewModel.shared.closeActiveScreenshotSession()
            return "{\"ok\":true}"
        default:
            return nil
        }
    }
}
