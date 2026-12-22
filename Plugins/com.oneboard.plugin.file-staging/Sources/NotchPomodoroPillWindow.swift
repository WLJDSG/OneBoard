import AppKit
import SwiftUI

private final class NotchPomodoroPillPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class NotchPomodoroPillWindowManager {
    static let shared = NotchPomodoroPillWindowManager()

    private var panel: NSPanel?

    private init() {}

    func updateVisibility() {
        let island = DynamicIslandStateStore.shared
        let shouldShow = island.isActive && island.guideCount == nil && island.isPomodoroActive && !FileStagingViewModel.shared.isShelfVisible
        if shouldShow {
            show()
        } else {
            panel?.orderOut(nil)
        }
    }

    private func show() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let pillWidth: CGFloat = 92
        let pillHeight: CGFloat = 26

        let x: CGFloat
        if let rightArea = screen.auxiliaryTopRightArea {
            x = min(screen.frame.maxX - pillWidth - 8, rightArea.minX + 6)
        } else {
            x = screen.frame.midX + 116
        }
        let topInset = max(4, (screen.safeAreaInsets.top - pillHeight) / 2)
        let y = screen.frame.maxY - topInset - pillHeight
        let frame = NSRect(x: x, y: y, width: pillWidth, height: pillHeight)

        if let panel {
            panel.setFrame(frame, display: false)
            panel.orderFrontRegardless()
            return
        }

        let panel = NotchPomodoroPillPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: NotchPomodoroPillView())
        panel.orderFrontRegardless()
        self.panel = panel
    }
}

private struct NotchPomodoroPillView: View {
    @ObservedObject private var island = DynamicIslandStateStore.shared

    var body: some View {
        Button {
            FileStagingViewModel.shared.showFloatingShelf()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(island.isPomodoroRunning ? Color.red : Color.orange)
                    .frame(width: 6, height: 6)
                Text("🍅 \(island.formattedPomodoro)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 10)
            .frame(width: 92, height: 26)
            .background(
                AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                    .overlay(Color.black.opacity(0.55))
            )
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}
