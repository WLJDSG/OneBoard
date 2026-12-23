import SwiftUI
import Combine


extension ScreenshotOverlayContentView {
    func showSelectionToolbarIfNeeded() {
        guard selectionModel.phase == .adjusting, let rect = selectionRect else {
            hideSelectionToolbar()
            return
        }
        guard let image = croppedImage(for: rect) else {
            hideSelectionToolbar()
            return
        }

        let service: AnnotationService
        let viewModel: AnnotationViewModel
        if let existingService = annotationService, let existingViewModel = annotationViewModel {
            service = existingService
            viewModel = existingViewModel
            service.setBaseImage(image)
        } else {
            service = AnnotationService(baseImage: image)
            service.selectedColor = .systemRed
            viewModel = AnnotationViewModel(annotationService: service)
            annotationService = service
            annotationViewModel = viewModel
        }
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: outline(for: rect))
        pinnedSelection?.restore(in: self, rect: effectiveRect, service: service)
        updateToolbar(service: service, viewModel: viewModel, image: image, selectionRect: effectiveRect)
    }

    func toolbarVisibleBottom() -> CGFloat {
        let gap: CGFloat = 12
        let screen = window?.screen
        let visible = toolbarVisibleFrame ?? screen.map { $0.visibleFrame.offsetBy(dx: -$0.frame.minX, dy: -$0.frame.minY) } ?? bounds
        return max(bounds.minY, visible.minY) + gap
    }

    func anchoredToolbarFrame(toolbarSize: CGSize) -> CGRect? {
        guard let primaryOrigin = anchoredPrimaryOrigin else { return nil }
        let width = min(toolbarSize.width, bounds.width - 24)
        let height = toolbarSize.height
        let centerX = anchoredPrimaryWidth > 0 ? (primaryOrigin.x + anchoredPrimaryWidth / 2) : (primaryOrigin.x + width / 2)
        let x = centerX - width / 2
        let y = toolbarStyleBarAbove ? primaryOrigin.y : (primaryOrigin.y + anchoredPrimaryHeight - height)
        return clampedToolbarFrame(origin: CGPoint(x: x, y: y), size: CGSize(width: width, height: height))
    }

    func updateToolbar(
        service: AnnotationService,
        viewModel: AnnotationViewModel,
        image: NSImage,
        selectionRect: CGRect
    ) {
        let isFreshPlacement = anchoredPrimaryOrigin == nil || (!isToolbarManuallyPositioned && lastToolbarSelectionRect != selectionRect)
        let makeRootView: (Bool) -> AnnotationToolbarView = { [weak self] styleBarAbove in
            AnnotationToolbarView(
                annotationService: service,
                viewModel: viewModel,
                onToolSelected: { tool in
                    self?.handleAnnotationToolSelection(tool)
                },
                onComplete: { image in self?.finishToolbarOutput(image, action: .copy) },
                onSave: { image in self?.finishToolbarOutput(image, action: .save) },
                onPin: { image in self?.finishToolbarOutput(image, action: .pin) },
                onOCR: { image in self?.beginInlineOCR(image) },
                onTranslate: { image in self?.finishToolbarOutput(image, action: .translate) },
                onLongCapture: self?.pinnedSelection == nil ? { self?.finishSelection(.longCapture) } : nil,
                onClose: { self?.finishCancel() },
                onDragOffset: { translation in
                    self?.moveToolbar(by: translation)
                },
                onDragEnded: {
                    self?.dragStartPrimaryOrigin = nil
                },
                styleBarAbove: styleBarAbove,
                baseImage: image,
                displaySize: selectionRect.size
            )
        }

        let hostingView: NSHostingView<AnnotationToolbarView>
        if let existing = selectionToolbarView {
            existing.rootView = makeRootView(toolbarStyleBarAbove)
            hostingView = existing
        } else {
            hostingView = ScreenshotToolbarHostingView(rootView: makeRootView(toolbarStyleBarAbove))
            hostingView.wantsLayer = true
            addSubview(hostingView)
            selectionToolbarView = hostingView
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        hostingView.layoutSubtreeIfNeeded()
        let fittingSize = hostingView.fittingSize
        if isFreshPlacement {
            let initialFrame = inlineToolbarFrame(selectionRect: selectionRect, toolbarSize: fittingSize)
            let showsStyle = AnnotationToolbarView.showsInlineStyleControls(for: service.selectedTool) || viewModel.selectedLayerID != nil
            if !showsStyle {
                anchoredPrimaryWidth = fittingSize.width
                anchoredPrimaryHeight = fittingSize.height
            } else if anchoredPrimaryWidth <= 0 {
                anchoredPrimaryWidth = fittingSize.width
            }
            let primaryOriginY = showsStyle
                ? (toolbarStyleBarAbove ? initialFrame.minY : initialFrame.maxY - anchoredPrimaryHeight)
                : initialFrame.minY
            let nextStyleBarAbove = (primaryOriginY - 52 < toolbarVisibleBottom())
            anchoredPrimaryOrigin = CGPoint(x: initialFrame.minX, y: primaryOriginY)
            lastToolbarSelectionRect = selectionRect
            if nextStyleBarAbove != toolbarStyleBarAbove {
                toolbarStyleBarAbove = nextStyleBarAbove
                hostingView.rootView = makeRootView(toolbarStyleBarAbove)
                hostingView.layoutSubtreeIfNeeded()
            }
            hostingView.frame = anchoredToolbarFrame(toolbarSize: hostingView.fittingSize) ?? initialFrame
        } else {
            hostingView.frame = anchoredToolbarFrame(toolbarSize: fittingSize) ?? inlineToolbarFrame(selectionRect: selectionRect, toolbarSize: fittingSize)
        }
        hostingView.isHidden = false
        longCaptureButton?.isHidden = true

        toolbarResizeObserver = service.objectWillChange
            .merge(with: viewModel.objectWillChange)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.resizeSelectionToolbarIfNeeded()
                }
            }
    }

    func resizeSelectionToolbarIfNeeded() {
        guard let hostingView = selectionToolbarView, !hostingView.isHidden, let rect = selectionRect else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        hostingView.layoutSubtreeIfNeeded()
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: outline(for: rect))
        var fittingSize = hostingView.fittingSize
        if let primaryOrigin = anchoredPrimaryOrigin,
           !toolbarStyleBarAbove,
           primaryOrigin.y + anchoredPrimaryHeight - fittingSize.height < toolbarVisibleBottom() {
            toolbarStyleBarAbove = true
            hostingView.rootView = AnnotationToolbarView(
                annotationService: annotationService!,
                viewModel: annotationViewModel!,
                onToolSelected: { [weak self] tool in self?.handleAnnotationToolSelection(tool) },
                onComplete: { [weak self] image in self?.finishToolbarOutput(image, action: .copy) },
                onSave: { [weak self] image in self?.finishToolbarOutput(image, action: .save) },
                onPin: { [weak self] image in self?.finishToolbarOutput(image, action: .pin) },
                onOCR: { [weak self] image in self?.beginInlineOCR(image) },
                onTranslate: { [weak self] image in self?.finishToolbarOutput(image, action: .translate) },
                onLongCapture: pinnedSelection == nil ? { [weak self] in self?.finishSelection(.longCapture) } : nil,
                onClose: { [weak self] in self?.finishCancel() },
                onDragOffset: { [weak self] translation in self?.moveToolbar(by: translation) },
                onDragEnded: { [weak self] in self?.dragStartPrimaryOrigin = nil },
                styleBarAbove: true,
                baseImage: hostingView.rootView.baseImage,
                displaySize: hostingView.rootView.displaySize
            )
            hostingView.layoutSubtreeIfNeeded()
            fittingSize = hostingView.fittingSize
        }
        let nextFrame = anchoredToolbarFrame(toolbarSize: fittingSize) ?? inlineToolbarFrame(selectionRect: effectiveRect, toolbarSize: fittingSize)
        if abs(hostingView.frame.minX - nextFrame.minX) > 0.5
            || abs(hostingView.frame.width - nextFrame.width) > 0.5
            || abs(hostingView.frame.height - nextFrame.height) > 0.5
            || abs(hostingView.frame.minY - nextFrame.minY) > 0.5 {
            hostingView.frame = nextFrame
        }
    }

    func installLongCaptureButton(nextTo toolbar: NSView) {
        let button = longCaptureButton ?? NSButton(title: L10n.tr("长截图"), target: self, action: #selector(beginLongCapture))
        button.bezelStyle = .rounded
        button.image = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: L10n.tr("长截图"))
        button.imagePosition = .imageLeading
        button.sizeToFit()
        let width = max(button.frame.width + 12, 82)
        var x = toolbar.frame.maxX + 8
        if x + width > bounds.maxX - 12 { x = toolbar.frame.minX - width - 8 }
        button.frame = CGRect(x: x, y: toolbar.frame.minY + 4, width: width, height: max(28, toolbar.frame.height - 8))
        if button.superview == nil { addSubview(button) }
        button.isHidden = false
        longCaptureButton = button
    }

    @objc private func beginLongCapture() {
        finishSelection(.longCapture)
    }

    func handleAnnotationToolSelection(_ tool: AnnotationTool) {
        annotationService?.selectedTool = tool
        resizeSelectionToolbarIfNeeded()
        guard tool != .cursor, !isAnnotationLocked else { return }
        beginInlineAnnotation()
    }

    func finishToolbarOutput(_ image: NSImage, action: ScreenshotSelectionAction) {
        if deferUntilOutlineReady({ [weak self] in self?.finishToolbarOutput(image, action: action) }) { return }
        guard !hasFinished else { return }
        if !isAnnotationLocked {
            guard selectionModel.lock() != nil else { return }
        }
        finishAnnotation(image, action: action)
    }

    func croppedImage(for rect: CGRect) -> NSImage? {
        guard let cg = cachedCGImage else { return nil }
        let activeOutline = outline(for: rect)
        let effectiveRect = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: activeOutline)
        let crop = ScreenshotCropMapper.cropRect(
            forOverlayRect: effectiveRect.offsetBy(dx: -selectionBounds.minX, dy: -selectionBounds.minY),
            screenFrame: CGRect(origin: .zero, size: selectionBounds.size),
            imagePixelSize: imagePixelSize
        )
        guard crop.width >= ScreenshotSelectionModel.minimumSize.width,
              crop.height >= ScreenshotSelectionModel.minimumSize.height,
              let cropped = cg.cropping(to: crop) else { return nil }
        return ScreenshotWindowOutline.mask(NSImage(cgImage: cropped, size: effectiveRect.size), selection: effectiveRect, outline: activeOutline)
    }

    func hideSelectionToolbar() {
        selectionToolbarView?.isHidden = true
        longCaptureButton?.isHidden = true
        anchoredPrimaryOrigin = nil
        isToolbarManuallyPositioned = false
        lastToolbarSelectionRect = nil
        dragStartPrimaryOrigin = nil
        toolbarStyleBarAbove = false
    }

    func inlineToolbarFrame(selectionRect: CGRect, toolbarSize: CGSize) -> CGRect {
        let horizontalInset: CGFloat = 12
        let gap: CGFloat = 12
        let width = min(toolbarSize.width, bounds.width - horizontalInset * 2)
        let height = toolbarSize.height
        let belowY = selectionRect.minY - gap - height
        // 使用本屏 visibleFrame 避开 Dock；上下均放不下时置于选区底部内侧。
        let screen = window?.screen
        let visible = toolbarVisibleFrame ?? screen.map { $0.visibleFrame.offsetBy(dx: -$0.frame.minX, dy: -$0.frame.minY) } ?? bounds
        let bottom = max(bounds.minY, visible.minY) + gap
        let top = min(bounds.maxY, visible.maxY) - gap
        let aboveY = selectionRect.maxY + gap
        let y: CGFloat
        if belowY >= bottom {
            y = belowY
        } else if aboveY + height <= top {
            y = aboveY
        } else {
            y = min(bottom, bounds.maxY - height - gap)
        }
        let x = min(
            max(selectionRect.midX - width / 2, bounds.minX + horizontalInset),
            bounds.maxX - width - horizontalInset
        )
        return CGRect(x: x, y: y, width: width, height: height)
    }

    func moveToolbar(by translation: CGSize) {
        guard let hostingView = selectionToolbarView else { return }
        if dragStartPrimaryOrigin == nil {
            dragStartPrimaryOrigin = anchoredPrimaryOrigin ?? CGPoint(
                x: hostingView.frame.minX,
                y: toolbarStyleBarAbove ? hostingView.frame.minY : hostingView.frame.maxY - anchoredPrimaryHeight
            )
        }
        guard let start = dragStartPrimaryOrigin else { return }
        let proposedPrimary = CGPoint(x: start.x + translation.width, y: start.y - translation.height)
        let hostingOriginY = toolbarStyleBarAbove
            ? proposedPrimary.y
            : (proposedPrimary.y + anchoredPrimaryHeight - hostingView.frame.height)
        let clamped = clampedToolbarFrame(
            origin: CGPoint(x: proposedPrimary.x, y: hostingOriginY),
            size: hostingView.frame.size
        )
        isToolbarManuallyPositioned = true
        anchoredPrimaryOrigin = CGPoint(
            x: clamped.minX,
            y: toolbarStyleBarAbove ? clamped.minY : clamped.maxY - anchoredPrimaryHeight
        )
        hostingView.frame = clamped
    }

    func clampedToolbarFrame(origin: CGPoint, size: CGSize) -> CGRect {
        let inset: CGFloat = 8
        let minX = bounds.minX + inset
        let maxX = max(minX, bounds.maxX - size.width - inset)
        let minY = bounds.minY + inset
        let maxY = max(minY, bounds.maxY - size.height - inset)
        let clampedX = min(max(origin.x, minX), maxX)
        let clampedY = min(max(origin.y, minY), maxY)
        return CGRect(origin: CGPoint(x: clampedX, y: clampedY), size: size)
    }

    func drawResizeHandles(for rect: CGRect) {
        let minSide = min(rect.width, rect.height)
        let diameter: CGFloat = minSide < 12 ? 5 : (minSide < 20 ? 6 : 8)
        let radius = diameter / 2
        var handles: [ScreenshotResizeHandle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
        if rect.width >= 24 {
            handles.append(contentsOf: [.top, .bottom])
        }
        if rect.height >= 24 {
            handles.append(contentsOf: [.left, .right])
        }
        for handle in handles {
            let center = handle.center(in: rect)
            let handleRect = CGRect(x: center.x - radius, y: center.y - radius, width: diameter, height: diameter)
            NSColor.white.setFill()
            OneBoardColors.nsAccent.setStroke()
            let path = NSBezierPath(ovalIn: handleRect)
            path.lineWidth = 1.5
            path.fill()
            path.stroke()
        }
    }

    func finishCancel() {
        guard !hasFinished else { return }
        annotationViewModel?.endInlineOCR()
        hasFinished = true
        outlineTask?.cancel()
        onCancel?()
    }

    func drawHint() {
        let title = L10n.tr("单击选择窗口，或拖拽自定义截图区域")
        let subtitle = L10n.tr("松开后可移动和缩放  ·  Esc / 右键取消")
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let subtitleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.white.withAlphaComponent(0.7)
        ]

        let titleSize = (title as NSString).size(withAttributes: titleAttributes)
        let subtitleSize = (subtitle as NSString).size(withAttributes: subtitleAttributes)
        let contentWidth = max(titleSize.width, subtitleSize.width)
        let contentHeight = titleSize.height + 8 + subtitleSize.height
        let bgRect = NSRect(
            x: bounds.midX - contentWidth / 2 - 20,
            y: bounds.midY - contentHeight / 2 - 12,
            width: contentWidth + 40,
            height: contentHeight + 24
        )

        NSColor.black.withAlphaComponent(0.5).setFill()
        NSBezierPath(roundedRect: bgRect, xRadius: 8, yRadius: 8).fill()

        (title as NSString).draw(
            at: NSPoint(x: bounds.midX - titleSize.width / 2, y: bgRect.midY + 4),
            withAttributes: titleAttributes
        )
        (subtitle as NSString).draw(
            at: NSPoint(x: bounds.midX - subtitleSize.width / 2, y: bgRect.midY - subtitleSize.height - 4),
            withAttributes: subtitleAttributes
        )
    }

    func drawSizeLabel(for rect: CGRect) {
        let text = "\(Int(rect.width)) × \(Int(rect.height))"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let labelRect = NSRect(
            x: min(max(rect.maxX - textSize.width - 12, bounds.minX + 4), bounds.maxX - textSize.width - 12),
            y: min(rect.maxY + 8, bounds.maxY - textSize.height - 8),
            width: textSize.width + 12,
            height: textSize.height + 6
        )

        OneBoardColors.nsAccent.setFill()
        NSBezierPath(roundedRect: labelRect, xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(
            at: NSPoint(x: labelRect.minX + 6, y: labelRect.minY + 3),
            withAttributes: attributes
        )
    }
}

typealias OverlayView = ScreenshotOverlayContentView
