import AppKit
import ScreenCaptureKit

/// WindowServer 只读枚举和菜单栏事件适配，复用辅助功能权限确认自身合成事件，不安装输入监控。
@MainActor
enum MenuBarOrganizerSystem {
    static var isSynthesizingPointer = false
    static var isDraggingMenuItem = false
    static let eventMarker: Int64 = 0x4F424D454E55
    enum OperationError: LocalizedError {
        case permission, missing, failed, clickFailed, clickUnconfirmed
        var errorDescription: String? {
            switch self {
            case .permission: return L10n.tr("需要辅助功能权限")
            case .missing: return L10n.tr("图标已退出或位置不可用，请刷新后重试。")
            case .failed: return L10n.tr("系统未完成图标移动，请重试或使用 ⌘ 拖动调整。")
            case .clickFailed: return L10n.tr("原应用未能处理图标点击，请重试。")
            case .clickUnconfirmed: return L10n.tr("原应用尚未确认点击，请检查菜单或窗口是否已打开。")
            }
        }
    }

    /// 系统菜单栏拖动依赖目标窗口事件字段；集中封装，移动后必须验证实际位置。
    static func event(_ type: CGEventType, item: OrganizedMenuItem, point: CGPoint,
                              command: Bool, right: Bool = false, moving: Bool = false) -> CGEvent? {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return nil }
        source.localEventsSuppressionInterval = 0
        source.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval)
        source.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateRemoteMouseDrag)
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: right ? .right : .left) else { return nil }
        event.flags = command ? .maskCommand : []
        event.setIntegerValueField(.eventSourceUserData, value: eventMarker)
        if moving || command {
            event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(item.pid))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(item.id))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(item.id))
            if let windowField = CGEventField(rawValue: 0x33) {
                event.setIntegerValueField(windowField, value: Int64(item.id))
            }
        }
        event.setIntegerValueField(.mouseEventClickState, value: command ? 0 : 1)
        return event
    }

    /// 用户松开鼠标和修饰键并停稳后才开始系统移动，避免与拖放结束抢事件。
    static func waitForIdlePointer(requireStationary: Bool = true) async throws {
        var point = NSEvent.mouseLocation
        var stable = 0
        for _ in 0..<100 {
            let released = !CGEventSource.buttonState(.hidSystemState, button: .left) &&
                !CGEventSource.buttonState(.hidSystemState, button: .right) &&
                CGEventSource.flagsState(.hidSystemState).intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty
            if !requireStationary && released { return }
            try await Task.sleep(for: .milliseconds(20))
            let next = NSEvent.mouseLocation
            let modifiers = CGEventSource.flagsState(.hidSystemState).intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
            if !CGEventSource.buttonState(.hidSystemState, button: .left) && !CGEventSource.buttonState(.hidSystemState, button: .right) && modifiers.isEmpty && hypot(next.x - point.x, next.y - point.y) < 1 {
                stable += 1
                if stable >= 5 { return }
            } else { stable = 0 }
            point = next
        }
        throw CancellationError()
    }

    @TaskLocal private static var pointerOwner: UUID?
    private static var pointerSession: PointerSession?
    private static let sessionSource: CGEventSource? = {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.localEventsSuppressionInterval = 0
        for state in [CGEventSuppressionState.eventSuppressionStateRemoteMouseDrag, .eventSuppressionStateSuppressionInterval] {
            source?.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: state)
        }
        return source
    }()

    /// 只有同一调用链的移动/点击可嵌套；其他任务等待前一会话完整释放。
    /// 不激活应用来隐藏光标；用户恢复输入时立即归还指针，禁止再回到旧坐标。
    static func withHiddenPointer(_ operation: () async throws -> Void) async throws {
        if let session = pointerSession, pointerOwner == session.id {
            try session.check()
            try await operation()
            try session.check()
            return
        }
        while pointerSession != nil { try await Task.sleep(for: .milliseconds(10)) }
        try Task.checkCancellation()
        let session = PointerSession()
        // 在第一次 await 前取得所有权，避免 MainActor 可重入期间两个任务同时隐藏光标。
        pointerSession = session
        isSynthesizingPointer = true
        defer {
            session.stop()
            pointerSession = nil
            isSynthesizingPointer = false
        }
        try session.start()
        _ = sessionSource
        try await $pointerOwner.withValue(session.id) {
            try session.check()
            try await operation()
            try session.check()
        }
    }

    static func isExternalPointerInput(_ event: CGEvent, type: CGEventType,
                                       initialModifiers: CGEventFlags, physicalModifiers: CGEventFlags) -> Bool {
        if event.getIntegerValueField(.eventSourceUserData) == eventMarker { return false }
        if type == .mouseMoved {
            // 光标定位通知没有硬件位移；不能把它当作用户接管并在目标位置显示光标。
            return event.getIntegerValueField(.mouseEventDeltaX) != 0 ||
                event.getIntegerValueField(.mouseEventDeltaY) != 0
        }
        if type == .flagsChanged {
            let keys: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]
            return initialModifiers.intersection(keys) != physicalModifiers.intersection(keys)
        }
        return true
    }

    @MainActor
    private final class PointerSession {
        let id = UUID()
        private let origin = CGEvent(source: nil)?.location
        private let initialModifiers = CGEventSource.flagsState(.hidSystemState)
        private var interrupted = false
        private var hidden = false
        private var tap: CFMachPort?
        private var source: CFRunLoopSource?

        func start() throws {
            // 仅在合成会话期间观察输入，原样放行；复用 AX 权限，不申请输入监控。
            let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                       .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                       .leftMouseUp, .rightMouseUp, .otherMouseUp, .scrollWheel, .keyDown, .flagsChanged]
            let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                    if let context {
                        MainActor.assumeIsolated {
                            let session = Unmanaged<PointerSession>.fromOpaque(context).takeUnretainedValue()
                            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput ||
                                MenuBarOrganizerSystem.isExternalPointerInput(event, type: type,
                                    initialModifiers: session.initialModifiers,
                                    physicalModifiers: CGEventSource.flagsState(.hidSystemState)) {
                                session.interrupt()
                            }
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
                let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { throw OperationError.permission }
            self.tap = tap
            self.source = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            hidden = CGDisplayHideCursor(CGMainDisplayID()) == .success
            guard hidden else { throw OperationError.failed }
        }

        func check() throws {
            try Task.checkCancellation()
            if interrupted { throw CancellationError() }
        }

        func restoreLocation() {
            guard !interrupted, !isDraggingMenuItem, let origin else { return }
            CGWarpMouseCursorPosition(origin)
        }

        private func interrupt() {
            interrupted = true
            show()
        }

        private func show() {
            if hidden { CGDisplayShowCursor(CGMainDisplayID()); hidden = false }
        }

        func stop() {
            restoreLocation()
            show()
            if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            tap = nil
            source = nil
        }
    }

    static func move(_ item: OrganizedMenuItem, beside boundary: CGWindowID, hidden: Bool, force: Bool = false, edgeInset: CGFloat = 1) async throws {
        try Task.checkCancellation()
        let snapshot = OrganizerItemCatalog.windows()
        guard let start = OrganizerItemCatalog.currentFrame(item.id, in: snapshot), let divider = OrganizerItemCatalog.currentFrame(boundary, in: snapshot) else { throw OperationError.missing }
        // 无需移动时不能触碰光标、焦点或等待用户停手。
        if !force && (hidden ? start.maxX <= divider.minX + 1 : start.minX >= divider.maxX - 1) { return }
        if pointerOwner == nil { try await waitForIdlePointer() }
        try await withHiddenPointer {
            for attempt in 0..<3 {
                do {
                    try pointerSession?.check()
                    try await performMove(item, beside: boundary, hidden: hidden, force: force, edgeInset: edgeInset)
                    return
                } catch OperationError.failed where attempt < 2 {
                    // 系统托管进程偶尔还在结束上一轮拖动；重新读取位置后有限重试。
                    try await Task.sleep(nanoseconds: 150_000_000)
                }
            }
        }
    }

    private static func performMove(_ item: OrganizedMenuItem, beside boundary: CGWindowID, hidden: Bool, force: Bool = false, edgeInset: CGFloat = 1) async throws {
        guard AXIsProcessTrusted() else { throw OperationError.permission }
        let snapshot = OrganizerItemCatalog.windows()
        guard let start = OrganizerItemCatalog.currentFrame(item.id, in: snapshot), let divider = OrganizerItemCatalog.currentFrame(boundary, in: snapshot) else { throw OperationError.missing }
        if !force && (hidden ? start.maxX <= divider.minX + 1 : start.minX >= divider.maxX - 1) { return }
        let destination = CGPoint(x: hidden ? divider.minX - edgeInset : divider.maxX + edgeInset, y: divider.midY)
        let origin = CGPoint(x: 20_000, y: 20_000)
        let destinationItem = OrganizedMenuItem(id: boundary, pid: item.pid, bundleID: "", title: "", applicationName: "", frame: divider)
        guard let down = event(.leftMouseDown, item: item, point: origin, command: true),
              let up = event(.leftMouseUp, item: destinationItem, point: destination, command: false, moving: true) else { throw OperationError.failed }
        up.setIntegerValueField(.mouseEventClickState, value: 0)
        var released = false
        defer {
            if !released { up.post(tap: .cgSessionEventTap) }
        }
        // 托管状态项由进程入口唤起、会话路由后送回所属进程；不模拟可见拖拽轨迹。
        try await postAndReceive(down, relayPID: item.pid)
        // 进程入口收到按下后仍需时间进入状态项移动状态。
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(10))
            if OrganizerItemCatalog.currentFrame(item.id) != start { break }
        }
        try await postAndReceive(up, relayPID: item.pid, onReceipt: { released = true })
        for _ in 0..<24 {
            try pointerSession?.check()
            let snapshot = OrganizerItemCatalog.windows()
            guard let actual = OrganizerItemCatalog.currentFrame(item.id, in: snapshot), let edge = OrganizerItemCatalog.currentFrame(boundary, in: snapshot) else { throw OperationError.missing }
            if hidden ? actual.maxX <= edge.minX + 1 : actual.minX >= edge.maxX - 1 {
                if !force { return }
                let between = OrganizerItemCatalog.items(excluding: [item.id, boundary], in: snapshot).contains {
                    abs($0.frame.midY - actual.midY) < 2 &&
                    (hidden ? $0.frame.midX > actual.midX && $0.frame.midX < edge.midX : $0.frame.midX < actual.midX && $0.frame.midX > edge.midX)
                }
                if !between { return }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw OperationError.failed
    }

    /// 在会话尾端收到本次事件后才继续；固定 sleep 不能证明系统已经处理 mouseUp。
    /// defaultTap 复用 AX 权限，短暂订阅单一鼠标事件并原样放行，不申请输入监控。
    private static func postAndReceive(_ event: CGEvent, relayPID: pid_t? = nil, throughHID: Bool = false,
                                       restorePointer: Bool = true, onReceipt: (() -> Void)? = nil) async throws {
        try Task.checkCancellation()
        try pointerSession?.check()
        // 回执返回即还原位置，不让指针停在屏外或目标上等待后续帧校验。
        defer {
            if restorePointer { pointerSession?.restoreLocation() }
        }
        let receipt = PointerEventReceipt(event: event, relayPID: relayPID, onReceipt: onReceipt, screenHit: throughHID)
        let mask = CGEventMask(1) << event.type.rawValue
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, received, context in
                if let context {
                    MainActor.assumeIsolated {
                        let receipt = Unmanaged<PointerEventReceipt>.fromOpaque(context).takeUnretainedValue()
                        if receipt.matches(received, type: type) {
                            if let pid = receipt.relayPID { received.postToPid(pid) }
                            receipt.onReceipt?()
                            receipt.complete(nil)
                        } else if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                            receipt.complete(MenuBarOrganizerSystem.OperationError.failed)
                        }
                    }
                }
                return Unmanaged.passUnretained(received)
            }, userInfo: Unmanaged.passUnretained(receipt).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { throw OperationError.permission }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        defer {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFMachPortInvalidate(tap)
        }
        var processTap: CFMachPort?
        var processSource: CFRunLoopSource?
        defer {
            if let processTap { CGEvent.tapEnable(tap: processTap, enable: false); CFMachPortInvalidate(processTap) }
            if let processSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), processSource, .commonModes) }
        }
        if let relayPID {
            guard let tap = CGEvent.tapCreateForPid(pid: relayPID, place: .tailAppendEventTap, options: .defaultTap,
                eventsOfInterest: 1 << CGEventType.null.rawValue, callback: { _, type, received, context in
                    guard let context else { return Unmanaged.passUnretained(received) }
                    return MainActor.assumeIsolated {
                        let receipt = Unmanaged<PointerEventReceipt>.fromOpaque(context).takeUnretainedValue()
                        guard type == .null, received.getIntegerValueField(.eventSourceUserData) == receipt.wakeupMarker else {
                            return Unmanaged.passUnretained(received)
                        }
                        receipt.event.post(tap: .cgSessionEventTap)
                        return nil
                    }
                }, userInfo: Unmanaged.passUnretained(receipt).toOpaque()),
                let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { throw OperationError.permission }
            processTap = tap
            processSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                receipt.continuation = continuation
                if let relayPID, let wakeup = CGEvent(source: nil) {
                    wakeup.setIntegerValueField(.eventSourceUserData, value: receipt.wakeupMarker)
                    wakeup.postToPid(relayPID)
                } else { event.post(tap: throughHID ? .cghidEventTap : .cgSessionEventTap) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { receipt.complete(MenuBarOrganizerSystem.OperationError.failed) }
            }
        } onCancel: {
            Task { @MainActor in receipt.complete(CancellationError()) }
        }
        try Task.checkCancellation()
    }

    private final class PointerEventReceipt {
        let event: CGEvent
        let relayPID: pid_t?
        let onReceipt: (() -> Void)?
        let screenHit: Bool
        let wakeupMarker = Int64.random(in: 1...Int64.max)
        var continuation: CheckedContinuation<Void, Error>?
        init(event: CGEvent, relayPID: pid_t?, onReceipt: (() -> Void)?, screenHit: Bool) {
            self.event = event; self.relayPID = relayPID; self.onReceipt = onReceipt; self.screenHit = screenHit
        }
        func matches(_ received: CGEvent, type: CGEventType) -> Bool {
            guard continuation != nil, type == event.type else { return false }
            // HID 命中时 WindowServer 会补入真实窗口字段，只比较本次标记和事件类型。
            if screenHit { return received.getIntegerValueField(.eventSourceUserData) == eventMarker }
            return [CGEventField.eventSourceUserData, .mouseEventWindowUnderMousePointer,
                    .mouseEventWindowUnderMousePointerThatCanHandleThisEvent].allSatisfy {
                received.getIntegerValueField($0) == event.getIntegerValueField($0)
            }
        }
        func complete(_ error: Error?) {
            guard let continuation else { return }
            self.continuation = nil
            if let error { continuation.resume(throwing: error) }
            else { continuation.resume() }
        }
    }

    /// 保留发现时已验证的 AX 对象；托管窗口移动后应用自身的 AX 几何可能暂时滞后。
    static func accessibilityClickTarget(for item: OrganizedMenuItem, identity: OrganizerItemCatalog.Identity?) -> AXUIElement? {
        guard let identity, identity.pid == item.applicationPID, identity.bundle == item.bundleID,
              identity.identifier.isEmpty || identity.identifier == item.title else { return nil }
        return identity.element
    }

    /// AXPress 调用原应用的单击动作，可打开窗口，也可弹出菜单。不能把左键一律替换成打开应用。
    nonisolated private static func requestAccessibilityPress(_ element: AXUIElement) async throws -> Bool {
        try Task.checkCancellation()
        let request = Task.detached(priority: .userInitiated) { () -> AXError? in
            AXUIElementSetMessagingTimeout(element, 0.25)
            var actions: CFArray?
            guard AXUIElementCopyActionNames(element, &actions) == .success,
                  (actions as? [String])?.contains(kAXPressAction) == true else { return nil }
            guard !Task.isCancelled else { return nil }
            return AXUIElementPerformAction(element, kAXPressAction as CFString)
        }
        let result = await withTaskCancellationHandler {
            await request.value
        } onCancel: { request.cancel() }
        try Task.checkCancellation()
        switch result {
        case .success: return true
        case nil, .actionUnsupported, .notImplemented: return false
        // 菜单的模态处理也会超时；此时补发鼠标事件可能把刚打开的菜单再次关掉。
        case .cannotComplete: throw OperationError.clickUnconfirmed
        default: throw OperationError.clickFailed
        }
    }

    /// 飞书 Helper 的 AXPress 只激活辅助进程。仅对已核实的飞书主程序执行其原有左键行为。
    /// 不按应用名称猜测，也不把其他应用的菜单动作替换为打开窗口。
    static func isFeishuMainApplication(helperBundle: String, helperURL: URL, mainBundle: String, mainURL: URL) -> Bool {
        helperBundle == "com.electron.lark.helper" && mainBundle == "com.electron.lark" &&
            helperURL.standardizedFileURL.path.hasPrefix(mainURL.standardizedFileURL.appendingPathComponent("Contents").path + "/")
    }

    static func activateWithoutMoving(_ item: OrganizedMenuItem, right: Bool) async throws -> Bool {
        guard !right, item.bundleID == "com.electron.lark.helper", let pid = item.applicationPID,
              let helper = NSRunningApplication(processIdentifier: pid), helper.bundleIdentifier == item.bundleID,
              let helperURL = helper.bundleURL,
              let application = NSRunningApplication.runningApplications(withBundleIdentifier: "com.electron.lark").first(where: {
                  guard let url = $0.bundleURL else { return false }
                  return isFeishuMainApplication(helperBundle: item.bundleID, helperURL: helperURL,
                                                mainBundle: $0.bundleIdentifier ?? "", mainURL: url)
              }), let url = application.bundleURL else { return false }
        try Task.checkCancellation()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return true
    }

    static func click(_ item: OrganizedMenuItem, right: Bool) async throws {
        guard AXIsProcessTrusted() else { throw OperationError.permission }
        if try await activateWithoutMoving(item, right: right) { return }
        if !isSynthesizingPointer { try await waitForIdlePointer() }
        guard let frame = OrganizerItemCatalog.currentFrame(item.id) else { throw OperationError.missing }
        let identity = OrganizerItemCatalog.identityCache[item.id]
        if !right, identity?.isElectron == true,
           let target = accessibilityClickTarget(for: item, identity: identity),
           try await requestAccessibilityPress(target) { return }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        // 右键或未暴露 AXPress 的图标仍使用原来的鼠标语义。
        // 点击只投递一次会话事件；移动所需的宿主回送会使点击被重复处理。
        guard let down = event(right ? .rightMouseDown : .leftMouseDown, item: item, point: point, command: false, right: right),
              let up = event(right ? .rightMouseUp : .leftMouseUp, item: item, point: point, command: false, right: right) else {
            throw OperationError.failed
        }
        try Task.checkCancellation()
        try await withHiddenPointer {
            var released = false
            defer { if !released { up.post(tap: .cghidEventTap) } }
            // 先同步系统命中位置，再发送普通鼠标序列；移动路由字段不能用于点击。
            CGWarpMouseCursorPosition(point)
            try await Task.sleep(for: .milliseconds(16))
            try pointerSession?.check()
            try await postAndReceive(down, throughHID: true, restorePointer: false)
            try await Task.sleep(for: .milliseconds(16))
            try await postAndReceive(up, throughHID: true, restorePointer: false, onReceipt: { released = true })
            try await Task.sleep(for: .milliseconds(16))
        }
    }
}

/// 在原生 Command 拖动的 mouseUp 到达系统之前改写落点，避免先回弹再另起一次拖动。
@MainActor
final class OrganizerNativeDrop {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    var target: CGRect
    private let start = CGEvent(source: nil)?.location ?? .zero
    private let boundary: CGWindowID
    private let item: OrganizedMenuItem
    private let completion: (CGPoint) -> Void

    init?(target: CGRect, boundary: CGWindowID, item: OrganizedMenuItem, completion: @escaping (CGPoint) -> Void) {
        self.target = target
        self.boundary = boundary
        self.item = item
        self.completion = completion
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.leftMouseUp.rawValue, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                MainActor.assumeIsolated {
                    let bridge = Unmanaged<OrganizerNativeDrop>.fromOpaque(context).takeUnretainedValue()
                    if type == .leftMouseUp { bridge.receive(event) }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return nil }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func receive(_ event: CGEvent) {
        guard event.getIntegerValueField(.eventSourceUserData) != MenuBarOrganizerSystem.eventMarker,
              event.flags.contains(.maskCommand),
              hypot(event.location.x - start.x, event.location.y - start.y) > 4,
              target.contains(event.location), let edge = OrganizerItemCatalog.currentFrame(boundary) else { return }
        let original = event.location
        event.location = CGPoint(x: edge.minX - 1, y: edge.midY)
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 0)
        event.setIntegerValueField(.eventSourceUserData, value: MenuBarOrganizerSystem.eventMarker)
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(item.pid))
        for field in [CGEventField.mouseEventWindowUnderMousePointer, .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, CGEventField(rawValue: 0x33)!] {
            event.setIntegerValueField(field, value: Int64(boundary))
        }
        // 回调返回后再释放 tap；保留系统原始 down/drag/up 序列。
        DispatchQueue.main.async { [self] in
            stop()
            completion(original)
        }
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }
}
