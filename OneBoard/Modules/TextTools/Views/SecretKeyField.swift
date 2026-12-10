import OneBoardCore
import OneBoardDesignSystem
import AppKit
import SwiftUI

/// 固定边界的原生密钥输入器；显隐切换与拆卸前先结束编辑，避免共享 field editor 残留。
struct SecretKeyField: NSViewRepresentable {
    @Binding var text: String
    var revealed: Bool
    var placeholder = L10n.tr("输入密钥")

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> KeyFieldContainer { KeyFieldContainer() }
    func updateNSView(_ view: KeyFieldContainer, context: Context) {
        context.coordinator.parent = self
        view.configure(text: text, revealed: revealed, placeholder: placeholder, delegate: context.coordinator)
    }
    static func dismantleNSView(_ view: KeyFieldContainer, coordinator: Coordinator) { view.detachEditor() }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: KeyFieldContainer, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: 30)
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SecretKeyField
        init(_ parent: SecretKeyField) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }
    }
}

final class KeyFieldContainer: NSView {
    private(set) var field: NSTextField?
    private var revealed: Bool?
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    func configure(text: String, revealed: Bool, placeholder: String, delegate: NSTextFieldDelegate) {
        if self.revealed != revealed {
            detachEditor()
            field?.removeFromSuperview()
            let replacement = revealed ? NSTextField() : NSSecureTextField()
            replacement.isBordered = false
            replacement.drawsBackground = false
            replacement.focusRingType = .none
            replacement.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            replacement.textColor = .labelColor
            replacement.isEditable = true
            replacement.isSelectable = true
            replacement.usesSingleLineMode = true
            replacement.cell?.wraps = false
            replacement.cell?.isScrollable = true
            replacement.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            replacement.setContentHuggingPriority(.defaultLow, for: .horizontal)
            wantsLayer = true
            layer?.masksToBounds = true
            addSubview(replacement)
            field = replacement
            self.revealed = revealed
        }
        field?.delegate = delegate
        field?.placeholderString = placeholder
        field?.setAccessibilityLabel(placeholder)
        if field?.stringValue != text { field?.stringValue = text }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        field?.frame = NSRect(x: 0, y: max(0, (bounds.height - 18) / 2), width: max(0, bounds.width), height: 18)
    }
    func detachEditor() {
        guard let field else { return }
        if field.currentEditor() != nil {
            window?.makeFirstResponder(nil)
            window?.endEditing(for: field)
            field.abortEditing()
        }
        field.delegate = nil
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { detachEditor() }
        super.viewWillMove(toWindow: newWindow)
    }
}
