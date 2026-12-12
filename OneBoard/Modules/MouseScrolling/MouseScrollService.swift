import AppKit
import OneBoardCore

/// 只订阅滚轮事件，复用辅助功能权限；不建立键盘或输入监控监听。
@MainActor
public final class MouseScrollService: NSObject, ObservableObject {
    nonisolated(unsafe) public static var isExternalRuntimeActive: () -> Bool = { false }
    public static var onConfigureExternalHost: (@MainActor (MouseScrollConfiguration) -> Void)?
    public static var onStopExternalHost: (@MainActor () -> Void)?
    public static let shared = MouseScrollService()
    static let eventMarker: Int64 = 0x4F4E4542534352

    @Published public private(set) var configuration = MouseScrollConfiguration.load()
    @Published public private(set) var status = "已关闭"
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var displayLink: CADisplayLink?
    private var animationActivity: NSObjectProtocol?
    private var permissionCheckedAt = 0.0
    private var observers: [NSObjectProtocol] = []
    private var vertical = MouseScrollAnimation()
    private var horizontal = MouseScrollAnimation()
    private var original: CGEvent?
    private var targetPID: pid_t?
    private var targetWindow: CGWindowID?
    private var checkedPointer = CGPoint.zero
    private var targetRegion: ScrollRegion?
    private var wheelOrigin = CGPoint.zero
    private var lastFrameTime: TimeInterval?

    private var regionLookup: Task<Void, Never>?
    private var regionGeneration = 0
    private var regionReady = false
    private var regionBounds: CGRect?
    private var pendingInputs: [CGEvent] = []
    private var targetWindows: [WindowGeometry] = []
    private var regionCheckedAt = 0.0
    private var inputButtons = MouseScrollService.buttonSequence()
    private var deliveryTarget: DeliveryTarget?

    private struct WindowGeometry: Sendable {
        let id: CGWindowID
        let bounds: CGRect
    }

    private struct DeliveryTarget {
        let startedAt: UInt64
        let buttons: [UInt32]
        var window: CGWindowID?
        var windows: [WindowGeometry]
        var bounds: CGRect?
        var origin: CGPoint
    }

    /// 读取鼠标按键计数即可发现按下后已松开的点击，不扩大 event tap 订阅范围。
    private static func buttonSequence() -> [UInt32] {
        [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown].map { type in
            CGEventSource.counterForEventType(.combinedSessionState, eventType: type)
        }
    }

    private func cancelAfterClick() -> Bool {
        let buttons = Self.buttonSequence()
        guard buttons != inputButtons else { return false }
        inputButtons = buttons
        cancelAnimation()
        return true
    }

    // AX 引用只在后台读取，主线程仅比较对象身份。
    private enum ScrollRegion: Equatable, @unchecked Sendable {
        case local(ObjectIdentifier)
        case remote(AXUIElement)

        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case let (.local(a), .local(b)): return a == b
            case let (.remote(a), .remote(b)): return CFEqual(a, b)
            default: return false
            }
        }
    }

    public func start() {
        guard observers.isEmpty else { return }
        for name in [Notification.Name.permissionFlowCompleted, .systemCapabilityStatusDidChange,
                     NSApplication.didBecomeActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        refresh()
    }

    public func update(_ value: MouseScrollConfiguration) {
        configuration = value.validated
        configuration.save()
        removeTap()
        refresh()
    }

    public func refresh() {
        if !Self.isExternalRuntimeActive() {
            Self.onConfigureExternalHost?(configuration)
            if !configuration.enabled { status = "已关闭" }
            return
        }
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

    public func stop() {
        if !Self.isExternalRuntimeActive() { Self.onStopExternalHost?() }
        removeTap()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        status = "已关闭"
    }

    public func applyRuntimeConfiguration(_ value: MouseScrollConfiguration) {
        configuration = value.validated
        removeTap()
        refresh()
    }

    public func reportRuntimeStatus(_ value: String) { status = value }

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
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.eventSourceUserData) == Self.eventMarker {
            // 在会话层真正分发之前再检查，拦住已排队但已被点击或目标切换作废的帧。
            guard !cancelAfterClick(), let target = deliveryTarget,
                  event.timestamp >= target.startedAt,
                  let cursor = CGEvent(source: nil)?.location else { return nil }
            guard Self.permitsDelivery(target, at: cursor) else {
                // 起步帧可能已排队，鼠标随后移动，而首次 AX 结果尚未返回。
                // 此时把未发送的距离还给当前动画；跨区、点击、换会话则直接作废。
                if target.bounds == nil, original != nil, regionLookup != nil,
                   target.windows.isEmpty || Self.windowAtPoint(cursor, windows: target.windows) == target.window {
                    let x = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
                    let y = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
                    addImpulse(x: horizontal.remaining * x >= 0 ? x : 0,
                               y: vertical.remaining * y >= 0 ? y : 0,
                               at: ProcessInfo.processInfo.systemUptime)
                }
                return nil
            }
            event.location = cursor
            return Unmanaged.passUnretained(event)
        }
        _ = cancelAfterClick()
        guard Self.isDiscreteWheel(event) else {
            cancelAnimation()
            return Unmanaged.passUnretained(event)
        }
        let inputTime = ProcessInfo.processInfo.systemUptime
        if inputTime - permissionCheckedAt >= 0.5 {
            permissionCheckedAt = inputTime
            guard AXIsProcessTrusted() else {
                removeTap()
                status = "需要辅助功能权限"
                return Unmanaged.passUnretained(event)
            }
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
        // 部分滚轮事件没有窗口字段，外部窗口由后台查询补齐。
        let window = eventWindow.flatMap { $0 == 0 ? nil : $0 }
            ?? (pid == getpid() ? Self.windowAtPoint(event.location) : nil)
        let sameTarget = original != nil && event.location == checkedPointer && targetPID == pid && targetWindow == window
        let localRegion = pid == getpid()
            ? (sameTarget ? targetRegion : Self.scrollRegion(at: event.location, pid: pid)) : nil
        if let original, original.flags != event.flags || targetPID != pid || (window != nil && targetWindow != window)
            || (pid == getpid() && targetRegion != localRegion) {
            cancelAnimation()
        }
        // 首次查询尚未完成时暂存移动后的真实刻度，避免反复取消查询而永远得不到区域。
        // 原位置的尾帧仍由 post 拦截；确认区域后再按输入顺序路由。
        if original != nil, pid != getpid(), !regionReady,
           hypot(event.location.x - checkedPointer.x, event.location.y - checkedPointer.y) >= 4 {
            pendingInputs.append(copy)
            return nil
        }
        // 已确认的同一列表内移动继续累积；跨出边界的新刻度不能继承旧动量。
        if original != nil, pid != getpid(),
           !isInsideResolvedRegion(event.location),
           (regionBounds != nil || hypot(event.location.x - wheelOrigin.x, event.location.y - wheelOrigin.y) >= 24) {
            cancelAnimation()
        }
        let starting = original == nil
        original = copy
        targetPID = pid
        if starting || window != nil { targetWindow = window }
        if starting {
            inputButtons = Self.buttonSequence()
            deliveryTarget = DeliveryTarget(startedAt: DispatchTime.now().uptimeNanoseconds,
                buttons: inputButtons, window: window, windows: [], bounds: nil, origin: event.location)
            wheelOrigin = event.location
            checkedPointer = event.location
            targetRegion = localRegion
            regionReady = pid == getpid()
            if !regionReady { resolveRemoteRegion(at: event.location, pid: pid, initial: true) }
        }
        wheelOrigin = event.location
        let now = ProcessInfo.processInfo.systemUptime
        addImpulse(x: x, y: y, at: now)
        if displayLink == nil {
            animationActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                                     reason: "Deliver physical mouse wheel input")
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
        guard !cancelAfterClick() else { return }
        guard original != nil else { return }
        guard let targetPID,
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
        advanceFrame(at: now) { x, y in self.post(x: x, y: y) }
    }

    enum FrameDelivery { case sent, retry, cancelled }

    func advanceFrame(at now: TimeInterval, deliver: (Int32, Int32) -> FrameDelivery) {
        let elapsed = max(0, now - (lastFrameTime ?? now))
        lastFrameTime = now
        // 先在副本上推进；只有发送成功才提交距离，临时无法发送不能吞掉输入。
        var nextVertical = vertical
        var nextHorizontal = horizontal
        let y = nextVertical.advance(to: now)
        let x = nextHorizontal.advance(to: now)
        if x != 0 || y != 0 {
            switch deliver(x, y) {
            case .retry:
                // 等待目标确认的时间不计入缓动，避免恢复后把积压距离一帧冲出。
                vertical.pause(for: elapsed)
                horizontal.pause(for: elapsed)
                return
            case .cancelled: cancelAnimation(); return
            case .sent: break
            }
        }
        vertical = nextVertical
        horizontal = nextHorizontal
        if vertical.remaining == 0 && horizontal.remaining == 0 && pendingInputs.isEmpty {
            // 最后一帧仍可能等待会话层分发；自然结束不能把它当作被取消的帧。
            cancelAnimation(cancelPostedEvents: false)
        }
    }

    func addImpulse(x: Double, y: Double, at now: TimeInterval) {
        if lastFrameTime == nil { lastFrameTime = now }
        vertical.add(y, at: now, duration: configuration.duration)
        horizontal.add(x, at: now, duration: configuration.duration)
    }

    static func continuesInTarget(origin: CGPoint, cursor: CGPoint, previousWindow: CGWindowID?, currentWindow: CGWindowID?) -> Bool {
        if let previousWindow { return previousWindow == currentWindow }
        return currentWindow == nil && hypot(cursor.x - origin.x, cursor.y - origin.y) < 4
    }

    private static func scrollRegion(at point: CGPoint, pid: pid_t) -> ScrollRegion? {
        // 自身窗口直接命中 NSView，避免在主线程同步向自身发 AX 请求。
        if pid == getpid() {
            let screenPoint = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.contains(screenPoint) }),
                  let content = window.contentView else { return nil }
            let local = content.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            guard let hit = content.hitTest(local),
                  let scroll = (hit as? NSScrollView) ?? hit.enclosingScrollView else { return nil }
            return .local(ObjectIdentifier(scroll))
        }
        return nil
    }

    nonisolated private static func remoteScrollRegion(at point: CGPoint, pid: pid_t) -> ScrollRegion? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.02)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.02
        var crossedWebArea = false
        for _ in 0..<32 {
            guard ProcessInfo.processInfo.systemUptime < deadline, let element = hit else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.005)
            var attributes: CFArray?
            let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXParentAttribute] as CFArray
            guard AXUIElementCopyMultipleAttributeValues(element, names, [], &attributes) == .success,
                  let values = attributes as? [AnyObject], values.count == 3 else { return nil }
            let role = values[0] as? String, subrole = values[1] as? String
            if role == "AXWebArea" { crossedWebArea = true }
            if Self.isScrollRegion(role: role, subrole: subrole) {
                // 整个网页外壳不是网页内各独立面板的共同滚动目标。
                return role == kAXScrollAreaRole && crossedWebArea ? nil : .remote(element)
            }
            guard CFGetTypeID(values[2]) == AXUIElementGetTypeID() else { return nil }
            hit = (values[2] as! AXUIElement)
        }
        return nil
    }

    nonisolated static func isWebScrollRegion(subrole: String?) -> Bool {
        // Chromium 的主内容、导航和补充栏以 AXGroup + landmark 暴露，不是 AXScrollArea。
        ["AXLandmarkMain", "AXLandmarkNavigation", "AXLandmarkComplementary", "AXApplicationLog"].contains(subrole)
    }

    nonisolated static func isScrollRegion(role: String?, subrole: String?) -> Bool {
        role == kAXScrollAreaRole || isWebScrollRegion(subrole: subrole)
    }

    private func isInsideResolvedRegion(_ point: CGPoint) -> Bool {
        regionReady && regionBounds?.contains(point) == true
    }

    /// Web 语义面板只检查祖先裁切；原生视口另检查嵌套区域，不枚举网页内容树。
    nonisolated private static func remoteRegionBounds(_ region: ScrollRegion?) -> CGRect? {
        guard case let .remote(element) = region else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.04
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.005)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
            return value
        }
        func frame(_ element: AXUIElement) -> CGRect? {
            guard let position = attribute(element, kAXPositionAttribute),
                  let size = attribute(element, kAXSizeAttribute),
                  CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
            var point = CGPoint.zero
            var dimensions = CGSize.zero
            guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
                  AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
            let rect = CGRect(origin: point, size: dimensions)
            return rect.isEmpty || rect.isInfinite || rect.isNull ? nil : rect
        }
        guard var bounds = frame(element) else { return nil }
        // 视口还必须受祖先容器裁切，避免部分遮住或移出窗口的区域被当作安全区。
        var parent = attribute(element, kAXParentAttribute)
        var ancestorCount = 0
        var foundWindow = false
        while let value = parent, CFGetTypeID(value) == AXUIElementGetTypeID() {
            ancestorCount += 1
            guard ancestorCount <= 32, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            let ancestor = value as! AXUIElement
            if let rect = frame(ancestor) { bounds = bounds.intersection(rect) }
            if attribute(ancestor, kAXRoleAttribute) as? String == kAXWindowRole {
                foundWindow = true
                break
            }
            parent = attribute(ancestor, kAXParentAttribute)
        }
        guard !bounds.isEmpty, foundWindow else { return nil }
        // Web landmark 是独立语义面板。只读取命中点的祖先路径，不能枚举整个会话的内容树。
        if isWebScrollRegion(subrole: attribute(element, kAXSubroleAttribute) as? String) { return bounds }
        var pending = [element]
        var visited = 0
        while let node = pending.popLast() {
            visited += 1
            guard visited <= 256, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            var children: CFTypeRef?
            AXUIElementSetMessagingTimeout(node, 0.005)
            let result = AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &children)
            if result == .attributeUnsupported || result == .noValue { continue }
            guard result == .success, let items = children as? [AXUIElement], items.count <= 256 else { return nil }
            for child in items {
                guard let role = attribute(child, kAXRoleAttribute) as? String else { return nil }
                // 嵌套区域可能随文档滚动而移动，因此不复用这类视口的矩形。
                if role == kAXScrollAreaRole || role == "AXWebArea"
                    || isWebScrollRegion(subrole: attribute(child, kAXSubroleAttribute) as? String) { return nil }
                pending.append(child)
            }
        }
        return ProcessInfo.processInfo.systemUptime < deadline ? bounds : nil
    }

    nonisolated private static func windowAtPoint(_ point: CGPoint) -> CGWindowID? {
        windowAtPoint(point, windows: windowStack())
    }

    nonisolated private static func windowAtPoint(_ point: CGPoint, windows: [WindowGeometry]) -> CGWindowID? {
        windows.first { $0.bounds.contains(point) }?.id
    }

    nonisolated private static func windowStack() -> [WindowGeometry] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = info[kCGWindowNumber as String] as? CGWindowID else { return nil }
            return WindowGeometry(id: id, bounds: rect)
        }
    }

    private func resolveRemoteRegion(at point: CGPoint, pid: pid_t, initial: Bool) {
        guard regionLookup == nil else { return }
        let generation = regionGeneration
        let expectedWindow = targetWindow
        regionLookup = Task { [weak self] in
            // 同步跨进程查询完全离开主线程和事件 tap；每次只允许一个查询。
            let result = await Task.detached(priority: .userInitiated) {
                let windows = Self.windowStack()
                let window = Self.windowAtPoint(point, windows: windows)
                let region = Self.remoteScrollRegion(at: point, pid: pid)
                return (window, region, Self.remoteRegionBounds(region), windows)
            }.value
            guard !Task.isCancelled, let self, self.regionGeneration == generation,
                  !self.cancelAfterClick() else { return }
            self.regionLookup = nil
            guard (initial && expectedWindow == nil) || Self.continuesInTarget(origin: self.wheelOrigin, cursor: point,
                                         previousWindow: expectedWindow, currentWindow: result.0) else {
                self.cancelAnimation()
                return
            }
            if initial {
                self.targetWindow = result.0
                self.targetRegion = result.1
                self.regionReady = true
            } else {
                guard self.targetRegion.map({ $0 == result.1 })
                    ?? (hypot(point.x - self.wheelOrigin.x, point.y - self.wheelOrigin.y) < 4) else {
                    self.cancelAnimation()
                    return
                }
            }
            self.regionBounds = result.2
            self.targetWindows = result.3
            self.regionCheckedAt = ProcessInfo.processInfo.systemUptime
            self.deliveryTarget?.window = self.targetWindow
            self.deliveryTarget?.windows = result.3
            self.deliveryTarget?.bounds = result.2
            self.checkedPointer = point
            let inputs = self.pendingInputs
            self.pendingInputs.removeAll(keepingCapacity: true)
            for input in inputs {
                if let response = self.handle(type: .scrollWheel, event: input)?.takeUnretainedValue() {
                    response.setIntegerValueField(.eventSourceUserData, value: Self.eventMarker)
                    response.post(tap: .cgSessionEventTap)
                }
            }
        }
    }

    /// 保留原事件设备字段；由会话层完成窗口路由，自身标记防止重复平滑。
    static func smoothEvent(from original: CGEvent, x: Int32, y: Int32) -> CGEvent? {
        guard let event = original.copy(), let cursor = CGEvent(source: nil)?.location else { return nil }
        // 缓动期间指针可能已移动；会话层投递旧坐标会将指针反复拉回滚轮触发点。
        // 每帧临近投递时读取当前位置，目标检查也使用这份坐标。
        event.location = cursor
        // 一张物理事件会展开成多帧；每帧必须使用当前单调时间。
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        configurePixelEvent(event, x: x, y: y)
        return event
    }

    private static func configurePixelEvent(_ event: CGEvent, x: Int32, y: Int32) {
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
    }

    private func post(x: Int32, y: Int32) -> FrameDelivery {
        guard let original, let targetPID,
              let event = Self.smoothEvent(from: original, x: x, y: y) else { return .retry }
        // 检查的就是即将投递的坐标，不能在目标检查后重新读取指针并换目标。
        let cursor = event.location
        if targetPID != getpid() {
            // 逐帧只读取已缓存的几何数据；窗口枚举和 AX 全部在后台更新。
            if !targetWindows.isEmpty,
               Self.windowAtPoint(cursor, windows: targetWindows) != targetWindow { return .cancelled }
            if regionBounds != nil {
                guard isInsideResolvedRegion(cursor) else { return .cancelled }
                if ProcessInfo.processInfo.systemUptime - regionCheckedAt >= 0.1 {
                    resolveRemoteRegion(at: cursor, pid: targetPID, initial: false)
                }
                checkedPointer = cursor
            } else if Self.needsRegionValidation(origin: wheelOrigin, cursor: cursor, checked: checkedPointer) {
                guard regionReady else { return .retry }
                resolveRemoteRegion(at: cursor, pid: targetPID, initial: false)
                return .retry
            }
        } else if cursor != checkedPointer {
            guard Self.continuesInTarget(origin: wheelOrigin, cursor: cursor, previousWindow: targetWindow,
                                         currentWindow: Self.windowAtPoint(cursor)),
                  targetRegion.map({ $0 == Self.scrollRegion(at: cursor, pid: targetPID) })
                    ?? (hypot(cursor.x - wheelOrigin.x, cursor.y - wheelOrigin.y) < 4) else { return .cancelled }
            checkedPointer = cursor
        }
        deliveryTarget?.origin = cursor
        // 不再要求两次读指针坐标完全相同：真实鼠标持续移动时这个条件会饿死平滑帧。
        // 排队期间再次移动/点击，由 handle 的标记事件分支在实际分发前拒绝。
        // 直接 postToPid 在当前 AppKit 接收链中可能吞掉全部事件。
        // 交回会话层完成窗口路由；handle 首先旁路自身标记，不会递归处理。
        event.post(tap: .cgSessionEventTap)
        return .sent
    }

    private static func permitsDelivery(_ target: DeliveryTarget, at cursor: CGPoint) -> Bool {
        guard target.buttons == buttonSequence() else { return false }
        if !target.windows.isEmpty, windowAtPoint(cursor, windows: target.windows) != target.window { return false }
        if let bounds = target.bounds { return bounds.contains(cursor) }
        return hypot(cursor.x - target.origin.x, cursor.y - target.origin.y) < 4
    }

    private func cancelAnimation(cancelPostedEvents: Bool = true) {
        if cancelPostedEvents { deliveryTarget = nil }
        regionGeneration &+= 1
        regionLookup?.cancel()
        regionLookup = nil
        regionReady = false
        regionBounds = nil
        targetWindows.removeAll(keepingCapacity: true)
        regionCheckedAt = 0
        pendingInputs.removeAll(keepingCapacity: true)
        lastFrameTime = nil
        displayLink?.invalidate()
        displayLink = nil
        if let animationActivity { ProcessInfo.processInfo.endActivity(animationActivity) }
        animationActivity = nil
        original = nil
        targetPID = nil
        targetWindow = nil
        targetRegion = nil
        vertical = MouseScrollAnimation()
        horizontal = MouseScrollAnimation()
    }

    static func needsRegionValidation(origin: CGPoint, cursor: CGPoint, checked: CGPoint) -> Bool {
        // Physical wheel input refreshes the origin. Subpixel hand jitter must not
        // suspend delivery behind a cross-process accessibility lookup.
        cursor != checked && hypot(cursor.x - origin.x, cursor.y - origin.y) >= 4
    }
}
