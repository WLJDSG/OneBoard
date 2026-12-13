import Foundation
import AppKit
import SwiftUI

/// 刘海面板允许贴到物理屏幕顶边，不受菜单栏可用区域约束。
private final class NotchShelfPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

enum NotchShelfAnimationLayout {
    static let expandedSize = CGSize(width: 640, height: 228)
    static let showDuration = InterfaceMotion.revealDuration
    static let hideDuration = InterfaceMotion.dismissDuration
    static let collapsedScale = CGSize(width: 150 / expandedSize.width, height: 8 / expandedSize.height)

    static func topSafeInset(for screen: NSScreen?) -> CGFloat {
        max(36, (screen?.safeAreaInsets.top ?? 0) + 4)
    }

    /// 包含刘海下方可抵达的区域，鼠标无需进入物理摄像头遮挡区。
    static func hotspotFrame(on screenFrame: CGRect, notchHeight: CGFloat, notchWidth: CGFloat = 220, notchCenterX: CGFloat? = nil) -> CGRect {
        let height = max(24, notchHeight) + 2
        let width = notchWidth > 0 ? notchWidth : 220
        return CGRect(x: (notchCenterX ?? screenFrame.midX) - width / 2, y: screenFrame.maxY - height, width: width + 0.5, height: height + 1)
    }

    static func expandedFrame(on screenFrame: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.midX - expandedSize.width / 2,
            y: screenFrame.maxY - expandedSize.height,
            width: expandedSize.width,
            height: expandedSize.height
        )
    }


}

/// 连续悬停才展开；离开刘海和卡片后收起。时间由调用者注入，测试不依赖真实等待。
struct NotchShelfHoverState {
    enum Action { case none, show, hide }
    private var enteredAt: TimeInterval?
    private var exitedAt: TimeInterval?
    mutating func update(now: TimeInterval, inHotspot: Bool, inShelf: Bool, visible: Bool, sharing: Bool, draggingFile: Bool = false) -> Action {
        if draggingFile {
            enteredAt = nil
            exitedAt = nil
            return visible ? .none : .show
        }
        if visible {
            enteredAt = nil
            if inHotspot || inShelf || sharing { exitedAt = nil; return .none }
            if exitedAt == nil { exitedAt = now }
            return now - (exitedAt ?? now) >= 0.15 ? .hide : .none
        }
        exitedAt = nil
        guard inHotspot else { enteredAt = nil; return .none }
        if enteredAt == nil { enteredAt = now }
        if now - (enteredAt ?? now) >= 0.5 { enteredAt = nil; return .show }
        return .none
    }
}

/// 文件暂存 ViewModel - 统一管理悬浮窗口
@MainActor
final class FileStagingViewModel: NSObject, ObservableObject {
    static let shared = FileStagingViewModel()

    @Published var stagedFiles: [StagedFile] = []
    @Published var isShelfVisible: Bool = false
    @Published private(set) var isShelfExpanded = false
    @Published private(set) var notchTopInset: CGFloat = 36
    @Published var sharingError: String?
    @Published var stagingError: String?
    @Published var isBatchProcessing = false
    @Published var batchStatusText: String?
    /// 从暂存区向外拖文件时置位，避免鼠标离开面板后 0.15 秒自动收起中断拖拽会话。
    @Published var isDraggingOut = false

    private let repository: FileStagingRepository
    private let thumbnailQueue: FileThumbnailQueue
    private var floatingWindow: NSPanel?
    private var notchTimer: Timer?
    private var hoverState = NotchShelfHoverState()
    private var sharingService: NSSharingService?
    private var animationGeneration = 0
    private var isSharing = false
    private var shakeObserver: NSObjectProtocol?
    private var pendingFilePaths: Set<String> = []  // 正在处理的文件路径，防止重复添加

    static let shelfSize = CGSize(width: 348, height: 434)
    nonisolated static let notchShelfSize = NotchShelfAnimationLayout.expandedSize

    private override convenience init() {
        self.init(repository: FileStagingRepository(), thumbnailQueue: FileThumbnailQueue(), observeInteractions: true)
    }

    init(repository: FileStagingRepository, thumbnailQueue: FileThumbnailQueue, observeInteractions: Bool = false) {
        self.repository = repository
        self.thumbnailQueue = thumbnailQueue
        super.init()
        guard observeInteractions else { return }
        startNotchMonitoring()
        shakeObserver = NotificationCenter.default.addObserver(
            forName: DragDetector.fileDragDetected,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard DragDetector.shared.isFileDragActive else { return }
                self?.showFloatingShelf()
            }
        }
    }

    func startNotchMonitoring() {
        guard notchTimer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkNotchPointer() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        notchTimer = timer
    }

    func stopNotchMonitoring() {
        notchTimer?.invalidate()
        notchTimer = nil
    }

    deinit {
        if let observer = shakeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - 数据

    private func checkNotchPointer() {
        let enabled = (UserDefaults.standard.object(forKey: Constants.UserDefaultsKeys.notchShelfEnabled) as? Bool) ?? true
        guard enabled else { return }
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: {
            point.x >= $0.frame.minX && point.x <= $0.frame.maxX && point.y >= $0.frame.minY && point.y <= $0.frame.maxY
        }) else { return }
        let notchWidth = screen.auxiliaryTopRightArea.flatMap { right in
            screen.auxiliaryTopLeftArea.map { right.minX - $0.maxX }
        } ?? 220
        let hotspot = NotchShelfAnimationLayout.hotspotFrame(on: screen.frame,
            notchHeight: screen.safeAreaInsets.top, notchWidth: notchWidth,
            notchCenterX: screen.auxiliaryTopLeftArea.map { $0.maxX + notchWidth / 2 })
        let action = hoverState.update(now: Date.timeIntervalSinceReferenceDate,
            inHotspot: hotspot.contains(point), inShelf: floatingWindow?.frame.contains(point) == true,
            visible: isShelfVisible, sharing: isSharing,
            draggingFile: DragDetector.shared.isFileDragActive || isDraggingOut)
        switch action {
        case .show: showFloatingShelf()
        case .hide: hideFloatingShelf()
        case .none: break
        }
    }

    func airDrop(_ urls: [URL]) {
        let validURLs = DragDetector.supportedDraggedFileURLs(urls)
        guard !validURLs.isEmpty else { sharingError = "请先拖入需要投送的文件"; return }
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: validURLs) else {
            sharingError = "隔空投送暂不可用，请检查无线网络、蓝牙及文件是否存在"
            return
        }
        sharingError = nil
        isSharing = true
        sharingService = service
        service.delegate = self
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: validURLs)
    }

    nonisolated static func isStaleLocalStagedFile(path: String, fileManager: FileManager = .default) -> Bool {
        if fileManager.fileExists(atPath: path) {
            return false
        }
        if path.hasPrefix("/Volumes/") {
            let comps = path.split(separator: "/", omittingEmptySubsequences: true)
            if comps.count >= 2 {
                let volumeRoot = "/\(comps[0])/\(comps[1])"
                if !fileManager.fileExists(atPath: volumeRoot) {
                    return false
                }
            }
        }
        return true
    }

    func reloadFiles() async {
        do {
            let fetched = try await repository.fetchAll()
            var valid: [StagedFile] = []
            valid.reserveCapacity(fetched.count)
            for file in fetched {
                let resolvedPath: String = file.fileURL.hasPrefix("file://")
                    ? (URL(string: file.fileURL)?.path ?? file.fileURL)
                    : file.fileURL
                if Self.isStaleLocalStagedFile(path: resolvedPath) {
                    if let id = file.id {
                        try? await repository.delete(id: id)
                        thumbnailQueue.cancel(id: id)
                    }
                    continue
                }
                valid.append(file)
            }
            stagedFiles = valid
        } catch {
            AppLogger.fileStaging.error("[FileStaging] 加载失败: \(error)")
        }
    }

    func addFile(url: URL) {
        let normalizedURL = url.standardizedFileURL
        let path = normalizedURL.path

        guard normalizedURL.isFileURL, normalizedURL.pathExtension.lowercased() != "app" else {
            stagingError = "无法暂存“\(url.lastPathComponent)”：请选择普通文件"
            return
        }

        // 检查是否已在暂存列表中或正在处理中
        guard !stagedFiles.contains(where: { $0.fileURL == path }),
              !pendingFilePaths.contains(path) else {
            AppLogger.fileStaging.info("[FileStaging] 文件已存在或正在处理，跳过: \(url.lastPathComponent)")
            return
        }

        // 标记为正在处理
        pendingFilePaths.insert(path)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        Task { [weak self] in
            guard let self else { return }
            let id: Int64
            do {
                // 投放回调不读取磁盘，也不等待 Quick Look。
                let stagedFile = try await Task.detached(priority: .userInitiated) {
                    try StagedFile(url: normalizedURL)
                }.value
                id = try await self.repository.insert(stagedFile)
                await self.reloadFiles()
                self.pendingFilePaths.remove(path)
            } catch {
                self.pendingFilePaths.remove(path)
                PermissionManager.shared.handleFileAccessError(error)
                self.stagingError = "暂存失败：\(error.localizedDescription)"
                return
            }
            self.thumbnailQueue.enqueue(id: id, url: normalizedURL, scale: scale) { [weak self] data in
                guard let self else { return }
                do {
                    try await self.repository.updateThumbnail(data, id: id)
                    await self.reloadFiles()
                } catch {
                    // 文件已成功暂存；预览失败不改变暂存结果。
                    AppLogger.fileStaging.error("[FileStaging] 缩略图更新失败: \(error)")
                }
            }
        }
    }

    func removeFile(_ file: StagedFile) async {
        guard let id = file.id else { return }
        do {
            try await repository.delete(id: id)
            thumbnailQueue.cancel(id: id)
            StagedFileBatchProcessor.cleanupManagedOutputIfNeeded(for: URL(fileURLWithPath: file.fileURL))
            await reloadFiles()
        } catch {
            AppLogger.fileStaging.error("[FileStaging] 删除失败: \(error)")
        }
    }

    // MARK: - 多格式快压与媒体提取（图片/视频/音频/PDF/GIF/ZIP/.tar.xz/清 EXIF）

    var hasStagedImages: Bool {
        stagedFiles.contains { StagedFileBatchProcessor.isSupportedImageURL(URL(fileURLWithPath: $0.fileURL)) }
    }

    var hasStagedMedia: Bool {
        stagedFiles.contains {
            let url = URL(fileURLWithPath: $0.fileURL)
            return StagedFileBatchProcessor.isSupportedVideoURL(url) || StagedFileBatchProcessor.isSupportedAudioURL(url)
        }
    }

    var hasStagedPDFOrImages: Bool {
        stagedFiles.contains {
            let url = URL(fileURLWithPath: $0.fileURL)
            return StagedFileBatchProcessor.isSupportedPDFURL(url) || StagedFileBatchProcessor.isSupportedImageURL(url)
        }
    }

    var stagedURLs: [URL] {
        stagedFiles.map { URL(fileURLWithPath: $0.fileURL) }
    }

    /// 批处理产物单独成列，不再混入“拖入的暂存文件”，窗口关闭后仍可回到这里取用。
    @Published private(set) var processingOutputs: [StagedProcessingOutput] = []

    func clearProcessingOutputs() {
        for output in processingOutputs {
            StagedFileBatchProcessor.cleanupManagedOutputIfNeeded(for: output.url)
        }
        processingOutputs.removeAll()
    }

    private func runBatch(workingText: String, operation: @escaping () async throws -> StagedBatchResult) {
        guard !isBatchProcessing else { return }
        isBatchProcessing = true
        batchStatusText = workingText
        Task { [weak self] in
            guard let self else { return }
            defer { self.isBatchProcessing = false }
            do {
                let result = try await operation()
                self.record(result)
            } catch {
                self.batchStatusText = nil
                self.stagingError = error.localizedDescription
            }
        }
    }

    private func record(_ result: StagedBatchResult) {
        batchStatusText = result.summaryText
        var known = Set(processingOutputs.map { $0.url.standardizedFileURL.path })
        for url in result.outputURLs {
            let path = url.standardizedFileURL.path
            guard !known.contains(path) else { continue }
            known.insert(path)
            let bytes = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
            processingOutputs.insert(
                StagedProcessingOutput(url: url, title: url.lastPathComponent, byteCount: bytes, createdAt: Date()),
                at: 0
            )
        }
        if processingOutputs.count > 24 {
            processingOutputs.removeLast(processingOutputs.count - 24)
        }
    }

    func compressStagedFiles(preset: StagedCompressionPreset, urls: [URL]? = nil) {
        let targets = urls ?? stagedURLs
        guard !targets.isEmpty else { return }
        runBatch(workingText: L10n.format("正在%@…", L10n.tr(preset.rawValue))) {
            try await StagedFileBatchProcessor.compressMixedFiles(from: targets, preset: preset)
        }
    }

    func extractAudioFromStagedMedia(urls: [URL]? = nil) {
        let targets = urls ?? stagedURLs
        guard !targets.isEmpty else { return }
        runBatch(workingText: L10n.tr("正在抽取 M4A 音频…")) {
            try await StagedFileBatchProcessor.extractAudioToM4A(from: targets)
        }
    }

    func mergeStagedToPDF(urls: [URL]? = nil) {
        let targets = urls ?? stagedURLs
        guard !targets.isEmpty else { return }
        runBatch(workingText: L10n.tr("正在合并 PDF…")) {
            try await Task.detached(priority: .userInitiated) {
                try StagedFileBatchProcessor.mergeToPDF(from: targets)
            }.value
        }
    }

    func packStagedFilesAsZip(urls: [URL]? = nil) {
        let targets = urls ?? stagedURLs
        guard !targets.isEmpty else { return }
        runBatch(workingText: L10n.tr("正在打包 ZIP…")) {
            try await StagedFileBatchProcessor.createZipArchive(from: targets)
        }
    }

    func compressStagedImages(format: StagedImageFormat = .jpeg, quality: Double = 0.78, urls: [URL]? = nil) {
        let targets = urls ?? stagedURLs
        guard !targets.isEmpty else { return }
        runBatch(workingText: L10n.format("正在转换为 %@…", format.rawValue)) {
            try await Task.detached(priority: .userInitiated) {
                try StagedFileBatchProcessor.convertImages(from: targets, format: format, quality: quality)
            }.value
        }
    }

    func stripStagedImagesMetadata(urls: [URL]? = nil) {
        let targets = urls ?? stagedURLs
        guard !targets.isEmpty else { return }
        runBatch(workingText: L10n.tr("正在清除 EXIF 隐私信息…")) {
            try await Task.detached(priority: .userInitiated) {
                try StagedFileBatchProcessor.stripImageMetadata(from: targets)
            }.value
        }
    }

    // MARK: - 悬浮窗口

    func toggleFloatingShelf() {
        if isShelfVisible {
            hideFloatingShelf()
        } else {
            showFloatingShelf()
        }
    }

    func showFloatingShelf() {
        guard !isShelfVisible else { return }
        animationGeneration += 1
        isShelfVisible = true
        isShelfExpanded = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NotchPomodoroPillWindowManager.shared.updateVisibility()
        createOrShowFloatingWindow()
        Task { [weak self] in
            guard let self else { return }
            await self.reloadFiles()
        }
    }

    func hideFloatingShelf() {
        isShelfVisible = false
        hoverState = NotchShelfHoverState()
        animationGeneration += 1
        let generation = animationGeneration
        guard let panel = floatingWindow else {
            NotchPomodoroPillWindowManager.shared.updateVisibility()
            return
        }
        let duration = InterfaceMotion.panelDuration(presenting: false, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        withAnimation(duration == 0 ? nil : .timingCurve(0.3, 0, 0.8, 0.15, duration: duration)) {
            isShelfExpanded = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak panel] in
            guard let self, self.animationGeneration == generation else { return }
            panel?.orderOut(nil)
            NotchPomodoroPillWindowManager.shared.updateVisibility()
        }
    }

    private func createOrShowFloatingWindow() {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first {
            point.x >= $0.frame.minX && point.x <= $0.frame.maxX && point.y >= $0.frame.minY && point.y <= $0.frame.maxY
        } ?? NSScreen.main ?? NSScreen.screens.first
        notchTopInset = NotchShelfAnimationLayout.topSafeInset(for: screen)

        if let panel = floatingWindow {
            if let screen {
                panel.setFrame(NotchShelfAnimationLayout.expandedFrame(on: screen.frame), display: false)
            }
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        } else {
            let hostingView = FileShelfHostingView(
                rootView: NotchShelfView(viewModel: self, animatesPresentation: true)
            )
            hostingView.receiveFiles = { [weak self] urls in urls.forEach { self?.addFile(url: $0) } }
            hostingView.sizingOptions = []
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor
            hostingView.layer?.masksToBounds = true

            let size = Self.notchShelfSize
            let panel = NotchShelfPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.level = .statusBar
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isFloatingPanel = true
            panel.animationBehavior = .none
            panel.titlebarAppearsTransparent = true
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.contentView = hostingView
            panel.isMovableByWindowBackground = false
            if let screen {
                panel.setFrame(NotchShelfAnimationLayout.expandedFrame(on: screen.frame), display: false)
            }
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            floatingWindow = panel
        }

        let generation = animationGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.animationGeneration == generation, self.isShelfVisible else { return }
            let duration = InterfaceMotion.panelDuration(presenting: true, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            withAnimation(duration == 0 ? nil : .timingCurve(0.05, 0.7, 0.1, 1, duration: duration)) {
                self.isShelfExpanded = true
            }
        }
    }
}

extension FileStagingViewModel: NSSharingServiceDelegate {
    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        Task { @MainActor [weak self] in self?.finishSharing() }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        Task { @MainActor [weak self] in
            self?.sharingError = "隔空投送失败：\(error.localizedDescription)"
            self?.finishSharing()
        }
    }

    private func finishSharing() {
        isSharing = false
        sharingService = nil
        hoverState = NotchShelfHoverState()
    }
}
