import AppKit
import SwiftUI

private final class TranslationPanel: NSPanel {
    weak var translationModel: TranslationPanelViewModel?
    private weak var pasteEditor: NSTextView?
    private var textBeforePaste: String?

    // 保留 AppKit 的原生粘贴、选区和撤销行为，只加速本面板实际发生的粘贴。
    @objc func beginPaste(_ notification: Notification) {
        guard let item = notification.userInfo?["MenuItem"] as? NSMenuItem,
              item.action == #selector(NSText.paste(_:)) || item.action == #selector(NSTextView.pasteAsPlainText(_:)),
              let editor = firstResponder as? NSTextView, editor.isEditable,
              (item.target === editor || (item.target == nil && isKeyWindow)) else { return }
        pasteEditor = editor
        textBeforePaste = editor.string
    }

    @objc func finishPaste(_ notification: Notification) {
        defer { pasteEditor = nil; textBeforePaste = nil }
        guard let editor = pasteEditor, editor.window === self, editor.string != textBeforePaste else { return }
        translationModel?.pastedSourceText(editor.string)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class TranslationPanelDragView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

struct TranslationPanelDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> TranslationPanelDragView {
        TranslationPanelDragView()
    }

    func updateNSView(_ nsView: TranslationPanelDragView, context: Context) {}
}

@MainActor
final class TranslationPanelWindowManager {
    static let shared = TranslationPanelWindowManager()

    private var activeViewModel: TranslationPanelViewModel?
    private var panel: NSPanel?
    private var translationTask: Task<Void, Never>?
    private var localKeyMonitor: Any?
    private var previousExternalApplication: NSRunningApplication?

    var isVisible: Bool { panel?.isVisible == true }
    var isKeyWindow: Bool { panel?.isKeyWindow == true && NSApp.isActive }

    private init() {}

    func toggle(sourceText: String = "", relativeTo sourceFrame: NSRect? = nil) {
        if isVisible {
            closePanel(restoreFocus: true)
        } else {
            show(sourceText: sourceText, relativeTo: sourceFrame)
        }
    }

    func show(sourceText: String, relativeTo sourceFrame: NSRect? = nil) {
        show(viewModel: TranslationPanelViewModel(sourceText: sourceText), relativeTo: sourceFrame)
    }

    func show(viewModel: TranslationPanelViewModel, relativeTo sourceFrame: NSRect? = nil, automaticallyTranslate: Bool = true) {
        closePanel(restoreFocus: false)
        activeViewModel = viewModel
        let hostingView = NSHostingView(
            rootView: TranslationPanelView(
                viewModel: viewModel,
                onTranslate: { [weak self, weak viewModel] in
                    guard let viewModel else { return }
                    self?.startTranslation(for: viewModel)
                },
                onSelectService: { [weak self, weak viewModel] serviceType in
                    guard let viewModel else { return }
                    self?.selectService(serviceType, for: viewModel)
                },
                onClose: { [weak self] in
                    self?.closePanel()
                }
            )
        )
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        let panel = TranslationPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 660),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.translationModel = viewModel
        NotificationCenter.default.addObserver(panel, selector: #selector(TranslationPanel.beginPaste(_:)),
                                               name: NSMenu.willSendActionNotification, object: nil)
        NotificationCenter.default.addObserver(panel, selector: #selector(TranslationPanel.finishPaste(_:)),
                                               name: NSMenu.didSendActionNotification, object: nil)
        panel.title = L10n.tr("翻译")
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 520, height: 540)
        panel.maxSize = NSSize(width: 560, height: 800)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = hostingView
        panel.isMovableByWindowBackground = false

        position(panel, relativeTo: sourceFrame)
        previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        panel.animationBehavior = .none
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let finalOrigin = panel.frame.origin
        if !reduceMotion { panel.setFrameOrigin(NSPoint(x: finalOrigin.x, y: finalOrigin.y - 8)) }
        panel.alphaValue = reduceMotion ? 1 : 0
        self.panel = panel
        PluginAuxiliaryWindowFocus.registerWindow(panel, role: .referenceFloating, windowID: "TranslationPanel")
        PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .referenceFloating, activateApp: true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = InterfaceMotion.panelDuration(presenting: true, reduceMotion: reduceMotion)
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.05, 0.7, 0.1, 1)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(finalOrigin)
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel, event.keyCode == 53 else { return event }
            if let inputClient = panel.firstResponder as? NSTextInputClient, inputClient.hasMarkedText() {
                return event
            }
            self.closePanel(restoreFocus: true)
            return nil
        }

        if automaticallyTranslate { startTranslation(for: viewModel) }
    }

    func closePanel(restoreFocus: Bool = true) {
        let old = panel
        let previous = previousExternalApplication
        previousExternalApplication = nil
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        activeViewModel?.cancelTranslation()
        activeViewModel = nil
        translationTask?.cancel()
        translationTask = nil
        old?.close()
        panel = nil
        if let old {
            PluginAuxiliaryWindowFocus.endPresentation(window: old, restoreFocus: restoreFocus, previous: previous)
            PluginAuxiliaryWindowFocus.unregisterWindow(old)
        }
    }

    private func startTranslation(for viewModel: TranslationPanelViewModel) {
        translationTask?.cancel()
        translationTask = Task { await viewModel.translate() }
    }

    private func selectService(_ serviceType: TranslationServiceType, for viewModel: TranslationPanelViewModel) {
        guard serviceType != viewModel.translationServiceType else { return }
        translationTask?.cancel()
        translationTask = Task { await viewModel.selectService(serviceType) }
    }

    private func position(_ panel: NSPanel, relativeTo sourceFrame: NSRect?) {
        if let sourceFrame {
            let screenFrame = screenFrame(containing: sourceFrame)
            let gap: CGFloat = 38
            var x = sourceFrame.maxX + gap
            let y = sourceFrame.midY - panel.frame.height / 2

            if x + panel.frame.width > screenFrame.maxX {
                x = sourceFrame.minX - panel.frame.width - gap
            }
            if x < screenFrame.minX {
                x = screenFrame.maxX - panel.frame.width - 8
            }

            let maxOriginY = max(screenFrame.minY, screenFrame.maxY - panel.frame.height)
            let clampedY = min(max(y, screenFrame.minY), maxOriginY)
            panel.setFrameOrigin(NSPoint(x: x, y: clampedY))
        } else {
            FloatingWindowManager.positionAtTopRight(panel, offset: 28)
        }
    }

    private func screenFrame(containing frame: NSRect) -> NSRect {
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        return screen?.visibleFrame ?? .zero
    }
}
