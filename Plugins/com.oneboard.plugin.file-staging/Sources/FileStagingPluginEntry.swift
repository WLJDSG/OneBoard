import AppKit
import Foundation
import SwiftUI

private struct FileStagingSettingsSection: View {
    @AppStorage(Constants.UserDefaultsKeys.notchShelfEnabled) private var notchShelfEnabled = true
    @AppStorage(Constants.UserDefaultsKeys.dragToStageEnabled) private var dragToStageEnabled = true
    @AppStorage(Constants.UserDefaultsKeys.fileStagingAutoCleanup) private var autoCleanup = false

    var body: some View {
        PluginSettingsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    PluginBadgeIcon(symbol: "tray.and.arrow.down.fill", color: .orange, size: 28)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(L10n.tr("文件暂存与扫码互传"))
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(L10n.tr("屏幕顶部灵动岛中转与局域网互传"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Button {
                        LanDropWindowManager.shared.show()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "qrcode")
                                .font(.system(size: 10.5))
                            Text(L10n.tr("扫码互传"))
                        }
                    }
                    .buttonStyle(PluginActionStyle())
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().opacity(0.5)

                VStack(spacing: 0) {
                    compactToggleRow(L10n.tr("启用顶部灵动岛文件暂存区"), isOn: $notchShelfEnabled)
                    Divider().opacity(0.4).padding(.horizontal, 16)
                    compactToggleRow(L10n.tr("拖曳文件到屏幕顶部边缘自动展开暂存区"), isOn: $dragToStageEnabled)
                    Divider().opacity(0.4).padding(.horizontal, 16)
                    compactToggleRow(L10n.tr("拖出文件后自动从暂存列表移除"), isOn: $autoCleanup)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func compactToggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12.5))
                .lineLimit(1)
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

@objc(OneBoardFileStagingPluginEntry)
public final class OneBoardFileStagingPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public required override init() {
        super.init()
    }

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor
    public func activate() {
        DragDetector.shared.start()
        FileStagingViewModel.shared.startNotchMonitoring()
        if let value = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.screenshot",
                                                          action: "stepGuideCount"), let count = Int(value) {
            DynamicIslandStateStore.shared.updateGuideCount(count)
        }
    }

    @MainActor
    public func deactivate() {
        DragDetector.shared.stop()
        FileStagingViewModel.shared.hideFloatingShelf()
        DynamicIslandStateStore.shared.updateGuideCount(nil)
        FileStagingViewModel.shared.stopNotchMonitoring()
    }

    @MainActor
    public func receiveEvent(topic: String, payloadJSON: String?) {
        guard topic == "screenRecording.stateChanged",
              let data = payloadJSON?.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let isRecording = dict["isRecording"] as? Bool ?? false
        let elapsed = dict["elapsed"] as? String ?? "00:00"
        DynamicIslandStateStore.shared.updateRecordingState(isRecording: isRecording, elapsed: elapsed)
    }

    @MainActor
    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        switch slot {
        case "settings.files.staging":
            return NSHostingController(rootView: FileStagingSettingsSection())
        default:
            return nil
        }
    }

    @MainActor
    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        let payloadData = payloadJSON?.data(using: .utf8)
        let dict = (payloadData.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]

        switch action {
        case "updateStepGuideStatus":
            DynamicIslandStateStore.shared.updateGuideCount(dict["count"] as? Int)
            return "{\"ok\":true}"
        case "toggleShelf":
            FileStagingViewModel.shared.toggleFloatingShelf()
            return "{\"ok\":true}"
        case "openShelf":
            FileStagingViewModel.shared.showFloatingShelf()
            return "{\"ok\":true}"
        case "openFileProcessing":
            FileStagingViewModel.shared.openProcessing()
            return "{\"ok\":true}"
        case "openLanDrop":
            if let paths = dict["files"] as? [String], !paths.isEmpty {
                LanDropWindowManager.shared.show(files: paths.map { URL(fileURLWithPath: $0) })
            } else if let text = dict["text"] as? String {
                LanDropWindowManager.shared.show(text: text)
            } else {
                LanDropWindowManager.shared.show()
            }
            return "{\"ok\":true}"
        case "stageFiles":
            let paths = dict["paths"] as? [String] ?? []
            for path in paths {
                FileStagingViewModel.shared.addFile(url: URL(fileURLWithPath: path))
            }
            return "{\"ok\":true}"
        default:
            return nil
        }
    }
}
