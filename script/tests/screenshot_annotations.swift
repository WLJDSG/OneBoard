import AppKit
import SwiftUI

private struct AnnotationCheckFailure: Error, CustomStringConvertible {
    let description: String
}

private func check(_ ok: Bool, _ message: String) throws {
    if !ok { throw AnnotationCheckFailure(description: message) }
}

/// 事件只交给屏外画布的标注模型，不向系统投递。
@MainActor
private struct AnnotationMouse {
    let panel: NSPanel
    let vm: AnnotationViewModel

    func send(_ type: NSEvent.EventType, at point: CGPoint, clicks: Int = 1,
              flags: NSEvent.ModifierFlags = []) throws {
        let height = panel.frame.height
        let location = CGPoint(x: point.x, y: height - point.y)
        guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: clicks, pressure: 1) else {
            throw AnnotationCheckFailure(description: "Could not create an annotation mouse event")
        }
        let local = AnnotationCoordinateMapper.imagePoint(from: event.locationInWindow,
                                                         boundsHeight: height, isFlipped: false)
        switch type {
        case .leftMouseDown: vm.beginInteraction(at: local, event: event)
        case .leftMouseDragged: vm.updateInteraction(at: local, event: event)
        case .leftMouseUp: vm.endInteraction(at: local, event: event)
        default: throw AnnotationCheckFailure(description: "Unexpected mouse event")
        }
    }
    func click(_ point: CGPoint, clicks: Int = 1) throws {
        try send(.leftMouseDown, at: point, clicks: clicks)
        try send(.leftMouseUp, at: point, clicks: clicks)
    }
    func drag(_ from: CGPoint, dx: CGFloat, dy: CGFloat, flags: NSEvent.ModifierFlags = []) throws {
        let to = CGPoint(x: from.x + dx, y: from.y + dy)
        try send(.leftMouseDown, at: from, flags: flags)
        // 同一次拖动两次预览，检查位移未累加且一次撤销即还原。
        try send(.leftMouseDragged, at: CGPoint(x: from.x + dx / 2, y: from.y + dy / 2), flags: flags)
        try send(.leftMouseDragged, at: to, flags: flags)
        try send(.leftMouseUp, at: to, flags: flags)
    }
}

@MainActor
func checkAdjustableAnnotations() throws {
    let frame = CGRect(x: -16000, y: -16000, width: 900, height: 640)
    let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    let image = NSImage(size: frame.size, flipped: false) { rect in
        NSColor.white.setFill()
        rect.fill()
        return true
    }
    let service = AnnotationService(baseImage: image)
    let vm = AnnotationViewModel(annotationService: service)
    let mouse = AnnotationMouse(panel: panel, vm: vm)
    vm.setWindow(panel, allowsWindowDragging: false)
    defer {
        vm.detachWindow()
        panel.close()
    }
    func selected(_ tool: AnnotationTool) throws -> AnnotationLayer {
        guard let layer = service.layers.first(where: { $0.id == vm.selectedLayerID }), layer.tool == tool else {
            throw AnnotationCheckFailure(description: "Missing selected \(tool.rawValue) layer")
        }
        return layer
    }
    func snapshot() -> [PersistedAnnotationLayer] { service.layers.map { $0.persisted() } }

    // 根据八个独立坐标检查各方向，不复用生产代码的缩放计算。
    func checkHandles(_ layer: AnnotationLayer, text: Bool = false) throws {
        let rect = text ? layer.rect : (layer.calloutRect ?? layer.rect)
        let before = snapshot()
        for x in [CGFloat(-1), 0, 1] {
            for y in [CGFloat(-1), 0, 1] where x != 0 || y != 0 {
                let point = CGPoint(x: rect.midX + x * rect.width / 2, y: rect.midY + y * rect.height / 2)
                let name = "\(layer.tool.rawValue) \(text ? "label" : "box") handle (\(x), \(y))"
                try check(TextResizeHandle.allCases.contains { $0.center(in: rect) == point }, "Missing \(name)")
                let dx = x * (text ? rect.width * 2 / 9 : 24)
                let dy = y * (text ? rect.height * 2 / 9 : 16)
                try mouse.drag(point, dx: dx, dy: dy)
                let changed = try selected(layer.tool)
                try check(changed.id == layer.id && service.layers.count == before.count, "Duplicated \(name)")
                if text {
                    let r = changed.rect
                    try check(changed.fontSize == 22 && service.fontSize == changed.fontSize &&
                              abs(r.width - 220) < 0.01 && abs(r.height - 66) < 0.01 &&
                              changed.text == layer.text && changed.calloutRect == layer.calloutRect,
                              "Text scale or target changed incorrectly at \(name)")
                    let anchorX = r.midX - x * r.width / 2
                    let anchorY = r.midY - y * r.height / 2
                    try check(abs(anchorX - (rect.midX - x * rect.width / 2)) < 0.01 &&
                              abs(anchorY - (rect.midY - y * rect.height / 2)) < 0.01,
                              "Opposite anchor moved at \(name)")
                } else {
                    let expected = CGRect(x: rect.minX + min(dx, 0), y: rect.minY + min(dy, 0),
                                          width: rect.width + abs(dx), height: rect.height + abs(dy))
                    try check((changed.calloutRect ?? changed.rect) == expected &&
                              (layer.calloutRect == nil || changed.rect == layer.rect), "Wrong bounds at \(name)")
                }
                vm.undo()
                try check(snapshot() == before && vm.selectedLayerID == layer.id &&
                          (!text || service.fontSize == layer.fontSize), "Undo failed at \(name)")
            }
        }
    }

    vm.selectTool(.rectangle)
    let box = CGRect(x: 80, y: 90, width: 160, height: 120)
    try mouse.drag(box.origin, dx: box.width, dy: box.height)
    let rectangle = try selected(.rectangle)
    try check(rectangle.rect == box && service.layers.count == 1, "Draw and auto-select rectangle")
    try mouse.drag(CGPoint(x: box.minX, y: box.minY + 28), dx: 26, dy: 14)
    let movedBox = try selected(.rectangle)
    try check(movedBox.id == rectangle.id && movedBox.rect == box.offsetBy(dx: 26, dy: 14) &&
              service.layers.count == 1, "Dragging the border must move the original rectangle")
    vm.undo()
    try check(service.layers.first?.rect == box, "Undo rectangle move")
    vm.redo()
    try checkHandles(movedBox)
    vm.incrementStyleValue()
    try check(try selected(.rectangle).lineWidth > rectangle.lineWidth, "Adjust selected border width")
    vm.undo()

    vm.selectTool(.text)
    let label = CGRect(x: 370, y: 110, width: 180, height: 54)
    service.addText(in: label, text: "Original", fontSize: 18)
    try mouse.drag(CGPoint(x: label.midX, y: label.midY), dx: 34, dy: 18)
    let text = try selected(.text)
    try check(text.rect == label.offsetBy(dx: 34, dy: 18) && !vm.isTextInput &&
              vm.selectedTextLayerID == text.id, "Single drag must move text without editing")
    try checkHandles(text, text: true)
    for (dx, limit) in [(180, 25), (-110, 15)] {
        try mouse.drag(CGPoint(x: text.rect.maxX, y: text.rect.midY), dx: CGFloat(dx), dy: 0)
        try check(try selected(.text).fontSize == CGFloat(limit), "Text size limit \(limit)")
        vm.undo()
        try check(try selected(.text).persisted() == text.persisted(), "Undo clamped scale")
    }
    vm.setTextInputCommitHandler { [weak vm] in vm?.commitText("Revised") }
    try mouse.click(CGPoint(x: text.rect.midX, y: text.rect.midY), clicks: 2)
    try check(vm.isTextInput && vm.editingTextLayerID == text.id && vm.initialTextValue == "Original",
              "Double-click must reopen the original text")
    try mouse.click(CGPoint(x: 820, y: 550))
    try check(!vm.isTextInput && service.layers.count == 2 && service.layers.last?.id == text.id &&
              service.layers.last?.text == "Revised", "Click outside must commit to the same layer")
    vm.undo()
    try check(service.layers.last?.persisted() == text.persisted(), "Undo text edit")

    vm.selectTool(.cursor)
    service.fontSize = 18
    let target = CGRect(x: 120, y: 340, width: 160, height: 120)
    let caption = CGRect(x: 430, y: 380, width: 180, height: 54)
    service.addCallout(target: target, label: caption, text: "Caption")
    try mouse.drag(CGPoint(x: target.minX + 32, y: target.minY), dx: 22, dy: -18)
    let shifted = try selected(.callout)
    try check(shifted.calloutRect == target.offsetBy(dx: 22, dy: -18) && shifted.rect == caption,
              "Moving a callout target must leave its label in place")
    vm.undo()
    try check(try selected(.callout).calloutRect == target, "Undo callout target move")
    vm.redo()
    try checkHandles(shifted)
    let beforeColor = snapshot()
    vm.setColor(.blue)
    try check(try selected(.callout).color == .blue && snapshot().dropLast() == beforeColor.dropLast(),
              "Recoloring a callout must affect only that layer")
    vm.undo()
    try check(snapshot() == beforeColor, "Undo callout color")
    try mouse.drag(CGPoint(x: caption.midX, y: caption.midY), dx: 36, dy: 12)
    let movedCaption = try selected(.callout)
    try check(movedCaption.rect == caption.offsetBy(dx: 36, dy: 12) &&
              movedCaption.calloutRect == shifted.calloutRect, "Moving a label must leave its target in place")
    try checkHandles(movedCaption, text: true)
    vm.selectTool(.ellipse)
    try mouse.drag(CGPoint(x: 600, y: 100), dx: 200, dy: 120)
    let oval = try selected(.ellipse)
    vm.clearSelection()
    try mouse.click(CGPoint(x: 700, y: 87))
    try check(try selected(.ellipse).id == oval.id, "Reselect oval outside its stroke with the ellipse tool")
    try checkHandles(oval)
    try mouse.drag(CGPoint(x: 700, y: 160), dx: 28, dy: 24)
    try check(try selected(.ellipse).id != oval.id, "Empty ellipse interior must accept a new mark")
    vm.undo()
    vm.clearSelection()
    try check(vm.hitTestGenericLayer(at: oval.rect.origin) == nil, "Empty corner of ellipse intercepted the click")
    try mouse.drag(CGPoint(x: 700, y: 113), dx: 12, dy: 14)
    try check(try selected(.ellipse).rect == oval.rect.offsetBy(dx: 12, dy: 14), "Drag inside the oval contour")
    vm.undo()

    // 允许用任一线条工具重新点选，选中时不新建图层或撤销记录。
    vm.selectTool(.line)
    try mouse.drag(CGPoint(x: 90, y: 550), dx: 240, dy: 0)
    let line = try selected(.line)
    vm.selectTool(.arrow)
    try mouse.drag(CGPoint(x: 420, y: 550), dx: 260, dy: 0)
    let arrow = try selected(.arrow)
    let marks = [(movedBox, CGPoint(x: movedBox.rect.minX - 13, y: movedBox.rect.midY)),
                 (oval, CGPoint(x: 813, y: 160)), (line, CGPoint(x: 172, y: 537)), (arrow, CGPoint(x: 555, y: 563))]
    for tool in [AnnotationTool.rectangle, .ellipse, .line, .arrow, .cursor] {
        for (layer, point) in marks {
            let before = snapshot()
            vm.selectTool(tool)
            try mouse.click(point)
            try check(vm.selectedLayerID == layer.id && vm.activeStyleTool == layer.tool && snapshot() == before,
                      "Could not reselect \(layer.tool) from \(tool) at 13pt")
            vm.incrementStyleValue()
            try check(try selected(layer.tool).lineWidth == layer.lineWidth + 1, "Wrong style target")
            vm.undo()
            try check(snapshot() == before, "Reselection changed unrelated layers")
        }
    }
    vm.selectTool(.line)
    try mouse.drag(CGPoint(x: 420, y: 562), dx: 260, dy: 0)
    let parallel = try selected(.line)
    vm.clearSelection()
    try mouse.click(CGPoint(x: 535, y: 553))
    try check(vm.selectedLayerID == arrow.id, "Nearer stroke lost to a newer line")
    try mouse.click(CGPoint(x: 535, y: 559))
    try check(vm.selectedLayerID == parallel.id, "Nearer line lost to an old selection")
    try check(vm.hitTestGenericLayer(at: CGPoint(x: 540, y: 590)) == nil, "Distant blank point hit a line")
    print("PASS: stroke reselection across tools, proximity, ellipse handles and empty interiors")
    print("PASS: rectangle and callout transforms, text scaling and editing, color, undo and redo")
}

@MainActor
func checkDrawingTools() throws {
    let frame = CGRect(x: -16000, y: -16000, width: 800, height: 600)
    let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    defer { panel.close() }
    // 黑白细线跨过第一个方块，宽线作为对照。固定像素尺寸避免依赖显示器倍率。
    guard let bitmap = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw AnnotationCheckFailure(description: "Could not create a synthetic mosaic bitmap")
    }
    bitmap.setFillColor(NSColor.white.cgColor)
    bitmap.fill(CGRect(origin: .zero, size: frame.size))
    bitmap.setFillColor(NSColor.black.cgColor)
    bitmap.fill(CGRect(x: 320, y: 0, width: 4, height: 600))
    bitmap.fill(CGRect(x: 336, y: 0, width: 24, height: 600))
    guard let source = bitmap.makeImage() else {
        throw AnnotationCheckFailure(description: "Could not create a mosaic image")
    }
    let image = NSImage(cgImage: source, size: frame.size)
    let service = AnnotationService(baseImage: image)
    let vm = AnnotationViewModel(annotationService: service)
    let mouse = AnnotationMouse(panel: panel, vm: vm)
    vm.setWindow(panel, allowsWindowDragging: false)
    defer { vm.detachWindow() }

    func draw(_ tool: AnnotationTool, from: CGPoint, dx: CGFloat, dy: CGFloat,
              flags: NSEvent.ModifierFlags = []) throws -> AnnotationLayer {
        let count = service.layers.count
        vm.selectTool(tool)
        try mouse.drag(from, dx: dx, dy: dy, flags: flags)
        guard service.layers.count == count + 1, let result = service.layers.last,
              result.tool == tool, vm.selectedLayerID == result.id, service.currentDrawingLayer == nil, !vm.isDrawing else {
            throw AnnotationCheckFailure(description: "Failed to commit one \(tool.rawValue) layer")
        }
        return result
    }
    func select(_ layer: AnnotationLayer, at point: CGPoint) throws {
        vm.selectTool(.cursor)
        try mouse.click(point)
        try check(vm.selectedLayerID == layer.id && vm.activeStyleTool == layer.tool,
                  "Wrong selection or toolbar for \(layer.tool.rawValue)")
    }
    func snapshot() -> [PersistedAnnotationLayer] { service.layers.map { $0.persisted() } }

    for tool in [AnnotationTool.ellipse, .mosaic, .rectangle] {
        vm.selectTool(tool)
        try mouse.drag(CGPoint(x: 20, y: 50), dx: 120, dy: 0)
        try check(service.layers.isEmpty && service.currentDrawingLayer == nil, "Zero-area \(tool.rawValue) persisted")
    }
    let oval = try draw(.ellipse, from: CGPoint(x: 180, y: 110), dx: -120, dy: -60)
    try check(oval.rect == CGRect(x: 60, y: 50, width: 120, height: 60), "Reverse ellipse drag")
    let circle = try draw(.ellipse, from: CGPoint(x: 240, y: 50), dx: 80, dy: 36, flags: .shift)
    try check(circle.rect == CGRect(x: 240, y: 50, width: 80, height: 80), "Shift must constrain a circle")
    try select(oval, at: CGPoint(x: 120, y: 50))
    vm.setColor(.blue)
    vm.incrementStyleValue()
    try check(service.layers.first?.color == .blue && service.layers.first?.lineWidth == oval.lineWidth + 1 &&
              service.layers.last?.persisted() == circle.persisted(), "Ellipse style leaked to another layer")
    vm.undo()
    try check(service.layers.first?.color == .blue && service.layers.first?.lineWidth == oval.lineWidth,
              "Undo must isolate width and color")

    let arrow = try draw(.arrow, from: CGPoint(x: 590, y: 120), dx: -150, dy: -60)
    try check(arrow.startPoint == CGPoint(x: 590, y: 120) && arrow.endPoint == CGPoint(x: 440, y: 60),
              "A reverse arrow lost its direction")
    for (point, expectedStart, expectedEnd) in [
        (CGPoint(x: 590, y: 120), CGPoint(x: 605, y: 130), CGPoint(x: 440, y: 60)),
        (CGPoint(x: 440, y: 60), CGPoint(x: 590, y: 120), CGPoint(x: 455, y: 70))
    ] {
        try mouse.drag(point, dx: 15, dy: 10)
        try check(service.layers.last?.id == arrow.id && service.layers.last?.startPoint == expectedStart &&
                  service.layers.last?.endPoint == expectedEnd, "Dragging a reverse arrow changed the wrong endpoint")
        vm.undo()
        try check(service.layers.last?.persisted() == arrow.persisted(), "Undo endpoint drag")
    }
    vm.selectTool(.cursor)
    try mouse.drag(CGPoint(x: 515, y: 90), dx: 10, dy: 20)
    try check(vm.selectedLayerID == arrow.id && service.layers.last?.startPoint == CGPoint(x: 600, y: 140) &&
              service.layers.last?.endPoint == CGPoint(x: 450, y: 80) &&
              service.layers.last?.rect == arrow.rect.offsetBy(dx: 10, dy: 20), "Arrow endpoints did not move together")
    vm.undo()
    try check(service.layers.last?.persisted() == arrow.persisted(), "Undo arrow movement")
    let vertical = try draw(.arrow, from: CGPoint(x: 710, y: 220), dx: 0, dy: 90)
    try check(vertical.endPoint == CGPoint(x: 710, y: 310), "A vertical arrow must be valid")
    let diagonal = try draw(.arrow, from: CGPoint(x: 550, y: 220), dx: 120, dy: 90, flags: .shift)
    guard let tip = diagonal.endPoint else { throw AnnotationCheckFailure(description: "Missing arrow tip") }
    try check(tip.x > 550 && abs((tip.x - 550) - (tip.y - 220)) < 0.001 &&
              abs(hypot(tip.x - 550, tip.y - 220) - 150) < 0.001,
              "Shift arrow must snap to 45 degrees without changing length")
    let line = try draw(.line, from: CGPoint(x: 50, y: 220), dx: 120, dy: 20)
    try check(line.endPoint == CGPoint(x: 170, y: 240), "A free line snapped without Shift")
    let horizontal = try draw(.line, from: CGPoint(x: 260, y: 220), dx: 120, dy: 22, flags: .shift)
    try check(horizontal.rect.height == 0 && abs(horizontal.rect.width - 122) < 0.001,
              "Shift line must snap to horizontal")
    try mouse.drag(horizontal.segmentEnd, dx: 20, dy: 4, flags: .shift)
    try check(service.layers.last?.id == horizontal.id && service.layers.last?.rect.height == 0 &&
              service.layers.last!.rect.width > horizontal.rect.width, "Shift endpoint drag failed")
    vm.undo()
    for (layer, point) in [(arrow, CGPoint(x: 515, y: 90)), (line, CGPoint(x: 110, y: 230))] {
        let before = snapshot()
        vm.selectTool(layer.tool)
        try mouse.click(point)
        vm.incrementStyleValue()
        vm.setColor(.orange)
        let updated = service.layers.first { $0.id == layer.id }
        try check(vm.selectedLayerID == layer.id && updated?.lineWidth == layer.lineWidth + 1 &&
                  updated?.color == .orange, "Re-selecting a segment must target the original layer")
        vm.undo()
        vm.undo()
        try check(snapshot() == before, "Segment edits leaked or undo failed")
    }
    try select(horizontal, at: CGPoint(x: 320, y: 220))
    let beforeDelete = snapshot()
    vm.deleteSelectedTextLayer()
    try check(vm.selectedLayerID == nil && snapshot() == Array(beforeDelete.dropLast()), "Delete selected line")
    vm.undo()
    try check(snapshot() == beforeDelete, "Undo line deletion")
    vm.redo()
    try check(snapshot() == Array(beforeDelete.dropLast()), "Redo line deletion")

    vm.selectTool(.number)
    service.lineWidth = 12
    let first = CGPoint(x: 60, y: 340)
    for x in [60, 120, 180] {
        try mouse.click(CGPoint(x: x, y: 340))
        try check(vm.selectedLayerID == service.layers.last?.id && vm.editingNumberLayerID == nil,
                  "New number must be selected without opening its editor")
    }
    func numbers() -> [Int] { service.layers.compactMap(\.numberValue) }
    try check(numbers() == [1, 2, 3], "Sequential numbering")
    try check(service.layers.last?.lineWidth == 2, "A thick arrow must not obscure number labels")
    let croppedNumbers = Array(service.layers.suffix(2))
    try mouse.drag(CGPoint(x: 194, y: 340), dx: 6, dy: 0)
    try check(service.layers.last?.rect == CGRect(x: 160, y: 320, width: 40, height: 40) &&
              service.numberBadgeSize == 40 && vm.editingNumberLayerID == nil, "Resize badge in place")
    vm.undo()
    try mouse.drag(first, dx: 22, dy: 30)
    try check(service.layers.first(where: { $0.numberValue == 1 })?.rect.midY == 370 &&
              vm.editingNumberLayerID == nil, "Dragging a badge opened its editor")
    vm.undo()
    try mouse.click(first)
    vm.incrementStyleValue()
    vm.setColor(.purple)
    let updatedBadge = service.layers.first { $0.numberValue == 1 }
    try check(updatedBadge?.color == .purple && updatedBadge?.rect.width == 30 &&
              vm.editingNumberLayerID == nil, "Changing badge style left the editor blocking the canvas")
    vm.undo()
    vm.undo()
    try mouse.click(first)
    guard let badge = vm.editingNumberLayerID else {
        throw AnnotationCheckFailure(description: "Clicking a number should edit it")
    }
    service.updateNumber(id: badge, value: 3)
    vm.selectTool(.cursor)
    try check(vm.editingNumberLayerID == nil, "Switching tools left the badge editor open")
    try mouse.click(first)
    try check(numbers() == [3, 1, 2], "Badge reordering must shift adjacent values")
    vm.incrementStyleValue()
    guard let resized = service.layers.first(where: { $0.id == badge }) else {
        throw AnnotationCheckFailure(description: "Missing number after resize")
    }
    try check(resized.rect.width == 30 && resized.rect.midX == first.x && resized.rect.midY == first.y,
              "Badge resize must preserve its center")
    try select(croppedNumbers[1], at: CGPoint(x: 180, y: 340))
    vm.deleteSelectedTextLayer()
    try check(numbers() == [2, 1], "Deleting the middle badge must close the gap without reordering layers")
    vm.undo()
    try check(numbers() == [3, 1, 2], "Undo badge deletion")
    vm.selectTool(.number)
    try mouse.click(first)
    try check(vm.editingNumberLayerID == badge, "Could not reopen badge editor")
    vm.cancelTextInput()
    vm.clearSelection()
    service.clearAllWithUndo()
    try check(service.layers.isEmpty && vm.editingNumberLayerID == nil, "Clearing left the badge editor open")
    vm.undo()
    try check(numbers() == [3, 1, 2], "Undo clearing badges")

    let mosaic = try draw(.mosaic, from: CGPoint(x: 416, y: 392), dx: -96, dy: -72)
    try check(mosaic.rect == CGRect(x: 320, y: 320, width: 96, height: 72) && mosaic.color == .clear,
              "Reverse mosaic bounds")
    try mouse.drag(mosaic.rect.origin, dx: -12, dy: -18)
    try check(service.layers.last?.rect == CGRect(x: 308, y: 302, width: 108, height: 90) &&
              service.layers.last?.id == mosaic.id, "Resize mosaic without creating a second mask")
    vm.undo()
    vm.clearSelection()
    try mouse.click(CGPoint(x: 360, y: 360))
    try check(vm.selectedLayerID == mosaic.id, "Mosaic tool could not reselect an existing mask")
    vm.incrementStyleValue()
    vm.setColor(.red)
    guard let mask = service.layers.last, mask.id == mosaic.id, mask.color == .clear, mask.lineWidth == 8,
          let blocks = MosaicPixels.make(image: image, displaySize: frame.size, rect: mask.rect,
                                         blockSize: mask.lineWidth) else {
        throw AnnotationCheckFailure(description: "Mosaic must change block size and ignore color")
    }
    let pixels = NSBitmapImageRep(cgImage: blocks)
    try check(blocks.width == 96 && blocks.height == 72 &&
              pixels.colorAt(x: 1, y: 12) == pixels.colorAt(x: 6, y: 12) &&
              pixels.colorAt(x: 20, y: 12) != pixels.colorAt(x: 76, y: 12), "Mosaic block sampling")
    vm.undo()
    try check(service.layers.last?.persisted() == mosaic.persisted(), "Undo mosaic size")
    vm.redo()
    try check(service.layers.last?.persisted() == mask.persisted(), "Redo mosaic size")
    service.restoreLayersWithUndoHistory(croppedNumbers)
    try check(numbers() == [1, 2], "Restored cropped badges retained gaps")
    vm.undo()
    try check(numbers() == [1], "Undo restored a gap in badge numbering")
    vm.redo()
    try check(numbers() == [1, 2], "Redo broke restored badge numbering")

    // 用细条纹覆盖四边，比较每一个输出像素。非整格边界不能被扩展到颗粒网格。
    for scale in [1, 2] {
        let size = CGSize(width: 80, height: 50)
        guard let stripes = CGContext(data: nil, width: 80 * scale, height: 50 * scale, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw AnnotationCheckFailure(description: "Missing stripe bitmap")
        }
        for x in 0..<stripes.width {
            stripes.setFillColor(x.isMultiple(of: 2) ? NSColor.white.cgColor : NSColor.black.cgColor)
            stripes.fill(CGRect(x: x, y: 0, width: 1, height: stripes.height))
        }
        let base = NSImage(cgImage: stripes.makeImage()!, size: size)
        let export = AnnotationService(baseImage: base)
        let region = CGRect(x: 7, y: 11, width: 43, height: 15)
        export.addMosaic(region)
        let output = export.renderToImage(baseImage: base, displaySize: size)
        guard let rep = output.representations.first as? NSBitmapImageRep else {
            throw AnnotationCheckFailure(description: "No exported mosaic")
        }
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                let pixel = rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!.redComponent
                let expected = region.contains(CGPoint(x: x / scale, y: y / scale))
                let changed = abs(pixel - (x.isMultiple(of: 2) ? 1 : 0)) > 0.05
                try check(changed == expected, "Mask boundary differs at (\(x), \(y)) @\(scale)x")
            }
        }
    }

    // 白底图上分别检查文字与编号，交换图层先后顺序，避免导出时打码下的文字重新出现。
    let bounds = CGRect(x: 0, y: 0, width: 192, height: 72)
    guard let white = source.cropping(to: bounds) else {
        throw AnnotationCheckFailure(description: "Missing white background")
    }
    let base = NSImage(cgImage: white, size: bounds.size)
    for coverLast in [true, false] {
        let export = AnnotationService(baseImage: base)
        export.selectedColor = .black
        if !coverLast { export.addMosaic(bounds) }
        export.addText(in: CGRect(x: 8, y: 16, width: 110, height: 40), text: "LABEL")
        export.addNumber(at: CGPoint(x: 156, y: 36))
        if coverLast { export.addMosaic(bounds) }
        let output = export.renderToImage(baseImage: base, displaySize: bounds.size)
        guard let rep = output.representations.first as? NSBitmapImageRep else {
            throw AnnotationCheckFailure(description: "No bitmap for exported annotations")
        }
        for region in [8..<118, 132..<180] {
            let visible = region.contains { x in
                (8..<64).contains { y in
                    (rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.redComponent ?? 1) < 0.5
                }
            }
            try check(visible == !coverLast, "Mosaic and text/number export order differs from canvas")
        }
    }
    print("PASS: ellipse, arrow, line, Shift constraints, numbering, mosaic pixels and layer order, style, delete and undo")
}

/// 正式画布的输入事件仅发给测试面板，不向系统投递，不使用系统剪贴板。
@MainActor
func checkTextEditor() async throws {
    let frame = CGRect(x: -16000, y: -16000, width: 720, height: 360)
    let image = NSImage(size: frame.size, flipped: false) { bounds in
        NSColor.white.setFill()
        bounds.fill()
        return true
    }
    let service = AnnotationService(baseImage: image)
    let vm = AnnotationViewModel(annotationService: service)
    let panel = ScreenshotOverlayPanel(screenFrame: frame)
    let canvas = NSHostingView(rootView: AnnotationCanvasView(
        baseImage: image, displaySize: frame.size, annotationService: service, viewModel: vm,
        onCopy: { _ in }, onSave: { _ in }, onPin: { _ in }, onOCR: { _ in },
        onTranslate: { _ in }, onClose: {}
    ))
    canvas.frame = CGRect(origin: .zero, size: frame.size)
    panel.contentView = canvas
    panel.setFrame(frame, display: false)
    vm.setWindow(panel, coordinateView: canvas, allowsWindowDragging: false)
    defer {
        vm.detachWindow()
        panel.contentView = nil
        panel.close()
    }
    panel.orderFrontRegardless()
    panel.makeKey()

    // 等待 SwiftUI 挂载、布局和异步样式更新，按实际状态退出。
    @MainActor
    func waitFor(_ message: String, until ready: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        repeat {
            canvas.layoutSubtreeIfNeeded()
            canvas.displayIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        } while ContinuousClock.now < deadline
        throw AnnotationCheckFailure(description: message)
    }
    @MainActor
    func activeEditor() async throws -> NSTextView {
        try await waitFor("The canvas did not focus its text editor") {
            (panel.firstResponder as? NSTextView)?.isDescendant(of: canvas) == true
        }
        guard let editor = panel.firstResponder as? NSTextView else {
            throw AnnotationCheckFailure(description: "Missing AppKit editor")
        }
        return editor
    }
    @MainActor
    func finish(_ editor: NSTextView, command: Selector) async throws {
        editor.doCommand(by: command)
        try await waitFor("The editor did not close after \(NSStringFromSelector(command))") {
            !vm.isTextInput && editor.window !== panel
        }
    }

    vm.selectTool(.text)
    try AnnotationMouse(panel: panel, vm: vm).click(CGPoint(x: 100, y: 92))
    let editor = try await activeEditor()
    let initialWidth = vm.textInputRect.width
    func caretRect() -> CGRect {
        editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
    }
    var previous = caretRect()
    for character in "截图标注OneBoard" {
        editor.insertText(String(character), replacementRange: editor.selectedRange())
        let current = caretRect()
        try check(current.minX > previous.minX && abs(current.minY - previous.minY) < 1,
                  "Caret wrapped before reaching the right edge at \(character): \(previous) -> \(current)")
        previous = current
    }
    editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
    let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                               windowNumber: panel.windowNumber, context: nil, characters: "a",
                               charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
    NSApp.sendEvent(key)
    try await waitFor("A printable keystroke did not reach the focused annotation editor") { editor.string == "a" }
    editor.setSelectedRange(NSRange(location: 0, length: 1))
    editor.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: editor.selectedRange())
    try check(abs(caretRect().minY - previous.minY) < 1, "IME marked text wrapped in the initial narrow field")
    try check(editor.hasMarkedText() && vm.isTextInput, "IME composition unexpectedly committed the annotation")
    let draft = "截图文字 OneBoard"
    editor.insertText(draft, replacementRange: editor.markedRange())
    try await waitFor("Typing did not expand the native editor") {
        vm.textInputRect.width > initialWidth && abs(editor.bounds.width - vm.textInputRect.width) <= 1
    }
    let typedWidth = vm.textInputRect.width
    let caret = NSRange(location: 2, length: 0)
    editor.setSelectedRange(caret)
    vm.setColor(.blue)
    vm.incrementStyleValue()
    try await waitFor("Text style did not update the active editor") {
        editor.font?.pointSize == 19 && editor.textColor == .blue && vm.textInputRect.width > typedWidth
    }
    try check(panel.firstResponder === editor && editor.string == draft && editor.selectedRange() == caret &&
              service.layers.isEmpty, "Changing style replaced or committed the draft or reset the caret")
    let editedRect = vm.textInputRect
    try await finish(editor, command: #selector(NSResponder.insertNewline(_:)))
    guard let saved = service.layers.first else {
        throw AnnotationCheckFailure(description: "Return did not commit text")
    }
    try check(service.layers.count == 1 && saved.text == draft && saved.color == .blue &&
              saved.fontSize == 19 && saved.rect == editedRect, "Committed text differs from the editor")

    vm.enterTextEdit()
    let cancelled = try await activeEditor()
    try check(cancelled.string == draft && vm.editingTextLayerID == saved.id, "Reopened the wrong layer")
    cancelled.insertText("Discard", replacementRange: NSRange(location: 0, length: (draft as NSString).length))
    try check(cancelled.string == "Discard", "The second editor did not accept input")
    try await finish(cancelled, command: #selector(NSResponder.cancelOperation(_:)))
    try check(service.layers.map { $0.persisted() } == [saved.persisted()], "Escape changed saved text")

    vm.enterTextEdit()
    let revised = try await activeEditor()
    try check(revised.string == draft, "Cancelled draft leaked into the next edit")
    revised.insertText("标注", replacementRange: NSRange(location: 0, length: 2))
    vm.commitPendingTextInput()
    try check(!vm.isTextInput && service.layers.count == 1 && service.layers.first?.id == saved.id &&
              service.layers.first?.text == "标注文字 OneBoard", "Editing must update the same layer")
    vm.undo()
    try check(service.layers.first?.persisted() == saved.persisted(), "Undo did not restore the original draft")
    print("PASS: AppKit text input, width, draft and caret, style, Return, Escape, re-edit and undo")
}
