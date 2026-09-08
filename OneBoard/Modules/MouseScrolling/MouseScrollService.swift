import AppKit

/// 只订阅滚轮事件，复用辅助功能权限；不建立键盘或输入监控监听。
@MainActor
final class MouseScrollService: ObservableObject {
    static let shared = MouseScrollService()
    static let eventMarker: Int64 = 0x4F4E4542534352

    @Published private(set) var configuration = MouseScrollConfiguration.load()
    @Published private(set) var status = "已关闭"
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var vertical = MouseScrollAnimation()
    private var horizontal = MouseScrollAnimation()
    private var original: CGEvent?
    private var frontPID: pid_t?
    private var began = false

    func start() {
        guard observers.isEmpty else { return }
        for name in [Notification.Name.permissionFlowCompleted, .systemCapabilityStatusDidChange,
                     NSApplication.didBecomeActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        refresh()
    }

    func update(_ value: MouseScrollConfiguration) {
        configuration = value.validated
        configuration.save()
        removeTap()
        refresh()
    }

    func refresh() {
        guard configuration.enabled else { removeTap(); status = "已关闭"; return }
        guard AXIsProcessTrusted() else { removeTap(); status = "需要辅助功能权限"; return }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
            status = "已启用"
            return
        }
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                            options: .defaultTap, eventsOfInterest: mask,
                                            callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            // 回调源只安装到主 RunLoop，事件处理与设置更新串行。
            return MainActor.assumeIsolated {
                let service = Unmanaged<MouseScrollService>.fromOpaque(context).takeUnretainedValue()
                return service.handle(type: type, event: event)
            }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            status = "无法接管滚轮，请检查辅助功能权限后重试"
            return
        }
        tap = newTap
        source = newSource
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        status = "已启用"
    }

    func stop() {
        removeTap()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        status = "已关闭"
    }

    private func removeTap() {
        cancelAnimation()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }

    static func isDiscreteWheel(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) != eventMarker
            && event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0
            && event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0
            && event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0
    }

    static func reverse(_ event: CGEvent) {
        // CGEvent 的三种 delta 表示会联动更新，必须先快照再依次写回。
        let integers: [CGEventField] = [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
            .scrollWheelEventDeltaAxis3, .scrollWheelEventPointDeltaAxis1,
            .scrollWheelEventPointDeltaAxis2, .scrollWheelEventPointDeltaAxis3]
        let fractions: [CGEventField] = [.scrollWheelEventFixedPtDeltaAxis1,
            .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis3]
        let integerValues = integers.map { event.getIntegerValueField($0) }
        let fractionalValues = fractions.map { event.getDoubleValueField($0) }
        for (field, value) in zip(integers, integerValues) {
            event.setIntegerValueField(field, value: value == .min ? .max : -value)
        }
        for (field, value) in zip(fractions, fractionalValues) {
            event.setDoubleValueField(field, value: -value)
        }
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelAnimation()
            refresh()
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.eventSourceUserData) == Self.eventMarker { return Unmanaged.passUnretained(event) }
        guard Self.isDiscreteWheel(event) else {
            cancelAnimation()
            return Unmanaged.passUnretained(event)
        }
        guard AXIsProcessTrusted() else {
            removeTap()
            status = "需要辅助功能权限"
            return Unmanaged.passUnretained(event)
        }
        guard configuration.smooth else {
            if configuration.reverse { Self.reverse(event) }
            return Unmanaged.passUnretained(event)
        }
        // 第三轴和缩放等组合滚轮保持原始语义。
        guard event.getIntegerValueField(.scrollWheelEventDeltaAxis3) == 0,
              event.flags.intersection([.maskControl, .maskCommand]).isEmpty else {
            cancelAnimation()
            if configuration.reverse { Self.reverse(event) }
            return Unmanaged.passUnretained(event)
        }
        func delta(_ point: CGEventField, _ fixed: CGEventField, _ line: CGEventField) -> Double {
            let pixels = event.getDoubleValueField(point)
            if pixels != 0 { return pixels }
            let fractional = event.getDoubleValueField(fixed)
            return fractional != 0 ? fractional : Double(event.getIntegerValueField(line))
        }
        let y = configuration.distance(delta(.scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventDeltaAxis1))
        let x = configuration.distance(delta(.scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventDeltaAxis2))
        guard x != 0 || y != 0, let copy = event.copy() else { return Unmanaged.passUnretained(event) }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let original, original.location != event.location || original.flags != event.flags || frontPID != pid {
            cancelAnimation()
        }
        original = copy
        frontPID = pid
        let now = ProcessInfo.processInfo.systemUptime
        vertical.add(y, at: now, duration: configuration.duration)
        horizontal.add(x, at: now, duration: configuration.duration)
        if timer == nil {
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        return nil
    }

    private func tick() {
        guard let original else { cancelAnimation(); return }
        guard AXIsProcessTrusted() else { removeTap(); status = "需要辅助功能权限"; return }
        guard frontPID == NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let cursor = CGEvent(source: nil),
              hypot(cursor.location.x - original.location.x, cursor.location.y - original.location.y) < 4 else {
            cancelAnimation()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let y = vertical.advance(to: now)
        let x = horizontal.advance(to: now)
        if x != 0 || y != 0 {
            post(x: x, y: y, phase: began ? 2 : 1)
            began = true
        }
        if vertical.remaining == 0 && horizontal.remaining == 0 { cancelAnimation() }
    }

    private func post(x: Int32, y: Int32, phase: Int64) {
        guard let original,
              let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                  wheel1: y, wheel2: x, wheel3: 0) else { return }
        event.location = original.location
        event.flags = original.flags
        event.setIntegerValueField(.eventSourceUserData, value: Self.eventMarker)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.post(tap: .cgSessionEventTap)
    }

    private func cancelAnimation() {
        timer?.invalidate()
        timer = nil
        if began { post(x: 0, y: 0, phase: 4) }
        began = false
        original = nil
        frontPID = nil
        vertical = MouseScrollAnimation()
        horizontal = MouseScrollAnimation()
    }
}
