import AppKit
import SwiftUI

/// 收起态由录制插件持有，即使没有安装文件暂存插件也能停止。
@MainActor
final class StepGuideStatusPanel: NSPanel {
    private weak var shelf: NSWindow?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        animationBehavior = .none
        contentView = NSHostingView(rootView: StepGuideStatusView())
        NotificationCenter.default.addObserver(self, selector: #selector(positionPanel),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        positionPanel()
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    static func statusFrame(screen: CGRect, rightArea: CGRect?, topInset: CGFloat) -> CGRect {
        let width: CGFloat = 152
        let height: CGFloat = 26
        let x = rightArea.map { $0.minX + 6 } ?? (screen.midX - width / 2)
        return CGRect(x: min(x, screen.maxX - width - 8),
                      y: screen.maxY - max(2, (topInset - height) / 2) - height,
                      width: width, height: height)
    }

    @objc private func positionPanel() {
        guard let screen = NSScreen.screens.first(where: { $0.auxiliaryTopRightArea != nil })
            ?? NSScreen.main ?? NSScreen.screens.first else { return }
        setFrame(Self.statusFrame(screen: screen.frame, rightArea: screen.auxiliaryTopRightArea,
                                  topInset: screen.safeAreaInsets.top), display: true)
    }

    func updateShelf(windowNumber: Int?) {
        shelf = windowNumber.flatMap { NSApp.window(withWindowNumber: $0) }
        if shelf == nil {
            orderFrontRegardless()
        } else {
            orderOut(nil)
        }
    }

    var controlWindows: [NSWindow] { [self, shelf].compactMap { $0 } }

    func containsControl(at point: CGPoint) -> Bool {
        guard let main = NSScreen.screens.first else { return false }
        let local = CGPoint(x: point.x, y: main.frame.maxY - point.y)
        return controlWindows.contains { $0.isVisible && $0.frame.contains(local) }
    }
}

private struct StepGuideStatusView: View {
    @ObservedObject private var recorder = StepGuideRecorder.shared

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(.red).frame(width: 6, height: 6)
            Text(L10n.format("指南 · %@ 步", String(recorder.steps.count)))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            Rectangle().fill(.white.opacity(0.3)).frame(width: 1, height: 12)
            Button {
                recorder.stopRecordingAndOpenEditor()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "stop.fill").font(.system(size: 10)).foregroundStyle(.red)
                    Text(L10n.tr("停止"))
                }
                .frame(height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).fixedSize()
            .help(L10n.tr("停止步骤指南录制并编辑导出"))
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10).frame(height: 26)
        .background(.black, in: Capsule())
    }
}
