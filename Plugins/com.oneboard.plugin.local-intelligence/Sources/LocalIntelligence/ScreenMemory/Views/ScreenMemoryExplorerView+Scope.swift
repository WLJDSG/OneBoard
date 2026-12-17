import AppKit
import Combine
import SwiftUI

extension ScreenMemoryExplorerView {
    // MARK: - Tab 3: 文件与范围

    var fileIndexView: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Toggle(L10n.tr("开启全盘文件知识索引"), isOn: $fileIndexEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .onChange(of: fileIndexEnabled) { _, enabled in
                            if enabled {
                                ScreenMemoryFileIndexer.shared.startHotspotWatcher()
                                ScreenMemoryFileIndexer.shared.startPeriodicBackgroundScan()
                                ScreenMemoryFileIndexer.shared.triggerBackgroundScanNow(limit: 128)
                            } else {
                                ScreenMemoryFileIndexer.shared.stopHotspotWatcher()
                                ScreenMemoryFileIndexer.shared.stopPeriodicBackgroundScan()
                            }
                        }

                    Toggle(L10n.tr("包含代码与配置"), isOn: $fileIndexIncludeCode)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .onChange(of: fileIndexIncludeCode) { _, newValue in
                            if !newValue {
                                Task.detached(priority: .utility) {
                                    _ = try? ScreenMemoryStore.shared.pruneExcludedFileFrames(
                                        includeCodeFiles: false,
                                        documentExtensions: ScreenMemoryFileIndexer.documentExtensions
                                    )
                                    await MainActor.run {
                                        Task { await refreshFileIndexState() }
                                    }
                                }
                            } else if fileIndexEnabled {
                                ScreenMemoryFileIndexer.shared.triggerBackgroundScanNow(limit: 128)
                            }
                        }

                    Picker("", selection: $fileIndexScopeRaw) {
                        ForEach(ScreenMemoryFileIndexScopeMode.allCases) { mode in
                            Text(L10n.tr(mode.displayName)).tag(mode.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    .onChange(of: fileIndexScopeRaw) { _, _ in
                        ScreenMemoryFileIndexer.shared.restartHotspotWatcher()
                        if fileIndexEnabled {
                            ScreenMemoryFileIndexer.shared.triggerBackgroundScanNow(limit: 128)
                        }
                    }

                    Spacer()

                    Button {
                        guard !isScanningFiles else { return }
                        isScanningFiles = true
                        statusBanner = L10n.tr("正在增量扫描本机文档…")
                        Task {
                            let added = await ScreenMemoryFileIndexer.shared.scanNowAsync(limit: 2000, fullList: true)
                            await refreshFileIndexState()
                            isScanningFiles = false
                            statusBanner = L10n.format("扫描完成，新增或更新 %@ 份文件", String(added))
                        }
                    } label: {
                        Text(isScanningFiles ? L10n.tr("扫描中…") : L10n.tr("立即增量扫描"))
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .disabled(isScanningFiles || !fileIndexEnabled)
                }

                if !hasProtectedFoldersAccess {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text(L10n.tr("未授权访问桌面/文稿/下载，授予「完全磁盘访问权限」后可索引全部文档"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        Button(L10n.tr("去授权")) {
                            PermissionManager.shared.openSystemCapability(.fullDiskAccess)
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }

                if fileIndexScopeRaw == ScreenMemoryFileIndexScopeMode.custom.rawValue {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button(L10n.tr("+ 添加扫描目录")) {
                                showingCustomDirPicker = true
                            }
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)

                            ForEach(customDirectories, id: \.path) { dir in
                                HStack(spacing: 4) {
                                    Text(dir.lastPathComponent).font(.system(size: 10.5))
                                    Button {
                                        customDirectories.removeAll { $0 == dir }
                                        ScreenMemoryFileIndexer.customDirectories = customDirectories
                                    } label: {
                                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                }

                Divider().opacity(0.4)

                HStack(spacing: 8) {
                    Text(L10n.tr("NAS 目录"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(networkDirectories, id: \.path) { dir in
                                let online = nasOnlineByPath[dir.standardizedFileURL.path] ?? false
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(online ? Color.green : Color.orange)
                                        .frame(width: 6, height: 6)
                                    Text(dir.lastPathComponent)
                                        .font(.system(size: 11, weight: .medium))
                                    if !online {
                                        Text(L10n.tr("离线"))
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.orange)
                                    }
                                    Button {
                                        networkDirectories.removeAll { $0.standardizedFileURL.path == dir.standardizedFileURL.path }
                                        ScreenMemoryFileIndexer.networkDirectories = networkDirectories
                                        refreshNASOnlineStatus()
                                    } label: {
                                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.1), in: Capsule())
                                .help(dir.path)
                            }

                            let quickVolumes = mountedNASVolumes.filter { vol in
                                !networkDirectories.contains(where: { $0.standardizedFileURL.path == vol.standardizedFileURL.path })
                            }
                            ForEach(quickVolumes, id: \.path) { vol in
                                Button {
                                    var dirs = ScreenMemoryFileIndexer.networkDirectories
                                    dirs.append(vol)
                                    ScreenMemoryFileIndexer.networkDirectories = dirs
                                    networkDirectories = ScreenMemoryFileIndexer.networkDirectories
                                    refreshNASOnlineStatus()
                                    statusBanner = L10n.format("已添加挂载卷 %@，正在后台扫描 NAS 文档…", vol.lastPathComponent)
                                    Task.detached(priority: .utility) {
                                        _ = try? ScreenMemoryFileIndexer.shared.scanIncremental(dirs: [vol], limit: 64)
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "externaldrive.connected.to.line.below")
                                            .font(.system(size: 9.5))
                                        Text(L10n.format("+ %@", vol.lastPathComponent))
                                            .font(.system(size: 11, weight: .medium))
                                    }
                                    .foregroundStyle(SettingsPalette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(SettingsPalette.accent.opacity(0.1), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Button(L10n.tr("+ 添加目录")) {
                        showingNetworkDirPicker = true
                    }
                    .buttonStyle(SettingsActionStyle())
                    .controlSize(.small)
                }

                HStack(spacing: 10) {
                    badgePill(L10n.format("已索引 %@ 份文件", String(fileSummary.totalFiles)), color: SettingsPalette.accent)
                    badgePill(L10n.format("共 %@ 个文本片段", String(fileSummary.totalChunks)), color: .green)
                    Spacer()
                    if let lastScan = ScreenMemoryFileIndexer.lastScanAt {
                        Text(L10n.format("上次扫描 %@", lastScan.formatted(date: .abbreviated, time: .shortened)))
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                    TextField(L10n.tr("按文件名、路径或正文筛选已索引文档…"), text: $fileSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(14)
            .featureCardStyle()

            if indexedFiles.isEmpty && (isLoadingIndexedFiles || !hasLoadedIndexedFiles) {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(L10n.tr("正在加载已索引文件…"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .featureCardStyle()
            } else if indexedFiles.isEmpty {
                FeatureEmptyState(
                    title: "暂无已索引文件",
                    subtitle: "默认覆盖整个用户主目录的文档（自动排除系统、代码依赖与敏感目录），点击「立即增量扫描」可马上建立索引",
                    icon: "doc.text.magnifyingglass"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .featureCardStyle()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(indexedFiles) { item in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "doc.text.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(SettingsPalette.accent)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(item.fileName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                        if item.chunkCount > 1 {
                                            Text(L10n.format("%@ 片段", String(item.chunkCount)))
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 6).padding(.vertical, 1)
                                                .background(Color.secondary.opacity(0.1), in: Capsule())
                                        }
                                        Spacer()
                                        Text(Date(timeIntervalSince1970: item.modifiedAt).formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 10.5)).foregroundStyle(.tertiary)
                                    }
                                    Text(item.path)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if !item.snippet.isEmpty {
                                        Text(item.snippet)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                HStack(spacing: 6) {
                                    Button(L10n.tr("打开")) {
                                        NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
                                    }
                                    .buttonStyle(SettingsActionStyle(prominent: true))
                                    .controlSize(.small)
                                    Button(L10n.tr("Finder")) {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                                    }
                                    .buttonStyle(SettingsActionStyle())
                                    .controlSize(.small)
                                    Button(L10n.tr("移除")) {
                                        Task {
                                            try? await ScreenMemoryStore.shared.deleteFileIndexAsync(path: item.path)
                                            await refreshFileIndexState()
                                            statusBanner = L10n.tr("已从索引移除该文件")
                                        }
                                    }
                                    .buttonStyle(SettingsActionStyle())
                                    .controlSize(.small)
                                }
                            }
                            .padding(11)
                            .featureCardStyle()
                        }
                        if indexedFilesHasMore {
                            Button {
                                indexedFilesPageLimit += 50
                                Task { await refreshIndexedFilesListOnly() }
                            } label: {
                                Text(L10n.tr("加载更多"))
                                    .font(.system(size: 12, weight: .medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(SettingsActionStyle())
                            .onAppear {
                                indexedFilesPageLimit += 50
                                Task { await refreshIndexedFilesListOnly() }
                            }
                        }
                    }
                }
            }
        }
    }


    func refreshFileIndexState() async {
        if !hasLoadedIndexedFiles {
            isLoadingIndexedFiles = true
        }
        networkDirectories = ScreenMemoryFileIndexer.networkDirectories
        refreshNASOnlineStatus()
        let requestLimit = indexedFilesPageLimit
        async let summaryTask = ScreenMemoryStore.shared.indexedFilesSummaryAsync()
        async let listTask = ScreenMemoryStore.shared.listIndexedFilesAsync(query: fileSearchQuery, limit: requestLimit + 1)
        async let envTask = Task.detached(priority: .userInitiated) {
            (
                ScreenMemoryFileIndexer.mountedNetworkVolumes(),
                ScreenMemoryFileIndexer.hasProtectedFoldersAccess()
            )
        }.value
        let (s, list, env) = await (summaryTask, listTask, envTask)
        mountedNASVolumes = env.0
        hasProtectedFoldersAccess = env.1
        fileSummary = s
        indexedFilesHasMore = list.count > requestLimit
        indexedFiles = Array(list.prefix(requestLimit))
        isLoadingIndexedFiles = false
        hasLoadedIndexedFiles = true
    }

    func refreshIndexedFilesListOnly() async {
        let requestLimit = indexedFilesPageLimit
        let list = await ScreenMemoryStore.shared.listIndexedFilesAsync(query: fileSearchQuery, limit: requestLimit + 1)
        indexedFilesHasMore = list.count > requestLimit
        indexedFiles = Array(list.prefix(requestLimit))
    }

    /// 后台探测 NAS 目录在线状态，避免在视图渲染路径上对网络路径做同步 stat。
    func refreshNASOnlineStatus() {
        let dirs = networkDirectories
        DispatchQueue.global(qos: .utility).async {
            var result: [String: Bool] = [:]
            for dir in dirs {
                result[dir.standardizedFileURL.path] = ScreenMemoryFileIndexer.isNetworkDirectoryOnline(dir)
            }
            DispatchQueue.main.async { self.nasOnlineByPath = result }
        }
    }

    /// 手动输入路径：后台解析并添加，不依赖系统打开面板。
    func submitNetworkPathInput() {
        let raw = networkPathInput
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !networkPathChecking else { return }
        networkPathChecking = true
        networkPathMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let resolution = ScreenMemoryFileIndexer.resolveNetworkPathInput(raw)
            DispatchQueue.main.async {
                self.networkPathChecking = false
                switch resolution {
                case .resolved(let url):
                    var dirs = ScreenMemoryFileIndexer.networkDirectories
                    if !dirs.contains(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path }) {
                        dirs.append(url)
                        ScreenMemoryFileIndexer.networkDirectories = dirs
                    }
                    networkDirectories = ScreenMemoryFileIndexer.networkDirectories
                    mountedNASVolumes = ScreenMemoryFileIndexer.mountedNetworkVolumes()
                    refreshNASOnlineStatus()
                    networkPathInput = ""
                    showNetworkPathInput = false
                    statusBanner = L10n.tr("已添加网络存储目录，点击「立即增量扫描」即可索引 NAS 文档")
                case .notMounted:
                    networkPathMessage = L10n.tr("该网络共享尚未挂载，请先在 Finder 中连接后再添加")
                case .invalid:
                    networkPathMessage = L10n.tr("路径不存在或不可读")
                }
            }
        }
    }

    @MainActor static var expansionCache: [String: [String]] = [:]

}
