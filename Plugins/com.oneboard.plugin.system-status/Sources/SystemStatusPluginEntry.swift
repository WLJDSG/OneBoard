import AppKit
import Foundation
import SwiftUI

@MainActor
final class MacStatusMenuBarController {
    static let shared = MacStatusMenuBarController()

    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var themeObserver: NSObjectProtocol?
    private var lastRenderedMode: String?

    func start() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.target = self
            item.button?.action = #selector(handleStatusClick)
            item.button?.toolTip = L10n.tr("Mac 状态")
            item.button?.setAccessibilityLabel(L10n.tr("Mac 状态"))
            item.button?.setAccessibilityIdentifier("OneBoard.MacStatus")
            statusItem = item
        }
        if themeObserver == nil {
            themeObserver = NotificationCenter.default.addObserver(forName: Notification.Name("OneBoardThemeDidChange"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.lastRenderedMode = nil
                    self?.updateLabel()
                }
            }
        }
        updateVisibility()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let themeObserver {
            NotificationCenter.default.removeObserver(themeObserver)
            self.themeObserver = nil
        }
        MacStatusWindowManager.shared.card.detach()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        lastRenderedMode = nil
    }

    func updateVisibility() {
        guard let item = statusItem else { return }
        let defaults = UserDefaults.standard
        let visible = defaults.object(forKey: Constants.UserDefaultsKeys.macStatusShowInMenuBar) == nil
            || defaults.bool(forKey: Constants.UserDefaultsKeys.macStatusShowInMenuBar)
        item.isVisible = visible
        if visible {
            if let button = item.button { MacStatusWindowManager.shared.card.attach(to: button) }
            startTimerIfNeeded()
            updateLabel()
        } else {
            timer?.invalidate()
            timer = nil
            MacStatusWindowManager.shared.card.detach()
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let newTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateLabel()
            }
        }
        newTimer.tolerance = 0.25
        timer = newTimer
    }

    @objc private func handleStatusClick() {
        MacStatusWindowManager.shared.card.toggle()
    }

    private func updateLabel() {
        guard let item = statusItem, item.isVisible, let button = item.button else { return }
        let mode = UserDefaults.standard.string(forKey: "macStatus.menuMode") ?? "network"
        let isDarkMenuBar = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if mode == "icon" {
            if lastRenderedMode == "icon" { return }
            lastRenderedMode = "icon"
            button.title = ""
            button.image = PluginHostBridge.resolveThemeIconImage(targetID: "app.menubar.macStatus", size: 18) ?? Self.fallbackIcon()
            return
        }
        lastRenderedMode = mode
        let model = MacStatusModel.shared
        model.start()
        button.title = ""
        button.imagePosition = .imageOnly
        let image: NSImage
        switch mode {
        case "cpu":
            let customIcon = PluginHostBridge.resolveThemeIconImage(targetID: "app.menubar.cpu", size: 14)
                ?? PluginHostBridge.resolveThemeIconImage(targetID: "app.menubar.macStatus", size: 14)
            image = Self.metricImage(
                symbolName: "cpu",
                text: "\(Int((model.cpu * 100).rounded()))%",
                reservedTemplate: "100%",
                customIcon: customIcon,
                isDarkMenuBar: isDarkMenuBar
            ) ?? Self.fallbackIcon()
            item.length = image.size.width + 4
        case "memory":
            let customIcon = PluginHostBridge.resolveThemeIconImage(targetID: "app.menubar.memory", size: 14)
                ?? PluginHostBridge.resolveThemeIconImage(targetID: "app.menubar.macStatus", size: 14)
            image = Self.metricImage(
                symbolName: "memorychip",
                text: "\(Int((model.memory * 100).rounded()))%",
                reservedTemplate: "100%",
                customIcon: customIcon,
                isDarkMenuBar: isDarkMenuBar
            ) ?? Self.fallbackIcon()
            item.length = image.size.width + 4
        default:
            let customIcon = PluginHostBridge.resolveThemeIconImage(targetID: "app.menubar.network", size: 14)
                ?? PluginHostBridge.resolveThemeIconImage(targetID: "app.menubar.macStatus", size: 14)
            image = Self.networkImage(
                upload: model.upload,
                download: model.download,
                customIcon: customIcon,
                isDarkMenuBar: isDarkMenuBar
            )
            item.length = image.size.width + 2
        }
        button.image = image
    }

    private static func networkImage(
        upload: Double,
        download: Double,
        customIcon: NSImage? = nil,
        isDarkMenuBar: Bool = false
    ) -> NSImage {
        func speed(_ value: Double) -> String {
            guard value.isFinite, value > 0 else { return "0 K/s" }
            var amount = value / 1024
            let units = ["K/s", "M/s", "G/s", "T/s"]
            var index = 0
            while amount >= 1000 && index < units.count - 1 { amount /= 1024; index += 1 }
            if amount >= 1000 { return "999 " + units[index] }
            return index == 0 || amount >= 10
                ? String(format: "%d %@", Int(amount), units[index])
                : String(format: "%.1f %@", amount, units[index])
        }
        let lines = [speed(upload), speed(download)]
        let hasColorIcon = customIcon != nil && customIcon?.isTemplate == false
        let textColor: NSColor = hasColorIcon ? (isDarkMenuBar ? .white : .black) : .black
        let font = NSFont.monospacedDigitSystemFont(ofSize: 8.6, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
        ]
        let width: CGFloat = customIcon != nil ? 60 : 53
        let rightEdge: CGFloat = width - 2.5
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            if let customIcon {
                customIcon.draw(in: NSRect(x: 1, y: 2, width: 14, height: 14), from: .zero, operation: .sourceOver, fraction: 1.0)
            } else if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.setStrokeColor(textColor.withAlphaComponent(0.88).cgColor)
                ctx.setLineWidth(1.2)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.move(to: CGPoint(x: 4.5, y: 10.6))
                ctx.addLine(to: CGPoint(x: 4.5, y: 15.2))
                ctx.move(to: CGPoint(x: 2.7, y: 13.4))
                ctx.addLine(to: CGPoint(x: 4.5, y: 15.2))
                ctx.addLine(to: CGPoint(x: 6.3, y: 13.4))
                ctx.move(to: CGPoint(x: 4.5, y: 7.4))
                ctx.addLine(to: CGPoint(x: 4.5, y: 2.8))
                ctx.move(to: CGPoint(x: 2.7, y: 4.6))
                ctx.addLine(to: CGPoint(x: 4.5, y: 2.8))
                ctx.addLine(to: CGPoint(x: 6.3, y: 4.6))
                ctx.strokePath()
            }
            for (index, line) in lines.enumerated() {
                let textWidth = (line as NSString).size(withAttributes: attributes).width
                let x = max(customIcon != nil ? 16.5 : 9.5, rightEdge - textWidth)
                (line as NSString).draw(at: NSPoint(x: x, y: index == 0 ? 8.8 : 0.0), withAttributes: attributes)
            }
            return true
        }
        image.isTemplate = !hasColorIcon
        return image
    }

    private static func fallbackIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let bezel = NSBezierPath(roundedRect: NSRect(x: 1.7, y: 1.7, width: 14.6, height: 14.6), xRadius: 3.2, yRadius: 3.2)
            bezel.lineWidth = 1.35
            bezel.stroke()
            guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
            ctx.setLineWidth(1.45)
            ctx.setLineCap(.round)
            for (x, y0, y1) in [(CGFloat(5.6), CGFloat(6.0), CGFloat(11.2)), (9.0, 5.0, 13.0), (12.4, 6.8, 11.8)] {
                ctx.move(to: CGPoint(x: x, y: y0))
                ctx.addLine(to: CGPoint(x: x, y: y1))
            }
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func metricImage(
        symbolName: String,
        text: String,
        reservedTemplate: String,
        customIcon: NSImage? = nil,
        isDarkMenuBar: Bool = false
    ) -> NSImage? {
        let hasColorIcon = customIcon != nil && customIcon?.isTemplate == false
        let textColor: NSColor = hasColorIcon ? (isDarkMenuBar ? .white : .black) : .black
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: textColor,
        ]
        let reservedWidth = ceil((reservedTemplate as NSString).size(withAttributes: attributes).width)
        let padding: CGFloat = 2.0
        let symbolWidth: CGFloat = customIcon != nil ? 14.0 : 13.0
        let gap: CGFloat = 3.5
        let width = ceil(padding + symbolWidth + gap + reservedWidth + padding)
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            if let customIcon {
                customIcon.draw(in: NSRect(x: padding, y: 2, width: symbolWidth, height: 14), from: .zero, operation: .sourceOver, fraction: 1.0)
            } else if let symbol {
                let sSize = symbol.size
                symbol.draw(in: NSRect(x: padding, y: (18 - sSize.height) / 2, width: symbolWidth, height: sSize.height))
            }
            let attr = NSAttributedString(string: text, attributes: attributes)
            let tSize = attr.size()
            attr.draw(at: NSPoint(x: padding + symbolWidth + gap, y: (18 - tSize.height) / 2))
            return true
        }
        image.isTemplate = !hasColorIcon
        return image
    }
}

/// Mac 状态原生 `.bundle` 插件入口。
@MainActor
@objc(OneBoardSystemStatusPluginEntry)
public final class OneBoardSystemStatusPluginEntry: NSObject, OneBoardNativePluginEntryPoint {
    public override init() {
        super.init()
    }

    public func configure(host: OneBoardPluginHostContext) {
        PluginHostBridge.context = host
    }

    public func activate() {
        DeviceBatteryMonitor.shared.start()
        MacStatusMenuBarController.shared.start()
        PluginHostBridge.log(level: "info", "SystemStatus native plugin activated")
    }

    public func deactivate() {
        MacStatusMenuBarController.shared.stop()
        DeviceBatteryMonitor.shared.stop()
        MacStatusModel.shared.stop()
        PluginHostBridge.log(level: "info", "SystemStatus native plugin deactivated")
    }

    public func makeSettingsViewController(forSlot slot: String) -> NSViewController? {
        guard slot == "settings.macStatus" else { return nil }
        return makePluginSettingsHostingController(MacStatusSettingsView(), fullHeight: true)
    }

    public func performAction(_ action: String, payloadJSON: String?) -> String? {
        switch action {
        case "toggle":
            MacStatusWindowManager.shared.card.toggle()
            return "{\"ok\":true}"
        case "show":
            MacStatusWindowManager.shared.card.show()
            return "{\"ok\":true}"
        case "close":
            MacStatusWindowManager.shared.card.close()
            return "{\"ok\":true}"
        case "updateVisibility":
            MacStatusMenuBarController.shared.updateVisibility()
            return "{\"ok\":true}"
        case "queryPorts":
            let filter: String = {
                guard let payloadJSON,
                      let data = payloadJSON.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
                return obj["filter"] as? String ?? ""
            }()
            let entries = PortInspectorService.fetchListeningPortsSyncForPlugin(filter: filter)
            if let data = try? JSONEncoder().encode(entries), let json = String(data: data, encoding: .utf8) {
                return json
            }
            return "[]"
        case "presentPortAction":
            if let payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let entry = try? JSONDecoder().decode(ListeningPortProcess.self, from: data) {
                PortInspectorService.presentActionDialog(for: entry)
            }
            return "{\"ok\":true}"
        default:
            return nil
        }
    }

    public func receiveEvent(topic: String, payloadJSON: String?) {
        switch topic {
        case "system.didWake":
            Task { @MainActor in
                await DeviceBatteryMonitor.shared.refreshNow()
            }
        case "config.synced":
            MacStatusMenuBarController.shared.updateVisibility()
        default:
            break
        }
    }
}
