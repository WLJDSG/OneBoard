import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// One sequence belongs to one grant and its pinned document window.
struct RemoteMacClicks {
    private var first: (button: CGMouseButton, point: CGPoint, time: TimeInterval)?
    private(set) var pressed: Int64 = 0

    mutating func down(_ button: CGMouseButton, at point: CGPoint,
                       time: TimeInterval, interval: TimeInterval) -> Int64 {
        moved(to: point)
        if let first, pressed == 0, first.button == button,
           time >= first.time, time - first.time <= interval {
            self.first = nil
            pressed = 2
        } else {
            first = (button, point, time)
            pressed = 1
        }
        return pressed
    }

    mutating func up(at point: CGPoint) -> Int64 {
        moved(to: point)
        defer { pressed = 0 }
        return pressed
    }

    mutating func moved(to point: CGPoint) {
        // Window Server coordinates are display points, independent of video scaling.
        if let first, hypot(point.x - first.point.x, point.y - first.point.y) > 5 {
            self.first = nil
        }
    }

    // Preserve an outstanding down's count for its matching up, even during a drag.
    mutating func interrupt() { first = nil }
}

/// A narrow OS adapter. The caller must check the shared kernel's current control lease,
/// identity, input sequence and geometry version before calling each operation.
@MainActor
final class RemoteMacInput {
    enum ControlScope: Equatable {
        case document
        case desktop
    }

    private(set) var scope: ControlScope = .document
    private var target: RemoteMacTarget?
    private var prepared: RemoteMacTarget?
    private(set) var rejection: RemoteMacTarget.Rejection?
    private var watch: RemoteMacSessionWatch?
    private var onRevoke: (() -> Void)?
    private var display = kCGNullDirectDisplay
    private var bounds = CGRect.zero
    private var pointer: CGPoint?
    private var heldButton: CGMouseButton?
    private var clicks = RemoteMacClicks()
    private var heldKeys = Set<CGKeyCode>()
    private(set) var lastDeliveredUptime: TimeInterval?
    var lastRemoteInputAge: TimeInterval? {
        guard let lastDeliveredUptime else { return nil }
        return max(0, ProcessInfo.processInfo.systemUptime - lastDeliveredUptime)
    }
    private let source = CGEventSource(stateID: .privateState)

    #if REMOTE_EPHEMERAL_VAULT
    static var hasAccess: Bool { false }
    #else
    static var hasAccess: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }
    #endif

    enum AccessPrompt { case accessibility, postEvents }

    static func missingAccess(trusted: Bool, canPost: Bool) -> AccessPrompt? {
        if !trusted { return .accessibility }
        return canPost ? nil : .postEvents
    }

    /// Call only from a local, explicit request for input permission, with video suspended.
    @discardableResult
    static func requestAccess() -> Bool {
        guard RemoteMacSession.usable else { return false }
        switch missingAccess(trusted: AXIsProcessTrusted(), canPost: CGPreflightPostEventAccess()) {
        case .accessibility:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .postEvents:
            _ = CGRequestPostEventAccess()
        case nil: return true
        }
        return hasAccess
    }

    /// Optionally pin a window before a non-activating local approval UI is shown.
    @discardableResult
    func prepareTarget() -> String? {
        rejection = nil
        guard target == nil else { return nil }
        prepared = RemoteMacTarget.current { rejection = $0 }
        guard let prepared else { return nil }
        return prepared.app.localizedName ?? "文稿"
    }

    @discardableResult
    func authorize(displayID: CGDirectDisplayID,
                   scope requestedScope: ControlScope = .document,
                   onRevoke: @escaping () -> Void) -> Bool {
        let request = prepared
        revoke()
        guard source != nil, let frame = RemoteMacSession.bounds(displayID), RemoteMacSession.usable else {
            return false
        }
        if requestedScope == .desktop {
            guard !RemoteMacSession.isProtected(NSWorkspace.shared.frontmostApplication) else {
                rejection = .application
                return false
            }
            scope = .desktop
            display = displayID
            bounds = frame
            target = nil
            self.onRevoke = onRevoke
            watch = RemoteMacSessionWatch(interrupt: { [weak self] in self?.invalidate() },
                                          activation: { [weak self] in
                                              if RemoteMacSession.isProtected(NSWorkspace.shared.frontmostApplication) {
                                                  self?.invalidate()
                                              }
                                          }, spaceChanged: { [weak self] in
                                              self?.releaseAll()
                                              _ = self?.validated()
                                          })
            return true
        }
        guard let candidate = request,
              candidate.accepts(displayBounds: frame, rejected: { rejection = $0 }) else { return false }
        scope = .document
        display = displayID
        bounds = frame
        target = candidate
        self.onRevoke = onRevoke
        watch = RemoteMacSessionWatch(interrupt: { [weak self] in self?.invalidate() },
                                      activation: { [weak self] in self?.invalidate() })
        return true
    }

    private func invalidate() {
        let notify = onRevoke
        revoke()
        notify?()
    }

    func revoke() {
        releaseAll()
        onRevoke = nil
        watch = nil
        scope = .document
        target = nil
        prepared = nil
        pointer = nil
        bounds = .zero
        display = kCGNullDirectDisplay
    }

    func releaseAll() {
        defer {
            heldKeys.removeAll(keepingCapacity: false)
            heldButton = nil
            clicks = RemoteMacClicks()
        }
        guard let source else { return }
        if scope == .desktop {
            if let heldButton, let pointer {
                let type: CGEventType = heldButton == .left ? .leftMouseUp : .rightMouseUp
                if let event = CGEvent(mouseEventSource: source, mouseType: type,
                                       mouseCursorPosition: pointer, mouseButton: heldButton) {
                    event.flags = []
                    event.setIntegerValueField(.mouseEventClickState, value: clicks.pressed)
                    event.post(tap: .cghidEventTap)
                }
            }
            for code in heldKeys where Self.modifier(code) == nil {
                let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
                event?.flags = []
                event?.post(tap: .cghidEventTap)
            }
            return
        }
        guard let app = target?.app, !app.isTerminated else { return }
        // Never redirect even a release event to the newly focused application.
        if let heldButton, let pointer {
            let type: CGEventType = heldButton == .left ? .leftMouseUp : .rightMouseUp
            if let event = CGEvent(mouseEventSource: source, mouseType: type,
                                   mouseCursorPosition: pointer, mouseButton: heldButton) {
                event.flags = []
                event.setIntegerValueField(.mouseEventClickState, value: clicks.pressed)
                event.postToPid(app.processIdentifier)
            }
        }
        for code in heldKeys where Self.modifier(code) == nil {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
            event?.flags = []
            event?.postToPid(app.processIdentifier)
        }
    }

    private func deliver(_ event: CGEvent, to pid: pid_t?) {
        if scope == .desktop {
            event.post(tap: .cghidEventTap)
            lastDeliveredUptime = ProcessInfo.processInfo.systemUptime
        } else if let pid {
            event.postToPid(pid)
            lastDeliveredUptime = ProcessInfo.processInfo.systemUptime
        }
    }

    private func validated(at position: CGPoint? = nil) -> pid_t? {
        guard RemoteMacSession.bounds(display) == bounds, RemoteMacSession.usable else {
            invalidate()
            return nil
        }
        if scope == .desktop {
            guard !RemoteMacSession.isProtected(NSWorkspace.shared.frontmostApplication) else {
                invalidate()
                return nil
            }
            return 0
        }
        guard let target else { return nil }
        guard target.accepts(displayBounds: bounds, point: position) else {
            invalidate()
            return nil
        }
        return target.app.processIdentifier
    }

    static func point(x: Double, y: Double, in bounds: CGRect) -> CGPoint? {
        guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y),
              bounds.size.width >= 2, bounds.size.height >= 2, !bounds.isInfinite,
              bounds.minX.isFinite, bounds.minY.isFinite, bounds.maxX.isFinite, bounds.maxY.isFinite
        else { return nil }
        // Window Server coordinates use a top-left origin. Keep the last pixel in this display.
        return CGPoint(x: bounds.minX + x * (bounds.width - 1),
                       y: bounds.minY + y * (bounds.height - 1))
    }

    @discardableResult
    func move(x: Double, y: Double) -> Bool {
        let kind: CGEventType
        switch heldButton {
        case .left?: kind = .leftMouseDragged
        case .right?: kind = .rightMouseDragged
        default: kind = .mouseMoved
        }
        return postMouse(kind, atX: x, y: y, button: heldButton ?? .left)
    }

    @discardableResult
    func button(x: Double, y: Double, button: Int, down: Bool) -> Bool {
        guard button == 0 || button == 1 else { releaseAll(); return false }
        let key: CGMouseButton = button == 0 ? .left : .right
        guard down ? heldButton == nil : heldButton == key else { releaseAll(); return false }
        let kind: CGEventType
        if key == .left { kind = down ? .leftMouseDown : .leftMouseUp }
        else { kind = down ? .rightMouseDown : .rightMouseUp }
        guard postMouse(kind, atX: x, y: y, button: key) else { releaseAll(); return false }
        heldButton = down ? key : nil
        return true
    }

    private func postMouse(_ type: CGEventType, atX x: Double, y: Double, button: CGMouseButton) -> Bool {
        guard let point = Self.point(x: x, y: y, in: bounds),
              let pid = validated(at: point), let source,
              let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: button) else {
            releaseAll()
            return false
        }
        event.flags = heldKeys.compactMap(Self.modifier).reduce(CGEventFlags()) { $0.union($1) }
        switch type {
        case .leftMouseDown, .rightMouseDown:
            let count = clicks.down(button, at: point, time: ProcessInfo.processInfo.systemUptime,
                                    interval: NSEvent.doubleClickInterval)
            event.setIntegerValueField(.mouseEventClickState, value: count)
        case .leftMouseUp, .rightMouseUp:
            event.setIntegerValueField(.mouseEventClickState, value: clicks.up(at: point))
        case .leftMouseDragged, .rightMouseDragged:
            clicks.interrupt()
        default:
            clicks.moved(to: point)
        }
        pointer = point
        deliver(event, to: pid)
        return true
    }

    @discardableResult
    func scroll(dx: Int, dy: Int, phase: RemoteScrollPhase = .wheel) -> Bool {
        clicks.interrupt()
        guard (-2048...2048).contains(dx), (-2048...2048).contains(dy),
              let point = pointer, let pid = validated(at: point), let source,
              let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                  wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return false }
        event.flags = []
        event.location = point
        Self.setPhase(phase, on: event)
        deliver(event, to: pid)
        return true
    }

    static func setPhase(_ phase: RemoteScrollPhase, on event: CGEvent) {
        let touch: CGScrollPhase
        switch phase {
        case .wheel: return
        case .began: touch = .began
        case .changed: touch = .changed
        case .ended: touch = .ended
        case .cancelled: touch = .cancelled
        case .momentumBegan, .momentumChanged, .momentumEnded:
            // CGMomentumScrollPhase begin, continue, end.
            let value: Int64 = phase == .momentumBegan ? 1 : (phase == .momentumEnded ? 3 : 2)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: value)
            return
        }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(touch.rawValue))
    }

    private static func modifier(_ code: CGKeyCode) -> CGEventFlags? {
        switch Int(code) {
        case kVK_Control, kVK_RightControl: return .maskControl
        case kVK_Option, kVK_RightOption: return .maskAlternate
        case kVK_Shift, kVK_RightShift: return .maskShift
        case kVK_Command, kVK_RightCommand: return .maskCommand
        default: return nil
        }
    }

    // Only named actions may use these chords. Never expand the raw key allowlist.
    enum Shortcut {
        case desktop(DesktopAction)
        case presentation(PresentationAction)

        func events(scope: ControlScope, frontmost: String?, source: CGEventSource) -> [CGEvent]? {
            let codes: [CGKeyCode]
            switch self {
            case .desktop(let action):
                guard scope == .desktop else { return nil }
                codes = action.keyCodes
            case .presentation(let action):
                guard PresentationAction.isAllowed(bundleID: frontmost) else { return nil }
                codes = action.keyCodes
            }
            guard let key = codes.last,
                  let press = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
                  let lift = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
            else { return nil }
            var flags = CGEventFlags()
            for code in codes.dropLast() {
                switch Int(code) {
                case kVK_Control: flags.insert(.maskControl)
                case kVK_Command: flags.insert(.maskCommand)
                case kVK_Option: flags.insert(.maskAlternate)
                default: return nil
                }
            }
            press.flags = flags
            lift.flags = flags
            // The application switcher commits its selection on Command release.
            if case .desktop(.appSwitcher) = self {
                guard let release = CGEvent(keyboardEventSource: source,
                                            virtualKey: CGKeyCode(kVK_Command), keyDown: false) else { return nil }
                release.type = .flagsChanged
                release.flags = []
                return [press, lift, release]
            }
            return [press, lift]
        }
    }

    func perform(_ shortcut: Shortcut) -> Bool {
        guard heldKeys.isEmpty, heldButton == nil, let source, let pid = validated(),
              let events = shortcut.events(scope: scope,
                  frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, source: source)
        else { return false }
        clicks.interrupt()
        if case .desktop(.missionControl) = shortcut {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"),
                                               configuration: .init(), completionHandler: nil)
            return true
        }
        for event in events { deliver(event, to: pid) }
        return true
    }

    func runBinding(_ binding: RemoteHostBridge.Binding) {
        guard scope == .desktop, heldKeys.isEmpty, heldButton == nil,
              let pid = validated(), let source,
              let down = CGEvent(keyboardEventSource: source, virtualKey: binding.code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: binding.code, keyDown: false) else { return }
        clicks.interrupt()
        down.flags = binding.flags
        up.flags = binding.flags
        deliver(down, to: pid)
        deliver(up, to: pid)
    }

    /// Modifiers are flags on an allowed key, never standalone OS-wide events.
    @discardableResult
    func key(code: UInt16, down: Bool) -> Bool {
        clicks.interrupt()
        guard let pid = validated(), let source else { return false }
        if Self.modifier(code) != nil {
            if down { heldKeys.insert(code) } else { heldKeys.remove(code) }
            return true
        }
        let flags = heldKeys.compactMap(Self.modifier).reduce(CGEventFlags()) { $0.union($1) }
        if down {
            let allowed: Bool
            if scope == .desktop {
                let blocked = flags.contains([.maskCommand, .maskControl]) && Int(code) == kVK_ANSI_Q ||
                    flags.contains([.maskCommand, .maskAlternate]) && Int(code) == kVK_Escape ||
                    flags.contains([.maskControl, .maskAlternate]) && Int(code) == kVK_Escape
                let functionKey = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
                                   kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12].contains(Int(code))
                allowed = !blocked && (functionKey || Int(code) <= kVK_Escape || (kVK_Home...kVK_UpArrow).contains(Int(code)))
            } else if flags.contains(.maskCommand) {
                allowed = [kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_A, kVK_ANSI_X, kVK_ANSI_Z].contains(Int(code))
            } else {
                switch Int(code) {
                case 0...47, kVK_Space, kVK_ANSI_Grave, kVK_Delete, kVK_Escape,
                     kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow,
                     kVK_PageUp, kVK_PageDown, kVK_ForwardDelete, kVK_Home, kVK_End:
                    allowed = true
                default: allowed = false
                }
            }
            guard allowed, heldKeys.count < 16, !heldKeys.contains(code) else { return false }
        } else if !heldKeys.contains(code) {
            return false
        }
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else {
            releaseAll()
            return false
        }
        event.flags = flags
        if down { heldKeys.insert(code) } else { heldKeys.remove(code) }
        deliver(event, to: pid)
        return true
    }

    @discardableResult
    func text(_ value: String) -> Bool {
        clicks.interrupt()
        guard heldKeys.isEmpty, heldButton == nil, !value.isEmpty, value.utf16.count <= 256,
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let source else { return false }
        // Each event has a bounded Unicode payload. Never split a surrogate pair or use the clipboard.
        var units: [UInt16] = []
        func submit() -> Bool {
            guard let pid = validated(),
                  let press = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let lift = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else { return false }
            units.withUnsafeBufferPointer {
                press.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
            }
            press.flags = []
            lift.flags = []
            deliver(press, to: pid)
            deliver(lift, to: pid)
            units.removeAll(keepingCapacity: true)
            return true
        }
        for scalar in value.unicodeScalars {
            if units.count + scalar.utf16.count > 16 && !submit() { return false }
            units.append(contentsOf: scalar.utf16)
        }
        return submit()
    }
}
