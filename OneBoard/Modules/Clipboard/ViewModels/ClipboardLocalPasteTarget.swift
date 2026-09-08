import AppKit

/// 打开剪贴板前保存应用内的编辑目标，关闭浮窗后恢复原光标位置。
/// 仅持有弱引用，目标关闭后不会误投递到其他窗口，也不需要模拟系统按键。
@MainActor
final class ClipboardLocalPasteTarget {
    private weak var window: NSWindow?
    private weak var editor: NSTextView?
    private let selection: NSRange

    init?(window: NSWindow?) {
        guard let window, let editor = window.firstResponder as? NSTextView,
              editor.isEditable, editor.window === window else { return nil }
        self.window = window
        self.editor = editor
        self.selection = editor.selectedRange()
    }

    @discardableResult
    func paste() -> Bool {
        guard let window, window.isVisible, let editor, editor.window === window, editor.isEditable else { return false }
        window.makeKeyAndOrderFront(nil)
        guard window.makeFirstResponder(editor) else { return false }
        let length = (editor.string as NSString).length
        let location = min(selection.location, length)
        editor.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
        editor.paste(nil)
        return true
    }
}
