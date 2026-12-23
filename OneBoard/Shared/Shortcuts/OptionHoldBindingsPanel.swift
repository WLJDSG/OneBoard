import AppKit
import SwiftUI

import Carbon.HIToolbox

/// 普通键和鼠标中键、侧键区分短按和长按，修饰键查询系统状态。
@MainActor
struct BindingsHoldKey {
    static let storageKey = "quickLaunch.bindingsPanelHoldKey"
    static let modifiers: [(name: String, flag: NSEvent.ModifierFlags)] = [
        ("⌥", .option), ("⌃", .control), ("⇧", .shift), ("⌘", .command)
    ]
    let name: String
    let flag: NSEvent.ModifierFlags
    let keyCode: CGKeyCode?

    private(set) var physical: PhysicalHoldKey?
    private(set) var mouseButton: Int?

    var tapTarget: HoldKeyTap.Target? {
        if let mouseButton { return .mouse(mouseButton) }
        guard let keyCode, PhysicalHoldKey(keyCode)?.modifier.isEmpty == true else { return nil }
        return .keyboard(keyCode)
    }

    var displayName: String {
        guard let mouseButton else { return physical?.label ?? name }
        return mouseButton == 2 ? L10n.tr("鼠标中键") : L10n.format("鼠标侧键 %@", String(mouseButton - 2))
    }

    private static let mousePrefix = "mouse:"

    static func mouseID(_ button: Int) -> String? {
        (2...31).contains(button) ? mousePrefix + String(button) : nil
    }

    static func recordedID(_ event: NSEvent) -> String? {
        if event.type == .otherMouseDown { return mouseID(event.buttonNumber) }
        return PhysicalHoldKey.pressed(in: event)?.id
    }

    func mouseDown(in buttons: Int) -> Bool {
        guard let mouseButton else { return false }
        return buttons & (1 << mouseButton) != 0
    }

    init(_ value: String) {
        if let key = PhysicalHoldKey(id: value) {
            name = key.id
            physical = key
            keyCode = key.code
            flag = []
        } else if value.hasPrefix(Self.mousePrefix),
           let button = Int(value.dropFirst(Self.mousePrefix.count)), Self.mouseID(button) == value {
            name = value
            mouseButton = button
            keyCode = nil
            flag = []
        } else if let index = QuickLaunchBindings.allKeyIDs.firstIndex(of: value) {
            name = value
            keyCode = CGKeyCode(QuickLaunchBindings.keys[index].rawValue)
            flag = []
        } else {
            let modifier = Self.modifiers.first { $0.name == value } ?? Self.modifiers[0]
            name = modifier.name
            flag = modifier.flag
            keyCode = nil
        }
    }
}

struct OptionHoldState {
    static let threshold: TimeInterval = 1
    private(set) var startedAt: TimeInterval?
    private(set) var visible = false
    private(set) var suppressed = false

    mutating func update(modifiers: NSEvent.ModifierFlags, target: NSEvent.ModifierFlags,
                         keyDown: Bool = false, now: TimeInterval) -> Bool {
        let active = modifiers.intersection([.option, .command, .control, .shift])
        let down = target.isEmpty ? keyDown : active.isSuperset(of: target)
        return update(optionOnly: active == target, optionDown: down, now: now)
    }

    mutating func update(optionOnly: Bool, optionDown: Bool, now: TimeInterval) -> Bool {
        if !optionDown { startedAt = nil; visible = false; suppressed = false; return false }
        if !optionOnly { startedAt = nil; visible = false; suppressed = true; return false }
        guard !suppressed else { return false }
        if startedAt == nil { startedAt = now }
        if now - (startedAt ?? now) >= Self.threshold { visible = true }
        return visible
    }
    mutating func shortcutTriggered() { visible = false; suppressed = true; startedAt = nil }
}

@MainActor
final class OptionHoldBindingsPanel: ObservableObject {
    @Published private(set) var mousePressed = false
    static let shared = OptionHoldBindingsPanel()
    private var timer: Timer?
    private var state = OptionHoldState()
    private(set) var panel: NSPanel?
    private var filePanel: NSOpenPanel?
    private var localDismissMonitor: Any?
    private var outsideClickMonitor: Any?
    private var escapeTap: CFMachPort?
    private var escapeSource: CFRunLoopSource?
    var isEditingBinding = false

    private var trigger = BindingsHoldKey("⌥")
    private var localKeyDown = false
    private let keyTap = HoldKeyTap()
    private var lastTapStart: TimeInterval?
    private var polledMouseOrigin: CGPoint?

    func setRecording(_ active: Bool) {
        keyTap.recording = active
        keyTap.reset()
        localKeyDown = false
        polledMouseOrigin = nil
        state = OptionHoldState()
    }

    func setTrigger(_ value: String) {
        let next = BindingsHoldKey(value)
        guard next.name != trigger.name else { return }
        localKeyDown = false
        if mousePressed { mousePressed = false }
        polledMouseOrigin = nil
        trigger = next
        if timer != nil { keyTap.configure(next.tapTarget) }
        state = OptionHoldState()
        if panel != nil && !isEditingBinding && filePanel == nil { dismiss() }
    }

    func start() {
        setTrigger(UserDefaults.standard.string(forKey: BindingsHoldKey.storageKey) ?? "⌥")
        keyTap.configure(trigger.tapTarget)
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.01
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
    }

    func shortcutTriggered() {
        state.shortcutTriggered()
        dismiss()
    }

    /// 应用内定向按键可能不反映到会话键盘状态，复用速启事件通道，不消费按键。
    func observeLocalKey(_ event: NSEvent) {
        guard !keyTap.recording, !keyTap.active, let code = trigger.keyCode, event.type == .keyDown || event.type == .keyUp,
              event.keyCode == code, !event.isARepeat else { return }
        localKeyDown = event.type == .keyDown && !IsSecureEventInputEnabled()
        update(modifiers: event.modifierFlags, keyDown: localKeyDown, now: ProcessInfo.processInfo.systemUptime)
    }

    private func poll() {
        guard !keyTap.recording else { return }
        if escapeTap == nil, canDismissPanel, CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Escape)) {
            shortcutTriggered()
            return
        }
        if keyTap.active {
            if trigger.mouseButton == nil && IsSecureEventInputEnabled() { keyTap.reset() }
            let now = ProcessInfo.processInfo.systemUptime
            if let start = keyTap.startedAt, lastTapStart != start {
                lastTapStart = start
                state = OptionHoldState()
                update(modifiers: NSEvent.modifierFlags, keyDown: true, now: start)
            }
            update(modifiers: NSEvent.modifierFlags, keyDown: keyTap.startedAt != nil, now: now)
            return
        }
        if !NSApp.isActive { localKeyDown = false }
        let down = trigger.keyCode.map {
            !IsSecureEventInputEnabled() && (localKeyDown || CGEventSource.keyState(.combinedSessionState, key: $0))
        } ?? trigger.mouseDown(in: NSEvent.pressedMouseButtons)
        // 未获辅助功能授权时，系统已经在传递拖动，只需取消本次计时。
        if trigger.mouseButton != nil {
            if !down {
                polledMouseOrigin = nil
            } else if let origin = polledMouseOrigin {
                if !state.visible && !state.suppressed &&
                    HoldKeyTap.exceededDragThreshold(from: origin, to: NSEvent.mouseLocation) {
                    state.shortcutTriggered()
                }
            } else {
                polledMouseOrigin = NSEvent.mouseLocation
            }
        }
        update(modifiers: NSEvent.modifierFlags, keyDown: down, now: ProcessInfo.processInfo.systemUptime)
    }

    func update(modifiers: NSEvent.ModifierFlags, keyDown: Bool = false, now: TimeInterval) {
        let pressed = trigger.mouseButton != nil && keyDown
        if mousePressed != pressed { mousePressed = pressed }
        if let panel, (!panel.sheets.isEmpty || isEditingBinding || filePanel != nil) {
            return
        }
        // 鼠标长按已打开面板时允许松手，再用左、右键操作。
        if trigger.mouseButton != nil && panel != nil { return }
        // 物理修饰键由键码判断左右，自己的标志不算组合键。
        let others = modifiers.subtracting(trigger.physical?.modifier ?? [])
        let show = state.update(modifiers: others, target: trigger.flag, keyDown: keyDown, now: now)
        if show && panel == nil { present() }
        else if !show && panel != nil { dismiss() }
    }

    private func present() {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return }
        let size = CGSize(width: min(920, screen.visibleFrame.width - 40), height: min(650, screen.visibleFrame.height - 40))
        let panel = BindingsPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView: VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L10n.tr("快捷键"), systemImage: "keyboard").font(.system(size: 16, weight: .semibold))
                Spacer()
                Text(trigger.mouseButton == nil ? L10n.format("松开 %@ 关闭", trigger.displayName)
                     : L10n.tr("松开后可点击，点外部或按 Esc 关闭"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            QuickLaunchSettingsView(isHoldOverlay: true)
        }.padding(20).featurePanelStyle())
        panel.setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2))
        self.panel = panel
        // 只展示，不激活应用、不改变原应用选区；鼠标操作时仍可成为键盘窗口。
        panel.orderFrontRegardless()
        if self === Self.shared { installDismissHandlers() }
    }

    private var canDismissPanel: Bool {
        guard let panel else { return false }
        return !isEditingBinding && filePanel == nil && panel.sheets.isEmpty && RunLoop.current.currentMode != .eventTracking
    }

    private func installDismissHandlers() {
        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.canDismissPanel else { return event }
            if event.type == .keyDown {
                guard event.keyCode == kVK_Escape else { return event }
                self.shortcutTriggered()
                return nil
            }
            if event.window !== self.panel && event.window?.parent !== self.panel {
                self.shortcutTriggered()
            }
            return event
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.canDismissPanel else { return }
            self.shortcutTriggered()
        }
        // 非激活窗口不接收前台应用的 Esc。只在弹窗可见期间处理该键。
        guard AXIsProcessTrusted(), let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: { _, type, event, _ in
                guard type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == kVK_Escape else {
                    return Unmanaged.passUnretained(event)
                }
                return MainActor.assumeIsolated {
                    let controller = OptionHoldBindingsPanel.shared
                    guard controller.canDismissPanel else { return Unmanaged.passUnretained(event) }
                    controller.shortcutTriggered()
                    return nil
                }
            }, userInfo: nil),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return }
        escapeTap = tap
        escapeSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func dismiss() {
        if let localDismissMonitor { NSEvent.removeMonitor(localDismissMonitor) }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        localDismissMonitor = nil
        outsideClickMonitor = nil
        if let escapeSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), escapeSource, .commonModes) }
        if let escapeTap { CFMachPortInvalidate(escapeTap) }
        escapeSource = nil
        escapeTap = nil
        isEditingBinding = false
        filePanel?.cancel(nil)
        filePanel = nil
        if let panel {
            for sheet in panel.sheets { panel.endSheet(sheet, returnCode: .cancel) }
            panel.close()
        }
        panel = nil
        if NSApp != nil, NSApp.isActive {
            NotificationCenter.default.post(
                name: .oneBoardDidCloseAuxiliaryWindow,
                object: nil,
                userInfo: ["restoreFocus": true]
            )
        }
    }

    /// 速启绑定弹窗本身以 sheet 挂在 `panel` 上；若继续把 `NSOpenPanel` 挂在 `panel`，
    /// AppKit 会将其排队直到绑定弹窗关闭，导致点击「选择文件/文件夹」无响应。
    /// 因此需挂载到当前最顶层的 sheet 窗口并激活应用。
    static func activeSheetHost(startingFrom root: NSWindow) -> NSWindow {
        var current = root
        while let next = current.attachedSheet ?? current.sheets.last {
            if next === current { break }
            current = next
        }
        return current
    }

    func chooseFile(_ picker: NSOpenPanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let panel else { return }
        if let existingPicker = filePanel {
            existingPicker.cancel(nil)
            filePanel = nil
        }
        let hostWindow = Self.activeSheetHost(startingFrom: panel)
        filePanel = picker
        NotificationCenter.default.post(name: .oneBoardWillActivateAuxiliaryWindow, object: nil)
        hostWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        picker.beginSheetModal(for: hostWindow) { [weak self] response in
            MainActor.assumeIsolated {
                guard let self, self.panel != nil else { return }
                self.filePanel = nil
                completion(response)
            }
        }
    }

    private final class BindingsPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
}
