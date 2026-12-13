import SwiftUI

/// 启动器与鼠标滚动设置页：按插件启停状态独立显隐启动器区块与鼠标滚动区块。
struct LauncherSettingsView: View {
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared
    @AppStorage(LauncherDefaultsKeys.commandPaletteEnabled) private var commandPaletteEnabled = true
    @AppStorage(LauncherDefaultsKeys.launchpadEnabled) private var launchpadEnabled = true
    @AppStorage(LauncherDefaultsKeys.columns) private var columns = LaunchpadLayoutState.defaultColumns
    @AppStorage(LauncherDefaultsKeys.rows) private var rows = LaunchpadLayoutState.defaultRows
    @AppStorage(LauncherDefaultsKeys.pinchEnabled) private var pinchEnabled = false
    @AppStorage(LauncherDefaultsKeys.replaceSpotlight) private var replaceSpotlight = false
    @AppStorage(LauncherDefaultsKeys.fileSearchEnabled) private var fileSearchEnabled = true
    @AppStorage(LauncherDefaultsKeys.fileSearchScopeMode) private var fileSearchScopeModeRaw = FileSearchScopeMode.home.rawValue
    @AppStorage(LauncherDefaultsKeys.browserTabSearchEnabled) private var browserTabSearchEnabled = true

    @StateObject private var launchpadVM = LaunchpadViewModel.shared
    @StateObject private var pinchMonitor = TrackpadPinchMonitor.shared
    @StateObject private var spotlightMonitor = SpotlightOverrideMonitor.shared
    @StateObject private var capabilities = SystemCapabilityViewModel.shared
    @State private var showCustomGrid = false
    @State private var pendingSpotlightAfterAuth = false
    @State private var pendingPinchAfterAuth = false
    @State private var customFileSearchPaths: [String] = LauncherDefaultsKeys.customFileSearchPaths()

    private let gridPresets: [(title: String, columns: Int, rows: Int)] = [
        (L10n.tr("宽松"), 6, 4),
        (L10n.tr("标准"), 7, 5),
        (L10n.tr("紧凑"), 8, 6),
    ]

    var body: some View {
        PluginSettingsForm(inset: 0, scrollable: false) {
            if pluginRegistry.isEnabled(OneBoardPluginID.launcher) {
            Section {
                Toggle(L10n.tr("启用快捷搜索"), isOn: $commandPaletteEnabled)
                    .onChange(of: commandPaletteEnabled) { _, _ in
                        LauncherCoordinator.shared.applyPreferences()
                        QuickLaunchBindings.register()
                    }

                if commandPaletteEnabled {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(L10n.tr("替代系统聚焦搜索（⌘Space）"), isOn: Binding(
                            get: { replaceSpotlight },
                            set: { next in
                                if next {
                                    if PermissionManager.shared.hasAccessibilityPermission {
                                        pendingSpotlightAfterAuth = false
                                        replaceSpotlight = true
                                        LauncherCoordinator.shared.applyPreferences()
                                        QuickLaunchBindings.register()
                                        capabilities.refresh()
                                    } else {
                                        pendingSpotlightAfterAuth = true
                                        replaceSpotlight = false
                                        PermissionManager.shared.promptAccessibilityPermission()
                                    }
                                } else {
                                    pendingSpotlightAfterAuth = false
                                    replaceSpotlight = false
                                    LauncherCoordinator.shared.applyPreferences()
                                    QuickLaunchBindings.register()
                                    capabilities.refresh()
                                }
                            }
                        ))

                        if replaceSpotlight && spotlightMonitor.needsAccessibilityPermission {
                            HStack(spacing: 8) {
                                Text(L10n.tr("需要「辅助功能」权限才能拦截 ⌘Space"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.orange)
                                Spacer()
                                Button(L10n.tr("前往授权")) {
                                    PermissionManager.shared.promptAccessibilityPermission()
                                }
                                .buttonStyle(SettingsActionStyle())
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L10n.tr("搜索本机文件"))
                                Text(L10n.tr("直接输入关键词或使用 f / file 前缀搜索文件与文件夹"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $fileSearchEnabled)
                                .labelsHidden()
                        }

                        if fileSearchEnabled {
                            Divider()
                            SettingsDropdownPicker(
                                title: L10n.tr("搜索范围"),
                                selection: $fileSearchScopeModeRaw,
                                options: FileSearchScopeMode.allCases.map { SettingsPickerOption($0.rawValue, $0.title) },
                                width: 172
                            )

                            if fileSearchScopeModeRaw == FileSearchScopeMode.custom.rawValue {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(customFileSearchPaths, id: \.self) { path in
                                        HStack(spacing: 8) {
                                            Text(displayPath(path))
                                                .font(.system(size: 12, design: .monospaced))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Spacer()
                                            Button(L10n.tr("移除")) {
                                                customFileSearchPaths.removeAll { $0 == path }
                                                LauncherDefaultsKeys.saveCustomFileSearchPaths(customFileSearchPaths)
                                            }
                                            .buttonStyle(SettingsActionStyle())
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(SettingsPalette.canvas)
                                        )
                                    }

                                    Button(L10n.tr("添加目录…")) {
                                        addCustomFileSearchDirectories()
                                    }
                                    .buttonStyle(SettingsActionStyle())
                                }
                                .padding(.top, 2)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L10n.tr("搜索浏览器标签页"))
                                Text(L10n.tr("支持 Chrome、Safari、Arc、Edge，输入 tab / t 前缀可只搜标签页"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $browserTabSearchEnabled)
                                .labelsHidden()
                        }
                    }
                }
            } header: {
                Text(L10n.tr("快捷搜索"))
            }

            Section {
                Toggle(L10n.tr("启用全屏启动台"), isOn: $launchpadEnabled)
                    .onChange(of: launchpadEnabled) { _, _ in
                        LauncherCoordinator.shared.applyPreferences()
                    }

                if launchpadEnabled {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.tr("触控板四指 / 五指捏合打开"))
                            Text(L10n.tr("开启后自动接管系统原生捏合手势，关闭后自动恢复"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { pinchEnabled },
                            set: { newValue in
                                if newValue {
                                    if PermissionManager.shared.hasAccessibilityPermission {
                                        pendingPinchAfterAuth = false
                                        pinchEnabled = true
                                        LauncherCoordinator.shared.applyPreferences()
                                    } else {
                                        pendingPinchAfterAuth = true
                                        pinchEnabled = false
                                        PermissionManager.shared.promptAccessibilityPermission()
                                    }
                                } else {
                                    pendingPinchAfterAuth = false
                                    pinchEnabled = false
                                    LauncherCoordinator.shared.applyPreferences()
                                    pinchMonitor.restoreNativeLaunchpadGesture()
                                }
                            }
                        ))
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(L10n.tr("网格密度"))
                                .font(.system(size: 13))
                            Spacer()
                            Button(showCustomGrid ? L10n.tr("收起自定义") : L10n.tr("自定义行列")) {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    showCustomGrid.toggle()
                                }
                            }
                            .buttonStyle(SettingsActionStyle())
                        }

                        HStack(spacing: 12) {
                            ForEach(gridPresets, id: \.title) { preset in
                                GridDensityPresetCard(
                                    title: preset.title,
                                    columns: preset.columns,
                                    rows: preset.rows,
                                    isSelected: columns == preset.columns && rows == preset.rows
                                ) {
                                    columns = preset.columns
                                    rows = preset.rows
                                    launchpadVM.updateGrid(columns: preset.columns, rows: preset.rows)
                                }
                            }
                        }

                        if showCustomGrid {
                            HStack(spacing: 16) {
                                Picker(L10n.tr("列数"), selection: $columns) {
                                    ForEach(LaunchpadLayoutState.columnsRange, id: \.self) { count in
                                        Text(L10n.format("%@ 列", String(count))).tag(count)
                                    }
                                }
                                .frame(width: 130)
                                .onChange(of: columns) { _, newValue in
                                    launchpadVM.updateGrid(columns: newValue, rows: rows)
                                }

                                Picker(L10n.tr("行数"), selection: $rows) {
                                    ForEach(LaunchpadLayoutState.rowsRange, id: \.self) { count in
                                        Text(L10n.format("%@ 行", String(count))).tag(count)
                                    }
                                }
                                .frame(width: 130)
                                .onChange(of: rows) { _, newValue in
                                    launchpadVM.updateGrid(columns: columns, rows: newValue)
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                }
            } header: {
                Text(L10n.tr("全屏启动台"))
            }

            if !launchpadVM.hiddenAppEntries.isEmpty {
                Section {
                    ForEach(launchpadVM.hiddenAppEntries) { app in
                        HStack(spacing: 10) {
                            Image(nsImage: InstalledAppIndex.shared.icon(for: app.appURL))
                                .resizable()
                                .frame(width: 22, height: 22)
                            Text(app.localizedName)
                                .font(.system(size: 13))
                            Spacer()
                            Button(L10n.tr("恢复显示")) {
                                launchpadVM.unhideApp(bundleID: app.bundleID)
                            }
                            .buttonStyle(SettingsActionStyle())
                        }
                    }
                } header: {
                    Text(L10n.tr("已隐藏的应用"))
                }
            }

            }
        }
        .onAppear {
            if pluginRegistry.isEnabled(OneBoardPluginID.launcher) {
                pinchMonitor.refreshNativeGestureState()
                customFileSearchPaths = LauncherDefaultsKeys.customFileSearchPaths()
                if commandPaletteEnabled || launchpadEnabled {
                    LauncherCoordinator.shared.applyPreferences()
                }
            }
            if pluginRegistry.isEnabled(OneBoardPluginID.mouseScrolling) {
                _ = InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.mouseScrolling, action: "refresh")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard PermissionManager.shared.hasAccessibilityPermission else { return }
            if pendingSpotlightAfterAuth {
                pendingSpotlightAfterAuth = false
                replaceSpotlight = true
                LauncherCoordinator.shared.applyPreferences()
                QuickLaunchBindings.register()
                capabilities.refresh()
            }
            if pendingPinchAfterAuth {
                pendingPinchAfterAuth = false
                pinchEnabled = true
                LauncherCoordinator.shared.applyPreferences()
                pinchMonitor.disableNativeLaunchpadGesture()
            }
        }
    }

    private func displayPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~/" + String(path.dropFirst(home.count + 1))
        }
        return path
    }

    private func addCustomFileSearchDirectories() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.tr("选择")
        if panel.runModal() == .OK {
            for url in panel.urls {
                let path = url.standardizedFileURL.path
                if !customFileSearchPaths.contains(path) {
                    customFileSearchPaths.append(path)
                }
            }
            LauncherDefaultsKeys.saveCustomFileSearchPaths(customFileSearchPaths)
        }
    }
}

private struct GridDensityPresetCard: View {
    let title: String
    let columns: Int
    let rows: Int
    let isSelected: Bool
    let action: () -> Void

    private let dotColors: [Color] = [.blue, .teal, .pink, .orange, .purple, .cyan, .indigo]

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                miniScreen
                HStack {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(columns)×\(rows)")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? SettingsPalette.accent : .secondary)
                }
                .padding(.horizontal, 2)
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? SettingsPalette.accent.opacity(0.09) : SettingsPalette.canvas)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isSelected ? SettingsPalette.accent : SettingsPalette.border, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var miniScreen: some View {
        let dotSize: CGFloat = columns <= 6 ? 7.5 : (columns == 7 ? 6 : 4.8)
        let dotSpacing: CGFloat = columns <= 6 ? 4 : (columns == 7 ? 3 : 2.5)
        let gridCols = Array(repeating: GridItem(.fixed(dotSize), spacing: dotSpacing), count: columns)

        return VStack(spacing: 6) {
            Capsule(style: .continuous)
                .fill(.white.opacity(0.25))
                .frame(width: 40, height: 4)

            LazyVGrid(columns: gridCols, spacing: dotSpacing) {
                ForEach(0..<(columns * rows), id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(dotColors[idx % dotColors.count].opacity(isSelected ? 0.95 : 0.62))
                        .frame(width: dotSize, height: dotSize)
                }
            }

            HStack(spacing: 3) {
                Circle().fill(.white.opacity(0.85)).frame(width: 3, height: 3)
                Circle().fill(.white.opacity(0.32)).frame(width: 3, height: 3)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.11, green: 0.14, blue: 0.21),
                    Color(red: 0.14, green: 0.13, blue: 0.20),
                    Color(red: 0.10, green: 0.17, blue: 0.17),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
