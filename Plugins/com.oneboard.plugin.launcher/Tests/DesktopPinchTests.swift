import AppKit

@main
struct DesktopPinchTests {
    @MainActor static func main() {
        typealias Scene = DesktopPinch.Scene
        typealias Route = DesktopPinch.Route
        let cases: [(Int, Scene, Bool, CGFloat, CGFloat, Route)] = [
            (4, .windows, false, 1.10, 1.24, .reveal),
            (4, .desktop, false, 0.90, 0.74, .restore),
            (4, .windows, false, 0.90, 0.74, .launchpad),
            (4, .windows, true, 1.10, 1.24, .launchpad),
            (4, .desktop, true, 1.10, 1.24, .launchpad),
            (4, .desktop, false, 1.10, 1.24, .ignore),
            (4, .empty, false, 1.10, 1.24, .ignore),
            (4, .empty, false, 0.90, 0.72, .launchpad),
            (4, .windows, false, 1.10, 1.06, .ignore),
            (4, .desktop, false, 0.90, 0.96, .ignore),
            (4, .windows, false, 1.10, 0.70, .ignore),
            (5, .windows, false, 1.10, 1.25, .launchpad),
            (5, .windows, false, 0.90, 0.75, .launchpad),
            (3, .windows, false, 1.10, 1.25, .ignore)
        ]
        var pinch = DesktopPinch()
        for (fingers, scene, open, initial, final, expected) in cases {
            let first = pinch.update(fingers: fingers, ratio: initial, launchpad: open, scene: scene)
            precondition(pinch.update(fingers: fingers, ratio: final, launchpad: !open,
                                      scene: .empty) == first)
            precondition(pinch.finish(ratio: final) == expected)
            precondition(pinch.finish(ratio: final) == .ignore)
        }
        let window: [String: Any] = ["kCGWindowLayer": 0, "kCGWindowBounds": ["Width": 640.0, "Height": 480.0]]
        let overlay = ["kCGWindowOwnerName": "WindowManager", "kCGWindowName": "ShowDesktopOverlay-1"]
        precondition(DesktopReveal.classify([window], awaitingRestore: false).scene == .windows)
        precondition(DesktopReveal.classify([window, overlay], awaitingRestore: false).scene == .desktop)
        precondition(DesktopReveal.classify(nil, awaitingRestore: true).scene == .desktop)
        precondition(DesktopReveal.classify([], awaitingRestore: false).scene == .empty)
        print("Passed 14 gesture sequences and 4 desktop snapshots")
    }
}
