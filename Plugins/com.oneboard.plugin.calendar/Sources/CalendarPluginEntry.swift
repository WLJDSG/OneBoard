import AppKit
import Foundation
import SwiftUI

@MainActor
final class CalendarMenuBarController {
    static let shared = CalendarMenuBarController()

    private var statusItem: NSStatusItem?
    private var lastCalendarDay: Int?
    private var dayObserver: NSObjectProtocol?
    private var themeObserver: NSObjectProtocol?
    private var timer: Timer?

    func start() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.target = self
            item.button?.action = #selector(handleClick)
            item.button?.toolTip = L10n.tr("OneBoard 日程")
            item.button?.setAccessibilityLabel(L10n.tr("OneBoard 日程"))
            item.button?.setAccessibilityIdentifier("OneBoard.Calendar")
            statusItem = item
        }
        if dayObserver == nil {
            dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.updateIconIfNeeded(force: true) }
            }
        }
        if themeObserver == nil {
            themeObserver = NotificationCenter.default.addObserver(forName: Notification.Name("OneBoardThemeDidChange"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.updateIconIfNeeded(force: true) }
            }
        }
        updateVisibility()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let dayObserver {
            NotificationCenter.default.removeObserver(dayObserver)
            self.dayObserver = nil
        }
        if let themeObserver {
            NotificationCenter.default.removeObserver(themeObserver)
            self.themeObserver = nil
        }
        CalendarPanelWindowManager.shared.card.detach()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    func updateVisibility() {
        guard let item = statusItem else { return }
        let defaults = UserDefaults.standard
        let visible = defaults.object(forKey: Constants.UserDefaultsKeys.calendarShowInMenuBar) == nil
            || defaults.bool(forKey: Constants.UserDefaultsKeys.calendarShowInMenuBar)
        item.isVisible = visible
        if visible {
            if let button = item.button { CalendarPanelWindowManager.shared.attach(to: button) }
            updateIconIfNeeded(force: true)
            startTimerIfNeeded()
        } else {
            timer?.invalidate()
            timer = nil
            CalendarPanelWindowManager.shared.card.detach()
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let newTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateIconIfNeeded() }
        }
        newTimer.tolerance = 10
        timer = newTimer
    }

    @objc private func handleClick() {
        CalendarPanelWindowManager.shared.toggle()
    }

    private func updateIconIfNeeded(force: Bool = false) {
        let now = Date()
        let day = Calendar.current.component(.day, from: now)
        guard force || lastCalendarDay != day else { return }
        lastCalendarDay = day
        if let custom = PluginHostBridge.resolveThemeIconImage(targetID: "app.menubar.calendar", size: 18) {
            statusItem?.button?.image = custom
        } else {
            statusItem?.button?.image = Self.calendarIcon(for: now)
        }
    }

    private static func calendarIcon(for date: Date = Date()) -> NSImage {
        let dayText = "\(Calendar.current.component(.day, from: date))"
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.black.setStroke()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let bodyRect = NSRect(x: 2.2, y: 1.8, width: 13.6, height: 12.6)
            let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 2.8, yRadius: 2.8)
            bodyPath.lineWidth = 1.35
            bodyPath.stroke()

            ctx.setLineWidth(1.25)
            ctx.move(to: CGPoint(x: bodyRect.minX + 0.5, y: 11.1))
            ctx.addLine(to: CGPoint(x: bodyRect.maxX - 0.5, y: 11.1))
            ctx.move(to: CGPoint(x: 6.0, y: 13.5))
            ctx.addLine(to: CGPoint(x: 6.0, y: 16.0))
            ctx.move(to: CGPoint(x: 12.0, y: 13.5))
            ctx.addLine(to: CGPoint(x: 12.0, y: 16.0))
            ctx.strokePath()

            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 8.4, weight: .semibold),
                .foregroundColor: NSColor.black,
            ]
            let attr = NSAttributedString(string: dayText, attributes: attributes)
            let size = attr.size()
            let lowerHeight: CGFloat = 9.3
            attr.draw(at: NSPoint(x: (18.0 - size.width) / 2.0, y: bodyRect.minY + (lowerHeight - size.height) / 2.0))
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// 日历原生 `.bundle` 插件入口。
@MainActor
@objc(OneBoardCalendarPluginEntry)
public final class OneBoardCalendarPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    private var todoObserver: NSObjectProtocol?
    private let automation = PluginAutomationTasks()

    public override init() {
        super.init()
    }

    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    public func activate() {
        guard todoObserver == nil else { return }
        todoObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("OneBoardPluginsDidChange"), object: nil, queue: .main
        ) { note in
            guard note.object as? String == "com.oneboard.plugin.todo" else { return }
            MainActor.assumeIsolated {
                guard CalendarPanelWindowManager.shared.card.isVisible else { return }
                TodoListViewModel.shared.refreshFromTodoPlugin()
                FeaturePluginRegistry.shared.objectWillChange.send()
            }
        }
        AppleCalendarSyncService.shared.startObserving()
        CalendarMenuBarController.shared.start()
        PluginHostBridge.log(level: "info", "Calendar native plugin activated")
    }

    public func deactivate() {
        automation.cancelAll()
        if let todoObserver { NotificationCenter.default.removeObserver(todoObserver) }
        todoObserver = nil
        AppleCalendarSyncService.shared.stopObserving()
        CalendarMenuBarController.shared.stop()
        HolidayStore.shared.stop()
        PluginHostBridge.log(level: "info", "Calendar native plugin deactivated")
    }

    public func performAutomation(_ id: String, requestJSON: String, beginCommit: @escaping @Sendable () -> Bool,
                                  completion: @escaping @Sendable (String) -> Void) {
        automation.start(id, completion: completion) {
            if requestJSON.contains("\"calendar.") {
                return try await CalendarAutomationService.shared.perform(requestJSON, beginCommit: beginCommit)
            }
            return try await WeatherAutomationService.shared.perform(requestJSON)
        }
    }

    public func cancelAutomation(_ id: String) {
        automation.cancel(id)
    }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "settings.schedule.calendar" else { return nil }
        return NSHostingController(rootView: CalendarSettingsView())
    }

    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "toggle":
            CalendarPanelWindowManager.shared.toggle()
            return "{\"ok\":true}"
        case "show":
            CalendarPanelWindowManager.shared.show()
            return "{\"ok\":true}"
        case "close":
            CalendarPanelWindowManager.shared.card.close()
            return "{\"ok\":true}"
        case "updateVisibility":
            CalendarMenuBarController.shared.updateVisibility()
            return "{\"ok\":true}"
        default:
            return nil
        }
    }

    public func receiveEvent(topic: String, payloadJSON: String?) {
        switch topic {
        case "config.synced":
            CalendarMenuBarController.shared.updateVisibility()
            AppleCalendarSyncService.shared.reloadCurrentMonth()
        case "capability.changed":
            AppleCalendarSyncService.shared.reloadCurrentMonth()
        default:
            break
        }
    }
}
