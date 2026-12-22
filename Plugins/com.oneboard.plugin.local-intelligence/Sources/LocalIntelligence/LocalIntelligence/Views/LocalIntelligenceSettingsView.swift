import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 两个设置入口共用插件状态、授权流程和原有偏好。
public struct LocalIntelligenceSettingsView: View {
    @ObservedObject private var hostBridge = LocalIntelligenceHostBridge.shared
    @ObservedObject private var modelManager = LocalModelManager.shared
    @ObservedObject private var backendRouter = IntelligenceBackendRouter.shared
    @ObservedObject private var pluginRegistry = FeaturePluginRegistry.shared

    @AppStorage private var fileIndexEnabled: Bool
    @AppStorage private var fileIndexScopeRaw: String
    @AppStorage(Constants.UserDefaultsKeys.webArchiveDirectoryPath) private var webArchiveDirPath = ""
    @AppStorage("screenMemory.retentionDays") private var frameRetentionDays = 7
    @AppStorage("screenMemory.sessionRetentionDays") private var sessionRetentionDays = 180

    @State private var pendingCaptureAfterAuth = false
    @State private var customDirectories: [URL] = []
    @State private var networkDirectories: [URL] = []
    @State private var nasOnlineByPath: [String: Bool] = [:]
    @State private var customBlacklist: [String] = []
    @State private var showingDownloadConfirm = false
    @State private var showingBlacklistPicker = false

    private let memoryOnly: Bool

    public init(memoryOnly: Bool = false) {
        self.memoryOnly = memoryOnly
        let bridge = LocalIntelligenceHostBridge.shared
        _fileIndexEnabled = AppStorage(wrappedValue: true, bridge.fileIndexEnabledDefaultsKey)
        _fileIndexScopeRaw = AppStorage(wrappedValue: bridge.defaultFileIndexScopeRawValue, bridge.fileIndexScopeModeDefaultsKey)
    }

    private func formatBytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }

    public var body: some View {
        SettingsForm {
            if memoryOnly {
                // MARK: - 回想
                Section {
                    Toggle(L10n.tr("开启回想"), isOn: Binding(
                        get: { hostBridge.isMemoryCaptureEnabled() },
                        set: { next in
                            if next {
                                if PermissionManager.shared.hasScreenRecordingPermission {
                                    pendingCaptureAfterAuth = false
                                    hostBridge.setMemoryCaptureEnabled(true)
                                    if modelManager.shouldPromptDownloadOnEnable {
                                        showingDownloadConfirm = true
                                    }
                                } else {
                                    pendingCaptureAfterAuth = true
                                    hostBridge.setMemoryCaptureEnabled(false)
                                    PermissionManager.shared.openSystemCapability(.screenRecording)
                                }
                            } else {
                                pendingCaptureAfterAuth = false
                                hostBridge.setMemoryCaptureEnabled(false)
                            }
                        }
                    ))

                    SettingsDropdownPicker(
                        title: L10n.tr("原图保留"),
                        selection: $frameRetentionDays,
                        options: [
                            SettingsPickerOption(3, L10n.tr("3 天")),
                            SettingsPickerOption(7, L10n.tr("7 天")),
                            SettingsPickerOption(14, L10n.tr("14 天")),
                            SettingsPickerOption(30, L10n.tr("30 天")),
                        ],
                        width: 108
                    )

                    SettingsDropdownPicker(
                        title: L10n.tr("摘要保留"),
                        selection: $sessionRetentionDays,
                        options: [
                            SettingsPickerOption(90, L10n.tr("90 天")),
                            SettingsPickerOption(180, L10n.tr("180 天")),
                            SettingsPickerOption(365, L10n.tr("365 天")),
                        ],
                        width: 108
                    )

                    HStack(spacing: 8) {
                        Spacer(minLength: 8)
                        Button(L10n.tr("打开回想")) {
                            hostBridge.openRecallWindow()
                        }
                        .buttonStyle(SettingsActionStyle(prominent: true))
                    }
                } header: {
                    Text(L10n.tr("回想"))
                }

                // MARK: - 隐私黑名单
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(L10n.tr("不记录指定应用"))
                                .font(.system(size: 13, weight: .medium))
                            Spacer(minLength: 8)
                            Button(L10n.tr("+ 添加应用")) {
                                chooseBlacklistApp()
                            }
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)
                        }

                        if !customBlacklist.isEmpty {
                            VStack(spacing: 6) {
                                ForEach(customBlacklist, id: \.self) { bundleID in
                                    HStack(spacing: 8) {
                                        Text(appDisplayName(for: bundleID))
                                            .font(.system(size: 12, weight: .medium))
                                        Text(bundleID)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Spacer()
                                        Button(L10n.tr("移除")) {
                                            removeBlacklistBundleID(bundleID)
                                        }
                                        .buttonStyle(SettingsActionStyle())
                                        .controlSize(.small)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                                }
                            }
                        }
                    }
                } header: {
                    Text(L10n.tr("隐私黑名单"))
                }
            } else {
                // MARK: - 本地模型
                Section {
                    hardwareRecommendationBanner

                    embeddingModelPickerRow

                    rerankerModelPickerRow

                    inferenceModelPickerRow

                    if backendRouter.activeInferenceOption.backend == .ollama {
                        localRuntimeRow
                    }

                    HStack(spacing: 8) {
                        if modelManager.totalInstalledBytes > 0 {
                            Text(L10n.format("共 %@", formatBytes(modelManager.totalInstalledBytes)))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L10n.tr("打开目录")) {
                            revealModelsDirectory()
                        }
                        .buttonStyle(SettingsActionStyle())

                        if modelManager.isDownloadingAny {
                            Button(L10n.tr("取消下载")) {
                                modelManager.cancelDownloads()
                            }
                            .buttonStyle(SettingsActionStyle())
                        } else if !modelManager.allModelsInstalled {
                            Button(L10n.tr("下载本地模型")) {
                                showingDownloadConfirm = true
                            }
                            .buttonStyle(SettingsActionStyle(prominent: true))
                        } else {
                            Button(L10n.tr("重新校验")) {
                                modelManager.refreshStatus()
                            }
                            .buttonStyle(SettingsActionStyle())
                        }
                    }
                } header: {
                    Text(L10n.tr("本地模型"))
                }

                // MARK: - 文件索引
                Section {
                    HStack(spacing: 8) {
                        hostBridge.makeIndexStatusView()
                        Spacer(minLength: 8)
                        Button(L10n.tr("知识库")) {
                            hostBridge.openKnowledgeBase()
                        }
                        .buttonStyle(SettingsActionStyle())
                    }
                    Toggle(L10n.tr("索引本机与 NAS 文档"), isOn: $fileIndexEnabled)
                        .onChange(of: fileIndexEnabled) { _, _ in IntelligenceServices.updateIndexing() }

                    if fileIndexEnabled {
                        SettingsDropdownPicker(
                            title: L10n.tr("本机范围"),
                            selection: $fileIndexScopeRaw,
                            options: hostBridge.fileIndexScopeOptions.map {
                                SettingsPickerOption($0.rawValue, L10n.tr($0.displayName))
                            },
                            width: 150
                        )

                        if fileIndexScopeRaw == hostBridge.customFileIndexScopeRawValue {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(L10n.tr("自定义目录"))
                                        .font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Button(L10n.tr("+ 添加目录")) {
                                        chooseCustomScanDirectories()
                                    }
                                    .buttonStyle(SettingsActionStyle())
                                    .controlSize(.small)
                                }
                                if !customDirectories.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(customDirectories, id: \.path) { dir in
                                                HStack(spacing: 4) {
                                                    Text(dir.lastPathComponent).font(.system(size: 11))
                                                    Button {
                                                        customDirectories.removeAll { $0 == dir }
                                                        hostBridge.setCustomDirectories(customDirectories)
                                                    } label: {
                                                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Color.secondary.opacity(0.1), in: Capsule())
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(L10n.tr("NAS 目录"))
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Button(L10n.tr("+ 添加目录")) {
                                    chooseNetworkDirectories()
                                }
                                .buttonStyle(SettingsActionStyle())
                                .controlSize(.small)
                            }

                            if !networkDirectories.isEmpty {
                                VStack(spacing: 6) {
                                    ForEach(networkDirectories, id: \.path) { dir in
                                        let online = nasOnlineByPath[dir.standardizedFileURL.path] ?? false
                                        HStack(spacing: 8) {
                                            Circle()
                                                .fill(online ? Color.green : Color.orange)
                                                .frame(width: 6, height: 6)
                                            Text(dir.lastPathComponent)
                                                .font(.system(size: 12, weight: .medium))
                                            Text(dir.path)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Spacer(minLength: 6)
                                            Text(online ? L10n.tr("已挂载") : L10n.tr("离线"))
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(online ? Color.secondary : Color.orange)
                                            Button(L10n.tr("移除")) {
                                                removeNetworkDirectory(dir)
                                            }
                                            .buttonStyle(SettingsActionStyle())
                                            .controlSize(.small)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tr("网页离线归档"))
                                .font(.system(size: 13, weight: .medium))
                            Text(webArchiveDirPath.isEmpty ? L10n.tr("未设置归档目录") : webArchiveDirPath)
                                .font(.system(size: 11, design: webArchiveDirPath.isEmpty ? .default : .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        if !webArchiveDirPath.isEmpty {
                            Button(L10n.tr("打开")) {
                                NSWorkspace.shared.open(URL(fileURLWithPath: webArchiveDirPath))
                            }
                            .buttonStyle(SettingsActionStyle())
                            .controlSize(.small)
                        }
                        Button(webArchiveDirPath.isEmpty ? L10n.tr("选择目录") : L10n.tr("更改目录")) {
                            chooseWebArchiveDirectory()
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                } header: {
                    Text(L10n.tr("文件索引"))
                }
            }
        }
        .onAppear {
            modelManager.refreshStatus()
            if memoryOnly {
                loadCustomBlacklist()
                return
            }
            customDirectories = hostBridge.getCustomDirectories()
            networkDirectories = hostBridge.getNetworkDirectories()
            refreshNASOnlineStatus()
            Task { await backendRouter.refreshLocalServiceStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if IntelligenceServices.memory && pendingCaptureAfterAuth && PermissionManager.shared.hasScreenRecordingPermission {
                pendingCaptureAfterAuth = false
                hostBridge.setMemoryCaptureEnabled(true)
                if modelManager.shouldPromptDownloadOnEnable {
                    showingDownloadConfirm = true
                }
            }
        }
        .sheet(isPresented: $showingDownloadConfirm) {
            LocalModelDownloadConfirmSheet(
                onSkip: {
                    modelManager.markDownloadPromptHandled()
                    showingDownloadConfirm = false
                },
                onConfirm: {
                    showingDownloadConfirm = false
                    modelManager.startBackgroundDownloadMissingModels()
                }
            )
        }
        .sheet(isPresented: $showingBlacklistPicker) {
            BlacklistAppPickerSheet(selectedBundleIDs: $customBlacklist)
        }
    }

    // MARK: - 模型状态行

    private var hardwareRecommendationBanner: some View {
        let profile = backendRouter.hardwareProfile
        let recommended = modelManager.recommendedInferenceModel(for: profile)
        let archLabel = profile.isAppleSilicon ? "Apple Silicon" : "Intel Mac"
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.format("%@ · %@ GB 内存", archLabel, String(profile.physicalMemoryGB)))
                    .font(.system(size: 12.5, weight: .semibold))
                Text(L10n.format("推荐模型：%@（%@）", recommended.displayName, L10n.tr(recommended.backend.displayName)))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if backendRouter.selectedInferenceModelID != recommended.id {
                Button(L10n.tr("切换到推荐")) {
                    backendRouter.selectInferenceModel(recommended)
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)
            } else {
                Text(L10n.tr("已匹配推荐"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SettingsPalette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(SettingsPalette.accent.opacity(0.12), in: Capsule())
            }
        }
        .padding(10)
        .background(SettingsPalette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private var embeddingModelPickerRow: some View {
        let active = modelManager.activeEmbeddingOption
        let state = modelManager.embeddingOptionStates[active.id] ?? .notInstalled
        let options = modelManager.embeddingCatalog.map { option in
            let installed = (modelManager.embeddingOptionStates[option.id]?.isInstalled == true)
            let tag = option.id == "bge-small-zh-v1.5" ? L10n.tr("推荐") : (installed ? L10n.tr("已下载") : L10n.tr(option.estimatedSizeLabel))
            return SettingsPickerOption(option.id, "\(option.displayName)（\(tag)）")
        }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("语义嵌入模型"))
                    .font(.system(size: 13, weight: .medium))
                Text(L10n.tr(active.summary))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            SettingsDropdownPicker(
                title: "",
                selection: $modelManager.selectedEmbeddingModelID,
                options: options,
                width: 230
            )
            .fixedSize()

            switch state {
            case .installed(let bytes):
                Text(L10n.format("已就绪 · %@", formatBytes(bytes)))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.green)
                    .fixedSize()
            case .downloading(let progress):
                HStack(spacing: 6) {
                    ProgressView(value: progress).frame(width: 48)
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button(L10n.tr("取消")) {
                        modelManager.cancelEmbeddingDownload(active.id)
                    }
                    .buttonStyle(SettingsActionStyle())
                    .controlSize(.small)
                }
            case .failed:
                Button(L10n.tr("重试")) {
                    modelManager.downloadEmbeddingOption(active)
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)
            case .notInstalled:
                Button(L10n.tr("下载")) {
                    modelManager.downloadEmbeddingOption(active)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .controlSize(.small)
            }
        }
    }

    private var rerankerModelPickerRow: some View {
        let active = modelManager.activeRerankerOption
        let state = modelManager.rerankerOptionStates[active.id] ?? .notInstalled
        let options = modelManager.rerankerCatalog.map { option in
            let installed = (modelManager.rerankerOptionStates[option.id]?.isInstalled == true)
            let tag = installed ? L10n.tr("已下载") : L10n.tr(option.estimatedSizeLabel)
            return SettingsPickerOption(option.id, "\(option.displayName)（\(tag)）")
        }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("精排模型（可选）"))
                    .font(.system(size: 13, weight: .medium))
                Text(L10n.tr(active.summary))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            SettingsDropdownPicker(
                title: "",
                selection: $modelManager.selectedRerankerModelID,
                options: options,
                width: 230
            )
            .fixedSize()

            switch state {
            case .installed(let bytes):
                Text(L10n.format("已就绪 · %@", formatBytes(bytes)))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.green)
                    .fixedSize()
            case .downloading(let progress):
                HStack(spacing: 6) {
                    ProgressView(value: progress).frame(width: 48)
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button(L10n.tr("取消")) {
                        modelManager.cancelRerankerDownload(active.id)
                    }
                    .buttonStyle(SettingsActionStyle())
                    .controlSize(.small)
                }
            case .failed:
                Button(L10n.tr("重试")) {
                    modelManager.downloadRerankerOption(active)
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)
            case .notInstalled:
                Button(L10n.tr("下载")) {
                    modelManager.downloadRerankerOption(active)
                }
                .buttonStyle(SettingsActionStyle())
                .controlSize(.small)
            }
        }
    }

    private var inferenceModelPickerRow: some View {
        let active = backendRouter.activeInferenceOption
        let recommendedID = modelManager.recommendedInferenceModel(for: backendRouter.hardwareProfile).id
        let mlxState = modelManager.optionStates[active.id] ?? .notInstalled
        let options = modelManager.inferenceCatalog.map { option in
            let suffix = option.id == recommendedID
                ? "\(L10n.tr(option.backend.displayName)) · \(L10n.tr("推荐"))"
                : L10n.tr(option.backend.displayName)
            return SettingsPickerOption(option.id, "\(option.displayName)（\(suffix)）")
        }

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("推理生成模型"))
                    .font(.system(size: 13, weight: .medium))
                Text(L10n.tr(active.summary))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            SettingsDropdownPicker(
                title: "",
                selection: Binding(
                    get: { backendRouter.selectedInferenceModelID },
                    set: { nextID in
                        if let option = modelManager.inferenceOption(for: nextID) {
                            backendRouter.selectInferenceModel(option)
                        }
                    }
                ),
                options: options,
                width: 230
            )
            .fixedSize()

            if active.backend == .mlx {
                switch mlxState {
                case .installed(let bytes):
                    Text(L10n.format("使用中 · %@", formatBytes(bytes)))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.green)
                        .fixedSize()
                case .downloading(let progress):
                    HStack(spacing: 6) {
                        ProgressView(value: progress).frame(width: 48)
                        Text("\(Int(progress * 100))%")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Button(L10n.tr("取消")) {
                            modelManager.cancelOptionDownload(active.id)
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                case .failed:
                    Button(L10n.tr("重试")) {
                        modelManager.downloadAndActivateMLXOption(active)
                    }
                    .buttonStyle(SettingsActionStyle())
                    .controlSize(.small)
                case .notInstalled:
                    Button(L10n.tr("下载")) {
                        modelManager.downloadAndActivateMLXOption(active)
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .controlSize(.small)
                }
            } else {
                Text(L10n.tr("已选中"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }

    private var localRuntimeRow: some View {
        let runtimeInstalled = backendRouter.isLocalRuntimeInstalled
        let modelReady = backendRouter.isLocalModelReady
        let allReady = runtimeInstalled && modelReady
        return HStack(spacing: 9) {
            Circle()
                .fill(allReady ? Color.green : SettingsPalette.accent.opacity(0.6))
                .frame(width: 7, height: 7)
            Text(L10n.tr("本地推理引擎"))
                .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 8)
            if !runtimeInstalled {
                switch backendRouter.runtimeInstallState {
                case .installed:
                    Text(L10n.tr("已就绪"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.green)
                case .downloading(let progress):
                    HStack(spacing: 6) {
                        ProgressView(value: progress)
                            .frame(width: 64)
                        Button(L10n.tr("取消")) {
                            backendRouter.cancelRuntimeInstall()
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                case .failed(let message):
                    HStack(spacing: 6) {
                        Text(message)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                        Button(L10n.tr("下载引擎")) {
                            backendRouter.installLocalRuntime()
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                case .notInstalled:
                    Button(L10n.tr("下载引擎")) {
                        backendRouter.installLocalRuntime()
                    }
                    .buttonStyle(SettingsActionStyle())
                    .controlSize(.small)
                }
            } else if modelReady {
                Text(L10n.tr("已就绪"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.green)
            } else {
                switch backendRouter.modelPullState {
                case .downloading:
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(L10n.tr("正在拉取模型…"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Button(L10n.tr("取消")) {
                            backendRouter.cancelModelPull()
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                case .failed(let message):
                    HStack(spacing: 6) {
                        Text(message)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                        Button(L10n.tr("拉取推理模型")) {
                            backendRouter.pullLocalModel()
                        }
                        .buttonStyle(SettingsActionStyle())
                        .controlSize(.small)
                    }
                default:
                    Button(L10n.tr("拉取推理模型")) {
                        backendRouter.pullLocalModel()
                    }
                    .buttonStyle(SettingsActionStyle())
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - 辅助操作

    private func revealModelsDirectory() {
        let dir = AppStoragePaths.localModelsDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    private func chooseWebArchiveDirectory() {
        let initial = webArchiveDirPath.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser
            : URL(fileURLWithPath: webArchiveDirPath, isDirectory: true)
        NativeDirectoryPanel.present(
            title: L10n.tr("选择网页离线归档目录"),
            allowsMultipleSelection: false,
            initialDirectory: initial
        ) { urls in
            if let first = urls.first {
                hostBridge.setWebArchiveDirectory(first)
            }
        }
    }

    private func chooseCustomScanDirectories() {
        NativeDirectoryPanel.present(
            title: L10n.tr("选择本机扫描目录"),
            allowsMultipleSelection: true,
            initialDirectory: FileManager.default.homeDirectoryForCurrentUser
        ) { urls in
            var dirs = hostBridge.getCustomDirectories()
            for url in urls where !dirs.contains(url) {
                dirs.append(url)
            }
            hostBridge.setCustomDirectories(dirs)
            customDirectories = dirs
            hostBridge.triggerIncrementalScan(urls, 64)
        }
    }

    private func chooseNetworkDirectories() {
        NativeDirectoryPanel.present(
            title: L10n.tr("选择 NAS / 网络目录"),
            allowsMultipleSelection: true,
            initialDirectory: URL(fileURLWithPath: "/Volumes", isDirectory: true)
        ) { urls in
            var dirs = hostBridge.getNetworkDirectories()
            for url in urls where !dirs.contains(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path }) {
                dirs.append(url)
            }
            hostBridge.setNetworkDirectories(dirs)
            networkDirectories = hostBridge.getNetworkDirectories()
            refreshNASOnlineStatus()
            hostBridge.triggerIncrementalScan(urls, 64)
        }
    }

    /// 后台探测 NAS 目录在线状态，避免在视图渲染路径上做网络路径 stat。
    private func refreshNASOnlineStatus() {
        let dirs = networkDirectories
        let onlineProbe = hostBridge.isNetworkDirectoryOnline
        DispatchQueue.global(qos: .utility).async {
            var result: [String: Bool] = [:]
            var hasOffline = false
            for dir in dirs {
                let online = onlineProbe(dir)
                result[dir.standardizedFileURL.path] = online
                if !online { hasOffline = true }
            }
            if hasOffline {
                ScreenMemoryFileIndexer.attemptRemountOfflineNetworkDirectories()
            }
            let finalResult = result
            Task { @MainActor in self.nasOnlineByPath = finalResult }
        }
    }

    private func removeNetworkDirectory(_ url: URL) {
        var dirs = hostBridge.getNetworkDirectories()
        dirs.removeAll { $0.standardizedFileURL.path == url.standardizedFileURL.path }
        hostBridge.setNetworkDirectories(dirs)
        networkDirectories = hostBridge.getNetworkDirectories()
        refreshNASOnlineStatus()
    }

    private func loadCustomBlacklist() {
        customBlacklist = (UserDefaults.standard.stringArray(forKey: hostBridge.blacklistDefaultsKey) ?? [])
            .sorted()
    }

    private func chooseBlacklistApp() {
        showingBlacklistPicker = true
    }

    private func removeBlacklistBundleID(_ bundleID: String) {
        customBlacklist.removeAll { $0 == bundleID }
        UserDefaults.standard.set(customBlacklist, forKey: hostBridge.blacklistDefaultsKey)
    }

    private func appDisplayName(for bundleID: String) -> String {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: appURL.path)
        }
        return bundleID
    }
}

/// 首次开启回想或点击下载本地模型时的体积与用途确认弹窗（设置页与回想窗口共用）。
public struct LocalModelDownloadConfirmSheet: View {
    @ObservedObject private var modelManager = LocalModelManager.shared
    public let onSkip: () -> Void
    public let onConfirm: () -> Void

    public init(onSkip: @escaping () -> Void, onConfirm: @escaping () -> Void) {
        self.onSkip = onSkip
        self.onConfirm = onConfirm
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.tr("下载本地 AI 模型？"))
                .font(.system(size: 16, weight: .semibold))

            Text(L10n.tr("下载后可离线语义检索与问答，模型独立存放在应用支持目录。"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(modelManager.descriptors) { desc in
                    HStack(spacing: 8) {
                        Image(systemName: "cpu")
                            .font(.system(size: 12))
                            .foregroundStyle(SettingsPalette.accent)
                        Text(desc.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Text(L10n.tr(desc.estimatedSizeLabel))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Spacer()
                Button(L10n.tr("暂不下载")) {
                    onSkip()
                }
                .buttonStyle(SettingsActionStyle())
                Button(L10n.tr("后台下载")) {
                    onConfirm()
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
