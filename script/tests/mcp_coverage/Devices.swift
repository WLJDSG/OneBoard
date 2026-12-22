import AppKit
import Foundation

// The real wheel algorithm runs on constructed events, with no event tap or posted input.
func AXIsProcessTrusted() -> Bool { false }

@MainActor
final class FixtureStatusItem {
    static weak var current: FixtureStatusItem?
    static var removed = 0
    let button: NSButton? = NSButton()
    var length: CGFloat = 0
    var isVisible = false
    init() { Self.current = self }
    func remove() { Self.removed += 1 }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["mouse": mouse, "status": status]

    private static func mouse(_ c: Checks) async throws {
        typealias Scroll = MouseScrollService
        let value = MouseScrollConfiguration(enabled: true, reverse: true, minimumStep: 25, speed: 2, duration: 0.35)
        let fallback = MouseScrollConfiguration(minimumStep: .infinity, speed: .nan, duration: -1).validated
        try c.require(fallback.minimumStep == 25 && fallback.speed == 1 && fallback.duration == 0.1, "scroll_limit")
        try c.require(value.distance(1) == -50 && value.distance(-30) == 60 && value.distance(.nan) == 0, "wheel_speed")
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(Data("broken".utf8), forKey: MouseScrollConfiguration.storageKey)
        try c.require(!MouseScrollConfiguration.load(from: defaults).enabled, "scroll_invalid")
        value.save(to: defaults)
        try c.require(MouseScrollConfiguration.load(from: defaults) == value, "scroll_reload")
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                                  wheel1: 7, wheel2: -4, wheel3: 0) else { throw Failure("WHEEL") }
        try c.require(Scroll.isDiscreteWheel(event), "wheel")
        Scroll.reverse(event)
        try c.require(event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -7 &&
                      event.getIntegerValueField(.scrollWheelEventDeltaAxis2) == 4, "wheel_reverse")
        for field: CGEventField in [.scrollWheelEventIsContinuous, .scrollWheelEventScrollPhase,
                                    .scrollWheelEventMomentumPhase, .eventSourceUserData] {
            event.setIntegerValueField(field, value: field == .eventSourceUserData ? Scroll.eventMarker : 1)
            try c.require(!Scroll.isDiscreteWheel(event), "device_filter")
            event.setIntegerValueField(field, value: 0)
        }
        guard let pixel = Scroll.smoothEvent(from: event, x: 8, y: -5) else { throw Failure("NO_PIXEL") }
        try c.require(!Scroll.isDiscreteWheel(pixel) && pixel.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == 8 &&
                      pixel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -5, "pixels")
        let moved = CGPoint(x: 100, y: 200)
        try c.require(Scroll.continuesInTarget(origin: .zero, cursor: moved, previousWindow: 2, currentWindow: 2) &&
                      !Scroll.continuesInTarget(origin: .zero, cursor: moved, previousWindow: 2, currentWindow: 1), "window_changed")
        try c.require(Scroll.needsRegionValidation(origin: .zero, cursor: moved, checked: .zero) &&
                      !Scroll.needsRegionValidation(origin: .zero, cursor: moved, checked: moved) &&
                      Scroll.isScrollRegion(role: nil, subrole: "AXLandmarkMain") &&
                      !Scroll.isScrollRegion(role: "AXButton", subrole: nil), "moved_target")
        for fps in [30, 60, 120] {
            var curve = MouseScrollAnimation()
            curve.add(800, at: 0, duration: value.duration)
            var deltas = [Int32]()
            for frame in 1...fps { deltas.append(curve.advance(to: Double(frame) / Double(fps))) }
            try c.require(deltas[0] > deltas[4] && deltas.reduce(0, +) == 800 && curve.remaining == 0, "cadence")
            curve.add(100_000, at: 1, duration: 1)
            try c.require(curve.remaining == 20_000, "max_impulse")
            curve.add(-10, at: 1.1, duration: 0.2)
            try c.require(curve.advance(to: 1.5) == -10, "cancel_momentum")
        }
        let service = Scroll.shared
        service.start()
        service.start()
        service.applyRuntimeConfiguration(value)
        try c.require(service.status == "需要辅助功能权限", "denied_tap")
        service.addImpulse(x: 8, y: -12, at: 10)
        var calls = 0
        service.advanceFrame(at: 10.1) { _, _ in calls += 1; return .retry }
        var distance = (Int32(0), Int32(0))
        service.advanceFrame(at: 11) { x, y in calls += 1; distance = (x, y); return .sent }
        try c.require(calls == 2 && distance == (8, -12), "retry")
        service.addImpulse(x: 1, y: 50, at: 12)
        service.advanceFrame(at: 12.1) { _, _ in calls += 1; return .cancelled }
        service.advanceFrame(at: 13) { _, _ in calls += 1; return .sent }
        try c.require(calls == 3, "cancel_frame")
        service.addImpulse(x: 100, y: 100, at: 14)
        service.stop()
        service.advanceFrame(at: 15) { _, _ in calls += 1; return .sent }
        let observers = Mirror(reflecting: service).descendant("observers") as? [NSObjectProtocol]
        try c.require(calls == 3 && service.status == "已关闭" && observers?.isEmpty == true, "stopped_tap")
    }

    private static func status(_ c: Checks) async throws {
        let zero = Date(timeIntervalSince1970: 1_735_689_600)
        let pods = AirPodsBatteryBreakdown(left: 75, right: nil, caseLevel: 20)
        try c.require(pods.hasAnyValue && pods.summaryText == "L 75% · 盒 20%" &&
                      DeviceBatteryKind.infer(fromRawType: nil, name: "Test AirPods") == .airpods, "device_type")
        for (source, age) in [(DeviceBatterySource.bluetooth, 300.0), (.usb, 300), (.wifi, 300), (.iCloud, 86400)] {
            let item = DeviceBatterySnapshot(id: "1", name: "Test", kind: .iphone, level: 250, source: source, updatedAt: zero)
            try c.require(item.level == 100 && !item.isStale(relativeTo: zero.addingTimeInterval(-1)), "battery_clamped")
            try c.require(!item.isStale(relativeTo: zero.addingTimeInterval(age)) &&
                          item.isStale(relativeTo: zero.addingTimeInterval(age + 1)), "battery_stale")
        }
        let item = DeviceBatterySnapshot(id: "0", name: "Mac", kind: .mac, level: -1, source: .localMac, updatedAt: zero)
        try c.require(!item.isStale(relativeTo: .distantFuture) && item.level == 0, "battery_local")
        let disk = DiskCapacity(total: 1024, free: 128, important: 256)
        let invalid = DiskCapacity(total: 1024, free: -1, important: 4096)
        try c.require(disk.bytes == 256 && disk.includesReclaimable && invalid.bytes == 0 &&
                      !invalid.includesReclaimable, "disk_clamped")
        try c.require(MacStatusModel.uptimeText(90000) == "1 天 1 小时", "uptime")
        var tracker = Rolling24HourTrafficTracker()
        let app = ResolvedNetworkApp(id: "a", name: "App", appURL: nil, isSystemService: false)
        let base = tracker.recordSample(rawRows: [("a.1", 20, 80, app), ("a.2", 30, 10, app)], at: zero)
        try c.require(base["a"]?.received == 0 && base["a"]?.sent == 0, "traffic_baseline")
        let delta = tracker.recordSample(rawRows: [("a.1", 60, 100, app), ("a.2", 45, 5, app)], at: zero.addingTimeInterval(10))
        try c.require(delta["a"]?.received == 55 && delta["a"]?.deltaSent == 25, "counter_reset")
        let retained = tracker.recordSample(rawRows: [], at: zero.addingTimeInterval(300))
        try c.require(retained["a"]?.received == 55 && retained["a"]?.deltaSent == 0, "process_exit")
        let expired = tracker.recordSample(rawRows: [], at: zero.addingTimeInterval(86400 + 300))
        try c.require(expired.isEmpty, "traffic_window")
        typealias Ports = PortInspectorService
        let ports = Ports.parseLsofListeningOutput("p102\ncAlpha\nn*:9001\nn[::1]:9001\np103\ncBeta\nn127.0.0.1:9000 (LISTEN)\nn*:0\nnx")
        try c.require(ports.map(\.port) == [9000, 9001] && ports.first?.processName == "Beta", "port_sort")
        let commands = Ports.parsePsOutput("  102 demo /bin/sample foo\ninvalid\n")
        let directories = Ports.parseCwdOutput("p102\nfcwd\nn/tmp/fixture\n")
        try c.require(commands[102]?.user == "demo" && commands[102]?.command == "/bin/sample foo" &&
                      directories[102] == "/tmp/fixture", "port_command")
        try c.require(Ports.isProtectedProcess(pid: 200, user: "root", processName: "sample") &&
                      Ports.isProtectedProcess(pid: 201, user: "demo", processName: "OneBoard") &&
                      !Ports.isProtectedProcess(pid: Int32.max, user: "demo", processName: "Sample"), "port_protected")
        let protected = ListeningPortProcess(port: 80, pid: Int32.max, processName: "OneBoard", listenAddress: "*",
                                              user: "demo", command: "", cwd: "", isProtected: true)
        do {
            try Ports.terminateProcess(protected)
            throw Failure("PROTECTED")
        } catch PortInspectorError.protectedProcess { try c.require(true, "signal_denied") }
        let defaults = UserDefaults.standard
        defaults.set("icon", forKey: "macStatus.menuMode")
        let key = Constants.UserDefaultsKeys.macStatusShowInMenuBar
        defaults.set(false, forKey: key)
        let menu = MacStatusMenuBarController.shared
        menu.start()
        try c.require(FixtureStatusItem.current?.isVisible == false, "menu_hidden")
        let card = MacStatusWindowManager.shared.card
        func hoverAreas() -> Int {
            FixtureStatusItem.current?.button?.trackingAreas.filter { $0.owner === card }.count ?? 0
        }
        try c.require(hoverAreas() == 0, "hidden_detached")
        defaults.set(true, forKey: key)
        menu.updateVisibility()
        menu.updateVisibility()
        try c.require(hoverAreas() == 1, "hover_once")
        let timer = Mirror(reflecting: menu).descendant("timer") as? Timer
        try c.require(timer?.isValid == true && FixtureStatusItem.current?.isVisible == true &&
                      FixtureStatusItem.current?.button?.image != nil, "menu_visible")
        defaults.set(false, forKey: key)
        menu.updateVisibility()
        try c.require(timer?.isValid == false && !card.isPresented && hoverAreas() == 0, "timer_release")
        defaults.set(true, forKey: key)
        menu.updateVisibility()
        try c.require(hoverAreas() == 1, "hover_reopened")
        menu.stop()
        try c.require(FixtureStatusItem.current == nil && FixtureStatusItem.removed == 1 &&
                      !card.isPresented, "menu_release")
    }
}

