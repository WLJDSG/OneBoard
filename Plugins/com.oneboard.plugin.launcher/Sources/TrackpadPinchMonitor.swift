import AppKit
import Foundation

/// 通过运行时动态加载 `MultitouchSupport.framework` 监听触控板四指/五指捏合与张开手势，
/// 并在已授权辅助功能时拦截系统原生多指捏合手势（防止同时弹出系统启动台）。
@MainActor
final class TrackpadPinchMonitor: ObservableObject {
    static let shared = TrackpadPinchMonitor()

    @Published private(set) var isAvailable = false
    @Published private(set) var isMonitoring = false
    @Published private(set) var isSuppressingNativeGesture = false
    @Published private(set) var isNativeLaunchpadGestureEnabled = true
    @Published private(set) var statusDescription = L10n.tr("未启用")

    private var onPinchIn: (() -> Void)?
    private var onPinchOut: (() -> Void)?
    private var onPinchChanged: ((Int, CGFloat, CGFloat) -> Void)?
    private var onPinchEnded: ((CGFloat, CGFloat) -> Void)?
    private var wakeObserver: NSObjectProtocol?
    private var gestureSuppressTap: CFMachPort?
    private var gestureSuppressSource: CFRunLoopSource?
    private var isUpdatingNativeGesture = false

    private init() {}

    func start(
        onPinchIn: @escaping @MainActor () -> Void,
        onPinchOut: @escaping @MainActor () -> Void,
        onPinchChanged: (@MainActor (_ fingers: Int, _ ratio: CGFloat, _ velocity: CGFloat) -> Void)? = nil,
        onPinchEnded: (@MainActor (_ ratio: CGFloat, _ velocity: CGFloat) -> Void)? = nil
    ) {
        self.onPinchIn = onPinchIn
        self.onPinchOut = onPinchOut
        self.onPinchChanged = onPinchChanged
        self.onPinchEnded = onPinchEnded
        let bridge = MultitouchBridge.shared
        isAvailable = bridge.loadIfNeeded()
        guard isAvailable else {
            isMonitoring = false
            isSuppressingNativeGesture = false
            statusDescription = L10n.tr("当前系统未开放触控板多指框架，请使用快捷键或菜单入口")
            return
        }

        bridge.onPinchIn = {
            Task { @MainActor in onPinchIn() }
        }
        bridge.onPinchOut = {
            Task { @MainActor in onPinchOut() }
        }
        if let onPinchChanged {
            bridge.onPinchChanged = { fingers, ratio, velocity in
                DispatchQueue.main.async { onPinchChanged(fingers, CGFloat(ratio), CGFloat(velocity)) }
            }
        } else {
            bridge.onPinchChanged = nil
        }
        if let onPinchEnded {
            bridge.onPinchEnded = { ratio, velocity in
                DispatchQueue.main.async { onPinchEnded(CGFloat(ratio), CGFloat(velocity)) }
            }
        } else {
            bridge.onPinchEnded = nil
        }
        let attachedCount = bridge.start()
        isMonitoring = attachedCount > 0
        installGestureSuppressionTapIfAuthorized()
        refreshNativeGestureState()
        if isNativeLaunchpadGestureEnabled {
            disableNativeLaunchpadGesture()
        }

        if isMonitoring {
            statusDescription = isSuppressingNativeGesture
                ? L10n.tr("已启用（支持四指/五指捏合，已屏蔽系统原生手势）")
                : L10n.tr("已启用（支持四指/五指捏合；授权辅助功能可屏蔽系统原生手势）")
        } else {
            statusDescription = L10n.tr("未检测到内置或外接触控板")
        }

        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isMonitoring else { return }
                    _ = MultitouchBridge.shared.restart()
                    self.installGestureSuppressionTapIfAuthorized()
                }
            }
        }
    }

    func stop() {
        MultitouchBridge.shared.stop()
        removeGestureSuppressionTap()
        isMonitoring = false
        isSuppressingNativeGesture = false
        statusDescription = L10n.tr("未启用")
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    func refreshNativeGestureState() {
        let trackpad = UserDefaults(suiteName: "com.apple.AppleMultitouchTrackpad")
        let four = (trackpad?.object(forKey: "TrackpadFourFingerPinchGesture") as? Int) ?? 2
        let five = (trackpad?.object(forKey: "TrackpadFiveFingerPinchGesture") as? Int) ?? 2

        let btTrackpad = UserDefaults(suiteName: "com.apple.driver.AppleBluetoothMultitouch.trackpad")
        let btFour = (btTrackpad?.object(forKey: "TrackpadFourFingerPinchGesture") as? Int) ?? 2
        let btFive = (btTrackpad?.object(forKey: "TrackpadFiveFingerPinchGesture") as? Int) ?? 2

        let hostFour = (CFPreferencesCopyValue(
            "com.apple.trackpad.fourFingerPinchSwipeGesture" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        ) as? Int) ?? 2
        let hostFive = (CFPreferencesCopyValue(
            "com.apple.trackpad.fiveFingerPinchSwipeGesture" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        ) as? Int) ?? 2

        let dock = UserDefaults(suiteName: "com.apple.dock")
        let dockEnabled = (dock?.object(forKey: "showLaunchpadGestureEnabled") as? Bool) ?? true
        isNativeLaunchpadGestureEnabled = dockEnabled
            || four != 0
            || five != 0
            || btFour != 0
            || btFive != 0
            || hostFour != 0
            || hostFive != 0
    }

    func disableNativeLaunchpadGesture() {
        guard !isUpdatingNativeGesture else { return }
        refreshNativeGestureState()
        guard isNativeLaunchpadGestureEnabled else { return }
        isUpdatingNativeGesture = true
        let settingsWasActiveKey = NSApp.isActive && NSApp.windows.contains { $0.identifier?.rawValue == "SettingsWindow" && $0.isVisible && $0.isKeyWindow }
        Task.detached(priority: .utility) {
            let cmds: [[String]] = [
                ["write", "com.apple.dock", "showLaunchpadGestureEnabled", "-bool", "false"],
                ["write", "com.apple.AppleMultitouchTrackpad", "TrackpadFourFingerPinchGesture", "-int", "0"],
                ["write", "com.apple.AppleMultitouchTrackpad", "TrackpadFiveFingerPinchGesture", "-int", "0"],
                ["write", "com.apple.driver.AppleBluetoothMultitouch.trackpad", "TrackpadFourFingerPinchGesture", "-int", "0"],
                ["write", "com.apple.driver.AppleBluetoothMultitouch.trackpad", "TrackpadFiveFingerPinchGesture", "-int", "0"],
                ["-currentHost", "write", "-g", "com.apple.trackpad.fourFingerPinchSwipeGesture", "-int", "0"],
                ["-currentHost", "write", "-g", "com.apple.trackpad.fiveFingerPinchSwipeGesture", "-int", "0"],
            ]
            Self.applySystemTrackpadDefaults(cmds)
            if settingsWasActiveKey {
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            await MainActor.run {
                TrackpadPinchMonitor.shared.refreshNativeGestureState()
                TrackpadPinchMonitor.shared.isUpdatingNativeGesture = false
                if settingsWasActiveKey,
                   let settingsWindow = NSApp.windows.first(where: { $0.identifier?.rawValue == "SettingsWindow" && $0.isVisible }) {
                    PluginAuxiliaryWindowFocus.beginPresentation(window: settingsWindow, role: .persistent, activateApp: true)
                }
            }
        }
    }

    func restoreNativeLaunchpadGesture() {
        guard !isUpdatingNativeGesture else { return }
        refreshNativeGestureState()
        guard !isNativeLaunchpadGestureEnabled else { return }
        isUpdatingNativeGesture = true
        let settingsWasActiveKey = NSApp.isActive && NSApp.windows.contains { $0.identifier?.rawValue == "SettingsWindow" && $0.isVisible && $0.isKeyWindow }
        Task.detached(priority: .utility) {
            let cmds: [[String]] = [
                ["write", "com.apple.dock", "showLaunchpadGestureEnabled", "-bool", "true"],
                ["write", "com.apple.AppleMultitouchTrackpad", "TrackpadFourFingerPinchGesture", "-int", "2"],
                ["write", "com.apple.AppleMultitouchTrackpad", "TrackpadFiveFingerPinchGesture", "-int", "2"],
                ["write", "com.apple.driver.AppleBluetoothMultitouch.trackpad", "TrackpadFourFingerPinchGesture", "-int", "2"],
                ["write", "com.apple.driver.AppleBluetoothMultitouch.trackpad", "TrackpadFiveFingerPinchGesture", "-int", "2"],
                ["-currentHost", "write", "-g", "com.apple.trackpad.fourFingerPinchSwipeGesture", "-int", "2"],
                ["-currentHost", "write", "-g", "com.apple.trackpad.fiveFingerPinchSwipeGesture", "-int", "2"],
            ]
            Self.applySystemTrackpadDefaults(cmds)
            if settingsWasActiveKey {
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            await MainActor.run {
                TrackpadPinchMonitor.shared.refreshNativeGestureState()
                TrackpadPinchMonitor.shared.isUpdatingNativeGesture = false
                if settingsWasActiveKey,
                   let settingsWindow = NSApp.windows.first(where: { $0.identifier?.rawValue == "SettingsWindow" && $0.isVisible }) {
                    PluginAuxiliaryWindowFocus.beginPresentation(window: settingsWindow, role: .persistent, activateApp: true)
                }
            }
        }
    }

    nonisolated private static func applySystemTrackpadDefaults(_ cmds: [[String]]) {
        for args in cmds {
            _ = ProcessRunner.run(executablePath: "/usr/bin/defaults", arguments: args, timeout: 5)
        }
        let activatePath = "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"
        if FileManager.default.isExecutableFile(atPath: activatePath) {
            _ = ProcessRunner.run(executablePath: activatePath, arguments: ["-u"], timeout: 5)
        }
        _ = ProcessRunner.run(executablePath: "/usr/bin/killall", arguments: ["Dock"], timeout: 5)
    }

    private func installGestureSuppressionTapIfAuthorized() {
        removeGestureSuppressionTap()
        guard AXIsProcessTrusted() else {
            isSuppressingNativeGesture = false
            return
        }
        // kCGEventGesture = 29（macOS 触控板原生系统手势事件）
        let gestureMask = CGEventMask(1 << 29)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: gestureMask,
            callback: Self.gestureSuppressionCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            isSuppressingNativeGesture = false
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        gestureSuppressTap = tap
        gestureSuppressSource = source
        isSuppressingNativeGesture = true
    }

    private func removeGestureSuppressionTap() {
        if let source = gestureSuppressSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            gestureSuppressSource = nil
        }
        if let tap = gestureSuppressTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            gestureSuppressTap = nil
        }
    }

    private static let gestureSuppressionCallback: CGEventTapCallBack = { _, type, event, userInfo in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let userInfo {
                let monitor = Unmanaged<TrackpadPinchMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                let trusted = AXIsProcessTrusted()
                if type == .tapDisabledByUserInput || !trusted {
                    if let tap = monitor.gestureSuppressTap {
                        CGEvent.tapEnable(tap: tap, enable: false)
                    }
                    Task { @MainActor in
                        monitor.removeGestureSuppressionTap()
                        monitor.isSuppressingNativeGesture = false
                    }
                } else if let tap = monitor.gestureSuppressTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
            }
            return Unmanaged.passUnretained(event)
        }
        if MultitouchBridge.shared.shouldSuppressSystemGesture() {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}

// MARK: - MultitouchSupport C Bridge

private struct MTPoint {
    var x: Float
    var y: Float
}

private struct MTVector {
    var position: MTPoint
    var velocity: MTPoint
}

private struct MTTouch {
    var frame: Int32
    var timestamp: Double
    var identifier: Int32
    var state: Int32
    var fingerID: Int32
    var handID: Int32
    var normalized: MTVector
    var size: Float
    var zero1: Int32
    var angle: Float
    var majorAxis: Float
    var minorAxis: Float
    var absolute: MTVector
    var zero2: Int32
    var zero3: Int32
    var density: Float
}

private final class MultitouchBridge: @unchecked Sendable {
    static let shared = MultitouchBridge()

    typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    typealias MTContactFrameCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    typealias MTRegisterContactFrameCallbackFn = @convention(c) (UnsafeMutableRawPointer?, MTContactFrameCallback) -> Void
    typealias MTUnregisterContactFrameCallbackFn = @convention(c) (UnsafeMutableRawPointer?, MTContactFrameCallback) -> Void
    typealias MTDeviceStartFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
    typealias MTDeviceStopFn = @convention(c) (UnsafeMutableRawPointer?) -> Void

    private var handle: UnsafeMutableRawPointer?
    private var fnCreateList: MTDeviceCreateListFn?
    private var fnRegister: MTRegisterContactFrameCallbackFn?
    private var fnUnregister: MTUnregisterContactFrameCallbackFn?
    private var fnStart: MTDeviceStartFn?
    private var fnStop: MTDeviceStopFn?

    private var activeDevices: [UnsafeMutableRawPointer] = []
    private let lock = NSLock()
    private var baselineCount = 0
    private var baselineRadius: Float?
    private var baselineCentroidX: Float = 0
    private var baselineCentroidY: Float = 0
    private var lastTriggerTime: TimeInterval = 0
    private var lastMultiFingerTime: TimeInterval = 0
    private var lastRatio: Float = 1.0
    private var lastSampleTime: TimeInterval = 0
    private var smoothedVelocity: Float = 0
    private var isPinchSessionActive = false

    var onPinchIn: (@Sendable () -> Void)?
    var onPinchOut: (@Sendable () -> Void)?
    var onPinchChanged: (@Sendable (Int, Float, Float) -> Void)?
    var onPinchEnded: (@Sendable (Float, Float) -> Void)?

    private init() {}

    func shouldSuppressSystemGesture() -> Bool {
        lock.lock()
        let active = (CFAbsoluteTimeGetCurrent() - lastMultiFingerTime) < 0.35
        lock.unlock()
        return active
    }

    func loadIfNeeded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fnCreateList != nil { return true }
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let h = dlopen(path, RTLD_LAZY) else { return false }
        handle = h

        guard let sCreate = dlsym(h, "MTDeviceCreateList"),
              let sReg = dlsym(h, "MTRegisterContactFrameCallback"),
              let sUnreg = dlsym(h, "MTUnregisterContactFrameCallback"),
              let sStart = dlsym(h, "MTDeviceStart"),
              let sStop = dlsym(h, "MTDeviceStop") else {
            return false
        }
        fnCreateList = unsafeBitCast(sCreate, to: MTDeviceCreateListFn.self)
        fnRegister = unsafeBitCast(sReg, to: MTRegisterContactFrameCallbackFn.self)
        fnUnregister = unsafeBitCast(sUnreg, to: MTUnregisterContactFrameCallbackFn.self)
        fnStart = unsafeBitCast(sStart, to: MTDeviceStartFn.self)
        fnStop = unsafeBitCast(sStop, to: MTDeviceStopFn.self)
        return true
    }

    @discardableResult
    func start() -> Int {
        stop()
        guard loadIfNeeded(),
              let fnCreateList,
              let fnRegister,
              let fnStart,
              let cfList = fnCreateList()?.takeRetainedValue() else {
            return 0
        }
        let count = CFArrayGetCount(cfList)
        var attached: [UnsafeMutableRawPointer] = []
        for idx in 0..<count {
            guard let ptr = CFArrayGetValueAtIndex(cfList, idx) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: ptr)
            _ = Unmanaged<AnyObject>.fromOpaque(dev).retain()
            fnRegister(dev, Self.contactCallback)
            fnStart(dev, 0)
            attached.append(dev)
        }
        lock.lock()
        activeDevices = attached
        baselineRadius = nil
        lock.unlock()
        return attached.count
    }

    @discardableResult
    func restart() -> Int {
        start()
    }

    func stop() {
        lock.lock()
        let devices = activeDevices
        activeDevices = []
        baselineRadius = nil
        isPinchSessionActive = false
        lastMultiFingerTime = 0
        lock.unlock()

        for dev in devices {
            fnUnregister?(dev, Self.contactCallback)
            fnStop?(dev)
            Unmanaged<AnyObject>.fromOpaque(dev).release()
        }
    }

    private static let contactCallback: MTContactFrameCallback = { _, rawTouchesPtr, count, timestamp, _ in
        guard let rawTouchesPtr, count > 0 else {
            MultitouchBridge.shared.resetGesture()
            return 0
        }
        let touchesPtr = rawTouchesPtr.assumingMemoryBound(to: MTTouch.self)
        MultitouchBridge.shared.processTouches(touchesPtr, count: Int(count), timestamp: timestamp)
        return 0
    }

    private func resetGesture() {
        lock.lock()
        let shouldNotifyEnd = isPinchSessionActive
        let finalRatio = lastRatio
        let finalVelocity = smoothedVelocity
        baselineRadius = nil
        lastRatio = 1.0
        lastSampleTime = 0
        smoothedVelocity = 0
        isPinchSessionActive = false
        let endHandler = onPinchEnded
        lock.unlock()

        if shouldNotifyEnd {
            endHandler?(finalRatio, finalVelocity)
        }
    }

    private func processTouches(_ ptr: UnsafeMutablePointer<MTTouch>, count: Int, timestamp: Double) {
        var activePoints: [MTPoint] = []
        activePoints.reserveCapacity(count)
        for i in 0..<count {
            let t = ptr[i]
            if t.state >= 2 && t.state <= 5 {
                activePoints.append(t.normalized.position)
            }
        }

        // 同时支持四指与五指收合/张开
        guard activePoints.count == 4 || activePoints.count == 5 else {
            resetGesture()
            return
        }

        let fingerCount = Float(activePoints.count)
        let cx = activePoints.reduce(Float(0)) { $0 + $1.x } / fingerCount
        let cy = activePoints.reduce(Float(0)) { $0 + $1.y } / fingerCount
        let avgRadius = activePoints.reduce(Float(0)) { sum, p in
            let dx = p.x - cx
            let dy = p.y - cy
            return sum + sqrtf(dx * dx + dy * dy)
        } / fingerCount

        lock.lock()

        let now = CFAbsoluteTimeGetCurrent()
        lastMultiFingerTime = now

        // Adding or lifting a contact changes the average radius even with stationary fingers.
        if baselineCount != activePoints.count {
            if isPinchSessionActive {
                lock.unlock()
                return
            }
            baselineCount = activePoints.count
            baselineRadius = nil
        }
        if baselineRadius == nil {
            if avgRadius > 0.04 {
                baselineRadius = avgRadius
                baselineCentroidX = cx
                baselineCentroidY = cy
                lastRatio = 1.0
                lastSampleTime = now
                smoothedVelocity = 0
                isPinchSessionActive = false
            }
            lock.unlock()
            return
        }

        guard let base = baselineRadius, base > 0.04 else {
            lock.unlock()
            return
        }
        // 若四/五指质心整体平移明显大于指距收放变化，判定为横滑/竖滑手势而非捏合，避免误触启动台。
        let centroidDrift = hypotf(cx - baselineCentroidX, cy - baselineCentroidY)
        let radialDelta = abs(avgRadius - base)
        if !isPinchSessionActive && centroidDrift > max(0.06, radialDelta * 1.4) {
            lock.unlock()
            return
        }
        let ratio = avgRadius / base
        let dt = Float(max(0.004, now - lastSampleTime))
        let instantVelocity = (ratio - lastRatio) / dt
        smoothedVelocity = smoothedVelocity * 0.6 + instantVelocity * 0.4
        lastRatio = ratio
        lastSampleTime = now

        if let changedHandler = onPinchChanged {
            if !isPinchSessionActive && abs(ratio - 1.0) > 0.08 {
                isPinchSessionActive = true
            }
            let active = isPinchSessionActive
            let vel = smoothedVelocity
            lock.unlock()
            if active {
                changedHandler(activePoints.count, ratio, vel)
            }
            return
        }

        guard now - lastTriggerTime > 0.55 else {
            lock.unlock()
            return
        }

        if ratio < 0.78 {
            lastTriggerTime = now
            baselineRadius = nil
            let handler = onPinchIn
            lock.unlock()
            handler?()
        } else if ratio > 1.24 {
            lastTriggerTime = now
            baselineRadius = nil
            let handler = onPinchOut
            lock.unlock()
            handler?()
        } else {
            lock.unlock()
        }
    }
}
