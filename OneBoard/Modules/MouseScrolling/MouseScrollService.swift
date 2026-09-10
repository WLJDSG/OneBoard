import AppKit

/// 只订阅滚轮事件，复用辅助功能权限；不建立键盘或输入监控监听。
@MainActor
final class MouseScrollService: NSObject, ObservableObject {
    static let shared = MouseScrollService()
    static let eventMarker: Int64 = 0x4F4E4542534352

    @Published private(set) var configuration = MouseScrollConfiguration.load()
    @Published private(set) var status = "已关闭"
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var displayLink: CADisplayLink?
    private var permissionCheckedAt = 0.0
    private var observers: [NSObjectProtocol] = []
    private var vertical = MouseScrollAnimation()
    private var horizontal = MouseScrollAnimation()
    private var original: CGEvent?
    private var targetPID: pid_t?
    private var targetWindow: CGWindowID?
    private var checkedPointer = CGPoint.zero
    private var pointerCheckedAt = 0.0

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
        // 使用事件实际目标，后台窗口也可滚动；光标在同一目标内移动不丢失尾部距离。
        let pid = pid_t(exactly: event.getIntegerValueField(.eventTargetUnixProcessID)) ?? 0
        guard pid > 0 else {
            cancelAnimation()
            if configuration.reverse { Self.reverse(event) }
            return Unmanaged.passUnretained(event)
        }
        // 系统已给出目标窗口时直接复用，避免每个滚轮刻度同步枚举整个桌面。
        let eventWindow = CGWindowID(exactly: event.getIntegerValueField(.mouseEventWindowUnderMousePointer))
        let window = eventWindow.flatMap { $0 == 0 ? nil : $0 } ?? Self.windowAtPoint(event.location)
        if let original, original.flags != event.flags || targetPID != pid || targetWindow != window {
            cancelAnimation()
        }
        original = copy
        targetPID = pid
        targetWindow = window
        checkedPointer = event.location
        let now = ProcessInfo.processInfo.systemUptime
        vertical.add(y, at: now, duration: configuration.duration)
        horizontal.add(x, at: now, duration: configuration.duration)
        if displayLink == nil {
            let screen = NSScreen.screens.first { screen in
                let p = CGPoint(x: event.location.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - event.location.y)
                return screen.frame.contains(p)
            } ?? NSScreen.main
            guard let screen else { cancelAnimation(); return Unmanaged.passUnretained(event) }
            let link = screen.displayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        return nil
    }

    @objc private func tick() {
        guard original != nil, let targetPID,
              NSRunningApplication(processIdentifier: targetPID)?.isTerminated == false else {
            cancelAnimation()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        // 权限查询不放在每帧热路径；撤销后最多一个检查周期停止。
        if now - permissionCheckedAt >= 0.5 {
            permissionCheckedAt = now
            guard AXIsProcessTrusted() else { removeTap(); status = "需要辅助功能权限"; return }
        }
        // 只在鼠标实际移动时核对目标窗口；同一窗口内移动不截断滚动。
        if now - pointerCheckedAt >= 0.05, let cursor = CGEvent(source: nil)?.location {
            pointerCheckedAt = now
            if cursor != checkedPointer {
                guard Self.continuesInTarget(origin: checkedPointer, cursor: cursor, previousWindow: targetWindow,
                                             currentWindow: Self.windowAtPoint(cursor)) else {
                    cancelAnimation()
                    return
                }
                checkedPointer = cursor
            }
        }
        let y = vertical.advance(to: now)
        let x = horizontal.advance(to: now)
        if x != 0 || y != 0 {
            post(x: x, y: y)
        }
        if vertical.remaining == 0 && horizontal.remaining == 0 { cancelAnimation() }
    }

    static func continuesInTarget(origin: CGPoint, cursor: CGPoint, previousWindow: CGWindowID?, currentWindow: CGWindowID?) -> Bool {
        if let previousWindow { return previousWindow == currentWindow }
        return currentWindow == nil && hypot(cursor.x - origin.x, cursor.y - origin.y) < 4
    }

    private static func windowAtPoint(_ point: CGPoint) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        return list.first { info in
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return false }
            return rect.contains(point)
        }?[kCGWindowNumber as String] as? CGWindowID
    }

    /// 保留原事件设备字段；由会话层完成窗口路由，自身标记防止重复平滑。
    static func smoothEvent(from original: CGEvent, x: Int32, y: Int32) -> CGEvent? {
        guard let event = original.copy(), let cursor = CGEvent(source: nil)?.location else { return nil }
        // 缓动期间指针可能已移动；会话层投递旧坐标会将指针反复拉回滚轮触发点。
        // 每帧临近投递时读取当前位置，不复用 50ms 目标检查缓存。
        event.location = cursor
        // 一张物理事件会展开成多帧；每帧必须使用当前单调时间。
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        event.setIntegerValueField(.eventSourceUserData, value: eventMarker)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        // 精确像素滚轮不伪装触控板拖拽，避免触底后缓动尾帧持续拉住弹性区域。
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        for (line, fixed, point, value): (CGEventField, CGEventField, CGEventField, Int32) in [
            (.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1, y),
            (.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2, x),
            (.scrollWheelEventDeltaAxis3, .scrollWheelEventFixedPtDeltaAxis3, .scrollWheelEventPointDeltaAxis3, 0)
        ] {
            event.setIntegerValueField(line, value: Int64(value / 10))
            event.setDoubleValueField(fixed, value: Double(value) / 10)
            event.setDoubleValueField(point, value: Double(value))
        }
        return event
    }

    private func post(x: Int32, y: Int32) {
        guard let original, targetPID != nil,
              let event = Self.smoothEvent(from: original, x: x, y: y) else { return }
        // 直接 postToPid 在当前 AppKit 接收链中可能吞掉全部事件。
        // 交回会话层完成窗口路由；handle 首先旁路自身标记，不会递归处理。
        event.post(tap: .cgSessionEventTap)
    }

    private func cancelAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        original = nil
        targetPID = nil
        targetWindow = nil
        vertical = MouseScrollAnimation()
        horizontal = MouseScrollAnimation()
    }
}
