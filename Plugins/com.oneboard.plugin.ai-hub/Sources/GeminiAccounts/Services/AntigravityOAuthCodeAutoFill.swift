import AppKit
import ApplicationServices

/// 每次显式登录独享。只操作前台浏览器的 Antigravity 回调页，手动粘贴始终可用。
enum AntigravityOAuthCodeAutoFill {
    private static let browserBundleIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.apple.Safari",
        "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser",
        "org.chromium.Chromium", "com.vivaldi.Vivaldi",
    ]
    private static let copyButtonLabels = [
        "复制到剪贴板", "复制授权码", "复制代码", "Copy to clipboard", "Copy authorization code", "Copy code",
    ]

    static func isCallback(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "antigravity.google" && url.port == nil
            && url.user == nil && url.password == nil && url.path == "/oauth-callback"
    }

    static func isAuthorizationCode(_ text: String) -> Bool {
        text.hasPrefix("4/") && (20...4096).contains(text.utf8.count)
            && text.dropFirst(2).utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    || $0 == 45 || $0 == 95 || $0 == 46
            }
    }

    /// 仅接受本次登录对应的官方回调页。Google 可能把授权码中的斜杠编码为 %2F。
    static func callbackMatches(_ url: URL, authorizationURL: URL) -> Bool {
        guard isCallback(url) else { return false }
        let states = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "state" } ?? []
        if states.isEmpty { return true } // 部分版本在展示授权码前会清理地址栏。
        guard states.count == 1, let state = states.first?.value, !state.isEmpty else { return false }
        return URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false)?.queryItems?
            .contains { $0.name == "state" && $0.value == state } == true
    }

    static func normalizedCode(_ input: String, authorizationURL: URL) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 8192, !text.contains(where: \.isNewline) else { return nil }
        if let code = text.removingPercentEncoding, isAuthorizationCode(code) { return code }
        guard let url = URL(string: text), callbackMatches(url, authorizationURL: authorizationURL),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let codes = items.filter { $0.name == "code" }
        guard codes.count == 1, let code = codes.first?.value, isAuthorizationCode(code) else { return nil }
        return code
    }

    /// 保存标签本身而非序号。窗口切页、页面跳转或原标签关闭后绝不发送全局快捷键。
    struct LoginTab: @unchecked Sendable {
        let window: AXUIElement
        let tab: AXUIElement

        func isSelectedCallback() -> Bool {
            guard let url = document(window), isCallback(url),
                  let title = attribute(window, kAXTitleAttribute) as? String,
                  title.localizedCaseInsensitiveContains("antigravity"),
                  let current = selectedTab(window) else { return false }
            return CFEqual(current, tab)
        }

        func closeAfterSuccess() {
            #if ONEBOARD_MAC_APP_STORE
            return
            #else
            guard isSelectedCallback() else { return }
            let children = attribute(tab, kAXChildrenAttribute) as? [AXUIElement] ?? []
            guard let close = children.first(where: { child in
                guard attribute(child, kAXRoleAttribute) as? String == kAXButtonRole,
                      let label = attribute(child, kAXDescriptionAttribute) as? String else { return false }
                return ["关闭", "关闭标签页", "關閉", "關閉分頁", "close", "close tab"].contains(label.lowercased())
            }), isSelectedCallback() else { return }
            AXUIElementPerformAction(close, kAXPressAction as CFString)
            #endif
        }
    }

    static func waitForCode(
        authorizationURL: URL,
        onTab: @Sendable (LoginTab) async -> Void
    ) async -> String? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        guard AXIsProcessTrusted() else { return nil }
        let deadline = ContinuousClock.now + .seconds(60)
        var loginWindow: AXUIElement?
        var boundTab: LoginTab?
        var attempts = 0
        while !Task.isCancelled && ContinuousClock.now < deadline {
            if let app = NSWorkspace.shared.frontmostApplication,
               let bundle = app.bundleIdentifier, browserBundleIDs.contains(bundle),
               let value = attribute(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute),
               CFGetTypeID(value) == AXUIElementGetTypeID() {
                let window = value as! AXUIElement
                if let url = document(window) {
                    if boundTab == nil, matchesLogin(url, authorizationURL: authorizationURL) {
                        loginWindow = window
                        if let tab = selectedTab(window) {
                            let target = LoginTab(window: window, tab: tab)
                            boundTab = target
                            await onTab(target)
                        }
                    }
                    if let loginWindow, CFEqual(loginWindow, window), callbackMatches(url, authorizationURL: authorizationURL),
                       let title = attribute(window, kAXTitleAttribute) as? String,
                       title.localizedCaseInsensitiveContains("antigravity"),
                       boundTab?.isSelectedCallback() ?? (bundle == "com.apple.Safari"),
                       let page = find(in: window, webContent: false, matching: { element, role in
                           guard role == "AXWebArea", let pageURL = attribute(element, kAXURLAttribute) as? URL else { return false }
                           return callbackMatches(pageURL, authorizationURL: authorizationURL)
                       }),
                       let button = find(in: page, webContent: true, matching: isCopyButton),
                       !Task.isCancelled, app.isActive,
                       document(window).map({ callbackMatches($0, authorizationURL: authorizationURL) }) == true {
                        if let code = pressCopyButtonAndReadClipboard(button, authorizationURL: authorizationURL) { return code }
                        attempts += 1
                        if attempts >= 3 { return nil }
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(boundTab == nil ? 120 : 300))
        }
        return nil
        #endif
    }

    /// Google 选择账号时可能将原始请求嵌入 continue 参数。
    static func matchesLogin(_ url: URL, authorizationURL: URL) -> Bool {
        guard url.scheme == "https", url.host == "accounts.google.com",
              let items = URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        let page = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        return items.contains { item in
            guard ["state", "code_challenge"].contains(item.name),
                  let value = item.value, value.count >= 16 else { return false }
            return page.contains(value)
        }
    }

    private static func document(_ window: AXUIElement) -> URL? {
        guard let value = attribute(window, kAXDocumentAttribute) as? String else { return nil }
        return URL(string: value)
    }

    private static func selectedTab(_ window: AXUIElement) -> AXUIElement? {
        find(in: window, webContent: false) { element, role in
            role == kAXRadioButtonRole && attribute(element, kAXSubroleAttribute) as? String == "AXTabButton"
                && attribute(element, kAXSelectedAttribute) as? Bool == true
        }
    }

    private static func isCopyButton(_ element: AXUIElement, _ role: String) -> Bool {
        guard role == kAXButtonRole else { return false }
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
            if let label = attribute(element, name) as? String,
               copyButtonLabels.contains(where: { label.localizedCaseInsensitiveContains($0) }) { return true }
        }
        return false
    }

    private static func find(
        in root: AXUIElement, webContent: Bool,
        matching: (AXUIElement, String) -> Bool
    ) -> AXUIElement? {
        var stack = [root]
        for _ in 0..<600 {
            guard !Task.isCancelled, let node = stack.popLast() else { break }
            let role = attribute(node, kAXRoleAttribute) as? String ?? ""
            if matching(node, role) { return node }
            if role == "AXWebArea" && (!webContent || !CFEqual(node, root)) { continue }
            if role == kAXToolbarRole { continue }
            let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
            stack.append(contentsOf: children.prefix(600 - stack.count).reversed())
        }
        return nil
    }

    private static func pressCopyButtonAndReadClipboard(_ button: AXUIElement, authorizationURL: URL) -> String? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        let pasteboard = NSPasteboard.general
        let previousCount = pasteboard.changeCount
        var items: [NSPasteboardItem] = []
        var remainingBytes = 8 * 1024 * 1024
        for item in pasteboard.pasteboardItems ?? [] {
            let copy = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= remainingBytes else { return nil }
                remainingBytes -= data.count
                copy.setData(data, forType: type)
            }
            items.append(copy)
        }
        guard !Task.isCancelled, pasteboard.changeCount == previousCount,
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { return nil }
        let deadline = Date().addingTimeInterval(1.5)
        while pasteboard.changeCount == previousCount && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.04)
        }
        let copiedCount = pasteboard.changeCount
        guard copiedCount != previousCount,
              let input = pasteboard.string(forType: .string),
              let code = normalizedCode(input, authorizationURL: authorizationURL), pasteboard.changeCount == copiedCount else { return nil }
        pasteboard.clearContents()
        if !items.isEmpty { pasteboard.writeObjects(items) }
        return code
        #endif
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
        #endif
    }
}
