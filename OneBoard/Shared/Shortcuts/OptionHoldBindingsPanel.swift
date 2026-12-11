import AppKit
import SwiftUI

/// 使用系统修饰键状态，不安装输入监控；一次按住最多显示一次。
struct OptionHoldState {
    private(set) var startedAt: TimeInterval?
    private(set) var visible = false
    private(set) var suppressed = false

    mutating func update(optionOnly: Bool, optionDown: Bool, now: TimeInterval) -> Bool {
        if !optionDown { startedAt = nil; visible = false; suppressed = false; return false }
        if !optionOnly { startedAt = nil; visible = false; suppressed = true; return false }
        guard !suppressed else { return false }
        if startedAt == nil { startedAt = now }
        if now - (startedAt ?? now) >= 1.0 { visible = true }
        return visible
    }
    mutating func shortcutTriggered() { visible = false; suppressed = true; startedAt = nil }
}

@MainActor
final class OptionHoldBindingsPanel {
    static let shared = OptionHoldBindingsPanel()
    private var timer: Timer?
    private var state = OptionHoldState()
    private(set) var panel: NSPanel?
    private var filePanel: NSOpenPanel?
    var isEditingBinding = false

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
    }

    func shortcutTriggered() {
        state.shortcutTriggered()
        dismiss()
    }

    private func poll() {
        update(modifiers: NSEvent.modifierFlags, now: ProcessInfo.processInfo.systemUptime)
    }

    func update(modifiers: NSEvent.ModifierFlags, now: TimeInterval) {
        if let panel, (!panel.sheets.isEmpty || isEditingBinding || filePanel != nil) {
            return
        }
        let preset = QuickLaunchModifierPreset.current()
        let target = preset.modifierFlags
        let active = modifiers.intersection([.option, .command, .control, .shift])
        let show = state.update(
            optionOnly: active == target,
            optionDown: !active.intersection(target).isEmpty,
            now: now
        )
        if show && panel == nil { present(preset: preset) }
        else if !show && panel != nil { dismiss() }
    }

    private func present(preset: QuickLaunchModifierPreset) {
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
                Text(L10n.format("松开 %@ 关闭", preset.displayName)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            QuickLaunchSettingsView(isHoldOverlay: true)
        }.padding(20).featurePanelStyle())
        panel.setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2))
        self.panel = panel
        // 只展示，不激活应用、不改变原应用选区；鼠标操作时仍可成为键盘窗口。
        panel.orderFrontRegardless()
    }

    private func dismiss() {
        isEditingBinding = false
        filePanel?.cancel(nil)
        filePanel = nil
        if let panel {
            for sheet in panel.sheets { panel.endSheet(sheet, returnCode: .cancel) }
            panel.close()
        }
        panel = nil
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
        NSApp.activate(ignoringOtherApps: true)
        hostWindow.makeKeyAndOrderFront(nil)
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
