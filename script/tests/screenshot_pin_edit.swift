import AppKit

private struct PinCheckFailure: Error, CustomStringConvertible {
    let description: String
}

/// 两倍像素的合成贴图。只向本地视图传递事件，不读屏、不写剪贴板或截图历史。
@MainActor
func checkPinnedScreenshot() throws {
    func check(_ ok: Bool, _ message: String) throws {
        if !ok { throw PinCheckFailure(description: message) }
    }
    let size = CGSize(width: 320, height: 200)
    let bitmap = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    bitmap.setFillColor(NSColor.blue.cgColor)
    bitmap.fill(CGRect(x: 0, y: 0, width: 640, height: 400))
    let base = NSImage(cgImage: bitmap.makeImage()!, size: size)
    let service = AnnotationService(baseImage: base)
    service.addArrow(from: CGPoint(x: 90, y: 80), to: CGPoint(x: 142, y: 128))
    let rendered = service.renderToImage(baseImage: base, displaySize: size)
    guard let document = PinnedScreenshotDocument(image: rendered, baseImage: base, layers: service.layers,
                                                  displaySize: size, isLongScreenshot: false),
          let plain = PinnedScreenshotDocument(image: base, baseImage: base, layers: [],
                                                displaySize: size, isLongScreenshot: false) else {
        throw PinCheckFailure(description: "Failed to prepare image")
    }
    try check(plain.image !== base && plain.image === plain.baseImage, "A raw crop must own one detached image")
    try check(document.baseImage !== base && document.image === rendered, "Keep independent output and detach raw base")
    let screen = CGRect(x: -16000, y: -16000, width: 1100, height: 720)
    let frame = CGRect(x: screen.midX - 160, y: screen.midY - 100, width: 320, height: 200)
    let pin = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    pin.isReleasedWhenClosed = false
    pin.hasShadow = true
    defer { pin.close() }
    var actions: [PinnedScreenshotHostingView.Action] = []
    let host = PinnedScreenshotHostingView(document: document) { actions.append($0) }
    pin.contentView = host
    let menu = host.makeContextMenu()
    menu.update()
    let items = menu.items.filter { !$0.isSeparatorItem }
    try check(items.allSatisfy(\.isEnabled), "All pinned menu actions must survive AppKit validation")
    try check(items.map(\.tag) == [0, 1, 2, 3, 4] && menu.numberOfItems == 7, "Pinned menu actions/order")
    try check(items[2].state == .on, "Initial shadow state")
    for item in items { menu.performActionForItem(at: menu.index(of: item)) }
    try check(!pin.hasShadow && items[2].state == .off, "Shadow toggle")
    try check(actions == [.copy, .saveAs, .edit, .close], "Pinned action routing")
    let editor = PinnedScreenshotEditor(original: pin, document: document, screenFrame: screen, visibleFrame: screen)
    defer { editor.close(restore: false) }
    let view = editor.overlay
    let area = view.selectionBounds
    try check(view.selectionRect == area && area.size == size, "Original selection")
    try check(view.annotationService?.layers.first?.id == service.layers.first?.id, "Annotations were flattened")
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: CGPoint(x: area.minX + x, y: area.minY + y),
                           modifierFlags: [], timestamp: 0, windowNumber: editor.panel.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    view.mouseDown(with: mouse(.leftMouseDown, 40, 40))
    view.mouseDragged(with: mouse(.leftMouseDragged, 200, 160))
    view.mouseUp(with: mouse(.leftMouseUp, 200, 160))
    let expected = CGRect(x: area.minX + 40, y: area.minY + 40, width: 160, height: 120)
    try check(view.selectionRect == expected, "Drag inside full pin must start a new selection")
    guard let rect = view.selectionRect, let cropped = view.croppedImage(for: rect) else {
        throw PinCheckFailure(description: "Pinned crop missing")
    }
    try check(AnnotationService.pixelSize(for: cropped) == CGSize(width: 320, height: 240), "Retina crop pixel dimensions")
    try check(view.annotationService?.layers.first?.startPoint == CGPoint(x: 50, y: 40), "Incorrect top-left offset")
    view.mouseDown(with: mouse(.leftMouseDown, 200, 160))
    view.mouseDragged(with: mouse(.leftMouseDragged, 1000, 1000))
    view.mouseUp(with: mouse(.leftMouseUp, 1000, 1000))
    try check(view.selectionRect?.maxX == area.maxX && view.selectionRect?.maxY == area.maxY, "Escaped image bounds")
    var cancelled = false
    view.onCancel = { cancelled = true }
    view.finishCancel()
    try check(cancelled && pin.contentView === host && !pin.hasShadow, "Cancel altered original pin")
    print("PASS: pinned menu, shadow, selection, scaled crop, annotations and cancellation")
}
