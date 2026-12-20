import AppKit
import Foundation

/// 可选开关：拦截系统的 `⌘Space`（聚焦搜索），改为唤出/关闭 OneBoard 命令面板。
/// 关闭开关后立即释放事件监听，完全恢复系统原生 `⌘Space` 行为。
@MainActor
final class SpotlightOverrideMonitor: ObservableObject {
    static let shared = SpotlightOverrideMonitor()

    @Published private(set) var isActive = false
    @Published private(set) var needsAccessibilityPermission = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var handler: (@MainActor () -> Void)?

    private init() {}

    func start(onTrigger: @escaping @MainActor () -> Void) {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        handler = onTrigger
        stop(keepHandler: true)

        guard AXIsProcessTrusted() else {
            isActive = false
            needsAccessibilityPermission = true
            return
        }
        needsAccessibilityPermission = false

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.tapCallback,
            userInfo: userInfo
        ) else {
            isActive = false
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        isActive = true
        #endif
    }

    func stop(keepHandler: Bool = false) {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        isActive = false
        if !keepHandler {
            handler = nil
        }
    }

    #if !ONEBOARD_MAC_APP_STORE
    private static let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let monitor = Unmanaged<SpotlightOverrideMonitor>.fromOpaque(userInfo).takeUnretainedValue()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let trusted = AXIsProcessTrusted()
            if type == .tapDisabledByUserInput || !trusted {
                if let tap = monitor.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: false)
                }
                Task { @MainActor in
                    monitor.stop(keepHandler: true)
                    monitor.needsAccessibilityPermission = !trusted
                }
            } else if let tap = monitor.eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        // keyCode 49 = Space
        guard keyCode == 49 else {
            return Unmanaged.passUnretained(event)
        }

        let relevantFlags: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        let pressed = event.flags.intersection(relevantFlags)
        guard pressed == [.maskCommand] else {
            return Unmanaged.passUnretained(event)
        }

        Task { @MainActor in
            monitor.handler?()
        }
        return nil
    }
    #endif
}
