import AppKit
import OneBoardCore
import OneBoardDesignSystem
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

/// 原生异步目录浏览器：在后台线程枚举子目录，彻底替代会因 SMB/NAS 挂载卷卡死主线程的 `NSOpenPanel`。
public struct DirectoryBrowserSheet: View {
    @Environment(\.dismiss) private var dismiss

    public let title: String
    public let initialDirectory: URL
    public let initiallySelectedPaths: Set<String>
    public let showLocalQuickLocations: Bool
    public let onSelect: ([URL]) -> Void

    @State private var currentDirectory: URL
    @State private var subdirectories: [URL] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var selectedPaths: Set<String>

    public init(
        title: String,
        initialDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        initiallySelectedPaths: Set<String> = [],
        showLocalQuickLocations: Bool = true,
        onSelect: @escaping ([URL]) -> Void
    ) {
        self.title = title
        self.initialDirectory = initialDirectory
        self.initiallySelectedPaths = initiallySelectedPaths
        self.showLocalQuickLocations = showLocalQuickLocations
        self.onSelect = onSelect
        _currentDirectory = State(initialValue: initialDirectory)
        _selectedPaths = State(initialValue: [])
    }

    private var quickLocations: [(String, URL)] {
        let volumes = URL(fileURLWithPath: "/Volumes", isDirectory: true)
        guard showLocalQuickLocations else {
            return [(L10n.tr("挂载卷"), volumes)]
        }
        let fm = FileManager.default
        var items: [(String, URL)] = [
            (L10n.tr("主目录"), fm.homeDirectoryForCurrentUser),
        ]
        if let desktop = fm.urls(for: .desktopDirectory, in: .userDomainMask).first {
            items.append((L10n.tr("桌面"), desktop))
        }
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            items.append((L10n.tr("文稿"), docs))
        }
        if let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            items.append((L10n.tr("下载"), downloads))
        }
        items.append((L10n.tr("挂载卷"), volumes))
        return items
    }

    private static let ignoredSystemVolumeNames: Set<String> = [
        "Recovery",
        "com.apple.TimeMachine.localsnapshots",
        "Macintosh HD",
        "Preboot",
        "VM",
        "Update",
        "Data"
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(L10n.tr("系统访达选择…")) {
                    openSystemFinderPicker()
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)
                Button(L10n.tr("取消")) {
                    dismiss()
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)
                Button(selectedPaths.isEmpty ? L10n.tr("添加当前目录") : L10n.format("添加已选（%@）", String(selectedPaths.count))) {
                    let chosen: [URL] = selectedPaths.isEmpty
                        ? [currentDirectory]
                        : selectedPaths.sorted().map { URL(fileURLWithPath: $0, isDirectory: true) }
                    onSelect(chosen)
                    dismiss()
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .controlSize(.small)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(quickLocations, id: \.1.path) { label, url in
                        let active = currentDirectory.standardizedFileURL.path == url.standardizedFileURL.path
                        Button(label) {
                            navigate(to: url)
                        }
                        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(active ? SettingsPalette.accent.opacity(0.15) : Color.secondary.opacity(0.1))
                        )
                        .foregroundStyle(active ? SettingsPalette.accent : .primary)
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    let parent = currentDirectory.deletingLastPathComponent()
                    if parent.path != currentDirectory.path {
                        navigate(to: parent)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)
                .disabled(currentDirectory.path == "/")

                Text(currentDirectory.path)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if isLoading {
                    ProgressView().controlSize(.small)
                }
            }

            if !showLocalQuickLocations && currentDirectory.standardizedFileURL.path == "/Volumes" {
                Text(L10n.tr("未显示的 NAS 共享可点「系统访达选择…」，或先在访达双击打开挂载"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if let loadError {
                Text(loadError)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .padding(.vertical, 8)
            }

            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(subdirectories, id: \.path) { dir in
                        let path = dir.standardizedFileURL.path
                        let isAlreadyAdded = initiallySelectedPaths.contains(path)
                        let isChecked = selectedPaths.contains(path)
                        HStack(spacing: 8) {
                            Button {
                                guard !isAlreadyAdded else { return }
                                if isChecked {
                                    selectedPaths.remove(path)
                                } else {
                                    selectedPaths.insert(path)
                                }
                            } label: {
                                Image(systemName: (isAlreadyAdded || isChecked) ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 14))
                                    .foregroundStyle(isAlreadyAdded ? Color.secondary.opacity(0.45) : (isChecked ? SettingsPalette.accent : .secondary))
                            }
                            .buttonStyle(.plain)
                            .disabled(isAlreadyAdded)

                            Button {
                                navigate(to: dir)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(isAlreadyAdded ? Color.secondary.opacity(0.6) : SettingsPalette.accent)
                                    Text(dir.lastPathComponent)
                                        .font(.system(size: 13))
                                        .foregroundStyle(isAlreadyAdded ? .secondary : .primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if isAlreadyAdded {
                                        Text(L10n.tr("已添加"))
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.secondary.opacity(0.1), in: Capsule())
                                    } else {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(isChecked ? SettingsPalette.accent.opacity(0.08) : (isAlreadyAdded ? Color.secondary.opacity(0.04) : Color.clear))
                        )
                    }
                }
            }
            .frame(minHeight: 260, maxHeight: 340)
        }
        .padding(16)
        .frame(width: 500)
        .onAppear {
            loadDirectory(currentDirectory)
        }
    }

    private func openSystemFinderPicker() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = currentDirectory
        panel.prompt = L10n.tr("选择")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        onSelect(panel.urls)
        dismiss()
    }

    private func navigate(to url: URL) {
        currentDirectory = url
        loadDirectory(url)
    }

    private func loadDirectory(_ url: URL) {
        isLoading = true
        loadError = nil
        let targetPath = url.path
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            var dirs: [URL] = []
            var errMsg: String?
            do {
                let children = try fm.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )
                let isVolumesRoot = url.standardizedFileURL.path == "/Volumes"
                dirs = children.filter { child in
                    guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                        return false
                    }
                    if isVolumesRoot && Self.ignoredSystemVolumeNames.contains(child.lastPathComponent) {
                        return false
                    }
                    return true
                }.sorted {
                    $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
                }
            } catch {
                errMsg = error.localizedDescription
            }
            let finalDirs = dirs
            let finalErr = errMsg
            Task { @MainActor in
                guard self.currentDirectory.path == targetPath else { return }
                self.subdirectories = finalDirs
                self.loadError = finalErr
                self.isLoading = false
            }
        }
    }
}
