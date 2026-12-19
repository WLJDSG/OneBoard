import AppKit
import VisionKit

private struct InlineOCRCheckFailure: Error, CustomStringConvertible {
    let description: String
}

/// 只用合成文字、屏外窗口和私有剪贴板，不截屏、不改用户剪贴板。
@MainActor
func checkInlineOCR() async throws {
    func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw InlineOCRCheckFailure(description: message) }
    }
    let frame = CGRect(x: -16000, y: -16000, width: 1000, height: 560)
    let rect = CGRect(x: 125, y: 170, width: 740, height: 220)
    let sample = NSImage(size: frame.size, flipped: false) { bounds in
        NSColor.white.setFill()
        bounds.fill()
        ("ONEBOARD COPY" as NSString).draw(at: CGPoint(x: 180, y: 235), withAttributes: [
            .font: NSFont.systemFont(ofSize: 64, weight: .medium), .foregroundColor: NSColor.black
        ])
        return true
    }
    let panel = ScreenshotOverlayPanel(screenFrame: frame)
    let view = ScreenshotOverlayContentView(screenshot: sample, eventManager: OverlayEventManager())
    let clipboard = NSPasteboard.withUniqueName()
    defer {
        view.annotationViewModel?.endInlineOCR()
        view.eventManager.cleanup()
        clipboard.releaseGlobally()
        panel.close()
    }
    var finished = false
    view.onConfirm = { _, _, _ in finished = true }
    view.onCancel = { finished = true }
    view.frame = CGRect(origin: .zero, size: frame.size)
    panel.contentView = view
    panel.setFrame(frame, display: false)
    panel.orderFrontRegardless()
    panel.makeKey()
    view.selectionModel = ScreenshotSelectionModel(rect: rect)
    view.magnifierDismissed = true
    view.showSelectionToolbarIfNeeded()
    guard let model = view.annotationViewModel, let toolbar = view.selectionToolbarView,
          let crop = view.croppedImage(for: rect) else {
        throw InlineOCRCheckFailure(description: "Failed to make the OCR selection")
    }
    let toolbarFrame = toolbar.frame
    let originalFrame = panel.frame
    toolbar.rootView.handleOCROutput(crop)
    guard let inline = model.inlineOCR else {
        throw InlineOCRCheckFailure(description: "OCR closed the original overlay")
    }
    try require(!finished && !view.hasFinished && inline.window === panel && inline.frame == rect,
                "OCR must use the existing selection, without completing the capture")
    try require(panel.frame == originalFrame && toolbar.frame == toolbarFrame && view.selectionModel.phase == .adjusting,
                "OCR moved the toolbar or locked an adjustable selection")
    let rightClick = NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: rect.midX, y: rect.midY),
        modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
        eventNumber: 1, clickCount: 1, pressure: 1)!
    try require(view.shouldIgnoreRightClickCancel(for: rightClick), "Right click would cancel OCR")
    func key(_ character: String, _ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: character,
            charactersIgnoringModifiers: character, isARepeat: false, keyCode: keyCode)!
    }
    if ImageAnalyzer.isSupported {
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while inline.textForAction.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let host = inline.subviews.compactMap({ $0 as? LiveTextHostNSView }).first else {
            throw InlineOCRCheckFailure(description: "Synthetic text did not produce Live Text results")
        }
        view.layoutSubtreeIfNeeded()
        // 图中白底黑字位于选区左侧、纵向居中。验证该处确实由 VisionKit 接管拖动。
        let overlay = host.overlayView
        let hasInteractiveText = stride(from: 70, through: 540, by: 12).contains { x in
            let point = CGPoint(x: rect.minX + CGFloat(x), y: rect.midY)
            let local = overlay.convert(point, from: view)
            guard overlay.analysisHasText(at: local), let hit = view.hitTest(point) else { return false }
            return hit === overlay || hit.isDescendant(of: overlay)
        }
        try require(hasInteractiveText, "VisionKit cannot receive drags on the recognized text")
        let text = overlay.text
        // VisionKit 会将英文单词内的范围扩到整个词。明确选择第一个单词，断言第二个词没有被复制。
        guard let part = text.split(whereSeparator: { $0.isWhitespace }).first, part.count < text.count,
              text[part.endIndex...].contains(where: { !$0.isWhitespace }) else {
            throw InlineOCRCheckFailure(description: "Live Text did not recognize two words")
        }
        overlay.selectedRanges = [part.startIndex..<part.endIndex]
        try require(overlay.selectedText == String(part), "Expected an exact single-word selection")
        try require(model.handleInlineOCREvent(key("c", 8, .command), pasteboard: clipboard)
                    && clipboard.string(forType: .string) == String(part), "Command-C did not copy only selected text")
        try require(inline.copyMenu().numberOfItems == 2, "Right click must allow selection and full copy")
        try require(model.handleInlineOCREvent(key("a", 0, .command)) && inline.selectedText == text,
                    "Command-A did not select all recognized text")
        overlay.resetSelection()
        try require(model.handleInlineOCREvent(key("c", 8, .command), pasteboard: clipboard)
                    && clipboard.string(forType: .string) == String(part), "No selection must not overwrite the pasteboard")
        inline.finishTextDrag(from: CGPoint(x: 78, y: 110), to: CGPoint(x: 186, y: 110), image: crop)
        let selectionDeadline = ContinuousClock.now.advanced(by: .seconds(4))
        while inline.selectedText.isEmpty && ContinuousClock.now < selectionDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        try require(inline.selectedText == String(part), "A coalesced drag did not select just the first word")
    }
    NSApp.sendEvent(key("\u{1b}", 53))
    try require(!finished && model.inlineOCR == nil && inline.superview == nil && view.selectionRect == rect,
                "Escape must leave OCR without losing the selection")

    view.beginInlineAnnotation()
    model.annotationService.addRectangle(CGRect(x: 12, y: 10, width: 90, height: 34))
    let ids = model.annotationService.layers.map(\.id)
    let canvas = view.annotationCanvasView
    toolbar.rootView.handleOCROutput(crop)
    try require(canvas != nil && model.inlineOCR?.frame == rect, "Annotated selection did not enter OCR")
    model.endInlineOCR()
    await Task.yield()
    try require(view.annotationCanvasView === canvas && model.annotationService.layers.map(\.id) == ids
                && model.annotationService.canUndo && !finished && model.inlineOCR == nil,
                "Leaving OCR lost annotations, undo history, or triggered a late callback")
    try checkPinnedInlineOCR(image: crop, screen: frame)
    print("PASS: inline OCR, text hit testing, copy, menu, Escape, annotations and re-pinning")
}

@MainActor
private func checkPinnedInlineOCR(image: NSImage, screen: CGRect) throws {
    let service = AnnotationService(baseImage: image)
    service.addRectangle(CGRect(x: 10, y: 10, width: 70, height: 30))
    let rendered = service.renderToImage(baseImage: image, displaySize: image.size)
    guard let document = PinnedScreenshotDocument(image: rendered, baseImage: image, layers: service.layers,
                                                   displaySize: image.size, isLongScreenshot: false) else {
        throw InlineOCRCheckFailure(description: "Missing pinned OCR fixture")
    }
    let frame = CGRect(origin: CGPoint(x: screen.minX + 80, y: screen.minY + 120), size: image.size)
    let original = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    original.isReleasedWhenClosed = false
    original.hasShadow = false
    let originalContent = PinnedScreenshotHostingView(document: document) { _ in }
    original.contentView = originalContent
    defer { original.close() }
    for cancel in [true, false] {
        let editor = PinnedScreenshotEditor(original: original, document: document, screenFrame: screen, visibleFrame: screen)
        defer { editor.close(restore: false) }
        editor.panel.setFrame(screen, display: false)
        editor.panel.orderFrontRegardless()
        let view = editor.overlay
        var outputs: [ScreenshotSelectionAction] = []
        var cancelled = false
        view.onCancel = { cancelled = true }
        view.onConfirmPayload = { _, _, action, _, _ in outputs.append(action) }
        view.selectionToolbarView?.rootView.handleOCROutput(rendered)
        guard let model = view.annotationViewModel, let inline = model.inlineOCR, inline.frame == view.selectionBounds,
              view.selectionBounds != view.bounds, outputs.isEmpty, !cancelled else {
            throw InlineOCRCheckFailure(description: "Pinned OCR used the screen instead of the selected image")
        }
        if cancel {
            let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: editor.panel.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
            guard model.handleInlineOCREvent(escape), model.inlineOCR == nil, !cancelled else {
                throw InlineOCRCheckFailure(description: "Escape cancelled the pin editor instead of leaving OCR")
            }
            view.finishCancel()
            guard cancelled, outputs.isEmpty, original.contentView === originalContent else {
                throw InlineOCRCheckFailure(description: "Cancelling pinned OCR replaced the original")
            }
        } else {
            view.selectionToolbarView?.rootView.onPin(rendered)
            view.finishCancel()
            guard outputs == [.pin], !cancelled, model.annotationService.layers.first?.id == service.layers.first?.id else {
                throw InlineOCRCheckFailure(description: "Re-pinning emitted an extra action or discarded an annotation")
            }
        }
    }
}
