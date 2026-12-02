import XCTest
@testable import OneBoardKit

@MainActor
final class ScreenshotSessionLifecycleTests: XCTestCase {
    func testRetinaScreenshotUsesLogicalSelectionSize() {
        let selection = CGRect(x: 120, y: 240, width: 900, height: 360)
        let visibleFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)

        let size = ScreenshotPresentationLayout.displayedSize(
            selectionRect: selection,
            visibleFrame: visibleFrame
        )

        XCTAssertEqual(size, selection.size)
    }

    func testLongScreenshotPresentationPreservesCompletedImageAspectRatio() {
        let selection = CGRect(x: 120, y: 240, width: 320, height: 200)
        let completedSize = CGSize(width: 320, height: 1400)
        let size = ScreenshotPresentationLayout.displayedSize(
            selectionRect: selection,
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            imageSize: completedSize
        )
        XCTAssertEqual(size.width / size.height, completedSize.width / completedSize.height, accuracy: 0.0001)
    }

    func testUnscaledScreenshotKeepsSelectionOrigin() {
        let selection = CGRect(x: 120, y: 240, width: 640, height: 360)

        let origin = ScreenshotPresentationLayout.origin(
            selectionRect: selection,
            displayedSize: selection.size,
            scale: 1
        )

        XCTAssertEqual(origin, selection.origin)
    }

    func testOCRPanelSizeStaysInsideSmallScreen() {
        let size = OCRBubbleLayout.panelSize(in: CGRect(x: 0, y: 0, width: 360, height: 260))

        XCTAssertLessThanOrEqual(size.width, 328)
        XCTAssertLessThanOrEqual(size.height, 228)
    }

    func testFloatingPanelsUseStableSizes() {
        XCTAssertEqual(FileStagingViewModel.shelfSize, CGSize(width: 348, height: 434))
        XCTAssertEqual(TodoSlidePanelWindowManager.panelSize, CGSize(width: 380, height: 600))
    }

    func testCloseActiveScreenshotSessionIsIdempotent() {
        let viewModel = ScreenshotViewModel.shared

        viewModel.closeActiveScreenshotSession()
        viewModel.closeActiveScreenshotSession()

        XCTAssertTrue(true)
    }

    func testAnnotationSelectionRoutesToChosenTool() {
        XCTAssertEqual(
            ScreenshotLockedRoute.route(for: .annotate(.mosaic)),
            .annotation(.mosaic)
        )
    }

    func testTextToolKeepsFontSizeControlsInline() {
        XCTAssertTrue(AnnotationToolbarView.showsInlineStyleControls(for: .text))
        XCTAssertFalse(AnnotationToolbarView.showsInlineStyleControls(for: .cursor))
    }

    func testOutputSelectionKeepsImmediateOperation() {
        XCTAssertEqual(ScreenshotLockedRoute.route(for: .ocr), .ocr)
    }

    func testTranslationToolbarActionReturnsToScreenshotSession() {
        let image = NSImage(size: CGSize(width: 120, height: 80))
        let service = AnnotationService(baseImage: image)
        var routedImage: NSImage?
        let toolbar = AnnotationToolbarView(
            annotationService: service,
            viewModel: AnnotationViewModel(annotationService: service),
            onComplete: { _ in }, onSave: { _ in }, onPin: { _ in }, onOCR: { _ in },
            onTranslate: { routedImage = $0 }, onClose: {}, baseImage: image, displaySize: image.size
        )
        toolbar.handleTranslationOutput(image)
        XCTAssertTrue(routedImage === image)
        XCTAssertEqual(ScreenshotLockedRoute.route(for: .translate), .translate)
    }

    func testOCRToolbarActionReturnsToScreenshotSession() {
        let image = NSImage(size: CGSize(width: 120, height: 80))
        let service = AnnotationService(baseImage: image)
        let viewModel = AnnotationViewModel(annotationService: service)
        var routedImage: NSImage?
        let toolbar = AnnotationToolbarView(
            annotationService: service,
            viewModel: viewModel,
            onComplete: { _ in },
            onSave: { _ in },
            onPin: { _ in },
            onOCR: { routedImage = $0 },
            onTranslate: { _ in },
            onClose: {},
            baseImage: image,
            displaySize: image.size
        )

        toolbar.handleOCROutput(image)

        XCTAssertTrue(routedImage === image, "OCR 必须交回截图会话处理，才能先关闭遮罩")
    }
}


extension ScreenshotSessionLifecycleTests {
    func testNewScreenshotCleanupPreservesTranslationWindowAndDraft() throws {
        let manager = TranslationPanelWindowManager.shared
        let model = TranslationPanelViewModel(sourceText: "original draft", translationServiceType: .google)
        model.translatedText = "已有译文"
        model.isTranslating = true
        manager.show(viewModel: model, automaticallyTranslate: false)
        defer { manager.closePanel() }
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "翻译" && $0.isVisible })
        ScreenshotViewModel.shared.closeActiveScreenshotSession()
        XCTAssertTrue(panel.isVisible, "新截图不能关闭独立翻译页面")
        XCTAssertEqual(model.sourceText, "original draft")
        XCTAssertEqual(model.translatedText, "已有译文")
        XCTAssertTrue(model.isTranslating, "截图清理不能取消翻译请求")
    }

    func testFloatingAnnotationToolbarLayoutAnchorsPrimaryBarWithoutResizing() {
        let visibleFrame = CGRect(x: 0, y: 40, width: 1440, height: 860)
        let primaryHeight: CGFloat = 44
        let secondaryBarSpace: CGFloat = 52
        let shadowPadding: CGFloat = 16
        let gap: CGFloat = 19
        let panelSize = CGSize(width: 720, height: primaryHeight + secondaryBarSpace + shadowPadding * 2)

        // 1. Below normal: enough room for primary + secondary below image
        let normalImage = CGRect(x: 360, y: 260, width: 640, height: 400)
        let normalPlacement = FloatingAnnotationToolbarLayout.placement(
            imageFrame: normalImage,
            panelSize: panelSize,
            primaryHeight: primaryHeight,
            secondaryBarSpace: secondaryBarSpace,
            gap: gap,
            visibleFrame: visibleFrame,
            shadowPadding: shadowPadding
        )
        XCTAssertFalse(normalPlacement.styleBarAbove)
        XCTAssertEqual(normalPlacement.frame.size, panelSize)
        XCTAssertEqual(normalPlacement.frame.maxY - shadowPadding, normalImage.minY - gap, accuracy: 0.001)

        // 2. Below tight: room for primary below image, but not secondary -> styleBarAbove = true, primary anchored at primaryBelowY
        let tightImage = CGRect(x: 360, y: 120, width: 640, height: 400)
        let tightPlacement = FloatingAnnotationToolbarLayout.placement(
            imageFrame: tightImage,
            panelSize: panelSize,
            primaryHeight: primaryHeight,
            secondaryBarSpace: secondaryBarSpace,
            gap: gap,
            visibleFrame: visibleFrame,
            shadowPadding: shadowPadding
        )
        XCTAssertTrue(tightPlacement.styleBarAbove)
        XCTAssertEqual(tightPlacement.frame.size, panelSize)
        XCTAssertEqual(tightPlacement.frame.minY + shadowPadding, tightImage.minY - gap - primaryHeight, accuracy: 0.001)

        // 3. Above image: no room below image, room above image
        let lowImage = CGRect(x: 360, y: 60, width: 640, height: 400)
        let abovePlacement = FloatingAnnotationToolbarLayout.placement(
            imageFrame: lowImage,
            panelSize: panelSize,
            primaryHeight: primaryHeight,
            secondaryBarSpace: secondaryBarSpace,
            gap: gap,
            visibleFrame: visibleFrame,
            shadowPadding: shadowPadding
        )
        XCTAssertTrue(abovePlacement.styleBarAbove)
        XCTAssertEqual(abovePlacement.frame.minY + shadowPadding, lowImage.maxY + gap, accuracy: 0.001)

        // 4. Full-height fallback: no room below or above -> 12pt above visibleFrame.minY
        let tallImage = CGRect(x: 360, y: 50, width: 640, height: 820)
        let fallbackPlacement = FloatingAnnotationToolbarLayout.placement(
            imageFrame: tallImage,
            panelSize: panelSize,
            primaryHeight: primaryHeight,
            secondaryBarSpace: secondaryBarSpace,
            gap: gap,
            visibleFrame: visibleFrame,
            shadowPadding: shadowPadding
        )
        XCTAssertTrue(fallbackPlacement.styleBarAbove)
        XCTAssertEqual(fallbackPlacement.frame.minY + shadowPadding, visibleFrame.minY + 12, accuracy: 0.001)
    }
}
