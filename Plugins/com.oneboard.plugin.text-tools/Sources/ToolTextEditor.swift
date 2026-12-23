import AppKit
import SwiftUI
import UniformTypeIdentifiers

public enum ToolImageSource: Sendable {
    case file(URL)
    case data(Data)
}

/// 使用原生编辑器处理光标、撤销、应用内粘贴及图片拖放。
struct ToolTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    @Binding var imageTargeted: Bool
    let allowsImages: Bool
    let monospaced: Bool
    var highlightRange: NSRange? = nil
    let importImages: ([ToolImageSource]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = EditorScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = Editor()
        // 提前触发 TextKit 1 布局管理器，确保临时属性高亮稳定生效
        _ = editor.layoutManager
        editor.isRichText = false
        editor.drawsBackground = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainerInset = NSSize(width: 6, height: 4)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = context.coordinator
        editor.registerForDraggedTypes([.fileURL, .png, .tiff])
        scroll.documentView = editor
        updateNSView(scroll, context: context)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? Editor else { return }
        if editor.string != text { editor.string = text }
        let desiredFont: NSFont = monospaced ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 13)
        if editor.font != desiredFont { editor.font = desiredFont }
        if editor.textColor != .labelColor { editor.textColor = .labelColor }
        editor.allowsImages = allowsImages
        editor.importImages = importImages
        editor.onImageTargeted = { imageTargeted = $0 }
        let fullLength = (editor.string as NSString).length
        let prevRange = context.coordinator.lastHighlightRange
        if let layoutManager = editor.layoutManager {
            if fullLength > 0 {
                let fullRange = NSRange(location: 0, length: fullLength)
                layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)
                layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: fullRange)
                layoutManager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: fullRange)
                layoutManager.removeTemporaryAttribute(.underlineColor, forCharacterRange: fullRange)
            }
            if let highlightRange, fullLength > 0 {
                let safeLoc = max(0, min(highlightRange.location, fullLength - 1))
                let safeLen = max(1, min(highlightRange.length, fullLength - safeLoc))
                let safeRange = NSRange(location: safeLoc, length: safeLen)
                layoutManager.addTemporaryAttributes([
                    .backgroundColor: NSColor.systemRed.withAlphaComponent(0.24),
                    .foregroundColor: NSColor.systemRed,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: NSColor.systemRed,
                ], forCharacterRange: safeRange)
                layoutManager.ensureLayout(forCharacterRange: safeRange)
                if prevRange != safeRange {
                    context.coordinator.lastHighlightRange = safeRange
                    editor.scrollRangeToVisible(safeRange)
                }
                editor.needsDisplay = true
            } else {
                context.coordinator.lastHighlightRange = nil
            }
        }
        if focused && editor.window?.firstResponder !== editor {
            DispatchQueue.main.async { [weak editor] in
                guard let editor, context.coordinator.isAttached, context.coordinator.parent.focused else { return }
                editor.window?.makeFirstResponder(editor)
            }
        }
    }
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.isAttached = false
        guard let editor = scroll.documentView as? Editor else { return }
        editor.delegate = nil
        if editor.window?.firstResponder === editor { editor.window?.makeFirstResponder(nil) }
        editor.importImages = { _ in }
        editor.onImageTargeted = { _ in }
    }
    final class EditorScrollView: NSScrollView {
        override func tile() {
            super.tile()
            guard let editor = documentView as? NSTextView else { return }
            editor.minSize = NSSize(width: 0, height: contentSize.height)
            editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            let size = NSSize(width: contentSize.width, height: max(contentSize.height, editor.frame.height))
            if editor.frame.size != size { editor.setFrameSize(size) }
        }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var isAttached = true
        var lastHighlightRange: NSRange?
        var parent: ToolTextEditor
        init(_ parent: ToolTextEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
        }
        func textDidBeginEditing(_ notification: Notification) { parent.focused = true }
        func textDidEndEditing(_ notification: Notification) { parent.focused = false }
    }
    final class Editor: NSTextView {
        var allowsImages = false
        var onImageTargeted: (Bool) -> Void = { _ in }
        var importImages: ([ToolImageSource]) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window, window.firstResponder === window || window.firstResponder == nil { window.makeFirstResponder(self) }
        }
        static func imageSources(_ pasteboard: NSPasteboard) -> [ToolImageSource] {
            let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
                .filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            if !urls.isEmpty { return urls.map(ToolImageSource.file) }
            if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) { return [.data(data)] }
            return []
        }
        override func paste(_ sender: Any?) {
            let sources = allowsImages ? Self.imageSources(.general) : []
            if sources.isEmpty { super.paste(sender) } else { importImages(sources) }
        }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            if allowsImages && !Self.imageSources(sender.draggingPasteboard).isEmpty { onImageTargeted(true); return .copy }
            return super.draggingEntered(sender)
        }
        override func draggingExited(_ sender: NSDraggingInfo?) { onImageTargeted(false); super.draggingExited(sender) }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
            if allowsImages && !Self.imageSources(sender.draggingPasteboard).isEmpty { return true }
            return super.prepareForDragOperation(sender)
        }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            onImageTargeted(false)
            let sources = allowsImages ? Self.imageSources(sender.draggingPasteboard) : []
            if sources.isEmpty { return super.performDragOperation(sender) }
            importImages(sources)
            return true
        }
    }
}
