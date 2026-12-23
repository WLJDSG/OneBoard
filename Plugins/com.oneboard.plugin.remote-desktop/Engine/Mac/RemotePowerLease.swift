import AppKit
import Combine
import IOKit.ps
import IOKit.pwr_mgt

private let remotePowerSourceChange = Notification.Name("com.oneboard.remote.powerSourceChanged")

/// One opt-in, non-renewing assertion per engine. It does not wake the Mac, light the display,
/// synthesize activity, defer explicit sleep, or change lock screen settings.
@MainActor
final class RemotePowerLease: ObservableObject {
    private var assertion: IOPMAssertionID?
    private var changes: CFRunLoopSource?
    private var subscription: NSObjectProtocol?
    private var expiry: Timer?
    private var deadline: Date?
    private var expired: (() -> Void)?
    @Published private(set) var active = false
    @Published private(set) var awayUntil: Date?
    private(set) var awayHours = 0
    private(set) var preventsIdle = false
    private(set) var preventsDisplaySleep = false

    static var pluggedIn: Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() else { return false }
        return (source as String) == kIOPSACPowerValue
    }

    @discardableResult
    func start(until: Date) -> Bool {
        guard awayUntil == nil else { return false }
        stop()
        guard Self.pluggedIn, schedule(until: until, preventIdle: true) else { return false }
        validate()
        return active
    }

    /// In-memory standby has its own deadline, bounded by the selected device's grant.
    /// The optional power assertion can be dropped independently when AC is removed.
    func startAway(hours: Int, until: Date, preventIdle: Bool, preventDisplaySleep: Bool = false, expired: @escaping () -> Void) -> Bool {
        guard deadline == nil, [1, 8, 24].contains(hours),
              schedule(until: min(until, Date().addingTimeInterval(Double(hours) * 3600)),
                       preventIdle: preventIdle,
                       preventDisplaySleep: preventIdle && preventDisplaySleep) else { return false }
        self.expired = expired
        awayHours = hours
        awayUntil = deadline
        validate()
        return awayUntil != nil
    }

    private func schedule(until: Date, preventIdle: Bool, preventDisplaySleep: Bool = false) -> Bool {
        guard until.timeIntervalSinceNow.isFinite, until > Date() else { return false }
        if preventIdle {
            guard let source = IOPSNotificationCreateRunLoopSource({ _ in
                NotificationCenter.default.post(name: remotePowerSourceChange, object: nil)
            }, nil)?.takeRetainedValue() else { return false }
            changes = source
            subscription = NotificationCenter.default.addObserver(
                forName: remotePowerSourceChange, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.validate() }
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        preventsIdle = preventIdle
        preventsDisplaySleep = preventIdle && preventDisplaySleep
        deadline = until
        let timer = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
        timer.tolerance = 0.1
        expiry = timer
        RunLoop.main.add(timer, forMode: .common)
        return true
    }

    private func validate() {
        guard let deadline, deadline > Date() else { finish(); return }
        guard preventsIdle else { return }
        guard Self.pluggedIn else {
            if awayUntil == nil { stop() } else { releaseAssertion() }
            return
        }
        guard assertion == nil else { return }
        let duration = deadline.timeIntervalSinceNow
        guard duration > 0 else { finish(); return }
        var token = IOPMAssertionID()
        // The OS turns off the assertion even if our main queue is unavailable at expiration.
        let assertionType = preventsDisplaySleep
            ? kIOPMAssertPreventUserIdleDisplaySleep
            : kIOPMAssertPreventUserIdleSystemSleep
        let status = IOPMAssertionCreateWithDescription(
            assertionType as CFString, "OneBoard 远程桌面" as CFString,
            nil, nil, nil, duration, kIOPMAssertionTimeoutActionTurnOff as CFString, &token
        )
        guard status == kIOReturnSuccess else { finish(); return }
        assertion = token
        active = true
    }

    private func releaseAssertion() {
        if let assertion { IOPMAssertionRelease(assertion) }
        assertion = nil
        active = false
    }

    private func finish() {
        let callback = expired
        stop()
        callback?()
    }

    func stop() {
        expiry?.invalidate()
        expiry = nil
        deadline = nil
        if let subscription { NotificationCenter.default.removeObserver(subscription) }
        subscription = nil
        if let changes { CFRunLoopSourceInvalidate(changes) }
        changes = nil
        releaseAssertion()
        expired = nil
        preventsIdle = false
        preventsDisplaySleep = false
        awayHours = 0
        awayUntil = nil
    }

    deinit {
        expiry?.invalidate()
        if let subscription { NotificationCenter.default.removeObserver(subscription) }
        if let changes { CFRunLoopSourceInvalidate(changes) }
        if let assertion { IOPMAssertionRelease(assertion) }
    }
}
