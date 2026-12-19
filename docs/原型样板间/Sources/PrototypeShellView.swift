import SwiftUI

struct PrototypeShellView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    SettingsSegmentedPicker(
                        selection: $state.surface,
                        options: PrototypeSurface.allCases.map { SettingsPickerOption($0, $0.shortTitle) },
                        compact: true
                    )
                    Picker("样板间", selection: $state.surface) {
                        ForEach(PrototypeSurface.allCases) { Text($0.shortTitle).tag($0) }
                    }.frame(width: 200)
                }
                if state.surface == .networkAndCapture {
                    SettingsSegmentedPicker(
                        selection: $state.captureSubTab,
                        options: [
                            SettingsPickerOption("抓包总览", "抓包总览"),
                            SettingsPickerOption("独立本地 Mock", "本地 Mock"),
                            SettingsPickerOption("请求对比 Diff", "请求 Diff"),
                        ],
                        compact: true
                    )
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle().fill(state.surface == .remoteDesktop ? Color.orange : .green).frame(width: 6, height: 6)
                    Text(state.surface == .remoteDesktop ? "规划中" : "v\(state.appVersion) 已上线基线")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(SettingsPalette.canvas, in: Capsule())

                Toggle("高亮迭代中", isOn: $state.highlightIteratingOnly)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                SettingsSegmentedPicker(
                    selection: $state.darkMode,
                    options: [
                        SettingsPickerOption(false, "浅色"),
                        SettingsPickerOption(true, "深色"),
                    ],
                    compact: true
                )
                .onChange(of: state.darkMode) { _, dark in
                    NSApp.windows.first?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(SettingsPalette.surface)

            Divider().opacity(0.5)

            Group {
                switch state.surface {
                case .settings:
                    SettingsWindowPrototypeView(state: state)
                case .screenMemory:
                    LocalKnowledgeBasePrototypeView(state: state)
                case .textTools:
                    TextToolsWorkbenchPrototypeView(state: state)
                case .launcherAndMenu:
                    LauncherAndMenuBarPrototypeView(state: state)
                case .clipboardAndShelf:
                    ClipboardAndShelfPrototypeView(state: state)
                case .notchShelf:
                    NotchShelfPrototypeView(state: state)
                case .fileProcessing:
                    FileProcessingPrototypeView(state: state)
                case .scheduleWidgetsRecording:
                    ScheduleWidgetRecordingPrototypeView(state: state)
                case .networkAndCapture:
                    NetworkCaptureMockDiffPrototypeView(state: state)
                case .appUninstaller:
                    AppUninstallerPrototypeView(state: state)
                case .quickLook:
                    QuickLookShowcasePrototypeView(state: state)
                case .remoteDesktop:
                    RemoteDesktopPrototypeView(state: state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SettingsBackdrop())
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
    }
}
