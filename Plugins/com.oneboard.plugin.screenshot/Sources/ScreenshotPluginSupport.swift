import AppKit
import Carbon
import Foundation
import OSLog
import SwiftUI

typealias FeaturePalette = PluginPalette
typealias SettingsPalette = PluginPalette
typealias SettingsActionStyle = PluginActionStyle
typealias SettingsPickerOption = PluginPickerOption
typealias SettingsSegmentedPicker = PluginSegmentedPicker
typealias SettingsBackdrop = PluginBackdrop
typealias SettingsForm = PluginSettingsForm
typealias InterfaceMetrics = PluginMetrics
typealias ProcessRunner = PluginProcessRunner

extension PluginMetrics {
    static let panelRadius: CGFloat = 14
}

extension OneBoardColors {
    static let accent = Color.accentColor
    static let textSecondary = Color.secondary
    static let nsAccent = NSColor.controlAccentColor
}

enum OneBoardFont {
    static let callout = Font.system(size: 13)
}

enum OneBoardShadow {
    static let sm = (color: Color.black.opacity(0.08), radius: CGFloat(4), y: CGFloat(1))
    static let md = (color: Color.black.opacity(0.12), radius: CGFloat(8), y: CGFloat(3))
    static let lg = (color: Color.black.opacity(0.18), radius: CGFloat(16), y: CGFloat(6))
}

enum FloatingWindowManager {
    @MainActor
    static func positionAtTopRight(_ window: NSWindow, offset: CGFloat = 28) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let x = visible.maxX - window.frame.width - offset
        let y = visible.maxY - window.frame.height - offset
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    @MainActor
    static func centerWindow(_ window: NSWindow) {
        window.center()
    }
}

enum SecureInputMonitor {
    static func inspectSystemState() -> (isLocked: Bool, ownerPID: pid_t?) {
        (IsSecureEventInputEnabled(), nil)
    }
}

extension Notification.Name {
    static let oneBoardWillActivateAuxiliaryWindow = Notification.Name("com.oneboard.willActivateAuxiliaryWindow")
}

extension NSImage {
    var pngData: Data? {
        tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }
}

extension Date {
    var shortDateString: String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f.string(from: self)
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
    static let shared = Logger(subsystem: "com.oneboard.plugin.screenshot", category: "shared")
    static let screenshot = Logger(subsystem: "com.oneboard.plugin.screenshot", category: "screenshot")
    static let screenRecording = Logger(subsystem: "com.oneboard.plugin.screenshot", category: "screenRecording")
    static let ocr = Logger(subsystem: "com.oneboard.plugin.screenshot", category: "ocr")
    static let translation = Logger(subsystem: "com.oneboard.plugin.screenshot", category: "translation")
}

enum Constants {
    static let defaultScreenshotHistoryRetentionDays = 30
    static let defaultScreenshotHistoryMaxCount = 100

    enum UserDefaultsKeys {
        static let screenshotHistoryRetentionDays = "screenshotHistoryRetentionDays"
        static let screenshotHistoryMaxCount = "screenshotHistoryMaxCount"
        static let translationSourceLanguage = "translationSourceLanguage"
        static let translationTargetLanguage = "translationTargetLanguage"
        static let ocrLanguage = "ocrLanguage"
        static let translationServiceType = "translationServiceType"
        static let ocrServiceType = "ocrServiceType"
        static let ocrAIProviderID = "ocrAIProviderID"
        static let screenshotSaveDirectory = "screenshotSaveDirectory"
        static let screenRecordingSaveDirectory = "screenRecordingSaveDirectory"
    }
}

enum AppStoragePaths {
    static var screenshotHistoryDir: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("OneBoard/screenshot-history", isDirectory: true)
    }
}

struct PermissionManager {
    static let shared = PermissionManager()

    var hasScreenRecordingPermission: Bool {
        PluginHostBridge.hasScreenRecordingPermission()
    }

    func checkScreenRecordingPermissionLive() async -> Bool {
        PluginHostBridge.hasScreenRecordingPermission()
    }

    @MainActor
    func promptScreenRecordingPermission() {
        PluginHostBridge.openScreenRecordingSettings()
    }

    var hasAccessibilityPermission: Bool {
        PluginHostBridge.hasAccessibilityPermission()
    }

    @MainActor
    func promptAccessibilityPermission() {
        PluginHostBridge.promptAccessibilityPermission()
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

struct PluginAIModelPicker: View {
    @Binding var selection: String

    private struct ModelEntry: Decodable {
        let id: String
        let title: String
    }

    private var options: [PluginPickerOption<String>] {
        var result: [PluginPickerOption<String>] = [PluginPickerOption("", L10n.tr("未选择模型"))]
        if let raw = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.ai-hub", action: "listModels"),
           let data = raw.data(using: .utf8),
           let items = try? JSONDecoder().decode([ModelEntry].self, from: data) {
            result.append(contentsOf: items.map { PluginPickerOption($0.id, $0.title) })
        }
        return result
    }

    var body: some View {
        PluginDropdownPicker(
            selection: $selection,
            options: options
        )
    }
}
