import SwiftUI
import AppKit
import ApplicationServices
import ImageIO
import UniformTypeIdentifiers
import Combine

/// 截图标注面板需要真正成为 key window，否则 SwiftUI TextField 会出现“看起来聚焦但无法输入”的问题。
private final class AnnotationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

enum ScreenshotPresentationLayout {
    static func displayedSize(selectionRect: CGRect, visibleFrame: CGRect, imageSize: CGSize? = nil) -> CGSize {
        // 原选区只提供逻辑宽度；完成后的长图高度必须按成图比例换算。
        // 普通 Retina 截图即使报告像素尺寸，也不会放大窗口。
        var selectedSize = selectionRect.size
        if let imageSize, imageSize.width > 0, imageSize.height > 0 {
            selectedSize.height = selectedSize.width * imageSize.height / imageSize.width
        }
        guard selectedSize.width > 0, selectedSize.height > 0 else { return .zero }
        let scale = min(
            visibleFrame.width * 0.9 / selectedSize.width,
            visibleFrame.height * 0.82 / selectedSize.height,
            1
        )
        return CGSize(width: selectedSize.width * scale, height: selectedSize.height * scale)
    }

    static func origin(selectionRect: CGRect, displayedSize: CGSize, scale: CGFloat) -> CGPoint {
        guard scale != 1 else { return selectionRect.origin }
        return CGPoint(
            x: selectionRect.midX - displayedSize.width / 2,
            y: selectionRect.midY - displayedSize.height / 2
        )
    }
}

enum FloatingAnnotationToolbarLayout {
    static func placement(
        imageFrame: CGRect,
        panelSize: CGSize,
        primaryHeight: CGFloat,
        secondaryBarSpace: CGFloat = 52,
        gap: CGFloat = 19,
        visibleFrame: CGRect,
        shadowPadding: CGFloat = 16
    ) -> (frame: CGRect, styleBarAbove: Bool) {
        var x = imageFrame.midX - panelSize.width / 2
        if panelSize.width + 16 <= visibleFrame.width {
            x = min(max(x, visibleFrame.minX + 8), visibleFrame.maxX - panelSize.width - 8)
        } else {
            x = visibleFrame.minX
        }

        let primaryBelowY = imageFrame.minY - gap - primaryHeight
        let styleBarAbove: Bool
        let y: CGFloat
        if primaryBelowY - secondaryBarSpace >= visibleFrame.minY {
            styleBarAbove = false
            y = (imageFrame.minY - gap + shadowPadding) - panelSize.height
        } else if primaryBelowY >= visibleFrame.minY {
            styleBarAbove = true
            y = primaryBelowY - shadowPadding
        } else if imageFrame.maxY + gap + primaryHeight + secondaryBarSpace <= visibleFrame.maxY {
            styleBarAbove = true
            y = imageFrame.maxY + gap - shadowPadding
        } else {
            styleBarAbove = true
            y = visibleFrame.minY + 12 - shadowPadding
        }

        return (CGRect(origin: CGPoint(x: x, y: y), size: panelSize), styleBarAbove)
    }
}

private struct FloatingAnnotationToolbarContainer: View {
    let styleBarAbove: Bool
    let innerHeight: CGFloat
    let shadowPadding: CGFloat
    let content: AnnotationToolbarView

    var body: some View {
        content
            .frame(
                maxWidth: .infinity,
                minHeight: innerHeight,
                maxHeight: innerHeight,
                alignment: styleBarAbove ? .bottom : .top
            )
            .padding(.vertical, shadowPadding)
            .transaction { $0.animation = nil }
    }
}

/// 串行编码与写盘。自动保存使用排他创建，用户在另存为面板确认的目标才允许原子替换。
actor ScreenshotPNGWriter {
    func encode(_ image: CGImage) throws -> Data {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return buffer as Data
    }

    func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
    }

    func saveOnDesktop(_ data: Data, date: Date) throws {
        let directory = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        _ = try Self.writeDesktopPNG(data, to: directory, date: date)
    }

    static func writeDesktopPNG(_ data: Data, to directory: URL, date: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "OneBoard Screenshot \(formatter.string(from: date))"
        for index in 1...100 {
            let suffix = index == 1 ? "" : " (\(index))"
            let url = directory.appendingPathComponent("\(name)\(suffix).png")
            do {
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
        let url = directory.appendingPathComponent("\(name) \(UUID().uuidString).png")
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }
}

/// 截图模块 ViewModel
@MainActor
final class ScreenshotViewModel: ObservableObject {
    static let shared = ScreenshotViewModel()

    @Published var capturedImage: NSImage?
    @Published var annotatedImage: NSImage?
    @Published var ocrResult: String = ""
    @Published var translationResult: String = ""
    @Published var isProcessing: Bool = false
    @Published var pinnedWindows: [NSWindow] = []
    private var pinnedEditor: PinnedScreenshotEditor?

    private let captureService = ScreenshotCaptureService()
    private var activeLongCapture: LongScreenshotCaptureService?
    private let pngWriter = ScreenshotPNGWriter()
    private var pendingWrites = 0
    private var captureExternalApplication: NSRunningApplication?

    /// 截图窗口（含图片和标注）
    private var annotationWindow: NSPanel?
    /// 工具栏独立悬浮窗
    private var toolbarPanel: NSPanel?
    /// 工具栏跟随用的 frame 观察
    private var windowFrameObserver: NSKeyValueObservation?
    /// 当前会话是否正在编辑某条历史截图
    private var editingHistoryRecordID: UUID?
    private var activeBaseImage: NSImage?
    private var activeIsLongScreenshot: Bool = false

    private init() {}

    // MARK: - 截图流程

    /// 开始截图（快捷键触发）
    func startCapture() async {
        let granted = await PermissionManager.shared.checkScreenRecordingPermissionLive()
        guard !Task.isCancelled else { return }
        guard granted else {
            AppLogger.screenshot.warning("[ScreenshotViewModel] 缺少屏幕录制权限，无法截图")
            PermissionManager.shared.promptScreenRecordingPermission()
            return
        }
        NSApp.keyWindow?.makeFirstResponder(nil)
        resetRecognitionState()
        closeActiveScreenshotSession(restoreFocus: false)
        captureExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        guard let result = await captureService.captureRegion() else {
            AppLogger.screenshot.error("[ScreenshotViewModel] 截图取消或失败")
            return
        }
        guard !Task.isCancelled else { return }
        capturedImage = result.action == .pin ? nil : result.image
        switch ScreenshotLockedRoute.route(for: result.action) {
        case .annotation(let tool):
            showAnnotationWindow(result: result, initialTool: tool)
        case .copy, .save, .pin:
            outputScreenshot(result)
        case .ocr:
            presentOCR(image: result.image, relativeTo: result.selectionRect)
        case .translate:
            await performTranslation(on: result.image)
        case .longCapture:
            await captureLongScreenshot(from: result)
        }
    }

    private func captureLongScreenshot(from result: ScreenshotResult) async {
        let service = LongScreenshotCaptureService()
        activeLongCapture = service
        isProcessing = true
        let image = await service.capture(initial: result.image, selectionRect: result.selectionRect)
        guard activeLongCapture === service else { return }
        activeLongCapture = nil
        isProcessing = false
        guard let image, !Task.isCancelled else { return }
        capturedImage = image
        showAnnotationWindow(
            result: ScreenshotResult(image: image, selectionRect: result.selectionRect, baseImage: image, isLongScreenshot: true),
            initialTool: .cursor
        )
    }

    @MainActor
    func openHistoryRecordForEditing(_ record: ScreenshotHistoryRecord) {
        guard let baseImage = ScreenshotHistoryStore.shared.baseImage(for: record) else { return }
        resetRecognitionState()
        closeActiveScreenshotSession(restoreFocus: false)
        captureExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let targetSize = record.displaySize
        let origin = CGPoint(
            x: screenFrame.midX - targetSize.width / 2,
            y: screenFrame.midY - targetSize.height / 2 + 40
        )
        let selectionRect = CGRect(origin: origin, size: targetSize)
        let result = ScreenshotResult(
            image: baseImage,
            selectionRect: selectionRect,
            baseImage: baseImage,
            layers: record.layers.map { $0.toAnnotationLayer() },
            displaySize: targetSize,
            isLongScreenshot: record.isLongScreenshot
        )
        showAnnotationWindow(
            result: result,
            initialTool: .cursor,
            editingHistoryID: record.id
        )
    }

    /// 显示标注窗口（图片窗口 + 独立工具栏）
    private func showAnnotationWindow(
        result: ScreenshotResult,
        initialTool: AnnotationTool,
        editingHistoryID: UUID? = nil
    ) {
        let image = result.baseImage ?? result.image
        let selectionRect = result.selectionRect
        self.editingHistoryRecordID = editingHistoryID
        self.activeBaseImage = image
        self.activeIsLongScreenshot = result.isLongScreenshot

        let annotationService = AnnotationService(baseImage: image)
        // 默认选中红色
        annotationService.selectedColor = .systemRed
        annotationService.selectedTool = initialTool
        if !result.layers.isEmpty {
            annotationService.restoreLayersWithUndoHistory(result.layers)
        }
        let viewModel = AnnotationViewModel(annotationService: annotationService)

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(selectionRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? .zero
        let visibleFrame = screen?.visibleFrame ?? screenFrame
        // NSImage 在 Retina 屏幕上可能报告像素尺寸；窗口必须使用框选区域的逻辑点尺寸。
        let displayedSize = ScreenshotPresentationLayout.displayedSize(
            selectionRect: selectionRect,
            visibleFrame: visibleFrame,
            imageSize: image.size
        )
        let scale = selectionRect.width > 0 ? displayedSize.width / selectionRect.width : 1
        let imageWinWidth = displayedSize.width
        let imageWinHeight = displayedSize.height

        // 工具栏作为独立悬浮窗，0.5cm 间距
        let toolbarGap: CGFloat = 19 // ~0.5cm
        let displaySize = CGSize(width: imageWinWidth, height: imageWinHeight)

        // 页面关闭或继续编辑后，异步保存仍记录点击时的历史 ID 和图层。
        let submit: (NSImage, ScreenshotSelectionAction) -> Bool = { [weak self] rendered, action in
            guard let self, let frame = self.annotationWindow?.frame else { return false }
            let output = ScreenshotResult(image: rendered, selectionRect: frame, action: action, baseImage: image,
                                          layers: annotationService.layers, displaySize: displaySize,
                                          isLongScreenshot: result.isLongScreenshot)
            return self.outputScreenshot(output, existingID: self.editingHistoryRecordID)
        }
        let pin: (NSImage) -> Void = { [weak self] image in
            if submit(image, .pin) { self?.closeActiveScreenshotSession() }
        }
        let translate: (NSImage) -> Void = { [weak self] image in
            self?.closeActiveScreenshotSession()
            Task { await self?.performTranslation(on: image) }
        }

        let recognizeInCanvas: (NSImage) -> Void = { [weak self, weak viewModel] image in
            guard let canvas = self?.annotationWindow?.contentView else { return }
            viewModel?.beginInlineOCR(image, in: canvas, frame: canvas.bounds)
        }

        // 图片窗口
        let hostingView = NSHostingView(
            rootView: AnnotationCanvasView(
                baseImage: image,
                displaySize: displaySize,
                annotationService: annotationService,
                viewModel: viewModel,
                onCopy: { _ = submit($0, .copy) },
                onSave: { _ = submit($0, .save) },
                onPin: pin,
                onOCR: recognizeInCanvas,
                onTranslate: translate,
                onClose: { [weak self] in
                    self?.closeActiveScreenshotSession()
                }
            )
        )

        let imageWindow = AnnotationPanel(
            contentRect: NSRect(x: 0, y: 0, width: imageWinWidth, height: imageWinHeight),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // 标注画布覆盖在仍保留的框选遮罩上，视觉上始终停留在原截图页面。
        imageWindow.level = NSWindow.Level(Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
        imageWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        imageWindow.isFloatingPanel = true
        imageWindow.hidesOnDeactivate = false
        imageWindow.backgroundColor = .clear
        imageWindow.isOpaque = false
        imageWindow.hasShadow = true
        imageWindow.contentView = hostingView
        imageWindow.isMovableByWindowBackground = false
        viewModel.setWindow(imageWindow)

        // 定位图片窗口在框选区域
        // 未缩放时严格复用框选区域的原点，避免完成截图的一瞬间图片跳动。
        let imageOrigin = ScreenshotPresentationLayout.origin(
            selectionRect: selectionRect,
            displayedSize: CGSize(width: imageWinWidth, height: imageWinHeight),
            scale: scale
        )
        imageWindow.setFrameOrigin(CGPoint(
            x: min(max(imageOrigin.x, visibleFrame.minX), visibleFrame.maxX - imageWinWidth),
            y: min(max(imageOrigin.y, visibleFrame.minY), visibleFrame.maxY - imageWinHeight)
        ))
        captureExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        self.annotationWindow = imageWindow
        PluginAuxiliaryWindowFocus.registerWindow(imageWindow, role: .referenceFloating, windowID: "ScreenshotAnnotationWindow")
        PluginAuxiliaryWindowFocus.beginPresentation(window: imageWindow, role: .referenceFloating, activateApp: true)

        // 工具栏独立悬浮窗：固定外框高度，仅在内部锚定主工具栏，避免点击标注切换样式条时窗口抖动闪烁
        let shadowPadding: CGFloat = 16
        let secondaryBarSpace: CGFloat = 52
        let makeToolbarView: (Bool) -> AnnotationToolbarView = { [weak self] styleBarAbove in
            AnnotationToolbarView(
                annotationService: annotationService,
                viewModel: viewModel,
                onToolSelected: nil,
                onComplete: { [weak self] img in
                    if submit(img, .copy) { self?.closeActiveScreenshotSession() }
                },
                onSave: { _ = submit($0, .save) },
                onPin: pin,
                onOCR: recognizeInCanvas,
                onTranslate: translate,
                onClose: { [weak self] in
                    self?.closeActiveScreenshotSession()
                },
                styleBarAbove: styleBarAbove,
                baseImage: image,
                displaySize: displaySize
            )
        }

        let measureService = AnnotationService(baseImage: image)
        let measureHosting = NSHostingView(
            rootView: AnnotationToolbarView(
                annotationService: measureService,
                viewModel: AnnotationViewModel(annotationService: measureService),
                onComplete: { _ in },
                onSave: { _ in },
                onPin: { _ in },
                onOCR: { _ in },
                onTranslate: { _ in },
                onClose: {},
                baseImage: image,
                displaySize: displaySize
            )
        )
        measureHosting.layoutSubtreeIfNeeded()
        let primarySize = measureHosting.fittingSize
        let primaryHeight = max(44, primarySize.height)
        let innerHeight = primaryHeight + secondaryBarSpace
        let panelSize = CGSize(
            width: max(primarySize.width + 32, imageWinWidth),
            height: innerHeight + shadowPadding * 2
        )

        let initialPlacement = FloatingAnnotationToolbarLayout.placement(
            imageFrame: imageWindow.frame,
            panelSize: panelSize,
            primaryHeight: primaryHeight,
            secondaryBarSpace: secondaryBarSpace,
            gap: toolbarGap,
            visibleFrame: visibleFrame,
            shadowPadding: shadowPadding
        )
        var currentStyleBarAbove = initialPlacement.styleBarAbove

        let toolbarHosting = NSHostingView(
            rootView: FloatingAnnotationToolbarContainer(
                styleBarAbove: currentStyleBarAbove,
                innerHeight: innerHeight,
                shadowPadding: shadowPadding,
                content: makeToolbarView(currentStyleBarAbove)
            )
        )

        let toolbarPanel = NSPanel(
            contentRect: initialPlacement.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // 工具栏 level 略高于图片窗口，确保可点击
        toolbarPanel.level = NSWindow.Level(Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)
        toolbarPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        toolbarPanel.isFloatingPanel = true
        toolbarPanel.hidesOnDeactivate = false
        toolbarPanel.backgroundColor = .clear
        toolbarPanel.isOpaque = false
        toolbarPanel.hasShadow = false
        toolbarPanel.contentView = toolbarHosting
        toolbarPanel.setFrame(initialPlacement.frame, display: true)

        toolbarPanel.orderFront(nil)
        // 确保工具栏在图片窗口之上（nonactivatingPanel 无法 makeKey，用 orderFrontRegardless）
        toolbarPanel.orderFrontRegardless()
        self.toolbarPanel = toolbarPanel

        // 监听图片窗口移动 → 工具栏跟随
        windowFrameObserver = imageWindow.observe(\.frame, options: [.new]) { [weak self] window, _ in
            Task { @MainActor [weak self] in
                guard let self, let toolbar = self.toolbarPanel else { return }
                let sf = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
                let nextPlacement = FloatingAnnotationToolbarLayout.placement(
                    imageFrame: window.frame,
                    panelSize: panelSize,
                    primaryHeight: primaryHeight,
                    secondaryBarSpace: secondaryBarSpace,
                    gap: toolbarGap,
                    visibleFrame: sf,
                    shadowPadding: shadowPadding
                )
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                defer { CATransaction.commit() }
                if nextPlacement.styleBarAbove != currentStyleBarAbove {
                    currentStyleBarAbove = nextPlacement.styleBarAbove
                    toolbarHosting.rootView = FloatingAnnotationToolbarContainer(
                        styleBarAbove: currentStyleBarAbove,
                        innerHeight: innerHeight,
                        shadowPadding: shadowPadding,
                        content: makeToolbarView(currentStyleBarAbove)
                    )
                }
                toolbar.setFrame(nextPlacement.frame, display: true)
            }
        }
    }

    private func recordHistory(
        existingID: UUID? = nil,
        baseImage: NSImage,
        renderedImage: NSImage,
        displaySize: CGSize,
        layers: [AnnotationLayer],
        isLongScreenshot: Bool,
        sourceAction: String
    ) {
        ScreenshotHistoryStore.shared.save(
            existingID: existingID,
            baseImage: baseImage,
            renderedImage: renderedImage,
            displaySize: displaySize,
            layers: layers,
            isLongScreenshot: isLongScreenshot,
            sourceAction: sourceAction
        )
    }

    private func closeAnnotationWindows() {
        windowFrameObserver?.invalidate()
        windowFrameObserver = nil
        editingHistoryRecordID = nil
        activeBaseImage = nil
        activeIsLongScreenshot = false
        annotationWindow?.makeFirstResponder(nil)
        annotationWindow?.close()
        annotationWindow = nil
        toolbarPanel?.close()
        toolbarPanel = nil
    }

    func closeActiveScreenshotSession(restoreFocus: Bool = true) {
        let hadSession = activeLongCapture != nil || annotationWindow != nil || toolbarPanel != nil || pinnedEditor != nil
        let previous = captureExternalApplication
        if restoreFocus {
            captureExternalApplication = nil
        }
        if let service = activeLongCapture {
            activeLongCapture = nil
            service.cancel()
            isProcessing = false
        }
        let oldAnnotationWindow = annotationWindow
        pinnedEditor?.close()
        pinnedEditor = nil
        captureService.closeOverlay()
        closeAnnotationWindows()
        OCRBubbleWindowManager.shared.close()
        LiveTextOCRWindowManager.shared.close(restoreFocus: false)
        AnnotationResultWindowManager.shared.close(restoreFocus: false)
        // 翻译为独立工具窗口，新截图只清理截图会话，不关闭或取消翻译。
        if let oldAnnotationWindow {
            PluginAuxiliaryWindowFocus.endPresentation(window: oldAnnotationWindow, restoreFocus: restoreFocus, previous: previous)
            PluginAuxiliaryWindowFocus.unregisterWindow(oldAnnotationWindow)
        } else if hadSession {
            PluginAuxiliaryWindowFocus.postDidClose(restoreFocus: restoreFocus, previous: previous)
        }
    }

    // MARK: - 操作

    @discardableResult
    func copyToClipboard(_ image: NSImage) -> Bool {
        guard let data = image.pngData else {
            AppLogger.screenshot.error("[ScreenshotViewModel] PNG 数据生成失败")
            NSSound.beep()
            return false
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setData(data, forType: .png) else {
            NSSound.beep()
            return false
        }
        AppLogger.screenshot.info("[ScreenshotViewModel] 截图已复制到剪贴板")
        return true
    }

    private func choosePNGDestination() -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "截图_\(Date().shortDateString).png"
        panel.level = NSWindow.Level(Int(CGWindowLevelForKey(.screenSaverWindow)) + 3)
        NotificationCenter.default.post(name: .oneBoardWillActivateAuxiliaryWindow, object: nil)
        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()
        if annotationWindow == nil {
            PluginAuxiliaryWindowFocus.postDidClose(restoreFocus: true, previous: captureExternalApplication)
        }
        return response == .OK ? panel.url : nil
    }

    private func showSaveError(_ error: Error) {
        AppLogger.screenshot.error("[ScreenshotViewModel] 保存截图失败: \(error)")
        let alert = NSAlert(error: error)
        alert.window.level = NSWindow.Level(Int(CGWindowLevelForKey(.screenSaverWindow)) + 3)
        alert.runModal()
    }

    /// 在主线程只获取不可变像素引用，避免 TIFF 中转和大图文件操作阻塞画布。
    @discardableResult
    private func savePNG(_ image: NSImage, chooseDestination: Bool = false, onSuccess: @escaping () -> Void = {}) -> Bool {
        guard pendingWrites < 4 else {
            NSSound.beep()
            return false
        }
        guard let pixels = (image.representations.first as? NSBitmapImageRep)?.cgImage
                ?? image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            showSaveError(CocoaError(.fileWriteUnknown))
            return false
        }
        let date = Date()
        let chosen = chooseDestination ? choosePNGDestination() : nil
        if chooseDestination && chosen == nil { return false }
        pendingWrites += 1
        Task { @MainActor in
            defer { pendingWrites -= 1 }
            do {
                let data = try await pngWriter.encode(pixels)
                if let chosen {
                    try await pngWriter.write(data, to: chosen)
                } else {
                    do {
                        try await pngWriter.saveOnDesktop(data, date: date)
                    } catch {
                        AppLogger.screenshot.error("[ScreenshotViewModel] 保存到桌面失败: \(error)")
                        guard let url = choosePNGDestination() else { return }
                        try await pngWriter.write(data, to: url)
                    }
                }
                AppLogger.screenshot.info("[ScreenshotViewModel] 截图已保存")
                onSuccess()
            } catch {
                showSaveError(error)
            }
        }
        return true
    }

    @discardableResult
    private func outputScreenshot(_ result: ScreenshotResult, replacing original: NSWindow? = nil,
                                  existingID: UUID? = nil) -> Bool {
        let record: (String) -> Void = { [weak self] action in
            self?.recordHistory(existingID: existingID, baseImage: result.baseImage ?? result.image,
                                renderedImage: result.image, displaySize: result.displaySize ?? result.selectionRect.size,
                                layers: result.layers, isLongScreenshot: result.isLongScreenshot, sourceAction: action)
        }
        switch result.action {
        case .copy:
            guard copyToClipboard(result.image) else { return false }
            record("复制")
        case .save:
            return savePNG(result.image) { record("保存") }
        case .pin:
            guard pinToScreen(result.image, preferredFrame: result.selectionRect, baseImage: result.baseImage,
                              layers: result.layers, isLongScreenshot: result.isLongScreenshot, replacing: original) else { return false }
            record("贴图")
        default:
            return false
        }
        return true
    }

    @discardableResult
    func pinToScreen(_ image: NSImage, preferredFrame: NSRect? = nil, baseImage: NSImage? = nil,
                     layers: [AnnotationLayer] = [], isLongScreenshot: Bool = false, replacing original: NSWindow? = nil) -> Bool {
        let frame = preferredFrame ?? CGRect(origin: .zero, size: image.size)
        let panel = original ?? NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
        guard let document = PinnedScreenshotDocument(image: image, baseImage: baseImage, layers: layers,
                                                       displaySize: frame.size, isLongScreenshot: isLongScreenshot) else {
            original?.orderFrontRegardless()
            NSSound.beep()
            return false
        }
        let hostingView = PinnedScreenshotHostingView(document: document) { [weak self, weak panel] action in
            guard let self, let panel else { return }
            switch action {
            case .copy: self.copyToClipboard(document.image)
            case .saveAs: self.savePNG(document.image, chooseDestination: true)
            case .edit: self.editPinnedScreenshot(panel, document: document)
            case .close:
                panel.close()
                panel.contentView = nil
                self.pinnedWindows.removeAll { $0 === panel }
            case .shadow: break // 由贴图窗口切换
            }
        }
        hostingView.sizingOptions = []
        hostingView.frame = CGRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]
        if let original {
            original.setFrame(frame, display: false)
        } else {
            panel.animationBehavior = .none
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            (panel as? NSPanel)?.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.isMovableByWindowBackground = true
            pinnedWindows.append(panel)
        }
        panel.contentView = hostingView
        if preferredFrame == nil { FloatingWindowManager.centerWindow(panel) }
        panel.orderFrontRegardless()
        return true
    }

    private func editPinnedScreenshot(_ window: NSWindow, document: PinnedScreenshotDocument) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        closeActiveScreenshotSession()
        let editor = PinnedScreenshotEditor(original: window, document: document,
                                            screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
        pinnedEditor = editor
        editor.overlay.onCancel = { [weak self, weak editor] in
            guard let self, let editor, self.pinnedEditor === editor else { return }
            self.pinnedEditor = nil
            editor.close()
        }
        editor.overlay.onConfirmPayload = { [weak self, weak editor] image, rect, action, base, layers in
            guard let self, let editor, self.pinnedEditor === editor else { return }
            self.pinnedEditor = nil
            editor.close(restore: action != .pin)
            let result = ScreenshotResult(image: image, selectionRect: rect, action: action,
                                          baseImage: base, layers: layers, displaySize: rect.size,
                                          isLongScreenshot: document.isLongScreenshot)
            switch action {
            case .copy, .save, .pin:
                self.outputScreenshot(result, replacing: editor.original)
            case .translate:
                Task { [weak self] in await self?.performTranslation(on: image) }
            case .ocr:
                self.presentOCR(image: image, relativeTo: rect)
            case .annotate, .longCapture: break
            }
        }
        editor.show()
    }

    // MARK: - OCR

    @MainActor
    func openImageFileFromFinder(_ url: URL, translate: Bool) {
        guard let image = NSImage(contentsOf: url) else {
            AppLogger.screenshot.warning("[ScreenshotViewModel] 无法读取图片文件: \(url.path)")
            return
        }
        captureExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        PluginAuxiliaryWindowFocus.postWillActivate()
        NSApp.activate(ignoringOtherApps: true)
        if translate {
            Task { [weak self] in
                await self?.performTranslation(on: image)
            }
        } else {
            presentOCR(image: image, relativeTo: nil)
        }
    }

    @MainActor
    private func presentOCR(image: NSImage, relativeTo frame: NSRect?) {
        if LiveTextOCRWindowManager.supportsLiveText {
            let sessionID = LiveTextOCRWindowManager.shared.show(image: image, relativeTo: frame)
            Task { [weak self] in
                guard let self else { return }
                await self.performOCR(on: image)
                if let sessionID {
                    LiveTextOCRWindowManager.shared.updateFallbackText(self.ocrResult, sessionID: sessionID)
                }
            }
        } else {
            Task { [weak self] in
                guard let self else { return }
                await self.performOCR(on: image)
                LiveTextOCRWindowManager.shared.show(image: image, relativeTo: frame, fallbackText: self.ocrResult)
            }
        }
    }

    func performOCR(on image: NSImage) async {
        isProcessing = true
        ocrResult = ""
        defer { isProcessing = false }

        do {
            let recognizedText = try await recognizeText(in: image)
            if recognizedText.isEmpty {
                ocrResult = "未识别到文字"
            } else {
                ocrResult = recognizedText
            }
            AppLogger.screenshot.info("[ScreenshotViewModel] OCR 完成: \(self.ocrResult.prefix(50))...")
        } catch {
            ocrResult = "OCR 识别失败: \(error.localizedDescription)"
            AppLogger.screenshot.error("[ScreenshotViewModel] OCR 失败: \(error)")
        }
    }

    // MARK: - 翻译

    func performTranslation(on image: NSImage) async {
        isProcessing = true
        ocrResult = ""
        translationResult = ""
        defer { isProcessing = false }

        let text: String
        do {
            let language = UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.ocrLanguage) ?? "zh-Hans"
            let ocrService = OCRServiceFactory.create()
            text = try await ocrService.recognizeTextForTranslation(in: image, language: language)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            ocrResult = text.isEmpty ? "未识别到文字" : text
        } catch {
            ocrResult = "OCR 识别失败: \(error.localizedDescription)"
            translationResult = "翻译失败: \(error.localizedDescription)"
            AppLogger.screenshot.error("[ScreenshotViewModel] 翻译前 OCR 失败: \(error)")
            AnnotationResultWindowManager.shared.show(title: L10n.tr("翻译"), text: translationResult)
            return
        }

        guard !text.isEmpty else {
            translationResult = "没有可翻译的文字"
            AnnotationResultWindowManager.shared.show(
                title: "翻译",
                text: translationResult,
                relativeTo: annotationWindow?.frame
            )
            return
        }

        TranslationPanelWindowManager.shared.show(
            sourceText: text,
            relativeTo: annotationWindow?.frame
        )
    }

    /// 翻译当前前台应用中选中的文字（焦点在翻译窗内或无新选区且已打开时则收起）
    func translateSelectedText() async {
        if TranslationPanelWindowManager.shared.isKeyWindow {
            TranslationPanelWindowManager.shared.closePanel(restoreFocus: true)
            return
        }
        isProcessing = true
        ocrResult = ""
        translationResult = ""
        defer { isProcessing = false }

        await SelectedTextTranslation.run(
            hasPermission: PermissionManager.shared.hasAccessibilityPermission,
            requestPermission: { PermissionManager.shared.promptAccessibilityPermission() },
            readText: { [self] in
                if let text = await readSelectedTextViaAccessibility(), !text.isEmpty { return text }
                return await SelectedTextReader.readSelectedText()
            },
            translate: {
                guard !Task.isCancelled else { return }
                if $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   TranslationPanelWindowManager.shared.isVisible {
                    TranslationPanelWindowManager.shared.closePanel(restoreFocus: true)
                    return
                }
                TranslationPanelWindowManager.shared.show(sourceText: $0)
            }
        )
    }

    /// 通过辅助功能 API 读取前台应用选中的文字
    private func readSelectedTextViaAccessibility() async -> String? {
        await withCheckedContinuation { continuation in
            let systemWide = AXUIElementCreateSystemWide()
            var focusedApp: CFTypeRef?
            AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &focusedApp)

            guard let app = focusedApp else {
                continuation.resume(returning: nil)
                return
            }

            var focusedElement: CFTypeRef?
            // AXUIElementCopyAttributeValue 返回的 CFTypeRef 在成功时总是 AXUIElement 类型
            AXUIElementCopyAttributeValue(app as! AXUIElement, kAXFocusedUIElementAttribute as CFString, &focusedElement)

            guard let element = focusedElement else {
                continuation.resume(returning: nil)
                return
            }

            var selectedText: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSelectedTextAttribute as CFString, &selectedText)

            if result == .success, let text = selectedText as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                continuation.resume(returning: text.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                continuation.resume(returning: nil)
            }
        }
    }

    private func resetRecognitionState() {
        ocrResult = ""
        translationResult = ""
    }

    private func recognizeText(in image: NSImage) async throws -> String {
        let language = UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.ocrLanguage) ?? "zh-Hans"
        let ocrService = OCRServiceFactory.create()
        return try await ocrService.recognizeText(in: image, language: language)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

}

/// 无权限先引导；没有选区不打开翻译窗口，也不显示失败提示。
@MainActor
enum SelectedTextTranslation {
    static func run(hasPermission: Bool, requestPermission: () -> Void,
                    readText: () async -> String, translate: (String) -> Void) async {
        guard hasPermission else { requestPermission(); return }
        let text = await readText().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        translate(text)
    }
}
