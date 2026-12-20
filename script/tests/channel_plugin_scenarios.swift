import AppKit

@main
struct PluginScenarios {
    @MainActor static func main() async {
        // Only compare names. Never query or create real Keychain items.
        #if ONEBOARD_MAC_APP_STORE
        precondition(ScreenMemoryFileVault.keychainService != "com.oneboard.mac.screen-memory-vault")
        #else
        precondition(ScreenMemoryFileVault.keychainService == "com.oneboard.mac.screen-memory-vault")
        #endif
        // Construct events in memory only. No tap installation, no posting, no preferences.
        let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                            wheel1: 3, wheel2: -2, wheel3: 0)!
        wheel.flags = []
        precondition(MouseScrollService.canReverseInPlace(wheel))
        MouseScrollService.reverse(wheel)
        precondition(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -3)
        precondition(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis2) == 2)
        for flag: CGEventFlags in [.maskCommand, .maskControl, .maskShift, .maskAlternate] {
            wheel.flags = flag
            precondition(!MouseScrollService.canReverseInPlace(wheel))
        }
        wheel.flags = []
        for field: CGEventField in [.scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase,
                                     .scrollWheelEventIsContinuous, .scrollWheelEventDeltaAxis3] {
            wheel.setIntegerValueField(field, value: 1)
            precondition(!MouseScrollService.canReverseInPlace(wheel))
            wheel.setIntegerValueField(field, value: 0)
        }
        wheel.setIntegerValueField(.eventSourceUserData, value: MouseScrollService.eventMarker)
        precondition(!MouseScrollService.canReverseInPlace(wheel))
        func window(_ title: String, _ id: UInt32 = 1, app: String = "test.editor", secure: Bool = false) -> ScreenMemoryWindowPolicy? {
            ScreenMemoryWindowPolicy(pid: 12, windowID: id, bundleID: app, title: title, secure: secure,
                                     blocked: ["test.secret"])
        }
        precondition(window("Document") != nil && window("Document") != window("Document", 2))
        precondition(window("Document", 0) == nil && window("Document", secure: true) == nil)
        for app in ["", "com.oneboard.mac", "com.apple.KeychainAccess", "Test.Secret"] {
            precondition(window("Document", app: app) == nil)
        }
        for title in ["   ", "无痕浏览", "私人浏览", "Incognito", "InPrivate", "Private Browsing"] {
            precondition(window(title) == nil)
        }
        let frames = [CGRect(x: -1440, y: 0, width: 1440, height: 900),
                      CGRect(x: 0, y: 0, width: 1920, height: 1080),
                      CGRect(x: 0, y: 1080, width: 1280, height: 720)]
        let plans = ScreenshotDisplayCapturePlan.make(screenFrames: frames)
        precondition(plans.map(\.displayNumber) == [1, 2, 3])
        let images = await ScreenshotCaptureService.captureDisplays(plans: plans) { plan in
            if plan.displayNumber == 1 { try? await Task.sleep(for: .milliseconds(20)) }
            return plan.displayNumber == 2 ? nil : NSImage(size: plan.screenFrame.size)
        }
        precondition(images.map { $0?.size } == [frames[0].size, nil, frames[2].size])
        let empty = await ScreenshotCaptureService.captureDisplays(plans: []) { _ in fatalError() }
        precondition(empty.isEmpty)
        let settings = MouseScrollConfiguration(reverse: true, minimumStep: 25, speed: 2)
        precondition(settings.distance(1) == -50 && settings.distance(-32) == 64)
        precondition(settings.distance(.infinity) == 0 && settings.distance(.nan) == 0)
        for rate in [30,60,120] {
            var motion = MouseScrollAnimation()
            motion.add(150, at: 0, duration: 0.35)
            let total = (1...rate).map { motion.advance(to: Double($0) / Double(rate)) }.reduce(0,+)
            precondition(total == 150 && motion.remaining == 0)
            motion.add(100, at: 1, duration: 0.35)
            motion.add(-20, at: 1.01, duration: 0.35)
            precondition(motion.advance(to: 2) == -20 && motion.remaining == 0)
        }
    }
}
