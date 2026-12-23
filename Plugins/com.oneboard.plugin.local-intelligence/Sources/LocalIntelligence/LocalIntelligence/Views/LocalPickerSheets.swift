import AppKit
import SwiftUI

/// 原生 SwiftUI 应用黑名单选择器：通过 `LocalIntelligenceHostBridge` 复用已安装应用索引，避免 `NSOpenPanel` 触发 Powerbox XPC 卡死。
public struct BlacklistAppPickerSheet: View {
    @ObservedObject private var hostBridge = LocalIntelligenceHostBridge.shared
    @Environment(\.dismiss) private var dismiss

    @Binding public var selectedBundleIDs: [String]
    @State private var searchText = ""

    public init(selectedBundleIDs: Binding<[String]>) {
        self._selectedBundleIDs = selectedBundleIDs
    }

    private var filteredApps: [LocalIntelligenceAppEntry] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = hostBridge.installedApps()
        guard !trimmed.isEmpty else { return list }
        return list.filter {
            $0.localizedName.localizedCaseInsensitiveContains(trimmed)
                || $0.englishName.localizedCaseInsensitiveContains(trimmed)
                || $0.bundleID.localizedCaseInsensitiveContains(trimmed)
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.tr("选择不记录的应用"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(L10n.tr("完成")) {
                    dismiss()
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(L10n.tr("搜索应用名称或 Bundle ID…"), text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(filteredApps, id: \.bundleID) { entry in
                        let isSelected = selectedBundleIDs.contains(entry.bundleID)
                        Button {
                            toggle(bundleID: entry.bundleID)
                        } label: {
                            HStack(spacing: 10) {
                                Image(nsImage: hostBridge.appIcon(entry.appURL))
                                    .resizable()
                                    .frame(width: 24, height: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.localizedName)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                    Text(entry.bundleID)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 15))
                                    .foregroundStyle(isSelected ? SettingsPalette.accent : Color.secondary.opacity(0.5))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(isSelected ? SettingsPalette.accent.opacity(0.08) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(minHeight: 300, maxHeight: 380)
        }
        .padding(16)
        .frame(width: 460)
        .onAppear {
            hostBridge.refreshInstalledAppsIfStale()
        }
    }

    private func toggle(bundleID: String) {
        if let idx = selectedBundleIDs.firstIndex(of: bundleID) {
            selectedBundleIDs.remove(at: idx)
        } else {
            selectedBundleIDs.append(bundleID)
            selectedBundleIDs.sort()
        }
        UserDefaults.standard.set(selectedBundleIDs, forKey: hostBridge.blacklistDefaultsKey)
    }
}

/// 两个索引入口共用一个异步系统面板，防止重复打开。
@MainActor
enum NativeDirectoryPanel {
    private static var activeOpenPanel: NSOpenPanel?

    static func present(
        title: String,
        allowsMultipleSelection: Bool,
        initialDirectory: URL? = nil,
        completion: @escaping @MainActor ([URL]) -> Void
    ) {
        if let existing = activeOpenPanel {
            PluginAuxiliaryWindowFocus.postWillActivate()
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = allowsMultipleSelection
        panel.prompt = L10n.tr("选择")
        if let initialDirectory {
            panel.directoryURL = initialDirectory
        }
        let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow
        activeOpenPanel = panel
        PluginAuxiliaryWindowFocus.postWillActivate()
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            let selected = response == .OK ? panel.urls : []
            Task { @MainActor in
                activeOpenPanel = nil
                hostWindow?.makeKeyAndOrderFront(nil)
                guard !selected.isEmpty else {
                    if hostWindow?.identifier?.rawValue != "SettingsWindow" {
                        PluginAuxiliaryWindowFocus.postDidClose(restoreFocus: hostWindow == nil)
                    }
                    return
                }
                completion(selected)
            }
        }
    }
}
