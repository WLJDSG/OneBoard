import AppKit
import Foundation
import OSLog
import SwiftUI

enum ProcessRunner {
    static func run(
        executablePath: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        currentDirectoryURL: URL? = nil,
        timeout: TimeInterval = 10
    ) -> PluginProcessResult {
        if environment == nil && currentDirectoryURL == nil {
            return PluginProcessRunner.run(executablePath: executablePath, arguments: arguments, timeout: timeout)
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        if let environment { proc.environment = environment }
        if let currentDirectoryURL { proc.currentDirectoryURL = currentDirectoryURL }
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        do { try proc.run() } catch {
            return PluginProcessResult(exitCode: -1, stdoutData: Data(), stderrData: Data(error.localizedDescription.utf8))
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            _ = sem.wait(timeout: .now() + 1)
            return PluginProcessResult(exitCode: -1, stdoutData: Data(), stderrData: Data("timeout".utf8))
        }
        let out = (try? outPipe.fileHandleForReading.readToEnd()) ?? Data()
        let err = (try? errPipe.fileHandleForReading.readToEnd()) ?? Data()
        return PluginProcessResult(exitCode: proc.terminationStatus, stdoutData: out, stderrData: err)
    }
}
typealias SettingsPalette = PluginPalette
typealias FeaturePalette = PluginPalette
typealias SettingsActionStyle = PluginActionStyle

enum AppStoragePaths {
    static var stagedOutputsDir: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("OneBoard/staged-outputs", isDirectory: true)
    }
}

extension PluginProcessResult {
    var timedOut: Bool { exitCode == -1 }
    var stdoutString: String { String(data: stdoutData, encoding: .utf8) ?? "" }
    var stderrString: String { String(data: stderrData, encoding: .utf8) ?? "" }
}

enum L10n {
    static func tr(_ key: String) -> String {
        PluginHostBridge.localize(key)
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        let template = PluginHostBridge.localize(key)
        return String(format: template, arguments: args)
    }
}

enum AppLogger {
    static let shared = Logger(subsystem: "com.oneboard.plugin.file-staging", category: "shared")
    static let fileStaging = Logger(subsystem: "com.oneboard.plugin.file-staging", category: "fileStaging")
}

enum Constants {
    enum NotificationNames {
        static let shakeGestureDetected = "com.oneboard.shakeGestureDetected"
    }

    enum UserDefaultsKeys {
        static let notchShelfEnabled = "notchShelfEnabled"
        static let dragToStageEnabled = "dragToStageEnabled"
        static let fileStagingAutoCleanup = "fileStagingAutoCleanup"
        static let lanDropDefaultPort = "lanDropDefaultPort"
    }
}

struct PermissionManager {
    static let shared = PermissionManager()

    func handleFileAccessError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && (nsError.code == NSFileReadNoPermissionError || nsError.code == 257) {
            AppLogger.fileStaging.warning("[FileStaging] 文件访问权限不足: \(error.localizedDescription)")
        }
    }
}

struct AcrylicVisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

enum HorizontalWheelScrollMath {
    static func nextTargetX(
        currentX: CGFloat,
        currentTargetX: CGFloat,
        hasActiveAnimation: Bool,
        deltaX: CGFloat,
        maxX: CGFloat
    ) -> CGFloat {
        let clampedMax = max(0, maxX)
        let base: CGFloat
        if hasActiveAnimation {
            let remaining = currentTargetX - currentX
            let sameDirection = (remaining > 0 && deltaX > 0) || (remaining < 0 && deltaX < 0)
            base = sameDirection ? currentTargetX : currentX
        } else {
            base = currentX
        }
        return min(clampedMax, max(0, base + deltaX))
    }

    static func step(
        currentX: CGFloat,
        targetX: CGFloat,
        dt: TimeInterval,
        tau: TimeInterval = 0.065
    ) -> (x: CGFloat, finished: Bool) {
        let clampedDt = max(0, min(dt, 0.05))
        let alpha = 1.0 - exp(-clampedDt / max(0.001, tau))
        let next = currentX + (targetX - currentX) * CGFloat(alpha)
        if abs(targetX - next) < 0.5 {
            return (targetX, true)
        }
        return (next, false)
    }
}

@MainActor
final class HorizontalWheelScrollMonitor {
    private var eventMonitor: Any?
    private let controller: HorizontalWheelScrollController

    fileprivate init(eventMonitor: Any?, controller: HorizontalWheelScrollController) {
        self.eventMonitor = eventMonitor
        self.controller = controller
    }

    func handleScrollEvent(_ event: NSEvent) -> NSEvent? {
        controller.handleScrollEvent(event)
    }

    func handleScroll(
        deltaX: CGFloat,
        deltaY: CGFloat,
        hasPreciseDeltas: Bool,
        locationInWindow: CGPoint,
        phase: NSEvent.Phase = [],
        momentumPhase: NSEvent.Phase = []
    ) -> Bool {
        controller.handleScroll(
            deltaX: deltaX,
            deltaY: deltaY,
            hasPreciseDeltas: hasPreciseDeltas,
            locationInWindow: locationInWindow,
            phase: phase,
            momentumPhase: momentumPhase
        )
    }

    func cancelAnimation() { controller.cancelAnimation() }

    func invalidate() {
        controller.cancelAnimation()
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}

@MainActor
private final class HorizontalWheelScrollController {
    private weak var panel: NSPanel?
    private weak var cachedScrollView: NSScrollView?
    private var targetX: CGFloat = 0
    private var lastTickTime: CFTimeInterval = 0
    private var timer: Timer?
    private var isAnimating = false
    private var isPreciseScrolling = false
    private var preciseScrollIdleWorkItem: DispatchWorkItem?
    private let onDiscreteScrollActivityChanged: ((Bool) -> Void)?

    init(panel: NSPanel, onDiscreteScrollActivityChanged: ((Bool) -> Void)?) {
        self.panel = panel
        self.onDiscreteScrollActivityChanged = onDiscreteScrollActivityChanged
    }

    func handleScrollEvent(_ event: NSEvent) -> NSEvent? {
        guard let panel, panel.isVisible, event.window === panel else { return event }
        let consumed = handleScroll(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            locationInWindow: event.locationInWindow,
            phase: event.phase,
            momentumPhase: event.momentumPhase
        )
        return consumed ? nil : event
    }

    func handleScroll(
        deltaX: CGFloat,
        deltaY: CGFloat,
        hasPreciseDeltas: Bool,
        locationInWindow: CGPoint,
        phase: NSEvent.Phase = [],
        momentumPhase: NSEvent.Phase = []
    ) -> Bool {
        guard let panel, panel.isVisible else { return false }
        if abs(deltaX) >= abs(deltaY) {
            cancelAnimation()
            if deltaX != 0 {
                updatePreciseScrollActivity(phase: phase, momentumPhase: momentumPhase)
            }
            return false
        }
        guard let scrollView = resolveScrollView() else { return false }
        let localPoint = scrollView.convert(locationInWindow, from: nil)
        guard scrollView.bounds.insetBy(dx: -6, dy: -4).contains(localPoint) else {
            return false
        }
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        let clip = scrollView.contentView
        let docWidth = scrollView.documentView?.bounds.width ?? 0
        let maxX = max(0, docWidth - clip.bounds.width)
        guard maxX > 0 else {
            cancelAnimation()
            return false
        }
        if hasPreciseDeltas {
            cancelAnimation()
            updatePreciseScrollActivity(phase: phase, momentumPhase: momentumPhase)
            var origin = clip.bounds.origin
            origin.x = min(maxX, max(0, origin.x - deltaY))
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
            return true
        }
        let delta = -deltaY * 28
        let currentX = clip.bounds.origin.x
        targetX = HorizontalWheelScrollMath.nextTargetX(
            currentX: currentX,
            currentTargetX: targetX,
            hasActiveAnimation: isAnimating,
            deltaX: delta,
            maxX: maxX
        )
        if !isAnimating {
            isAnimating = true
            lastTickTime = CACurrentMediaTime()
            onDiscreteScrollActivityChanged?(true)
            advanceFrame(dt: 1.0 / 120.0)
            if isAnimating { startTimerIfNeeded() }
        }
        return true
    }

    func cancelAnimation() {
        timer?.invalidate(); timer = nil
        preciseScrollIdleWorkItem?.cancel(); preciseScrollIdleWorkItem = nil
        if isAnimating || isPreciseScrolling {
            isAnimating = false; isPreciseScrolling = false
            onDiscreteScrollActivityChanged?(false)
        }
    }

    private func updatePreciseScrollActivity(phase: NSEvent.Phase, momentumPhase: NSEvent.Phase) {
        let ended = phase == .ended || phase == .cancelled || momentumPhase == .ended
        if ended {
            preciseScrollIdleWorkItem?.cancel(); preciseScrollIdleWorkItem = nil
            if isPreciseScrolling {
                isPreciseScrolling = false
                if !isAnimating { onDiscreteScrollActivityChanged?(false) }
            }
            return
        }
        if !isPreciseScrolling {
            isPreciseScrolling = true
            onDiscreteScrollActivityChanged?(true)
        }
        preciseScrollIdleWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isPreciseScrolling else { return }
            self.isPreciseScrolling = false
            if !self.isAnimating { self.onDiscreteScrollActivityChanged?(false) }
        }
        preciseScrollIdleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let newTimer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        newTimer.tolerance = 0.002
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = now - lastTickTime
        lastTickTime = now
        advanceFrame(dt: dt)
    }

    private func advanceFrame(dt: TimeInterval) {
        guard let panel, panel.isVisible, let scrollView = resolveScrollView() else { cancelAnimation(); return }
        let clip = scrollView.contentView
        let docWidth = scrollView.documentView?.bounds.width ?? 0
        let maxX = max(0, docWidth - clip.bounds.width)
        guard maxX > 0 else { cancelAnimation(); return }
        let clampedTarget = min(maxX, max(0, targetX))
        targetX = clampedTarget
        let result = HorizontalWheelScrollMath.step(currentX: clip.bounds.origin.x, targetX: clampedTarget, dt: dt)
        var origin = clip.bounds.origin
        origin.x = result.x
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        if result.finished { cancelAnimation() }
    }

    private func resolveScrollView() -> NSScrollView? {
        guard let contentView = panel?.contentView else { return nil }
        if let cached = cachedScrollView, cached.isDescendant(of: contentView),
           let doc = cached.documentView, doc.bounds.width > cached.contentView.bounds.width + 1 {
            return cached
        }
        let found = Self.findHorizontalScrollView(in: contentView)
        cachedScrollView = found
        return found
    }

    private static func findHorizontalScrollView(in view: NSView) -> NSScrollView? {
        if let sv = view as? NSScrollView, let doc = sv.documentView,
           doc.bounds.width > sv.contentView.bounds.width + 1 {
            sv.hasHorizontalScroller = false; sv.hasVerticalScroller = false
            return sv
        }
        for sub in view.subviews {
            if let found = findHorizontalScrollView(in: sub) { return found }
        }
        return nil
    }
}

@MainActor
enum HorizontalWheelScrollSupport {
    static func installMonitor(
        for panel: NSPanel,
        onDiscreteScrollActivityChanged: ((Bool) -> Void)? = nil
    ) -> HorizontalWheelScrollMonitor {
        let controller = HorizontalWheelScrollController(panel: panel, onDiscreteScrollActivityChanged: onDiscreteScrollActivityChanged)
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            controller.handleScrollEvent(event)
        }
        return HorizontalWheelScrollMonitor(eventMonitor: monitor, controller: controller)
    }
}
