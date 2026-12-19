import AppKit
import Vision
import VisionKit

/// 在现有选区或标注画布上接收选字事件。截图窗口、已绘制图层和原始像素都保留在原处。
@MainActor
final class InlineScreenshotOCR: NSView {
    private var liveText: LiveTextHostNSView?
    private var fallbackTask: Task<Void, Never>?
    private var fallbackView: NSTextView?
    private var transcript = ""
    private var stopped = false
    private var dragMonitor: Any?
    private var dragStart: CGPoint?
    private var pendingDrag: (CGPoint, CGPoint)?
    private var wordTask: Task<Void, Never>?
    private var words: [Word]?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func recognize(_ image: NSImage) {
        guard ImageAnalyzer.isSupported else {
            recognizeFallback(image)
            return
        }
        let host = LiveTextHostNSView(image: image, showsImage: false, onTranscriptReady: { [weak self] text in
            guard let self, !self.stopped else { return }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.recognizeFallback(image)
            } else {
                self.transcript = text
            }
        })
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        liveText = host
        // 鼠标事件被合并时，实况文本偶尔只收到一次移动，松手后仍没有选区。
        // 先交给系统；只有实际拖过文字且未选中时才按需建立一次本地词框索引。
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self, weak image] event in
            guard let self, let image, event.window === self.window, self.liveText != nil else { return event }
            let point = self.convert(event.locationInWindow, from: nil)
            if event.type == .leftMouseDown {
                self.pendingDrag = nil
                self.dragStart = self.bounds.contains(point) && !self.transcript.isEmpty ? point : nil
            } else if let start = self.dragStart {
                self.dragStart = nil
                guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return event }
                self.finishTextDrag(from: start, to: point, image: image)
            }
            return event
        }
    }

    func finishTextDrag(from start: CGPoint, to end: CGPoint, image: NSImage) {
        pendingDrag = (start, end)
        DispatchQueue.main.async { [weak self] in self?.completeDragIfNeeded(image) }
    }

    private struct Word: Sendable {
        let box: CGRect
        let range: Range<String.Index>
    }

    private nonisolated static func wordBoxes(_ image: CGImage, text: String, language: String) async -> [Word] {
        // 仅补齐位置。只接受与系统实况文本一致的行，不用快速识别结果替换用户看到的文字。
        guard !Task.isCancelled, let lines = try? AppleVisionOCRService.recognizeLines(in: image, language: language, level: .fast) else { return [] }
        var result: [Word] = []
        var cursor = text.startIndex
        for line in lines {
            guard !Task.isCancelled, result.count < 4096 else { break }
            let source = line.string
            guard let match = text.range(of: source, options: .literal, range: cursor..<text.endIndex) else { continue }
            cursor = match.upperBound
            source.enumerateSubstrings(in: source.startIndex..., options: .byWords) { _, span, _, stop in
                guard result.count < 4096 else { stop = true; return }
                guard let rect = try? line.boundingBox(for: span)?.boundingBox else { return }
                let offset = source.distance(from: source.startIndex, to: span.lowerBound)
                let start = text.index(match.lowerBound, offsetBy: offset)
                let end = text.index(start, offsetBy: source.distance(from: span.lowerBound, to: span.upperBound))
                result.append(Word(box: rect, range: start..<end))
            }
        }
        return result
    }

    private func completeDragIfNeeded(_ image: NSImage) {
        guard !stopped, pendingDrag != nil, let overlay = liveText?.overlayView,
              overlay.selectedText.isEmpty, !overlay.text.isEmpty else { return }
        if words != nil { applyDrag(); return }
        guard wordTask == nil, let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let language = UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.ocrLanguage) ?? "zh-Hans"
        let text = overlay.text
        wordTask = Task { [weak self] in
            let result = await Self.wordBoxes(pixels, text: text, language: language)
            guard let self, !Task.isCancelled, self.liveText?.overlayView.text == text else { return }
            self.words = result
            self.applyDrag()
        }
    }

    private func applyDrag() {
        guard let (start, end) = pendingDrag, let words, let overlay = liveText?.overlayView,
              overlay.selectedText.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        pendingDrag = nil
        func word(at point: CGPoint) -> Word? {
            let normalized = CGPoint(x: point.x / bounds.width, y: point.y / bounds.height)
            return words.first { $0.box.contains(normalized) } ??
                words.first { $0.box.insetBy(dx: -6 / bounds.width, dy: -5 / bounds.height).contains(normalized) }
        }
        guard let a = word(at: start), let b = word(at: end) else { return }
        overlay.selectedRanges = [min(a.range.lowerBound, b.range.lowerBound)..<max(a.range.upperBound, b.range.upperBound)]
    }

    /// 支持实况文本时只做一次本地分析。仅在系统不支持或没有可选文本时使用原有 OCR 配置。
    private func recognizeFallback(_ image: NSImage) {
        guard !stopped, fallbackTask == nil else { return }
        let language = UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.ocrLanguage) ?? "zh-Hans"
        fallbackTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let text = try? await OCRServiceFactory.create().recognizeText(in: image, language: language)
            guard !Task.isCancelled, let self, !self.stopped else { return }
            self.showFallback(text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        }
    }

    private func showFallback(_ text: String) {
        liveText?.stopAnalysis()
        liveText?.removeFromSuperview()
        liveText = nil
        transcript = text
        if text.isEmpty {
            let label = NSTextField(labelWithString: L10n.tr("未识别到文字"))
            label.textColor = .white
            label.backgroundColor = NSColor.black.withAlphaComponent(0.7)
            label.drawsBackground = true
            label.sizeToFit()
            label.frame.origin = CGPoint(x: max(0, bounds.midX - label.frame.width / 2), y: max(0, bounds.midY - label.frame.height / 2))
            addSubview(label)
            return
        }

        // 非实况文本没有字形坐标，使用选区内的只读文本，不再创建独立结果窗口。
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        guard let view = scroll.documentView as? NSTextView else { return }
        view.isEditable = false
        view.isSelectable = true
        view.font = .systemFont(ofSize: 14)
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.string = text
        addSubview(scroll)
        fallbackView = view
        window?.makeFirstResponder(view)
    }

    var selectedText: String {
        if let view = fallbackView {
            return (view.string as NSString).substring(with: view.selectedRange())
        }
        return liveText?.overlayView.selectedText ?? ""
    }

    var textForAction: String {
        let selection = selectedText
        return selection.isEmpty ? transcript : selection
    }

    func selectAllText() {
        if let view = fallbackView {
            view.selectAll(nil)
        } else if let overlay = liveText?.overlayView {
            let text = overlay.text
            if !text.isEmpty { overlay.selectedRanges = [text.startIndex..<text.endIndex] }
        }
    }

    // ⌘C 只复制系统实际高亮的文字。复制全文通过 ⌘A 或右键菜单显式选择。
    func copyText(to pasteboard: NSPasteboard = .general) {
        write(selectedText, to: pasteboard)
    }

    private func write(_ text: String, to pasteboard: NSPasteboard) {
        guard !text.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @objc private func copyFromMenu(_ item: NSMenuItem) {
        guard let text = item.representedObject as? String else { return }
        write(text, to: .general)
    }

    func copyMenu() -> NSMenu {
        let menu = NSMenu()
        // 菜单打开期间焦点可能转移，在右键按下的瞬间固定所选文字。
        func add(_ title: String, text: String, key: String) {
            guard !text.isEmpty else { return }
            let item = menu.addItem(withTitle: title, action: #selector(copyFromMenu(_:)), keyEquivalent: key)
            item.target = self
            item.representedObject = text
        }
        add(L10n.tr("复制文字"), text: selectedText, key: "c")
        add(L10n.tr("复制全部"), text: transcript, key: "")
        return menu
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        dragMonitor = nil
        wordTask?.cancel()
        wordTask = nil
        words = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        fallbackTask?.cancel()
        fallbackTask = nil
        liveText?.stopAnalysis()
        liveText = nil
        fallbackView = nil
        transcript = ""
    }

    @objc private func windowClosing(_ notification: Notification) {
        stop()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(windowClosing(_:)), name: NSWindow.willCloseNotification, object: newWindow)
        } else {
            stop()
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

extension AnnotationViewModel {
    func beginInlineOCR(_ image: NSImage, in parent: NSView, frame: CGRect, below toolbar: NSView? = nil) {
        guard inlineOCR == nil, !frame.isEmpty, let targetWindow = parent.window else { return }
        let overlay = InlineScreenshotOCR(frame: frame)
        overlay.clipsToBounds = true
        inlineOCR = overlay
        if let toolbar {
            parent.addSubview(overlay, positioned: .below, relativeTo: toolbar)
        } else {
            parent.addSubview(overlay)
        }
        parent.needsDisplay = true
        targetWindow.invalidateCursorRects(for: parent)
        targetWindow.makeFirstResponder(overlay)
        overlay.recognize(image)
    }

    func endInlineOCR() {
        guard let overlay = inlineOCR else { return }
        let parent = overlay.superview
        let targetWindow = overlay.window
        inlineOCR = nil
        overlay.stop()
        overlay.removeFromSuperview()
        if let parent {
            parent.needsDisplay = true
            targetWindow?.invalidateCursorRects(for: parent)
            targetWindow?.makeFirstResponder(parent)
        }
    }

    /// 仅消费选字相关快捷键，避免截图的 Esc、取色与标注键盘监听截走事件。
    func handleInlineOCREvent(_ event: NSEvent, pasteboard: NSPasteboard = .general) -> Bool {
        guard let overlay = inlineOCR, event.window === overlay.window else { return false }
        if event.type == .rightMouseDown {
            guard overlay.bounds.contains(overlay.convert(event.locationInWindow, from: nil)) else { return false }
            let menu = overlay.copyMenu()
            if menu.numberOfItems > 0 { NSMenu.popUpContextMenu(menu, with: event, for: overlay) }
            return true
        }
        guard event.type == .keyDown else { return false }
        if event.keyCode == 53 {
            endInlineOCR()
            return true
        }
        guard event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": overlay.copyText(to: pasteboard)
        case "a": overlay.selectAllText()
        default: return false
        }
        return true
    }
}

extension ScreenshotOverlayContentView {
    func beginInlineOCR(_ image: NSImage) {
        if deferUntilOutlineReady({ [weak self] in
            guard let self, let rect = self.selectionRect, let crop = self.croppedImage(for: rect) else { return }
            self.beginInlineOCR(crop)
        }) { return }
        guard !hasFinished, let rect = selectionRect, let model = annotationViewModel else { return }
        let path = outline(for: rect)
        let frame = ScreenshotWindowOutline.tightSelectionRect(for: rect, outline: path)
        let input = model.annotationService.layers.isEmpty
            ? image
            : ScreenshotWindowOutline.mask(image, selection: frame, outline: path)
        model.beginInlineOCR(input, in: self, frame: frame, below: selectionToolbarView)
    }
}
