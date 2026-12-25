import AppKit
import MetalKit
import SwiftUI
import UniformTypeIdentifiers
@preconcurrency import WebRTC

/// macOS viewer. Each window owns its renderer and local responder chain.
@MainActor
struct NativeDesktop: View {
    @ObservedObject var session: RemoteSession
    @StateObject private var controls = DesktopViewport()
    @State private var choosing = false
    @State private var recipient: UInt64?
    @State private var remember = false
    @State private var pendingApplication: RemoteApplication?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(session.viewer?.name ?? "Mac", systemImage: "macmini")
                        .font(.headline).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        Text(session.route)
                        if let quality = session.confirmedVideoQuality { Text(verbatim: quality.label) }
                        if let fps = session.confirmedVideoFPS { Text(verbatim: "· \(fps) fps") }
                    }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        zoomControls
                        Divider().frame(height: 18)
                        fileButton
                        actions
                    }
                    Menu {
                        zoomControls
                        fileButton
                        menuItems
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityLabel("操作")
                }
                if !session.controlling {
                    Text("仅观看").foregroundStyle(.secondary)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("交还操作") {
                        controls.canvas?.leave()
                        session.relinquishControl()
                    }
                }
                Button {
                    controls.canvas?.leave()
                    controls.canvas?.window?.toggleFullScreen(nil)
                } label: {
                    Image(systemName: controls.fullScreen ? "arrow.down.right.and.arrow.up.left"
                                                        : "arrow.up.left.and.arrow.down.right")
                }
                .help(controls.fullScreen ? "退出全屏" : "全屏")
                Button("结束", role: .destructive) {
                    controls.canvas?.leave()
                    session.stop()
                }.foregroundStyle(.red)
            }
            .padding(.horizontal, 16).frame(height: 50)
            Divider()
            DesktopRenderer(session: session, controls: controls)
                .background(.black)
                .overlay(alignment: .top) {
                    if !controls.composition.isEmpty {
                        Text(controls.composition).lineLimit(2).padding(8)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                            .padding(8).allowsHitTesting(false)
                    }
                }
            if let result = session.pairingResult {
                HStack {
                    Text(result.title).bold()
                    Text(result.detail).foregroundStyle(.secondary)
                    Spacer()
                    Button("完成") { session.pairingResult = nil }
                }.padding(.horizontal, 14).padding(.vertical, 6)
            }
            HStack(spacing: 10) {
                Text(session.status).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if !session.transferStatus.isEmpty {
                    Text(session.transferStatus).lineLimit(1)
                } else if controls.panning {
                    Label("拖动或滚动以平移", systemImage: "hand.draw")
                } else if session.controlling {
                    Label(controls.focused ? "键鼠已连接" : "点击画面以操作", systemImage: "cursorarrow")
                }
            }.font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 16).frame(height: 26)
        }
        .frame(minWidth: 520, minHeight: 320)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            guard let recipient, session.viewer?.id == recipient, session.connected else { return }
            if case let .success(url) = result { session.sendFile(url) }
        }
        .alert("记住这台 Mac？", isPresented: $remember) {
            Button("记住这台 Mac") { session.saveForCloud() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("两台 Mac 都确认后，下次可从设备列表发起连接。")
        }
        .alert("在远端 Mac 上打开应用？", isPresented: Binding(
            get: { pendingApplication != nil }, set: { if !$0 { pendingApplication = nil } }
        ), presenting: pendingApplication) { app in
            Button("打开") {
                if session.connected && session.controlling { session.openApplication(app) }
            }
            Button("取消", role: .cancel) {}
        } message: { app in
            Text("将在远端 Mac 上打开 \(app.name)。")
        }
        .onChange(of: session.controlling) { _, _ in
            pendingApplication = nil
            controls.canvas?.leave()
        }
        .onDisappear { controls.canvas?.leave() }
    }

    @ViewBuilder private var zoomControls: some View {
        Button { controls.zoom(to: controls.scale / 1.25) } label: {
            Label("缩小", systemImage: "minus.magnifyingglass")
        }.labelStyle(.iconOnly).help("缩小").disabled(controls.scale <= 1)
        Button(controls.scale == 1 ? "适应窗口" : "\(Int((controls.scale * 100).rounded()))%") {
            controls.zoom(to: 1)
        }.monospacedDigit().help("适应窗口")
        Button { controls.zoom(to: controls.scale * 1.25) } label: {
            Label("放大", systemImage: "plus.magnifyingglass")
        }.labelStyle(.iconOnly).help("放大").disabled(controls.scale >= 4)
        Button {
            controls.canvas?.leave()
            controls.panning.toggle()
        } label: {
            Label("平移", systemImage: controls.panning ? "hand.draw.fill" : "hand.draw")
        }.labelStyle(.iconOnly).help("平移").disabled(controls.scale <= 1)
    }

    private var fileButton: some View {
        Button {
            controls.canvas?.leave()
            recipient = session.viewer?.id
            choosing = true
        } label: { Label("发送文件…", systemImage: "paperclip") }
            .labelStyle(.iconOnly).help("发送文件…")
    }

    private var actions: some View {
        Menu { menuItems } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("更多操作")
    }

    @ViewBuilder private var menuItems: some View {
        Section("画质") {
            Picker("画质", selection: $session.videoQuality) {
                ForEach(RemoteVideoQuality.selectableCases, id: \.self) { quality in
                    Text(quality.menuTitle).tag(quality)
                }
            }.pickerStyle(.inline)
        }
        Section("帧率") {
            Picker("帧率", selection: $session.videoFrameRate) {
                ForEach(RemoteVideoFrameRate.allCases, id: \.self) { rate in
                    Text(verbatim: rate.label).tag(rate)
                }
            }.pickerStyle(.inline)
        }
        Divider()
        if session.connected && session.controlling && !session.applications.isEmpty {
            Menu("打开应用") {
                ForEach(session.applications) { app in
                    Button {
                        controls.canvas?.leave()
                        pendingApplication = app
                    } label: { Label(app.name, systemImage: app.symbol) }
                }
                Divider()
                Button {
                    controls.canvas?.leave()
                    session.openLaunchpad()
                } label: { Label("打开启动台", systemImage: "square.grid.3x3") }
            }
            Divider()
        }
        if session.connected && session.controlling && session.desktopControl {
            Menu("桌面操作") {
                ForEach(DesktopAction.allCases, id: \.self) { action in
                    Button(action.title) { session.sendDesktopAction(action) }
                }
            }
            Divider()
        }
        if session.viewer?.cloudID == nil && session.viewer?.pairing.choice == nil {
            Button("记住这台 Mac") { controls.canvas?.leave(); remember = true }
            Divider()
        }
        Menu("发送至远端") {
            ForEach(DesktopKey.allCases, id: \.self) { shortcut in
                Button(shortcut.rawValue) { shortcut.send(session) }
            }
        }.disabled(!session.controlling)
    }
}

private enum DesktopKey: String, CaseIterable {
    case undo = "撤销    ⌘ Z", redo = "重做    ⇧ ⌘ Z", copy = "复制    ⌘ C"
    case paste = "粘贴    ⌘ V", cut = "剪切    ⌘ X", all = "全选    ⌘ A", escape = "Esc"

    var keys: [UInt16] {
        switch self {
        case .undo: return [55, 6]
        case .redo: return [56, 55, 6]
        case .copy: return [55, 8]
        case .paste: return [55, 9]
        case .cut: return [55, 7]
        case .all: return [55, 0]
        case .escape: return [53]
        }
    }

    @MainActor func send(_ session: RemoteSession) {
        guard session.connected, session.controlling else { return }
        for code in keys { session.key(code: code, down: true) }
        for code in keys.reversed() { session.key(code: code, down: false) }
    }
}

@MainActor
private final class DesktopViewport: ObservableObject {
    @Published var scale: CGFloat = 1
    @Published var panning = false
    @Published var fullScreen = false
    @Published var focused = false
    @Published var composition = ""
    weak var canvas: DesktopCanvas?

    func zoom(to scale: CGFloat) {
        canvas?.leave()
        self.scale = min(4, max(1, scale))
        if self.scale == 1 { panning = false }
        canvas?.needsLayout = true
    }
}

@MainActor
private struct DesktopRenderer: NSViewRepresentable {
    let session: RemoteSession
    let controls: DesktopViewport

    func makeNSView(context: Context) -> DesktopCanvas {
        let view = DesktopCanvas()
        view.session = session
        view.controls = controls
        controls.canvas = view
        view.clipsToBounds = true
        return view
    }

    func updateNSView(_ view: DesktopCanvas, context: Context) {
        view.attach(session.videoTrack)
        view.syncMetalFrameRate(targetFPS: session.confirmedVideoFPS ?? session.videoFrameRate.rawValue)
    }

    static func dismantleNSView(_ view: DesktopCanvas, coordinator: ()) {
        view.leave()
        view.attach(nil)
    }
}

@MainActor
private final class DesktopCanvas: NSView, RTCVideoViewDelegate, NSTextInputClient {
    weak var session: RemoteSession?
    weak var controls: DesktopViewport?
    private var renderer: RTCMTLNSVideoView?
    private var track: RTCVideoTrack?
    private var media = CGSize.zero
    private var pan = CGPoint.zero
    private var tracking: NSTrackingArea?
    private var pressed: Int?
    private var caret = CGPoint.zero
    private var composition = ""
    private var selection = NSRange(location: 0, length: 0)
    private var residual = CGPoint.zero

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, bounds.contains(convert(point, from: superview)) else { return nil }
        return self
    }

    func attach(_ newTrack: RTCVideoTrack?) {
        guard newTrack !== track else { return }
        if let renderer {
            renderer.delegate = nil
            track?.remove(renderer)
            renderer.removeFromSuperview()
        }
        renderer = nil
        media = .zero
        pan = .zero
        track = newTrack
        guard let newTrack else { return }
        let view = RTCMTLNSVideoView(frame: bounds)
        view.delegate = self
        addSubview(view)
        renderer = view
        syncMetalFrameRate(targetFPS: session?.confirmedVideoFPS ?? session?.videoFrameRate.rawValue ?? 60)
        newTrack.add(view)
    }

    func syncMetalFrameRate(targetFPS: Int) {
        guard let renderer, let metal = renderer.subviews.compactMap({ $0 as? MTKView }).first else { return }
        let screenMax = window?.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 60
        let preferred = max(60, min(screenMax, targetFPS >= 90 ? 120 : 60))
        if metal.preferredFramesPerSecond != preferred {
            metal.preferredFramesPerSecond = preferred
        }
    }

    nonisolated func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
        let identity = ObjectIdentifier(videoView as AnyObject)
        DispatchQueue.main.async { [weak self] in
            guard let self, let renderer = self.renderer, identity == ObjectIdentifier(renderer),
                  self.media != size, size.width > 0, size.height > 0 else { return }
            self.leave()
            self.media = size
            self.pan = .zero
            self.needsLayout = true
            self.session?.markFirstFrameDisplayed()
        }
    }

    override func layout() {
        super.layout()
        guard media.width > 0, media.height > 0, let controls else { return }
        let factor = min(bounds.width / media.width, bounds.height / media.height) * controls.scale
        let size = CGSize(width: media.width * factor, height: media.height * factor)
        let x = max(0, (size.width - bounds.width) / 2)
        let y = max(0, (size.height - bounds.height) / 2)
        pan.x = min(x, max(-x, pan.x))
        pan.y = min(y, max(-y, pan.y))
        renderer?.frame = CGRect(x: bounds.midX - size.width / 2 + pan.x,
                                 y: bounds.midY - size.height / 2 + pan.y,
                                 width: size.width, height: size.height)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        leave()
        NotificationCenter.default.removeObserver(self)
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.willMiniaturizeNotification,
                     NSWindow.willCloseNotification, NSWindow.willStartLiveResizeNotification,
                     NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
            center.addObserver(self, selector: #selector(invalidateInput), name: name, object: window)
        }
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            center.addObserver(self, selector: #selector(syncFullScreen), name: name, object: window)
        }
        center.addObserver(self, selector: #selector(invalidateInput),
                           name: NSApplication.didResignActiveNotification, object: NSApp)
        center.addObserver(self, selector: #selector(invalidateInput),
                           name: NSMenu.didBeginTrackingNotification, object: nil)
        DispatchQueue.main.async { [weak self] in self?.syncFullScreen() }
    }

    @objc private func syncFullScreen() {
        controls?.fullScreen = window?.styleMask.contains(.fullScreen) == true
    }

    @objc private func invalidateInput() { leave() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved,
                                                        .mouseEnteredAndExited], owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    private var acceptsInput: Bool {
        NSApp.isActive && window?.isKeyWindow == true && window?.firstResponder === self &&
            session?.connected == true && session?.controlling == true &&
            controls?.panning == false && media.width > 0 && media.height > 0
    }

    private func clearInput() {
        if pressed != nil || controls?.focused == true { session?.releaseAll() }
        pressed = nil
        residual = .zero
        if !composition.isEmpty { unmarkText(); inputContext?.discardMarkedText() }
        if controls?.focused == true { controls?.focused = false }
    }

    func leave() {
        clearInput()
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    override func resignFirstResponder() -> Bool {
        clearInput()
        return super.resignFirstResponder()
    }

    private func position(_ event: NSEvent) -> CGPoint? {
        guard let controls else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let x = ob_remote_axis_v1(point.x, bounds.width, bounds.height, media.width, media.height,
                                  controls.scale, pan.x)
        let y = ob_remote_axis_v1(point.y, bounds.height, bounds.width, media.height, media.width,
                                  controls.scale, pan.y)
        guard x >= 0, y >= 0 else { return nil }
        caret = point
        return CGPoint(x: x, y: y)
    }

    override func mouseExited(with event: NSEvent) { leave() }
    override func mouseDown(with event: NSEvent) { down(event, button: 0) }
    override func mouseUp(with event: NSEvent) { up(event, button: 0) }
    override func rightMouseDown(with event: NSEvent) { down(event, button: 1) }
    override func rightMouseUp(with event: NSEvent) { up(event, button: 1) }
    override func mouseMoved(with event: NSEvent) { move(event) }
    override func rightMouseDragged(with event: NSEvent) { if pressed == 1 { move(event) } }

    private func down(_ event: NSEvent, button: Int) {
        guard controls?.panning == false, session?.controlling == true, pressed == nil,
              let point = position(event), window?.makeFirstResponder(self) == true,
              acceptsInput else { leave(); return }
        controls?.focused = true
        pressed = button
        session?.button(x: point.x, y: point.y, button: button, down: true)
    }

    private func up(_ event: NSEvent, button: Int) {
        guard pressed == button, acceptsInput, let point = position(event) else { leave(); return }
        session?.button(x: point.x, y: point.y, button: button, down: false)
        pressed = nil
    }

    private func move(_ event: NSEvent) {
        guard acceptsInput, let point = position(event) else { leave(); return }
        session?.move(x: point.x, y: point.y)
    }

    override func mouseDragged(with event: NSEvent) {
        if controls?.panning == true {
            pan.x += event.deltaX
            pan.y += event.deltaY
            needsLayout = true
        } else if pressed == 0 { move(event) }
    }

    override func scrollWheel(with event: NSEvent) {
        if controls?.panning == true {
            pan.x += event.scrollingDeltaX
            pan.y += event.scrollingDeltaY
            needsLayout = true
            return
        }
        guard acceptsInput, let point = position(event) else { leave(); return }
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        residual.x += event.scrollingDeltaX * factor
        residual.y += event.scrollingDeltaY * factor
        let dx = Int(min(2048, max(-2048, residual.x)))
        let dy = Int(min(2048, max(-2048, residual.y)))
        residual.x -= CGFloat(dx)
        residual.y -= CGFloat(dy)
        guard dx != 0 || dy != 0 else { return }
        session?.move(x: point.x, y: point.y)
        session?.scroll(dx: dx, dy: dy)
    }

    override func magnify(with event: NSEvent) {
        guard let controls else { return }
        controls.zoom(to: controls.scale * (1 + event.magnification))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard acceptsInput, let session, !hasMarkedText(), flags.contains(.command),
              flags.isDisjoint(with: [.control, .option]) else { return super.performKeyEquivalent(with: event) }
        let keys: [UInt16] = (flags.contains(.shift) ? [56, 55] : [55]) + [event.keyCode]
        guard let shortcut = DesktopKey.allCases.first(where: { $0.keys == keys }) else {
            return super.performKeyEquivalent(with: event)
        }
        shortcut.send(session)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard acceptsInput, let session, event.modifierFlags.isDisjoint(with: [.command, .control]) else {
            super.keyDown(with: event)
            return
        }
        if !hasMarkedText() {
            if event.keyCode == 53 && controls?.fullScreen == true {
                leave()
                window?.toggleFullScreen(nil)
                return
            }
            switch event.keyCode {
            case 36, 51, 53, 115, 116, 117, 119, 121, 123...126:
                let shift = event.modifierFlags.contains(.shift)
                if shift { session.key(code: 56, down: true) }
                session.key(code: event.keyCode, down: true)
                session.key(code: event.keyCode, down: false)
                if shift { session.key(code: 56, down: false) }
                return
            default: break
            }
        }
        interpretKeyEvents([event])
    }

    /// Only committed IME text is sent. The local input method never receives remote document contents.
    func insertText(_ string: Any, replacementRange: NSRange) {
        let value = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        unmarkText()
        guard acceptsInput, !value.isEmpty, value.utf16.count <= 256,
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return }
        session?.text(value)
    }

    override func insertText(_ insertString: Any) {
        insertText(insertString, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard acceptsInput else { return }
        let value = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        guard value.utf16.count <= 256 else { unmarkText(); return }
        composition = value
        controls?.composition = value
        selection = selectedRange
    }

    func unmarkText() {
        composition = ""
        controls?.composition = ""
        selection = NSRange(location: 0, length: 0)
    }
    func selectedRange() -> NSRange { selection }
    func hasMarkedText() -> Bool { !composition.isEmpty }
    func markedRange() -> NSRange {
        NSRange(location: hasMarkedText() ? 0 : NSNotFound, length: composition.utf16.count)
    }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange range: NSRange,
                             actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let local = CGRect(origin: caret, size: CGSize(width: 1, height: 18))
        return window?.convertToScreen(convert(local, to: nil)) ?? .zero
    }
}
