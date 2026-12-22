import AppKit

/// A gesture owns one destination until all contacts are released.
struct DesktopPinch {
    enum Scene { case windows, desktop, empty }
    enum Route { case launchpad, reveal, restore, ignore }
    private(set) var route: Route?

    mutating func update(fingers: Int, ratio: CGFloat, launchpad: Bool,
                         scene: @autoclosure () -> Scene) -> Route {
        if let route { return route }
        let destination: Route
        if launchpad || fingers == 5 {
            destination = .launchpad
        } else if fingers != 4 {
            destination = .ignore
        } else {
            switch scene() {
            case .desktop: destination = ratio < 1 ? .restore : .ignore
            case .windows: destination = ratio > 1 ? .reveal : .launchpad
            case .empty: destination = ratio < 1 ? .launchpad : .ignore
            }
        }
        route = destination
        return destination
    }

    mutating func finish(ratio: CGFloat) -> Route {
        defer { route = nil }
        switch route {
        case .launchpad: return .launchpad
        case .reveal where ratio >= 1.20: return .reveal
        case .restore where ratio <= 0.80: return .restore
        default: return .ignore
        }
    }
}

/// Mission Control's Show Desktop command leaves minimization, focus and window geometry to macOS.
@MainActor
final class DesktopReveal {
    private typealias Send = @convention(c) (CFString, CFTypeRef?) -> Void
    private let send = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification")
        .map { unsafeBitCast($0, to: Send.self) }

    private var requestedAt: TimeInterval?
    private var observedOverlay = false
    private var workspaceObservers: [NSObjectProtocol] = []

    func reset() {
        requestedAt = nil
        observedOverlay = false
        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers { center.removeObserver(observer) }
        workspaceObservers.removeAll()
    }

    // Sample only at gesture boundaries. Window titles can be unavailable without screen access.
    func scene() -> DesktopPinch.Scene {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        let age = requestedAt.map { ProcessInfo.processInfo.systemUptime - $0 }
        let inputSinceReveal = age.map { elapsed in
            elapsed > 0.45 && [CGEventType.leftMouseDown, .keyDown].contains {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < elapsed
            }
        } ?? false
        let result = Self.classify(windows, awaitingRestore: requestedAt != nil && !inputSinceReveal &&
                                    (!observedOverlay || windows == nil))
        if result.overlay { observedOverlay = true }
        if result.scene != .desktop { reset() }
        return result.scene
    }

    static func classify(_ windows: [[String: Any]]?, awaitingRestore: Bool) -> (scene: DesktopPinch.Scene, overlay: Bool) {
        var hasWindow = false
        for info in windows ?? [] {
            let owner = info[kCGWindowOwnerName as String] as? String
            if owner == "WindowManager" || owner == "Dock" {
                if let name = info[kCGWindowName as String] as? String, name.hasPrefix("ShowDesktopOverlay") {
                    return (.desktop, true)
                }
                continue
            }
            if info[kCGWindowLayer as String] as? Int == 0,
               (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
               let bounds = info[kCGWindowBounds as String] as? [String: Any],
               (bounds["Width"] as? Double ?? 0) > 1, (bounds["Height"] as? Double ?? 0) > 1 {
                hasWindow = true
            }
        }
        if awaitingRestore { return (.desktop, false) }
        return (hasWindow ? .windows : .empty, false)
    }

    func setShowing(_ reveal: Bool) {
        guard let send, scene() == (reveal ? .windows : .desktop) else { return }
        reset()
        if reveal {
            requestedAt = ProcessInfo.processInfo.systemUptime
            let center = NSWorkspace.shared.notificationCenter
            for event in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
                workspaceObservers.append(center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reset() }
                })
            }
        }
        send("com.apple.showdesktop.awake" as CFString, nil)
    }
}
