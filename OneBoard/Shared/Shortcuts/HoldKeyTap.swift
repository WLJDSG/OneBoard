import AppKit
import Carbon.HIToolbox

/// 只暂存单独按下的绑定键。短按在原事件流中补发，避免再次进入本监听器。
@MainActor
final class HoldKeyTap {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    enum Target: Equatable {
        case keyboard(CGKeyCode)
        case mouse(Int)

        var events: [CGEventType] {
            switch self {
            case .keyboard: return [.keyDown, .keyUp, .flagsChanged]
            case .mouse: return [.otherMouseDown, .otherMouseUp, .otherMouseDragged]
            }
        }
    }

    private var target: Target?
    private var pending: CGEvent?
    private var owner: pid_t?
    private(set) var startedAt: TimeInterval?
    var active: Bool { port != nil }
    var recording = false

    func configure(_ next: Target?) {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        if target == next && active { return }
        stop()
        guard let next, AXIsProcessTrusted() else { return }
        let mask = next.events.reduce(CGEventMask(0)) {
            $0 | (1 << $1.rawValue)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { proxy, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let filter = Unmanaged<HoldKeyTap>.fromOpaque(info).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        filter.reset()
                        if let port = filter.port, type == .tapDisabledByTimeout {
                            CGEvent.tapEnable(tap: port, enable: true)
                        } else { filter.stop() }
                        return Unmanaged.passUnretained(event)
                    }
                    let pass = filter.handle(type, event, now: ProcessInfo.processInfo.systemUptime) {
                        $0.tapPostEvent(proxy)
                    }
                    return pass ? Unmanaged.passUnretained(event) : nil
                }
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            AppLogger.shared.error("[HoldKeyTap] Failed to install keyboard or mouse hold filter")
            return
        }
        target = next
        port = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        #endif
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
        target = nil
        reset()
    }

    func reset() {
        pending = nil
        owner = nil
        startedAt = nil
    }

    init(target: Target? = nil) { self.target = target }

    static func exceededDragThreshold(from origin: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - origin.x, point.y - origin.y) > 5
    }

    private func handleMouse(_ button: Int, _ type: CGEventType, _ event: CGEvent,
                             now: TimeInterval, replay: (CGEvent) -> Void) -> Bool {
        guard event.getIntegerValueField(.mouseEventButtonNumber) == Int64(button) else { return true }
        switch type {
        case .otherMouseDown:
            reset()
            guard event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty,
                  let copy = event.copy() else { return true }
            pending = copy
            startedAt = now
            return false
        case .otherMouseDragged:
            guard let pending, let startedAt else { return true }
            // 窗口打开后允许移动到键位上。计时期间越界则还原按下，随后整次拖动交给原应用。
            guard now - startedAt < OptionHoldState.threshold,
                  Self.exceededDragThreshold(from: pending.location, to: event.location) else { return false }
            reset()
            replay(pending)
            return true
        case .otherMouseUp:
            guard let pending, let startedAt else { return true }
            defer { reset() }
            guard now - startedAt < OptionHoldState.threshold else { return false }
            replay(pending)
            return true
        default:
            return true
        }
    }

    func handle(_ type: CGEventType, _ event: CGEvent, now: TimeInterval,
                replay: (CGEvent) -> Void) -> Bool {
        guard !recording else { return true }
        if case .mouse(let button) = target {
            return handleMouse(button, type, event, now: now, replay: replay)
        }
        guard case .keyboard(let code) = target else { return true }
        let matches = type != .flagsChanged && event.getIntegerValueField(.keyboardEventKeycode) == Int64(code)
        guard matches || pending != nil else { return true }
        guard !IsSecureEventInputEnabled() else { reset(); return true }
        let combined = !event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty
        if matches && type == .keyDown && pending != nil {
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return false }
            // 若系统切换焦点时丢失了释放事件，从新的按下重新计时。
            reset()
        }
        if let pending, let startedAt {
            let release = matches && type == .keyUp
            // 连续打字时先还原前一个键，避免后按的字符排到前面。
            guard release || type == .keyDown || type == .flagsChanged else { return true }
            if now - startedAt < OptionHoldState.threshold,
               owner == NSWorkspace.shared.frontmostApplication?.processIdentifier {
                replay(pending)
                reset()
                return true
            }
            if release { reset() }
            return !release
        }
        guard matches, type == .keyDown, !combined,
              event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
              let copy = event.copy() else { return true }
        pending = copy
        owner = NSWorkspace.shared.frontmostApplication?.processIdentifier
        startedAt = now
        return false
    }
}
