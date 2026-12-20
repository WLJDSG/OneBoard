import AppKit
import SwiftUI

/// Mac 主控使用本机的第一响应者链，移动端的虚拟键鼠和手势设置不进入这个窗口。
@MainActor
struct RemoteMacWindow: View {
    var deviceName = "工作室 Mac"
    var onDisconnect: (() -> Void)?
    @StateObject private var session = RemoteDemo()
    @State private var shelf = false

    var body: some View {
        VStack(spacing: 0) {
            if !session.expanded { toolbar }
            RemoteCanvasView(session: session, mouse: true)
                .overlay(alignment: .top) {
                    if session.expanded {
                        HStack(spacing: 14) {
                            Text(deviceName).font(.headline)
                            Text(session.quality.rawValue).foregroundStyle(.secondary).help(session.quality.detail)
                            RemoteGlyph("arrow.down.right.and.arrow.up.left", "退出全屏") { session.expanded = false }
                            actions
                            Button("断开") { session.ended = true }.foregroundStyle(.red)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 3)
                        .background(SettingsPalette.surface, in: Capsule()).padding(.top, 8)
                    }
                }
        }
        .frame(width: session.expanded ? 1120 : 1000)
        .background(SettingsPalette.surface)
        .modifier(RemoteSessionOverlay(session: session))
        .onChange(of: session.ended) { _, ended in if ended { onDisconnect?() } }
        .clipShape(.rect(cornerRadius: session.expanded ? 0 : 16))
        .overlay(RoundedRectangle(cornerRadius: session.expanded ? 0 : 16).strokeBorder(SettingsPalette.border))
    }

    private var toolbar: some View {
        HStack(spacing: 15) {
            RemoteTrafficLights().padding(.trailing, 6)
            Image(systemName: "macmini").font(.title3)
            Text(deviceName).font(.system(size: 15, weight: .semibold))
            Label("局域网直连   ·   12 ms", systemImage: "lock.fill")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            Label("主显示器 · \(session.quality.rawValue)", systemImage: "display")
                .help(session.quality.detail)
            Divider().frame(height: 16)
            Button { session.magnify() } label: {
                Label(session.zoom == 1 ? "适应窗口" : "\(Int(session.zoom * 100))%",
                      systemImage: session.zoom == 1 ? "plus.magnifyingglass" : "minus.magnifyingglass")
            }
            RemoteGlyph("arrow.up.left.and.arrow.down.right", "全屏") { session.expanded = true }
            actions
            Divider().frame(height: 16)
            Button("断开") { session.ended = true }.foregroundStyle(.red)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 20).frame(height: 50)
    }

    private var actions: some View {
        Menu {
            Section("画质") {
                Picker("画质", selection: $session.quality) {
                    ForEach(RemoteDemoQuality.allCases, id: \.self) { quality in
                        Text("\(quality.rawValue) · 最高 \(quality.limit)").tag(quality)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Divider()
            Button(session.playing ? "结束放映" : "开始放映") {
                session.blackout = false
                session.playing.toggle()
            }
            Button("发送到暂存区…") {
                session.select(.shelf)
                shelf = true
            }
            Divider()
            Menu("发送至远端") {
                Button("切换窗口    ⌘ Tab") { session.trigger("⌘ Tab") }
                Button("显示桌面") { session.hint("模拟显示远端桌面") }
                Button("打开 OneBoard 启动台") { session.hint("模拟打开远端启动台") }
            }
        } label: { Image(systemName: "ellipsis.circle").font(.system(size: 17)) }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("更多操作")
        .popover(isPresented: $shelf) {
            RemoteControls(session: session).frame(width: 285, height: 216).padding(16)
                .buttonStyle(.plain)
        }
    }
}

/// 事件只作用于当前样例。窗口外无监听，不移动系统鼠标，也不发送系统事件。
@MainActor
struct RemoteMacInput: NSViewRepresentable {
    let session: RemoteDemo

    func makeNSView(context: Context) -> LocalCanvas {
        let view = LocalCanvas()
        view.session = session
        return view
    }

    func updateNSView(_ nsView: LocalCanvas, context: Context) { nsView.session = session }

    final class LocalCanvas: NSView {
        weak var session: RemoteDemo?
        private var scrollTotal: CGFloat = 0
        private var lastScroll: TimeInterval = 0
        private var tracking: NSTrackingArea?
        override var acceptsFirstResponder: Bool { true }
        override var isFlipped: Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
                                      owner: self, userInfo: nil)
            tracking = area
            addTrackingArea(area)
        }

        override func mouseExited(with event: NSEvent) {
            scrollTotal = 0
            if window?.firstResponder === self { window?.makeFirstResponder(nil) }
        }

        override func mouseDown(with event: NSEvent) {
            guard let session, !session.ended, bounds.width > 0, bounds.height > 0 else { return }
            window?.makeFirstResponder(self)
            let point = convert(event.locationInWindow, from: nil)
            let x = (point.x / bounds.width - 0.5 - session.pan.width) / session.zoom + 0.5
            let y = (point.y / bounds.height - 0.5 - session.pan.height) / session.zoom + 0.5
            session.move(x: x, y: y)
            if !session.playing && (0.40...0.48).contains(x) && (0.045...0.12).contains(y) {
                session.playing = true
                session.blackout = false
            } else {
                session.click()
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let session, session.zoom > 1 else { return }
            pan(event.deltaX, event.deltaY)
        }

        override func rightMouseDown(with event: NSEvent) {
            guard let session, !session.ended else { return }
            session.hint("模拟远端右键")
        }

        override func keyDown(with event: NSEvent) {
            guard let session, !session.ended, event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            else { return super.keyDown(with: event) }
            switch event.keyCode {
            case 123, 126: session.turn(-1)
            case 124, 125, 49: session.turn(1)
            case 53:
                if session.playing { session.playing = false }
                else { session.expanded = false }
            case 11 where session.playing: session.blackout.toggle()
            default: super.keyDown(with: event)
            }
        }

        override func scrollWheel(with event: NSEvent) {
            guard let session, !session.ended else { return }
            if session.zoom > 1 {
                pan(event.scrollingDeltaX, event.scrollingDeltaY)
            } else if event.momentumPhase.isEmpty {
                if event.timestamp - lastScroll > 0.25 || event.phase == .began { scrollTotal = 0 }
                lastScroll = event.timestamp
                scrollTotal += event.scrollingDeltaY
                if abs(scrollTotal) >= (event.hasPreciseScrollingDeltas ? 60 : 1) {
                    session.turn(scrollTotal > 0 ? -1 : 1)
                    scrollTotal = 0
                }
            }
        }

        override func magnify(with event: NSEvent) {
            guard let session, !session.ended else { return }
            session.zoom = min(3, max(1, session.zoom * (1 + event.magnification)))
            pan(0, 0)
        }

        private func pan(_ dx: CGFloat, _ dy: CGFloat) {
            guard let session, !session.ended, bounds.width > 0, bounds.height > 0 else { return }
            let limit = (session.zoom - 1) / 2
            session.pan.width = min(limit, max(-limit, session.pan.width + dx / bounds.width))
            session.pan.height = min(limit, max(-limit, session.pan.height + dy / bounds.height))
        }
    }
}
