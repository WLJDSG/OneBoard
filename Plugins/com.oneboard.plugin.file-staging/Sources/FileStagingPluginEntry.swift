import AppKit
import Foundation
import SwiftUI

private struct FileStagingSettingsSection: View {
    @AppStorage(Constants.UserDefaultsKeys.notchShelfEnabled) private var notchShelfEnabled = true
    @AppStorage(Constants.UserDefaultsKeys.dragToStageEnabled) private var dragToStageEnabled = true
    @AppStorage(Constants.UserDefaultsKeys.fileStagingAutoCleanup) private var autoCleanup = false

    @AppStorage("lanDrop.enabled") private var enabled = true
    @AppStorage("lanDrop.ask") private var ask = false
    @AppStorage("lanDrop.location") private var location = "downloads"

    var body: some View {
        VStack(spacing: 16) {
            PluginSettingsCard {
                VStack(spacing: 0) {
                    HStack {
                        Label(L10n.tr("设备互传"), systemImage: "qrcode").font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        if enabled {
                            Button(L10n.tr("扫码互传")) { LanDropWindowManager.shared.show() }
                                .buttonStyle(PluginActionStyle())
                        }
                    }.padding(.horizontal, 16).frame(height: 44)
                    Divider()
                    compactToggleRow(L10n.tr("启用局域网扫码互传"), isOn: $enabled)
                    if enabled {
                        Divider()
                        HStack {
                            Text(L10n.tr("接收位置")).font(.system(size: 12.5))
                            Spacer()
                            PluginDropdownPicker(selection: $location, options: [
                                PluginPickerOption("downloads", L10n.tr("下载")),
                                PluginPickerOption("desktop", L10n.tr("桌面")),
                                PluginPickerOption("staging", L10n.tr("文件暂存"))
                            ])
                        }.padding(.horizontal, 16).padding(.vertical, 9)
                        Divider()
                        compactToggleRow(L10n.tr("接收前询问"), isOn: $ask)
                    }
                }
            }
        }.onChange(of: enabled) { _, value in
            if !value { LanDropWindowManager.shared.close() }
        }.onChange(of: location) { _, _ in
            LanDropServer.shared.updateDestination()
        }
    }

    private var shelf: some View {
        PluginSettingsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Label(L10n.tr("文件暂存"), systemImage: "tray.and.arrow.down")
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().opacity(0.5)

                VStack(spacing: 0) {
                    compactToggleRow(L10n.tr("启用顶部灵动岛文件暂存区"), isOn: $notchShelfEnabled)
                    if notchShelfEnabled {
                        Divider().opacity(0.4).padding(.horizontal, 16)
                        compactToggleRow(L10n.tr("拖曳文件到屏幕顶部边缘自动展开暂存区"), isOn: $dragToStageEnabled)
                        Divider().opacity(0.4).padding(.horizontal, 16)
                        compactToggleRow(L10n.tr("拖出文件后自动从暂存列表移除"), isOn: $autoCleanup)
                    }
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
    @MainActor private let automation = PluginAutomationTasks()

    public required override init() {
        super.init()
    }

    @MainActor
    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    @MainActor
    public func activate() {
        DynamicIslandStateStore.shared.activate()
        DragDetector.shared.start()
        FileStagingViewModel.shared.startNotchMonitoring()
        if let value = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.screenshot",
                                                          action: "stepGuideCount"), let count = Int(value) {
            DynamicIslandStateStore.shared.updateGuideCount(count)
        }
    }

    @MainActor
    public func deactivate() {
        automation.cancelAll()
        DragDetector.shared.stop()
        LanDropWindowManager.shared.close()
        DynamicIslandStateStore.shared.deactivate()
        FileStagingViewModel.shared.hideFloatingShelf()
        FileStagingViewModel.shared.stopNotchMonitoring()
    }

    @MainActor
    public func performAutomation(_ id: String, requestJSON: String, beginCommit: @escaping @Sendable () -> Bool,
                                  completion: @escaping @Sendable (String) -> Void) {
        automation.start(id, completion: completion) {
            try await FileStagingAutomationService.shared.perform(requestJSON, beginCommit: beginCommit)
        }
    }

    @MainActor
    public func cancelAutomation(_ id: String) {
        automation.cancel(id)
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
        case "toggleLanDrop":
            guard LanDropServer.enabled else { return nil }
            LanDropWindowManager.shared.toggleFromShortcut()
            return "{\"ok\":true}"
        case "openLanDrop":
            guard LanDropServer.enabled else { return nil }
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
            var results: [[String: Any]] = []
            var anyAdded = false
            var allOK = true
            let fm = FileManager.default
            for path in paths {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                let isRegular = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                guard fm.fileExists(atPath: url.path),
                      url.pathExtension.lowercased() != "app",
                      isRegular else {
                    results.append(["path": url.lastPathComponent, "status": "failed"])
                    allOK = false
                    continue
                }
                let beforeCount = FileStagingViewModel.shared.stagedFiles.count
                let alreadyExists = FileStagingViewModel.shared.stagedFiles.contains {
                    $0.resolvedPath == url.path
                } || FileStagingViewModel.shared.pendingFilePaths.contains(url.path)
                if alreadyExists {
                    results.append(["path": url.lastPathComponent, "status": "duplicate"])
                    continue
                }
                FileStagingViewModel.shared.addFile(url: url)
                let afterExists = FileStagingViewModel.shared.stagedFiles.count > beforeCount ||
                    FileStagingViewModel.shared.stagedFiles.contains { $0.resolvedPath == url.path } ||
                    FileStagingViewModel.shared.pendingFilePaths.contains(url.path)
                if afterExists {
                    results.append(["path": url.lastPathComponent, "status": "added"])
                    anyAdded = true
                } else {
                    results.append(["path": url.lastPathComponent, "status": "failed"])
                    allOK = false
                }
            }
            let payload: [String: Any] = ["ok": paths.isEmpty ? true : (anyAdded || allOK), "results": results]
            if let data = try? JSONSerialization.data(withJSONObject: payload),
               let json = String(data: data, encoding: .utf8) {
                return json
            }
            return #"{"ok":false,"results":[]}"#
        default:
            return nil
        }
    }
}
