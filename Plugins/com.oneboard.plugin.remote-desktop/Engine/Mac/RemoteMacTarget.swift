import AppKit
import ApplicationServices

/// A local grant is tied to a running process and its exact document window.
/// AX reads are restricted to focus, geometry, role and hit-testing. Never read text or a document path.
@MainActor
struct RemoteMacTarget {
    let app: NSRunningApplication
    private let application: AXUIElement
    private let window: AXUIElement
    private let system: AXUIElement

    enum Rejection: String {
        case access = "请保持 Mac 解锁，并检查辅助功能权限。"
        case application = "请先切到文本编辑、预览或 iWork 文稿，保持它在最前面。"
        case window = "未能识别当前文稿窗口，请点一下文稿正文再试。"
        case display = "请把整个文稿窗口移到共享的显示器内。"
        case focus = "请关闭弹窗并点一下文稿正文，再重新申请控制。"
    }

    static func current(rejected: (Rejection) -> Void) -> RemoteMacTarget? {
        guard RemoteMacSession.usable, RemoteMacInput.hasAccess else { rejected(.access); return nil }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.activationPolicy == .regular, app.isActive, !app.isTerminated,
              app.processIdentifier > 0, app.processIdentifier != getpid(),
              RemoteApplications.supports(app),
              !RemoteMacSession.isProtected(app) else { rejected(.application); return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        let system = AXUIElementCreateSystemWide()
        // Bound AX calls in the isolated engine, including communication with a hung application.
        guard AXUIElementSetMessagingTimeout(application, 0.04) == .success,
              AXUIElementSetMessagingTimeout(system, 0.04) == .success,
              let window = application.remoteElement(kAXFocusedWindowAttribute, retryIfBusy: true),
              window.remoteString(kAXRoleAttribute) == kAXWindowRole,
              window.remoteString(kAXSubroleAttribute) == kAXStandardWindowSubrole else {
            rejected(.window)
            return nil
        }
        return RemoteMacTarget(app: app, application: application, window: window, system: system)
    }

    func accepts(displayBounds: CGRect, point: CGPoint? = nil,
                 rejected: (Rejection) -> Void = { _ in }) -> Bool {
        guard RemoteMacSession.usable, RemoteMacInput.hasAccess, !app.isTerminated,
              app.isActive, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            rejected(.application)
            return false
        }
        guard let active = application.remoteElement(kAXFocusedWindowAttribute), CFEqual(active, window),
              let values = window.remoteWindowState() else { rejected(.window); return false }
        guard displayBounds.contains(values) else { rejected(.display); return false }
        guard let focus = system.remoteElement(kAXFocusedUIElementAttribute), permits(focus) else {
            rejected(.focus)
            return false
        }
        if let point {
            guard values.contains(point) else { return false }
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
                  let hit, permits(hit) else { return false }
        }
        return app.isActive && !app.isTerminated && RemoteMacSession.usable
    }

    private func permits(_ item: AXUIElement) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(item, &pid) == .success, pid == app.processIdentifier,
              let role = item.remoteString(kAXRoleAttribute) else { return false }
        if CFEqual(item, window) { return false }
        guard let top = item.remoteElement(kAXTopLevelUIElementAttribute), CFEqual(top, window) else {
            return false
        }
        // Reject all text fields, including password fields. Only document text areas accept
        // textual input. Do not click links, toolbar buttons, sheets, menus or system windows.
        switch role {
        case kAXTextAreaRole, kAXStaticTextRole, kAXGroupRole, kAXScrollAreaRole, kAXImageRole,
             kAXTableRole, kAXCellRole, kAXListRole, kAXRowRole, kAXOutlineRole:
            return item.remoteString(kAXSubroleAttribute) != kAXSecureTextFieldSubrole
        default:
            return false
        }
    }
}

private extension AXUIElement {
    func remoteValue(_ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success else { return nil }
        return value
    }

    func remoteString(_ key: String) -> String? { remoteValue(key) as? String }

    func remoteElement(_ key: String, retryIfBusy: Bool = false) -> AXUIElement? {
        var value: CFTypeRef?
        var status = AXUIElementCopyAttributeValue(self, key as CFString, &value)
        // Only retry cold focus lookup on this same application before pinning.
        // Event delivery must never retry a failed target check.
        if status == .cannotComplete && retryIfBusy {
            status = AXUIElementCopyAttributeValue(self, key as CFString, &value)
        }
        guard status == .success, let raw = value, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    func remoteWindowState() -> CGRect? {
        let attributes = [kAXPositionAttribute, kAXSizeAttribute, kAXModalAttribute, kAXMinimizedAttribute]
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(self, attributes as CFArray, [], &raw) == .success,
              let values = raw as? [AnyObject], values.count == attributes.count,
              CFGetTypeID(values[0]) == AXValueGetTypeID(), CFGetTypeID(values[1]) == AXValueGetTypeID(),
              values[2] as? Bool == false, values[3] as? Bool == false else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(values[0] as! AXValue, .cgPoint, &origin),
              AXValueGetValue(values[1] as! AXValue, .cgSize, &size),
              origin.x.isFinite, origin.y.isFinite,
              size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
