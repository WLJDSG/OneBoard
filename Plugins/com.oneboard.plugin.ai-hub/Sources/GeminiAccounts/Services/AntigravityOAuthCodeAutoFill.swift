import AppKit
import ApplicationServices

/// Antigravity 浏览器授权完成后，回调页会显示一次性授权码，并提供
/// “复制到剪贴板”按钮。这里只在浏览器前台、页面标题属于 Antigravity 时
/// 按下该按钮，读取剪贴板后立即还原用户原剪贴板，再把授权码交给 CLI。
///
/// 浏览器不支持辅助功能树、页面改版或用户切回 OneBoard 时返回 nil，
/// 由页面上的手动粘贴框兜底；不读取授权页之外的内容。
enum AntigravityOAuthCodeAutoFill {
    struct CaptureOutcome {
        let pressedCopyButton: Bool
        let code: String?
    }

    private static let browserBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.apple.Safari",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "company.thebrowser.Browser",
        "org.chromium.Chromium",
        "com.vivaldi.Vivaldi",
    ]

    private static let copyButtonLabels = [
        "复制到剪贴板",
        "复制授权码",
        "复制代码",
        "Copy to clipboard",
        "Copy authorization code",
        "Copy code",
    ]

    /// 仅当前台应用是受支持浏览器、且窗口属于 Antigravity 授权页时尝试抓取。
    static func captureCodeIfAvailable() -> CaptureOutcome {
        guard AXIsProcessTrusted(),
              let application = NSWorkspace.shared.frontmostApplication,
              let bundleID = application.bundleIdentifier,
              browserBundleIDs.contains(bundleID) else {
            return CaptureOutcome(pressedCopyButton: false, code: nil)
        }

        let axApplication = AXUIElementCreateApplication(application.processIdentifier)
        guard let windows = attribute(axApplication, kAXWindowsAttribute) as? [AXUIElement] else {
            return CaptureOutcome(pressedCopyButton: false, code: nil)
        }

        for window in windows {
            guard let title = attribute(window, kAXTitleAttribute) as? String,
                  title.localizedCaseInsensitiveContains("antigravity"),
                  let button = findCopyButton(in: window, depth: 0) else {
                continue
            }
            let code = pressCopyButtonAndReadClipboard(button)
            return CaptureOutcome(pressedCopyButton: true, code: code)
        }
        return CaptureOutcome(pressedCopyButton: false, code: nil)
    }

    private static func findCopyButton(in element: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth <= 64 else { return nil }

        let role = attribute(element, kAXRoleAttribute) as? String ?? ""
        if role == "AXButton" {
            let title = attribute(element, kAXTitleAttribute) as? String ?? ""
            let description = attribute(element, kAXDescriptionAttribute) as? String ?? ""
            let help = attribute(element, kAXHelpAttribute) as? String ?? ""
            let label = "\(title) \(description) \(help)"
            if copyButtonLabels.contains(where: { label.localizedCaseInsensitiveContains($0) }) {
                return element
            }
        }

        let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        for child in children {
            if let match = findCopyButton(in: child, depth: depth + 1) {
                return match
            }
        }
        return nil
    }

    private static func pressCopyButtonAndReadClipboard(_ button: AXUIElement) -> String? {
        let pasteboard = NSPasteboard.general
        let previousItems = pasteboard.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
        let previousChangeCount = pasteboard.changeCount

        guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            return nil
        }

        let deadline = Date().addingTimeInterval(1.5)
        while pasteboard.changeCount == previousChangeCount && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }

        // 按钮未真正写入剪贴板时不能把用户原有内容当作授权码提交。
        guard pasteboard.changeCount != previousChangeCount else {
            restore(pasteboard, items: previousItems)
            return nil
        }
        let code = pasteboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        restore(pasteboard, items: previousItems)

        guard let code,
              code.count >= 8,
              code.count <= 4096,
              !code.contains(where: \.isNewline) else {
            return nil
        }
        return code
    }

    private static func restore(_ pasteboard: NSPasteboard, items: [NSPasteboardItem]?) {
        pasteboard.clearContents()
        if let items, !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }
}
