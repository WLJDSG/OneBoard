import SwiftUI

/// 标注画布视图（仅含截图和标注层，工具栏已分离为独立悬浮窗）
struct AnnotationCanvasView: View {
    let baseImage: NSImage
    let displaySize: CGSize
    @ObservedObject var annotationService: AnnotationService
    @ObservedObject var viewModel: AnnotationViewModel

    let onCopy: (NSImage) -> Void
    let onSave: (NSImage) -> Void
    let onPin: (NSImage) -> Void
    let onOCR: (NSImage) -> Void
    let onTranslate: (NSImage) -> Void
    let onClose: () -> Void

    @State private var keyMonitor: Any?
    @State private var canvasWindow: NSWindow?
    @State private var pressedOptionKeyCodes: Set<UInt16> = []

    var body: some View {
        ZStack {
            imageCanvas

            // 像素尺寸显示
            VStack {
                HStack {
                    Text(AnnotationService.pixelSizeDescription(for: baseImage))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                    Spacer()
                }
                Spacer()
            }
            .padding(8)
            .allowsHitTesting(false)
            .opacity(viewModel.inlineOCR == nil && !viewModel.isTextInput ? 1 : 0)


            // 文字标注输入浮层（新增文字）
            if viewModel.isTextInput {
                textInputOverlay
            }

            if let id = viewModel.editingNumberLayerID,
               let layer = annotationService.layers.first(where: { $0.id == id }) {
                NumberAnnotationEditor(value: layer.numberValue ?? 1,
                    maximum: annotationService.layers.filter { $0.tool == .number }.count,
                    onSave: { annotationService.updateNumber(id: id, value: $0); viewModel.editingNumberLayerID = nil },
                    onCancel: { viewModel.editingNumberLayerID = nil })
                    .position(x: min(max(layer.rect.midX, 105), max(105, displaySize.width - 105)),
                              y: min(max(layer.rect.maxY + 40, 40), max(40, displaySize.height - 40)))
            }

        }
        .frame(width: displaySize.width, height: displaySize.height)
        .clipped()
        .coordinateSpace(name: "annotationCanvas")
        .transaction { $0.animation = nil }
        .background(WindowAccessor { window in
            canvasWindow = window
        })
        .onAppear {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .rightMouseDown]) { event in
                handleKeyboardEvent(event)
            }
        }
        .onDisappear {
            viewModel.endInlineOCR()
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
        }
    }

    // MARK: - 图片画布

    private var imageCanvas: some View {
        GeometryReader { geometry in
            let fitted = fittedImageFrame(in: geometry.size)

            ZStack {
                Color.clear

                ZStack {
                    Image(nsImage: baseImage)
                        .resizable()
                        .frame(width: fitted.width, height: fitted.height)

                    // 标注图层
                    ForEach(annotationService.layers) { layer in
                        AnnotationLayerView(
                            layer: previewLayer(layer),
                            isSelected: viewModel.inlineOCR == nil && !viewModel.isTextInput
                                && (viewModel.selectedTextLayerID == layer.id || viewModel.selectedLayerID == layer.id),
                            mosaicImage: baseImage,
                            mosaicDisplaySize: displaySize,
                            hidesText: viewModel.editingTextLayerID == layer.id
                        )
                    }

                    // 当前正在绘制的图层
                    if let drawingLayer = annotationService.currentDrawingLayer {
                        AnnotationLayerView(
                            layer: drawingLayer,
                            isSelected: false,
                            mosaicImage: baseImage,
                            mosaicDisplaySize: displaySize
                        )
                    }
                }
                .frame(width: fitted.width, height: fitted.height)
                .clipped()
                .position(x: fitted.midX, y: fitted.midY)
            }
        }
    }

    // MARK: - 原位文字输入

    private func previewLayer(_ layer: AnnotationLayer) -> AnnotationLayer {
        guard layer.tool == .callout, layer.id == viewModel.editingTextLayerID else { return layer }
        var preview = layer
        preview.rect = viewModel.textInputRect
        preview.color = annotationService.selectedColor
        return preview
    }

    private var textInputOverlay: some View {
        let rect = viewModel.textInputRect
        return AnnotationTextEditor(
            model: viewModel, canvas: displaySize, fontSize: annotationService.fontSize,
            color: annotationService.selectedColor, isCallout: viewModel.isCalloutTextInput
        )
        .id(viewModel.editingTextLayerID)
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }

    // MARK: - 布局

    private func fittedImageFrame(in container: CGSize) -> CGRect {
        let imageSize = baseImage.size
        let scale = min(container.width / imageSize.width, container.height / imageSize.height, 1)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(
            x: (container.width - width) / 2,
            y: (container.height - height) / 2,
            width: width,
            height: height
        )
    }

    private func handleKeyboardEvent(_ event: NSEvent) -> NSEvent? {
        guard event.window === canvasWindow else { return event }
        if viewModel.inlineOCR != nil {
            return viewModel.handleInlineOCREvent(event) ? nil : event
        }

        if viewModel.editingNumberLayerID != nil {
            if event.type == .keyDown, event.keyCode == 53 { viewModel.editingNumberLayerID = nil; return nil }
            return event
        }
        if viewModel.isTextInput || viewModel.editingTextLayerID != nil {
            guard event.type == .keyDown else { return event }
            // 中文输入法先接收回车和 Esc，避免选词时提前结束整条标注。
            if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
            switch event.keyCode {
            case 53:
                viewModel.cancelTextInput()
                return nil
            case 36, 76:
                viewModel.commitPendingTextInput()
                return nil
            default:
                return event
            }
        }

        if event.type == .flagsChanged {
            return handleFlagsChanged(event)
        }

        guard event.type == .keyDown else { return event }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isCommand = flags.contains(.command)
        let isShift = flags.contains(.shift)

        if isCommand, event.keyCode == 6 {
            if isShift {
                viewModel.redo()
            } else {
                viewModel.undo()
            }
            return nil
        }

        if isCommand, event.keyCode == 1 {
            onSave(renderedImage())
            return nil
        }

        switch event.keyCode {
        case 36, 76:
            onCopy(renderedImage())
            onClose()
            return nil
        case 53:
            onClose()
            return nil
        case 51, 117:
            guard viewModel.selectedTextLayerID != nil || viewModel.selectedLayerID != nil else { return event }
            viewModel.deleteSelectedTextLayer()
            return nil
        default:
            if flags.intersection([.command, .control, .option, .shift]).isEmpty,
               viewModel.selectTool(forNumberKey: event.keyCode) {
                return nil
            }
            return event
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) -> NSEvent? {
        guard event.keyCode == 58 || event.keyCode == 61 else { return event }

        if pressedOptionKeyCodes.contains(event.keyCode) {
            pressedOptionKeyCodes.remove(event.keyCode)
            return nil
        }

        guard event.modifierFlags.contains(.option) else { return event }
        pressedOptionKeyCodes.insert(event.keyCode)

        if event.keyCode == 58 {
            viewModel.cycleColorBackward()
        } else {
            viewModel.incrementStyleValue()
        }
        return nil
    }

    private func renderedImage() -> NSImage {
        annotationService.renderToImage(baseImage: baseImage, displaySize: displaySize)
    }
}

private struct WindowAccessor: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            onResolve(view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            onResolve(nsView.window)
        }
    }
}

/// 单个标注图层视图
struct AnnotationLayerView: View {
    let layer: AnnotationLayer
    let isSelected: Bool
    var mosaicImage: NSImage? = nil
    var mosaicDisplaySize: CGSize? = nil
    var hidesText = false

    var body: some View {
        ZStack {
            layerContent
            if isSelected {
                switch layer.tool {
                case .rectangle, .ellipse, .text, .callout:
                    AnnotationResizePoints(rect: layer.rect)
                    if let target = layer.calloutRect {
                        AnnotationResizePoints(rect: target)
                    }
                case .line, .arrow:
                    AnnotationControlPoint().position(layer.segmentStart)
                    AnnotationControlPoint().position(layer.segmentEnd)
                case .number, .mosaic:
                    Rectangle()
                        .strokeBorder(FeaturePalette.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .frame(width: layer.rect.width, height: layer.rect.height)
                        .position(x: layer.rect.midX, y: layer.rect.midY)
                    AnnotationResizePoints(rect: layer.rect)
                case .cursor:
                    EmptyView()
                }
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var layerContent: some View {
        switch layer.tool {
        case .cursor:
            EmptyView()
        case .rectangle:
            Rectangle()
                .stroke(Color(nsColor: layer.color), lineWidth: layer.lineWidth)
                .frame(width: layer.rect.width, height: layer.rect.height)
                .position(x: layer.rect.midX, y: layer.rect.midY)
                .allowsHitTesting(false)
        case .ellipse:
            Ellipse()
                .stroke(Color(nsColor: layer.color), lineWidth: layer.lineWidth)
                .frame(width: layer.rect.width, height: layer.rect.height)
                .position(x: layer.rect.midX, y: layer.rect.midY)
                .allowsHitTesting(false)
        case .line, .arrow:
            Path { path in
                let start = layer.segmentStart
                let end = layer.segmentEnd
                path.move(to: start)
                path.addLine(to: end)
                if layer.tool == .arrow {
                    let angle = atan2(end.y - start.y, end.x - start.x)
                    let length: CGFloat = 12
                    let spread: CGFloat = .pi / 7
                    path.move(to: end)
                    path.addLine(to: CGPoint(x: end.x - length * cos(angle - spread), y: end.y - length * sin(angle - spread)))
                    path.move(to: end)
                    path.addLine(to: CGPoint(x: end.x - length * cos(angle + spread), y: end.y - length * sin(angle + spread)))
                }
            }
            .stroke(Color(nsColor: layer.color), lineWidth: layer.lineWidth)
            .allowsHitTesting(false)
        case .callout:
            if let target = layer.calloutRect {
                Path { path in
                    path.addRect(target)
                    let points = CalloutGeometry.connector(target: target, label: layer.rect)
                    path.move(to: points.start); path.addLine(to: points.end)
                    let angle = atan2(points.end.y - points.start.y, points.end.x - points.start.x)
                    for spread in [-CGFloat.pi / 7, CGFloat.pi / 7] {
                        path.move(to: points.end)
                        path.addLine(to: CGPoint(x: points.end.x - 12 * cos(angle + spread), y: points.end.y - 12 * sin(angle + spread)))
                    }
                }.stroke(Color(nsColor: layer.color), lineWidth: layer.lineWidth).allowsHitTesting(false)
            }
            textLayerView
        case .text:
            textLayerView
        case .number:
            numberLayerView
        case .mosaic:
            MosaicPreview(image: mosaicImage, displaySize: mosaicDisplaySize, rect: layer.rect, blockSize: layer.lineWidth)
                .frame(width: layer.rect.width, height: layer.rect.height)
                .position(x: layer.rect.midX, y: layer.rect.midY)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var textLayerView: some View {
        if !hidesText, let text = layer.text, !text.isEmpty {
            AnnotationTextPreview(text: text, color: layer.color, fontSize: layer.fontSize, isCallout: layer.tool == .callout)
                .frame(width: layer.rect.width, height: layer.rect.height)
                .position(x: layer.rect.midX, y: layer.rect.midY)
                .allowsHitTesting(false)
        }
    }

    private var numberLayerView: some View {
        let textColor = readableTextColor(for: layer.color)
        return ZStack {
            Circle()
                .fill(Color(nsColor: layer.color))
            Circle()
                .stroke(Color.white.opacity(0.85), lineWidth: max(1, layer.lineWidth))
            Text("\(layer.numberValue ?? 0)")
                .font(.system(size: layer.fontSize, weight: .bold))
                .foregroundColor(textColor)
        }
        .frame(width: layer.rect.width, height: layer.rect.height)
        .position(x: layer.rect.midX, y: layer.rect.midY)
        .allowsHitTesting(false)
    }

    private func readableTextColor(for color: NSColor) -> Color {
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return .white }
        let luminance = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
        return luminance > 0.62 ? .black : .white
    }
}

private struct AnnotationResizePoints: View {
    let rect: CGRect

    var body: some View {
        ForEach(TextResizeHandle.allCases, id: \.self) { handle in
            AnnotationControlPoint().position(handle.center(in: rect))
        }
    }
}

private struct AnnotationControlPoint: View {
    var body: some View {
        Circle()
            .fill(.white)
            .overlay(Circle().strokeBorder(Color.blue, lineWidth: 1.4))
            .frame(width: 10, height: 10)
            .allowsHitTesting(false)
    }
}

private struct MosaicPreview: View {
    let image: NSImage?
    let displaySize: CGSize?
    let rect: CGRect
    let blockSize: CGFloat
    var body: some View {
        if let image, let pixels = MosaicPixels.make(image: image, displaySize: displaySize ?? image.size,
                                                     rect: rect, blockSize: blockSize) {
            Image(decorative: pixels, scale: 1).interpolation(.none).resizable()
        } else {
            Rectangle().fill(Color.gray)
        }
    }
}

private struct NumberAnnotationEditor: View {
    @State var value: Int
    let maximum: Int
    let onSave: (Int) -> Void
    let onCancel: () -> Void
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Text(L10n.tr("序号")).font(.caption)
            TextField(L10n.tr("序号"), value: $value, format: .number)
                .textFieldStyle(.roundedBorder).frame(width: 44).focused($focused)
                .onSubmit { if (1...maximum).contains(value) { onSave(value) } }
            Button { onCancel() } label: { Image(systemName: "xmark") }
            Button { onSave(value) } label: { Image(systemName: "checkmark") }
                .disabled(!(1...maximum).contains(value))
        }.buttonStyle(.borderless).padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.1)))
            .help(L10n.format("输入 1 到 %@，其他序号自动调整", String(describing: maximum)))
            .onAppear { focused = true }
    }
}
/// 原位输入、图层预览和位图输出统一以画布逻辑点排版，导出时只缩放绘图上下文。
@MainActor
enum AnnotationTextLayout {
    static func inset(for fontSize: CGFloat) -> CGSize {
        CGSize(width: fontSize / 3, height: fontSize / 6)
    }
    private static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    static func attributes(fontSize: CGFloat, color: NSColor, isCallout: Bool) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = isCallout ? .center : .left
        paragraph.lineBreakMode = .byWordWrapping
        return [
            .font: NSFont.systemFont(ofSize: fontSize, weight: isCallout ? .medium : .regular),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
    }

    static func size(for text: String, fontSize: CGFloat, isCallout: Bool, maxWidth: CGFloat) -> CGSize {
        let inset = inset(for: fontSize)
        let available = max(1, maxWidth - inset.width * 2)
        let attrs = attributes(fontSize: fontSize, color: .black, isCallout: isCallout)
        let value = (text.isEmpty || text.hasSuffix("\n") ? text + " " : text) as NSString
        let box = value.boundingRect(with: CGSize(width: available, height: .greatestFiniteMagnitude),
                                     options: options, attributes: attrs)
        return CGSize(width: min(maxWidth, max(24, ceil(box.width) + inset.width * 2 + 2)),
                      height: max(24, ceil(box.height) + inset.height * 2))
    }

    static func draw(_ text: String, fontSize: CGFloat, color: NSColor, isCallout: Bool, in rect: CGRect) {
        let inset = inset(for: fontSize)
        // 字形高度在不同字号下会有像素取整差异，底部留白也可用于容纳最后一行。
        let area = CGRect(x: rect.minX + inset.width, y: rect.minY, width: rect.width - 2 * inset.width,
                          height: rect.height - inset.height)
        guard !area.isEmpty else { return }
        (text as NSString).draw(with: area, options: options,
                                 attributes: attributes(fontSize: fontSize, color: color, isCallout: isCallout))
    }
}

/// 不可编辑的标注也使用 AppKit 排版，避免在输入和预览间换用不同的行高与换行规则。
private struct AnnotationTextPreview: NSViewRepresentable {
    let text: String
    let color: NSColor
    let fontSize: CGFloat
    let isCallout: Bool

    final class Label: NSView {
        var content: AnnotationTextPreview?
        override func draw(_ dirtyRect: NSRect) {
            guard let content else { return }
            AnnotationTextLayout.draw(content.text, fontSize: content.fontSize, color: content.color,
                                      isCallout: content.isCallout, in: bounds)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Label {
        Label(frame: .zero)
    }

    func updateNSView(_ view: Label, context: Context) {
        if let old = view.content, old.text == text, old.fontSize == fontSize,
           old.color == color, old.isCallout == isCallout { return }
        view.content = self
        view.needsDisplay = true
    }
}

/// 编辑期间让 NSTextView 自己持有草稿、光标和输入法组合串。工具栏改变样式不替换文字。
private struct AnnotationTextEditor: NSViewRepresentable {
    let model: AnnotationViewModel
    let canvas: CGSize
    let fontSize: CGFloat
    let color: NSColor
    let isCallout: Bool

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    private final class DraftView: NSTextView {
        // 输入法更新组合串时不一定触发 textDidChange。
        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            (delegate as? Coordinator)?.resize()
        }
    }

    func makeNSView(context: Context) -> NSTextView {
        let editor = DraftView(frame: CGRect(origin: .zero, size: model.textInputRect.size))
        editor.isRichText = false
        editor.drawsBackground = false
        editor.focusRingType = .none
        editor.allowsUndo = true
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.minSize = .zero
        editor.maxSize = canvas
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.heightTracksTextView = false
        editor.markedTextAttributes = [.underlineStyle: 0]
        editor.string = model.initialTextValue
        let coordinator = context.coordinator
        coordinator.editor = editor
        coordinator.applyStyle(fontSize: fontSize, color: color)
        editor.delegate = coordinator
        model.setTextInputCommitHandler { [weak coordinator] in coordinator?.commit() }
        DispatchQueue.main.async { [weak coordinator] in
            guard let coordinator, let editor = coordinator.editor, let window = editor.window,
                  coordinator.model?.isTextInput == true else { return }
            coordinator.resize()
            window.makeFirstResponder(editor)
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        }
        return editor
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        model.textInputRect.size
    }

    func updateNSView(_ editor: NSTextView, context: Context) {
        let coordinator = context.coordinator
        guard coordinator.fontSize != fontSize || coordinator.color != color else { return }
        DispatchQueue.main.async { [weak coordinator] in
            guard let coordinator, let editor = coordinator.editor, coordinator.model?.isTextInput == true else { return }
            coordinator.applyStyle(fontSize: fontSize, color: color)
            coordinator.resize()
            if !editor.hasMarkedText() { editor.window?.makeFirstResponder(editor) }
        }
    }

    static func dismantleNSView(_ editor: NSTextView, coordinator: Coordinator) {
        editor.delegate = nil
        coordinator.editor = nil
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var model: AnnotationViewModel?
        weak var editor: NSTextView?
        let anchor: CGPoint
        let original: AnnotationLayer?
        let canvas: CGSize
        let isCallout: Bool
        var fontSize: CGFloat = 0
        var color = NSColor.clear

        init(owner: AnnotationTextEditor) {
            model = owner.model
            anchor = owner.model.textInputAnchor
            original = owner.model.annotationService.layers.first { $0.id == owner.model.editingTextLayerID }
            canvas = owner.canvas
            isCallout = owner.isCallout
        }

        func applyStyle(fontSize: CGFloat, color: NSColor) {
            guard let editor, !editor.hasMarkedText() else { return }
            self.fontSize = fontSize
            self.color = color
            let attrs = AnnotationTextLayout.attributes(fontSize: fontSize, color: color, isCallout: isCallout)
            editor.textContainerInset = AnnotationTextLayout.inset(for: fontSize)
            editor.font = attrs[.font] as? NSFont
            editor.textColor = color
            editor.alignment = isCallout ? .center : .left
            editor.defaultParagraphStyle = attrs[.paragraphStyle] as? NSParagraphStyle
            editor.textStorage?.setAttributes(attrs, range: NSRange(location: 0, length: (editor.string as NSString).length))
            editor.typingAttributes = attrs
            editor.insertionPointColor = color
        }

        func resize() {
            guard let model, model.isTextInput, let editor else { return }
            let size: CGSize
            if let original, original.text == editor.string, original.fontSize == fontSize {
                // 双击后未改文字时保留用户手动缩放的框。
                size = original.rect.size
            } else {
                let available = isCallout ? canvas.width : min(canvas.width, max(fontSize * 2, canvas.width - anchor.x))
                size = AnnotationTextLayout.size(for: editor.string, fontSize: fontSize, isCallout: isCallout, maxWidth: available)
            }
            let width = min(canvas.width, size.width)
            let height = min(canvas.height, size.height)
            let x = isCallout ? anchor.x - width / 2 : anchor.x
            let rect = CGRect(x: max(0, min(x, canvas.width - width)),
                              y: max(0, min(anchor.y, canvas.height - height)),
                              width: width, height: height)
            // TextKit 会在 SwiftUI 更新 frame 之前查询插入点，须在本次输入内同步排版宽度。
            if let container = editor.textContainer {
                let contentWidth = max(1, width - 2 * editor.textContainerInset.width)
                if container.size.width != contentWidth {
                    container.size = CGSize(width: contentWidth, height: container.size.height)
                }
            }
            guard model.textInputRect != rect else { return }
            model.textInputRect = rect
            model.updateCalloutPreview()
        }

        func textDidChange(_ notification: Notification) {
            if let service = model?.annotationService, fontSize != service.fontSize || color != service.selectedColor {
                applyStyle(fontSize: service.fontSize, color: service.selectedColor)
            }
            resize()
        }

        func commit() {
            guard let model, let editor, model.isTextInput else { return }
            if editor.hasMarkedText() { editor.unmarkText() }
            resize()
            model.commitText(editor.string)
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                commit()
            case #selector(NSResponder.cancelOperation(_:)):
                model?.cancelTextInput()
            default:
                return false
            }
            return true
        }
    }
}
