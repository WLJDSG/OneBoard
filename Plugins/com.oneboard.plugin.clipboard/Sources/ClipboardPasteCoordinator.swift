import AppKit

@MainActor
final class ClipboardPasteCoordinator {
    private static var pendingPaste: Task<Void, Never>?
    private let monitor: PasteboardMonitor
    private let pasteboardWriter: (ClipboardEntry) -> Void
    private let targetAppProvider: () -> NSRunningApplication?
    private let closeClipboardWindow: @MainActor () -> Void
    private let localPasteActionProvider: @MainActor () -> (() -> Void)?
    private let pasteAction: (NSRunningApplication?) async -> Void

    init(
        monitor: PasteboardMonitor = .shared,
        pasteboardWriter: @escaping (ClipboardEntry) -> Void,
        targetAppProvider: @escaping () -> NSRunningApplication? = { ClipboardPopoverHostController.shared.lastExternalApplication },
        closeClipboardWindow: @escaping @MainActor () -> Void = { ClipboardPopoverHostController.shared.closeAll() },
        localPasteActionProvider: @escaping @MainActor () -> (() -> Void)? = {
            guard let target = ClipboardPopoverHostController.shared.localTarget else { return nil }
            return { _ = target.paste() }
        },
        pasteAction: @escaping (NSRunningApplication?) async -> Void
    ) {
        self.monitor = monitor
        self.pasteboardWriter = pasteboardWriter
        self.targetAppProvider = targetAppProvider
        self.closeClipboardWindow = closeClipboardWindow
        self.pasteAction = pasteAction
        self.localPasteActionProvider = localPasteActionProvider
    }

    func paste(_ entry: ClipboardEntry, copyOnly: Bool = false, resolve: @escaping @MainActor (ClipboardEntry) async -> ClipboardEntry? = { $0 }) {
        // 顶部面板可能在回调返回时立即关闭，必须同步固定目标。
        let previousApp = targetAppProvider()
        let localPaste = localPasteActionProvider()
        let originalChange = NSPasteboard.general.changeCount
        Self.pendingPaste?.cancel()
        Self.pendingPaste = Task { @MainActor in
            guard let resolved = await resolve(entry), !Task.isCancelled,
                  NSPasteboard.general.changeCount == originalChange else { return }
            await monitor.performIgnoringChanges {
                pasteboardWriter(resolved)
                closeClipboardWindow()
                if copyOnly { return }
                if let localPaste {
                    localPaste()
                    return
                }
                await pasteAction(previousApp)
            }
        }
    }
}
