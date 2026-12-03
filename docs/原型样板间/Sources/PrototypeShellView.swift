import SwiftUI

struct PrototypeShellView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                SettingsSegmentedPicker(
                    selection: $state.surface,
                    options: PrototypeSurface.allCases.map { SettingsPickerOption($0, $0.shortTitle) },
                    compact: true
                )
                if state.surface == .networkAndCapture {
                    SettingsSegmentedPicker(
                        selection: $state.captureSubTab,
                        options: [
                            SettingsPickerOption("抓包总览", "抓包总览"),
                            SettingsPickerOption("独立本地 Mock", "本地 Mock（v1.1）"),
                            SettingsPickerOption("请求对比 Diff", "请求 Diff（v1.1）"),
                        ],
                        compact: true
                    )
                    if state.captureSubTab == "抓包总览" {
                        SettingsSegmentedPicker(
                            selection: $state.captureLayout,
                            options: [
                                SettingsPickerOption("simple", "简化版"),
                                SettingsPickerOption("classic", "现状"),
                            ],
                            compact: true
                        )
                    }
                }
                if state.surface == .textTools {
                    SettingsSegmentedPicker(
                        selection: $state.toolsLayout,
                        options: [
                            SettingsPickerOption("A", "方案 A · 图标轨道"),
                            SettingsPickerOption("B", "方案 B · 手风琴"),
                            SettingsPickerOption("C", "方案 C · 标题下拉"),
                        ],
                        compact: true
                    )
                }
                Spacer()
                Toggle("高亮本次新增", isOn: $state.highlightNewFeatures)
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
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(SettingsPalette.surface)

            Divider().opacity(0.5)

            Group {
                switch state.surface {
                case .settings:
                    SettingsWindowPrototypeView(state: state)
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
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SettingsBackdrop())
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
    }
}
