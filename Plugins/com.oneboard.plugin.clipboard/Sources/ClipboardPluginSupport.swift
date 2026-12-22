import AppKit
import Foundation
import OSLog
import SwiftUI

typealias FeaturePalette = PluginPalette
typealias SettingsActionStyle = PluginActionStyle
typealias SettingsPickerOption = PluginPickerOption
typealias InterfaceMetrics = PluginMetrics

extension Date {
    var timeAgoDescription: String {
        let interval = max(0, Int(Date().timeIntervalSince(self)))
        if interval < 60 { return L10n.tr("刚刚") }
        let minutes = interval / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        return "\(days)d"
    }
}

extension OneBoardColors {
    static let destructive = Color.red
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

extension Notification.Name {
    static let oneBoardWillActivateAuxiliaryWindow = Notification.Name(Constants.NotificationNames.willActivateAuxiliaryWindow)
}

enum AppStoragePaths {
    static var stagedOutputsDir: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("OneBoard/staged-outputs", isDirectory: true)
    }
}

struct LanDropWindowManager {
    static let shared = LanDropWindowManager()

    @MainActor
    func show(files: [URL]) {
        let paths = files.map(\.path)
        if let data = try? JSONSerialization.data(withJSONObject: ["files": paths]),
           let json = String(data: data, encoding: .utf8) {
            _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.file-staging", action: "openLanDrop", payloadJSON: json)
        }
    }

    @MainActor
    func show(text: String) {
        if let data = try? JSONSerialization.data(withJSONObject: ["text": text]),
           let json = String(data: data, encoding: .utf8) {
            _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.file-staging", action: "openLanDrop", payloadJSON: json)
        }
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
        if abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) {
            cancelAnimation()
            updatePreciseScrollActivity(for: event)
            return event
        }
        guard let scrollView = resolveScrollView() else { return event }
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        let clip = scrollView.contentView
        let docWidth = scrollView.documentView?.bounds.width ?? 0
        let maxX = max(0, docWidth - clip.bounds.width)
        guard maxX > 0 else { cancelAnimation(); return event }
        if event.hasPreciseScrollingDeltas {
            cancelAnimation()
            updatePreciseScrollActivity(for: event)
            var origin = clip.bounds.origin
            origin.x = min(maxX, max(0, origin.x - event.scrollingDeltaY))
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
            return nil
        }
        let delta = -event.scrollingDeltaY * 28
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
        return nil
    }

    func cancelAnimation() {
        timer?.invalidate(); timer = nil
        preciseScrollIdleWorkItem?.cancel(); preciseScrollIdleWorkItem = nil
        if isAnimating || isPreciseScrolling {
            isAnimating = false; isPreciseScrolling = false
            onDiscreteScrollActivityChanged?(false)
        }
    }

    private func updatePreciseScrollActivity(for event: NSEvent) {
        let ended = event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended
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
           let doc = cached.documentView, doc.bounds.width > cached.bounds.width + 1 {
            return cached
        }
        let found = Self.findHorizontalScrollView(in: contentView)
        cachedScrollView = found
        return found
    }

    private static func findHorizontalScrollView(in view: NSView) -> NSScrollView? {
        if let sv = view as? NSScrollView, let doc = sv.documentView, doc.bounds.width > sv.bounds.width + 1 {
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
    static let clipboard = Logger(subsystem: "com.oneboard.plugin.clipboard", category: "clipboard")
}

enum Constants {
    static let defaultMaxClipboardItems = 200
    static let defaultRetentionDays = 30
    static let pasteboardPollInterval: TimeInterval = 0.5

    enum NotificationNames {
        static let pasteboardDidChange = "com.oneboard.pasteboardDidChange"
        static let willActivateAuxiliaryWindow = "com.oneboard.willActivateAuxiliaryWindow"
    }

    enum UserDefaultsKeys {
        static let maxClipboardItems = "maxClipboardItems"
        static let retentionDays = "retentionDays"
        static let images = "clipboard.recordImages"
        static let files = "clipboard.recordFiles"
        static let formatted = "clipboard.keepFormatting"
        static let protectFavorites = "clipboard.protectFavorites"
        static let ignorePasswords = "clipboard.ignorePasswordManagers"
        static let directPaste = "clipboard.directPaste"
    }
}

struct PermissionManager {
    static let shared = PermissionManager()

    var hasAccessibilityPermission: Bool {
        PluginHostBridge.hasAccessibilityPermission()
    }

    @MainActor
    func promptAccessibilityPermission() {
        PluginHostBridge.promptAccessibilityPermission()
    }

    @MainActor
    func openFullDiskAccessSettings() {
        PluginHostBridge.openFullDiskAccessSettings()
    }

    func handleFileAccessError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && (nsError.code == NSFileReadNoPermissionError || nsError.code == 257) {
            AppLogger.clipboard.warning("[Clipboard] 文件访问权限不足: \(error.localizedDescription)")
        }
    }

    static func isOtherAppDataURL(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let home = NSHomeDirectory()
        let protectedPrefixes = [
            home + "/Library/Containers/",
            home + "/Library/Group Containers/",
            home + "/Library/Application Support/MobileSync/"
        ]
        if path.contains("/OneBoard") || path.contains("/com.oneboard.") {
            return false
        }
        return protectedPrefixes.contains { path.hasPrefix($0) }
    }
}
