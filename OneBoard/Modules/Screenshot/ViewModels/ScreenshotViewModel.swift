import SwiftUI
import AppKit
import ApplicationServices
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

    private let captureService = ScreenshotCaptureService()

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
        guard await PermissionManager.shared.checkScreenRecordingPermissionLive() else {
            AppLogger.screenshot.warning("[ScreenshotViewModel] 缺少屏幕录制权限，无法截图")
            if BasicInteractionRuntime.role == .screenshot {
                BasicInteractionRuntime.requestScreenRecordingFromHost()
            } else {
                PermissionManager.shared.promptScreenRecordingPermission()
            }
            return
        }
        NSApp.keyWindow?.makeFirstResponder(nil)
        resetRecognitionState()
        closeActiveScreenshotSession()
        // WindowServer 合成是异步的。等待旧标注窗口真正离开屏幕后再抓取，
        // 否则连续截图时全屏图里会残留上一张窗口的模糊帧。
        await Task.yield()
        try? await Task.sleep(nanoseconds: 80_000_000)
        guard let result = await captureService.captureRegion() else {
            AppLogger.screenshot.error("[ScreenshotViewModel] 截图取消或失败")
            return
        }
        capturedImage = result.image
        switch ScreenshotLockedRoute.route(for: result.action) {
        case .annotation(let tool):
            showAnnotationWindow(result: result, initialTool: tool)
        case .copy:
            copyToClipboard(result.image)
            recordHistory(
                baseImage: result.baseImage ?? result.image,
                renderedImage: result.image,
                displaySize: result.displaySize ?? result.selectionRect.size,
                layers: result.layers,
                isLongScreenshot: result.isLongScreenshot,
                sourceAction: "复制"
            )
        case .save:
            saveRenderedImageToDesktop(result.image)
            recordHistory(
                baseImage: result.baseImage ?? result.image,
                renderedImage: result.image,
                displaySize: result.displaySize ?? result.selectionRect.size,
                layers: result.layers,
                isLongScreenshot: result.isLongScreenshot,
                sourceAction: "保存"
            )
        case .pin:
            pinToScreen(result.image, preferredFrame: result.selectionRect)
            recordHistory(
                baseImage: result.baseImage ?? result.image,
                renderedImage: result.image,
                displaySize: result.displaySize ?? result.selectionRect.size,
                layers: result.layers,
                isLongScreenshot: result.isLongScreenshot,
                sourceAction: "贴图"
            )
        case .ocr:
            presentOCR(image: result.image, relativeTo: result.selectionRect)
        case .translate:
            await performTranslation(on: result.image)
        case .longCapture:
            await captureLongScreenshot(from: result)
        }
    }

    private func captureLongScreenshot(from result: ScreenshotResult) async {
        isProcessing = true
        defer { isProcessing = false }
        guard let image = await LongScreenshotCaptureService().capture(initial: result.image, selectionRect: result.selectionRect) else { return }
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
        closeActiveScreenshotSession()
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

        let completeAndRecord: (NSImage, String) -> Void = { [weak self] rendered, actionName in
            guard let self else { return }
            self.recordHistory(
                existingID: self.editingHistoryRecordID,
                baseImage: image,
                renderedImage: rendered,
                displaySize: displaySize,
                layers: annotationService.layers,
                isLongScreenshot: result.isLongScreenshot,
                sourceAction: actionName
            )
        }

        // 图片窗口
        let hostingView = NSHostingView(
            rootView: AnnotationCanvasView(
                baseImage: image,
                displaySize: displaySize,
                annotationService: annotationService,
                viewModel: viewModel,
                onCopy: { [weak self] img in
                    self?.copyToClipboard(img)
                    completeAndRecord(img, "复制")
                },
                onSave: { [weak self] img in
                    self?.saveRenderedImageToDesktop(img)
                    completeAndRecord(img, "保存")
                },
                onPin: { [weak self] img in
                    self?.pinToScreen(img, preferredFrame: self?.annotationWindow?.frame)
                    completeAndRecord(img, "贴图")
                },
                onOCR: { [weak self] img in
                    guard let self else { return }
                    let frame = self.annotationWindow?.frame
                    self.closeActiveScreenshotSession()
                    self.presentOCR(image: img, relativeTo: frame)
                },
                onTranslate: { [weak self] img in
                    Task { await self?.performTranslation(on: img) }
                },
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
        NSApp.activate(ignoringOtherApps: true)
        imageWindow.makeKeyAndOrderFront(nil)

        self.annotationWindow = imageWindow

        // 工具栏独立悬浮窗：固定外框高度，仅在内部锚定主工具栏，避免点击标注切换样式条时窗口抖动闪烁
        let shadowPadding: CGFloat = 16
        let secondaryBarSpace: CGFloat = 52
        let makeToolbarView: (Bool) -> AnnotationToolbarView = { styleBarAbove in
            AnnotationToolbarView(
                annotationService: annotationService,
                viewModel: viewModel,
                onToolSelected: nil,
                onComplete: { [weak self] img in
                    self?.copyToClipboard(img)
                    completeAndRecord(img, "复制")
                    self?.closeActiveScreenshotSession()
                },
                onSave: { [weak self] img in
                    self?.saveRenderedImageToDesktop(img)
                    completeAndRecord(img, "保存")
                },
                onPin: { [weak self] img in
                    self?.pinToScreen(img, preferredFrame: self?.annotationWindow?.frame)
                    completeAndRecord(img, "贴图")
                },
                onOCR: { [weak self] img in
                    guard let self else { return }
                    let frame = self.annotationWindow?.frame
                    self.closeActiveScreenshotSession()
                    self.presentOCR(image: img, relativeTo: frame)
                },
                onTranslate: { [weak self] img in
                    Task { await self?.performTranslation(on: img) }
                },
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

    func closeActiveScreenshotSession() {
        captureService.closeOverlay()
        closeAnnotationWindows()
        OCRBubbleWindowManager.shared.close()
        LiveTextOCRWindowManager.shared.close()
        AnnotationResultWindowManager.shared.close()
        // 翻译为独立工具窗口，新截图只清理截图会话，不关闭或取消翻译。
    }

    // MARK: - 操作

    func copyToClipboard(_ image: NSImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(image.pngData, forType: .png)
        AppLogger.screenshot.info("[ScreenshotViewModel] 截图已复制到剪贴板")
    }

    func saveToFile(_ image: NSImage) {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        savePanel.nameFieldStringValue = "截图_\(Date().shortDateString).png"
        savePanel.level = .screenSaver
        NSApp.activate(ignoringOtherApps: true)

        let response = savePanel.runModal()
        if response == .OK, let url = savePanel.url {
            try? image.pngData?.write(to: url)
            AppLogger.screenshot.info("[ScreenshotViewModel] 截图已保存到: \(url.path)")
        }
    }


    func saveRenderedImageToDesktop(_ image: NSImage, date: Date = Date()) {
        guard let data = image.pngData else {
            AppLogger.screenshot.error("[ScreenshotViewModel] PNG 数据生成失败")
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let fileName = "OneBoard Screenshot \(formatter.string(from: date)).png"
        let access = try? FolderAccessStore().resolve(.desktop)
        defer { withExtendedLifetime(access) {} }
        let desktopURL = access?.url ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop", isDirectory: true)
        let fileURL = desktopURL.appendingPathComponent(fileName)

        do {
            try data.write(to: fileURL, options: .atomic)
            AppLogger.screenshot.info("[ScreenshotViewModel] 截图已保存到桌面: \(fileURL.path)")
        } catch {
            AppLogger.screenshot.error("[ScreenshotViewModel] 保存到桌面失败: \(error)")
            saveToFile(image)
        }
    }
    func pinToScreen(_ image: NSImage, preferredFrame: NSRect? = nil) {
        let frame = preferredFrame ?? NSRect(x: 0, y: 0, width: image.size.width, height: image.size.height)
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let hostingView = PinnedScreenshotHostingView(image: image) { [weak self, weak panel] in
            panel?.close()
            if let panel {
                self?.pinnedWindows.removeAll { $0 === panel }
            }
        }
        // 初次挂载就提供截图逻辑尺寸，防止 hosting view 的理想尺寸参与缩放。
        hostingView.sizingOptions = []
        hostingView.frame = CGRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = hostingView
        panel.isMovableByWindowBackground = true
        if preferredFrame == nil {
            FloatingWindowManager.centerWindow(panel)
        }
        panel.makeKeyAndOrderFront(nil)
        pinnedWindows.append(panel)
    }

    // MARK: - OCR

    @MainActor
    func openImageFileFromFinder(_ url: URL, translate: Bool) {
        guard let image = NSImage(contentsOf: url) else {
            AppLogger.screenshot.warning("[ScreenshotViewModel] 无法读取图片文件: \(url.path)")
            return
        }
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
            text = try await recognizeText(in: image)
            ocrResult = text.isEmpty ? "未识别到文字" : text
        } catch {
            ocrResult = "OCR 识别失败: \(error.localizedDescription)"
            translationResult = "翻译失败: \(error.localizedDescription)"
            AppLogger.screenshot.error("[ScreenshotViewModel] 翻译前 OCR 失败: \(error)")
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

    /// 翻译当前前台应用中选中的文字
    func translateSelectedText() async {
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
            translate: { TranslationPanelWindowManager.shared.show(sourceText: $0) }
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

@MainActor
enum SelectedTextReader {
    private static var pending: (pid: pid_t?, id: UUID, task: Task<String, Never>)?

    static func readSelectedText() async -> String {
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let previous = pending {
            if previous.pid == sourcePID { return await previous.task.value }
            previous.task.cancel()
            _ = await previous.task.value
        }
        let readID = UUID()
        let task = Task { @MainActor in
            if let sourcePID, let direct = accessibilitySelection(pid: sourcePID) { return direct }
            // Option 快捷键仍按住时发送 Cmd+C，在部分应用会被识别成 Option+Cmd+C。
            let until = Date().addingTimeInterval(1)
            while !NSEvent.modifierFlags.intersection([.option, .command, .control, .shift]).isEmpty {
                guard Date() < until, !Task.isCancelled else { return "" }
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID else { return "" }
            return await PasteboardMonitor.shared.performIgnoringChanges {
                await copySelectedText(sendCopy: { sendCopyShortcut(to: sourcePID) })
            }
        }
        pending = (sourcePID, readID, task)
        let text = await task.value
        if pending?.id == readID { pending = nil }
        return text
    }

    static func accessibilitySelection(pid: pid_t) -> String? {
        if pid == ProcessInfo.processInfo.processIdentifier,
           let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
            guard !(editor.delegate is NSSecureTextField) else { return "" }
            return (editor.string as NSString).substring(with: editor.selectedRange())
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let focused = unsafeBitCast(value, to: AXUIElement.self)
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(focused, kAXSubroleAttribute as CFString, &role)
        if role as? String == kAXSecureTextFieldSubrole { return "" }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXSelectedTextAttribute as CFString, &selected) == .success else { return nil }
        return selected as? String
    }

    static func copySelectedText(pasteboard: NSPasteboard = .general, sendCopy: (() -> Void)? = nil) async -> String {
        let snapshot = PasteboardSnapshot(pasteboard: pasteboard)
        pasteboard.clearContents()
        let clearedCount = pasteboard.changeCount
        if let sendCopy { sendCopy() } else { sendCopyShortcut(to: nil) }
        let until = Date().addingTimeInterval(1.2)
        while pasteboard.changeCount == clearedCount && Date() < until && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let copied = pasteboard.changeCount != clearedCount ? pasteboard.string(forType: .string) ?? "" : ""
        snapshot.restore(to: pasteboard)
        return copied
    }

    private static func sendCopyShortcut(to pid: pid_t?) {
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x08, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x08, keyDown: false) else { return }
        keyDown.flags = .maskCommand; keyUp.flags = .maskCommand
        if let pid { keyDown.postToPid(pid); keyUp.postToPid(pid) }
        else { keyDown.post(tap: .cghidEventTap); keyUp.post(tap: .cghidEventTap) }
    }
}

private struct PasteboardSnapshot {
    private let items: [NSPasteboardItem]

    init(pasteboard: NSPasteboard) {
        items = pasteboard.pasteboardItems?.map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                } else if let string = item.string(forType: type) {
                    copy.setString(string, forType: type)
                }
            }
            return copy
        } ?? []
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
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
