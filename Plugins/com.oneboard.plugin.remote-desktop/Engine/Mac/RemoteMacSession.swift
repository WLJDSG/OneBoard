import AppKit
import Carbon.HIToolbox
import ColorSync
import CoreGraphics

/// A session may disappear while the picker or a permission prompt is visible.
/// Treat every notification as a revocation signal, never as permission to start.
enum RemoteMacSession {
    /// A persisted grant must never silently migrate to a new main or re-numbered display.
    static func identifier(_ display: CGDirectDisplayID) -> String? {
        guard bounds(display) != nil,
              let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    static func display(for identifier: String) -> CGDirectDisplayID? {
        guard identifier.utf8.count == 36, let uuid = UUID(uuidString: identifier) else { return nil }
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: kCGNullDirectDisplay, count: Int(count))
        let capacity = count
        guard CGGetActiveDisplayList(capacity, &displays, &count) == .success, count == capacity else {
            return nil
        }
        // Match the complete UUID. The display ID alone is only valid for the current topology.
        let matches = displays.filter { Self.identifier($0) == uuid.uuidString }
        return matches.count == 1 ? matches.first : nil
    }

    static var usable: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        // The viewer's local authentication cannot change these OS-owned conditions.
        return permitsConsole(onConsole: session[kCGSessionOnConsoleKey as String] as? Bool == true,
            loggedIn: session[kCGSessionLoginDoneKey as String] as? Bool == true,
            sameUser: (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
            locked: session["CGSSessionScreenIsLocked"] as? Bool == true,
            secureInput: IsSecureEventInputEnabled())
    }

    static func permitsConsole(onConsole:Bool,loggedIn:Bool,sameUser:Bool,locked:Bool,secureInput:Bool) -> Bool {
        onConsole && loggedIn && sameUser && !locked && !secureInput
    }

    @MainActor static func isProtected(_ app: NSRunningApplication?) -> Bool {
        guard let app, let name = app.bundleIdentifier?.lowercased() else { return true }
        return [
            "com.apple.loginwindow", "com.apple.securityagent", "com.apple.coreauthui",
            "com.apple.authorizationhost", "com.apple.usernotificationcenter",
            "com.apple.systempreferences", "com.apple.systemsettings", "com.apple.passwords",
            "com.apple.keychainaccess", "com.apple.screensaver.engine"
        ].contains(name)
    }

    static func bounds(_ id: CGDirectDisplayID) -> CGRect? {
        guard id != kCGNullDirectDisplay, CGDisplayIsActive(id) != 0,
              CGDisplayIsAsleep(id) == 0, CGDisplayIsInMirrorSet(id) == 0 else { return nil }
        let frame = CGDisplayBounds(id)
        guard frame.width >= 2, frame.height >= 2, !frame.isInfinite else { return nil }
        return frame
    }
}

final class RemoteMacSessionWatch {
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    @MainActor init(interrupt: @escaping @MainActor () -> Void,
                    activation: @escaping @MainActor () -> Void,
                    spaceChanged: (@MainActor () -> Void)? = nil) {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.willSleepNotification,
                     NSWorkspace.screensDidSleepNotification] {
            observe(workspace, name, interrupt)
        }
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification, spaceChanged ?? interrupt)
        observe(.default, NSApplication.didChangeScreenParametersNotification, interrupt)
        observe(.default, NSApplication.willTerminateNotification, interrupt)
        observe(DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked"), interrupt)
        observe(workspace, NSWorkspace.didActivateApplicationNotification, activation)
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ action: @escaping @MainActor () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        observers.append((center, token))
    }

    deinit {
        for (center, token) in observers { center.removeObserver(token) }
    }
}
