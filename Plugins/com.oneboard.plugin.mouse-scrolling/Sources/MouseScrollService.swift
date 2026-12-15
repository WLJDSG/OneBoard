import AppKit

/// 只订阅滚轮事件，复用辅助功能权限；不建立键盘或输入监控监听。
@MainActor
public final class MouseScrollService: NSObject, ObservableObject {
    public static let shared = MouseScrollService()
    static let eventMarker: Int64 = 0x4F4E4542534352

    private static let permissionFlowCompletedNotification = Notification.Name("OneBoardPermissionFlowCompleted")
    private static let systemCapabilityStatusDidChangeNotification = Notification.Name("OneBoardSystemCapabilityStatusDidChange")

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
        for name in [
            Self.permissionFlowCompletedNotification,
            Self.systemCapabilityStatusDidChangeNotification,
            NSApplication.didBecomeActiveNotification,
        ] {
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
            let trusted = AXIsProcessTrusted()
            if type == .tapDisabledByUserInput || !trusted {
                removeTap()
                status = trusted ? "已暂停" : "需要辅助功能权限"
            } else if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.eventSourceUserData) == Self.eventMarker {
            guard !cancelAfterClick(), let target = deliveryTarget,
                  event.timestamp >= target.startedAt,
                  let cursor = CGEvent(source: nil)?.location else { return nil }
            guard Self.permitsDelivery(target, at: cursor) else {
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
        let pid = pid_t(exactly: event.getIntegerValueField(.eventTargetUnixProcessID)) ?? 0
        guard pid > 0 else {
            cancelAnimation()
            if configuration.reverse { Self.reverse(event) }
            return Unmanaged.passUnretained(event)
        }
        let eventWindow = CGWindowID(exactly: event.getIntegerValueField(.mouseEventWindowUnderMousePointer))
        let window = eventWindow.flatMap { $0 == 0 ? nil : $0 }
            ?? (pid == getpid() ? Self.windowAtPoint(event.location) : nil)
        let sameTarget = original != nil && event.location == checkedPointer && targetPID == pid && targetWindow == window
        let localRegion = pid == getpid()
            ? (sameTarget ? targetRegion : Self.scrollRegion(at: event.location, pid: pid)) : nil
        if let original, original.flags != event.flags || targetPID != pid || (window != nil && targetWindow != window)
            || (pid == getpid() && targetRegion != localRegion) {
            cancelAnimation()
        }
        if original != nil, pid != getpid(), !regionReady,
           hypot(event.location.x - checkedPointer.x, event.location.y - checkedPointer.y) >= 4 {
            pendingInputs.append(copy)
            return nil
        }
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
        var nextVertical = vertical
        var nextHorizontal = horizontal
        let y = nextVertical.advance(to: now)
        let x = nextHorizontal.advance(to: now)
        if x != 0 || y != 0 {
            switch deliver(x, y) {
            case .retry:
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
                return role == kAXScrollAreaRole && crossedWebArea ? nil : .remote(element)
            }
            guard CFGetTypeID(values[2]) == AXUIElementGetTypeID() else { return nil }
            hit = (values[2] as! AXUIElement)
        }
        return nil
    }

    nonisolated static func isWebScrollRegion(subrole: String?) -> Bool {
        ["AXLandmarkMain", "AXLandmarkNavigation", "AXLandmarkComplementary", "AXApplicationLog"].contains(subrole)
    }

    nonisolated static func isScrollRegion(role: String?, subrole: String?) -> Bool {
        role == kAXScrollAreaRole || isWebScrollRegion(subrole: subrole)
    }

    private func isInsideResolvedRegion(_ point: CGPoint) -> Bool {
        regionReady && regionBounds?.contains(point) == true
    }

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

    static func smoothEvent(from original: CGEvent, x: Int32, y: Int32) -> CGEvent? {
        guard let event = original.copy(), let cursor = CGEvent(source: nil)?.location else { return nil }
        event.location = cursor
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        configurePixelEvent(event, x: x, y: y)
        return event
    }

    private static func configurePixelEvent(_ event: CGEvent, x: Int32, y: Int32) {
        event.setIntegerValueField(.eventSourceUserData, value: eventMarker)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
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
        let cursor = event.location
        if targetPID != getpid() {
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
        cursor != checked && hypot(cursor.x - origin.x, cursor.y - origin.y) >= 4
    }
}
