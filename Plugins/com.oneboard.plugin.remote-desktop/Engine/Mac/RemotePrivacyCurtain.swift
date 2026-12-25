import AppKit
import CoreGraphics
import Foundation

/// Full-screen black privacy overlay shown locally while a remote viewer is active.
/// Excluded from ScreenCaptureKit (`excludedProcesses` + `sharingType = .none`) so the
/// remote viewer continues to see the real desktop. Only enabled when explicitly opted in.
@MainActor
final class RemotePrivacyCurtain {
    static let defaultsKey = "remote.privacyCurtain"
    static let windowLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 10)

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    static func shouldShow(enabled: Bool,
                           hosting: Bool,
                           hasApprovedViewer: Bool,
                           excludesEngineWindows: Bool,
                           locallyDismissed: Bool) -> Bool {
        enabled && hosting && hasApprovedViewer && excludesEngineWindows && !locallyDismissed
    }

    private(set) var locallyDismissed = false
    private(set) var isVisible = false
    var onLocalDismiss: (() -> Void)?

    private var panel: CurtainPanel?
    private var displayedScreenID: CGDirectDisplayID?
    private var localMonitor: Any?
    private var globalMonitor: Any?

    func resetDismissal() {
        locallyDismissed = false
    }

    func update(hosting: Bool,
                hasApprovedViewer: Bool,
                displayID: CGDirectDisplayID?,
                excludesEngineWindows: Bool) {
        if !hasApprovedViewer {
            locallyDismissed = false
        }
        guard Self.shouldShow(enabled: Self.isEnabled,
                              hosting: hosting,
                              hasApprovedViewer: hasApprovedViewer,
                              excludesEngineWindows: excludesEngineWindows,
                              locallyDismissed: locallyDismissed),
              let displayID,
              Bundle.main.bundleIdentifier != nil,
              let screen = Self.screen(for: displayID) else {
            hide()
            return
        }
        if isVisible, let panel, displayedScreenID == displayID, panel.frame == screen.frame {
            return
        }
        show(on: screen, displayID: displayID)
    }

    func hide() {
        removeMonitors()
        panel?.orderOut(nil)
        panel = nil
        displayedScreenID = nil
        isVisible = false
    }

    private func show(on screen: NSScreen, displayID: CGDirectDisplayID) {
        hide()
        let overlay = CurtainPanel(contentRect: screen.frame,
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered,
                                   defer: false)
        overlay.level = Self.windowLevel
        overlay.ignoresMouseEvents = true
        overlay.isOpaque = true
        overlay.backgroundColor = .black
        overlay.hasShadow = false
        overlay.sharingType = .none
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        overlay.hidesOnDeactivate = false
        overlay.isReleasedWhenClosed = false
        overlay.contentView = makeContentView(frame: NSRect(origin: .zero, size: screen.frame.size))
        overlay.setFrame(screen.frame, display: true)
        overlay.orderFrontRegardless()
        panel = overlay
        displayedScreenID = displayID
        isVisible = true
        installMonitors()
    }

    private func makeContentView(frame: NSRect) -> NSView {
        let root = NSView(frame: frame)
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        if let image = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: "远程操作中") {
            let config = NSImage.SymbolConfiguration(pointSize: 42, weight: .regular)
            icon.image = image.withSymbolConfiguration(config)
        }
        icon.contentTintColor = NSColor.white.withAlphaComponent(0.72)

        let title = NSTextField(labelWithString: "远程操作中，请勿关机")
        title.font = NSFont.systemFont(ofSize: 26, weight: .semibold)
        title.textColor = NSColor.white.withAlphaComponent(0.88)
        title.alignment = .center

        let subtitle = NSTextField(labelWithString: "如需本机立即接管，请按 ⌃⌥Esc 退出黑屏")
        subtitle.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        subtitle.textColor = NSColor.white.withAlphaComponent(0.48)
        subtitle.alignment = .center

        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(subtitle)

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])
        return root
    }

    private func installMonitors() {
        removeMonitors()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if Self.isLocalEscape(event) {
                self?.dismissLocally()
                return nil
            }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if Self.isLocalEscape(event) {
                Task { @MainActor in self?.dismissLocally() }
            }
        }
    }

    private func removeMonitors() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        globalMonitor = nil
    }

    private func dismissLocally() {
        locallyDismissed = true
        hide()
        onLocalDismiss?()
    }

    static func isLocalEscape(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53 else { return false }
        let mods = event.modifierFlags.intersection([.control, .option, .command, .shift])
        return mods == [.control, .option]
    }

    private static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
    }

    deinit {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
    }
}

private final class CurtainPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
