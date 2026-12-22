import AppKit
import OneBoardMCPTransport

/// 只在配置过的客户端发起有效握手时显示。始终不抢键盘焦点，配对完成或断连即关闭。
@MainActor enum PairingCode {
    private static var panel: NSPanel?
    private static var title = ""
    private static var code = ""

    static func run(_ profile: MCPProfile, digits: String, transfer: @escaping @Sendable () -> Void) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        title = profile.title
        code = String(digits.prefix(3)) + " " + String(digits.suffix(3))
        DispatchQueue.global(qos: .userInitiated).async {
            transfer()
            exit(0)
        }
        app.run()
    }

    static func present() {
        guard panel == nil, !code.isEmpty, let frame = NSScreen.main?.visibleFrame else { return }
        let window = NSPanel(contentRect: NSRect(x: frame.maxX - 280, y: frame.maxY - 132, width: 258, height: 108),
                             styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.level = .floating
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false
        window.sharingType = .none
        window.isReleasedWhenClosed = false
        let header = NSTextField(labelWithString: title + "   ·   OneBoard MCP")
        header.font = .systemFont(ofSize: 13, weight: .medium)
        header.textColor = .secondaryLabelColor
        let value = NSTextField(labelWithString: code)
        value.font = .monospacedDigitSystemFont(ofSize: 31, weight: .semibold)
        let stack = NSStackView(views: [header, value])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let content = window.contentView {
            content.addSubview(stack)
            NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                                         stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)])
        }
        panel = window
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { hide() }
    }

    static func hide() {
        code = ""
        panel?.orderOut(nil)
        panel = nil
    }
}
