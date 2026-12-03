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
                case .scheduleWidgetsRecording:
                    ScheduleWidgetRecordingPrototypeView(state: state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SettingsBackdrop())
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
    }
}
