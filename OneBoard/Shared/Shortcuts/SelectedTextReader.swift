import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import OneBoardCore

/// 统一读取前台应用当前选中的文本：优先通过 Accessibility API，失败时短暂释放修饰键后以 `⌘C` 兜底并恢复剪贴板。
@MainActor
enum SelectedTextReader {
    private static var pending: (pid: pid_t?, id: UUID, task: Task<String, Never>)?

    static func readSelectedText() async -> String {
        #if ONEBOARD_MAC_APP_STORE
        guard NSApp?.isActive == true else { return "" }
        return accessibilitySelection(pid: ProcessInfo.processInfo.processIdentifier) ?? ""
        #else
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let previous = pending {
            if previous.pid == sourcePID { return await previous.task.value }
            previous.task.cancel()
            _ = await previous.task.value
        }
        let readID = UUID()
        let task = Task { @MainActor in
            if let sourcePID, let direct = accessibilitySelection(pid: sourcePID) { return direct }
            // Option 快捷键仍按住时发送 Cmd+C，在部分应用会被识别成 Option+Cmd+C。
            let until = Date().addingTimeInterval(1)
            while !NSEvent.modifierFlags.intersection([.option, .command, .control, .shift]).isEmpty {
                guard Date() < until, !Task.isCancelled else { return "" }
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID else { return "" }
            _ = InstalledPluginStore.shared.performAction(
                forPluginID: OneBoardPluginID.clipboard,
                action: "setIgnorePasteboard",
                payloadJSON: "{\"ignore\":true}"
            )
            defer {
                _ = InstalledPluginStore.shared.performAction(
                    forPluginID: OneBoardPluginID.clipboard,
                    action: "setIgnorePasteboard",
                    payloadJSON: "{\"ignore\":false}"
                )
            }
            return await copySelectedText(sendCopy: { sendCopyShortcut(to: sourcePID) })
        }
        pending = (sourcePID, readID, task)
        let text = await task.value
        if pending?.id == readID { pending = nil }
        return text
        #endif
    }

    static func accessibilitySelection(pid: pid_t) -> String? {
        if pid == ProcessInfo.processInfo.processIdentifier,
           let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
            guard !(editor.delegate is NSSecureTextField) else { return "" }
            return (editor.string as NSString).substring(with: editor.selectedRange())
        }
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let focused = unsafeBitCast(value, to: AXUIElement.self)
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(focused, kAXSubroleAttribute as CFString, &role)
        if role as? String == kAXSecureTextFieldSubrole { return "" }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXSelectedTextAttribute as CFString, &selected) == .success else { return nil }
        return selected as? String
        #endif
    }

    #if !ONEBOARD_MAC_APP_STORE
    static func copySelectedText(pasteboard: NSPasteboard = .general, sendCopy: (() -> Void)? = nil) async -> String {
        let snapshot = PasteboardSnapshot(pasteboard: pasteboard)
        pasteboard.clearContents()
        let clearedCount = pasteboard.changeCount
        if let sendCopy { sendCopy() } else { sendCopyShortcut(to: nil) }
        let until = Date().addingTimeInterval(1.2)
        while pasteboard.changeCount == clearedCount && Date() < until && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let copied = pasteboard.changeCount != clearedCount ? pasteboard.string(forType: .string) ?? "" : ""
        snapshot.restore(to: pasteboard)
        return copied
    }

    private static func sendCopyShortcut(to pid: pid_t?) {
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x08, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x08, keyDown: false) else { return }
        keyDown.flags = .maskCommand; keyUp.flags = .maskCommand
        if let pid { keyDown.postToPid(pid); keyUp.postToPid(pid) }
        else { keyDown.post(tap: .cghidEventTap); keyUp.post(tap: .cghidEventTap) }
    }
    #endif
}

#if !ONEBOARD_MAC_APP_STORE
private struct PasteboardSnapshot {
    private let items: [NSPasteboardItem]

    init(pasteboard: NSPasteboard) {
        items = pasteboard.pasteboardItems?.map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                } else if let string = item.string(forType: type) {
                    copy.setString(string, forType: type)
                }
            }
            return copy
        } ?? []
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }
}
#endif
