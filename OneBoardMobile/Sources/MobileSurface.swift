import MetalKit
import SwiftUI
@preconcurrency import WebRTC

enum PadGesture: Equatable {
    case desktop(DesktopAction), launchpad, applications

    static func resolve(fingers: Int, dx: CGFloat, dy: CGFloat, initial: CGFloat, radius: CGFloat) -> PadGesture? {
        guard (3...5).contains(fingers) else { return nil }
        let travel = max(abs(dx), abs(dy))
        let spread = radius - initial
        if fingers >= 4 {
            // Prefer a change in span over centroid drift from the thumb.
            if abs(spread) >= max(12, min(24, initial * 0.24)), abs(spread) > travel * 0.45 {
                if spread > 0 { return .desktop(.showDesktop) }
                return fingers == 4 ? .launchpad : .applications
            }
            if fingers == 5 || abs(spread) > travel * 0.35 { return nil }
        }
        guard travel >= 26, travel > 1.2 * min(abs(dx), abs(dy)) else { return nil }
        if abs(dx) > abs(dy) { return .desktop(dx < 0 ? .spaceRight : .spaceLeft) }
        return .desktop(dy < 0 ? .missionControl : .appWindows)
    }
}

/// Display-space gesture state. Conversion from rendered pixels to the remote surface lives in CoreRust.
@MainActor
final class MobileViewport: ObservableObject {
    @Published var zoom: CGFloat = 1
    @Published var expansion: CGFloat = 0
    @Published var gestures = true
    @Published var showApplications = false
    var pointer = CGPoint(x: 0.5, y: 0.5)
    @Published var offset = CGPoint.zero
    @Published var media: CGSize = .zero
    @Published var hint: LocalizedStringKey?
    @Published private(set) var gestureEpoch: UInt64 = 0
    // Both surfaces target the same physical mouse. Only one may hold its button.
    fileprivate weak var dragOwner: MobileSurface.Coordinator?

    func endGesture() {
        dragOwner = nil
        gestureEpoch &+= 1
        hint = nil
    }

    func fit() {
        expansion = 0
        zoom = 1
        offset = .zero
    }

    func position(_ point: CGPoint, in viewport: CGSize) -> CGPoint? {
        let x = ob_remote_axis_v1(point.x, viewport.width, viewport.height, media.width,
                                  media.height, zoom, offset.x)
        let y = ob_remote_axis_v1(point.y, viewport.height, viewport.width, media.height,
                                  media.width, zoom, offset.y)
        guard x >= 0, y >= 0 else { return nil }
        return CGPoint(x: x, y: y)
    }

    func frameSearch(_ area: CGRect, in canvas: CGSize) {
        guard canvas.width > 0, canvas.height > 0, media.width > 0, media.height > 0 else { return }
        let fit = min(canvas.width / media.width, canvas.height / media.height)
        let scale = min(canvas.width / (area.width * media.width), canvas.height / (area.height * media.height))
        zoom = min(4, max(1, scale / fit))
        offset = CGPoint(x: (0.5 - area.midX) * media.width * fit * zoom,
                         y: (0.5 - area.midY) * media.height * fit * zoom)
    }

    func scale(by factor: CGFloat, anchor: CGPoint, viewport: CGSize) {
        transform(by: factor, from: anchor, to: anchor, viewport: viewport)
    }

    func shift(_ delta: CGPoint, viewport: CGSize) {
        transform(by: 1, from: .zero, to: delta, viewport: viewport)
    }

    /// Move the pixel under the old midpoint to the new midpoint, then constrain both axes once.
    func transform(by factor: CGFloat, from old: CGPoint, to new: CGPoint, viewport: CGSize) {
        guard factor.isFinite, factor > 0, zoom.isFinite, zoom > 0,
              old.x.isFinite, old.y.isFinite, new.x.isFinite, new.y.isFinite,
              viewport.width.isFinite, viewport.height.isFinite, viewport.width > 0, viewport.height > 0,
              media.width.isFinite, media.height.isFinite, media.width > 0, media.height > 0 else { return }
        let next = min(8, max(1, zoom * factor))
        let ratio = next / zoom
        let size = min(viewport.width / media.width, viewport.height / media.height) * next
        let limitX = max(0, (media.width * size - viewport.width) / 2)
        let limitY = max(0, (media.height * size - viewport.height) / 2)
        let x = new.x - viewport.width / 2 + (viewport.width / 2 + offset.x - old.x) * ratio
        let y = new.y - viewport.height / 2 + (viewport.height / 2 + offset.y - old.y) * ratio
        let pan = next == 1 ? CGPoint.zero : CGPoint(x: min(limitX, max(-limitX, x)), y: min(limitY, max(-limitY, y)))
        if next != zoom { zoom = next }
        if pan != offset { offset = pan }
    }

    func click(_ button: Int, session: RemoteSession) {
        guard dragOwner == nil, session.connected, session.controlling, session.padOnly || (media.width > 0 && media.height > 0) else { return }
        session.button(x: pointer.x, y: pointer.y, button: button, down: true)
        session.button(x: pointer.x, y: pointer.y, button: button, down: false)
    }
}

/// Attach one renderer to one track and detach it before reusing or dismissing the view.
@MainActor
struct MobileSurface: UIViewRepresentable {
    @ObservedObject var session: RemoteSession
    @ObservedObject var viewport: MobileViewport
    var pad = false

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeUIView(context: Context) -> SurfaceView {
        let canvas = SurfaceView()
        canvas.coordinator = context.coordinator
        canvas.isMultipleTouchEnabled = true
        canvas.isAccessibilityElement = true
        canvas.accessibilityIdentifier = pad ? "remote.pad" : "remote.video"
        canvas.accessibilityLabel = pad ? "触控板" : "远程画面"
        canvas.clipsToBounds = true
        if !pad { canvas.backgroundColor = .black }
        context.coordinator.install(in: canvas)
        return canvas
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        let coordinator = context.coordinator
        coordinator.owner = self
        view.synchronizeGestures()
        guard !pad else { return }
        #if ONEBOARD_REMOTE_UI_TESTS
        view.accessibilityValue = String(format: "zoom=%.3f,x=%.2f,y=%.2f,width=%.0f,height=%.0f",
                                         locale: Locale(identifier: "en_US_POSIX"),
                                         viewport.zoom, viewport.offset.x, viewport.offset.y,
                                         viewport.media.width, viewport.media.height)
        #else
        if viewport.media.width > 0 {
            view.accessibilityValue = "\(Int(viewport.media.width)) × \(Int(viewport.media.height))"
        } else { view.accessibilityValue = nil }
        #endif
        coordinator.attach(session.videoTrack, in: view)
        coordinator.syncMetalFrameRate(targetFPS: session.confirmedVideoFPS ?? session.videoFrameRate.rawValue)
        coordinator.video?.transform = CGAffineTransform(a: viewport.zoom, b: 0, c: 0, d: viewport.zoom,
                                                        tx: viewport.offset.x, ty: viewport.offset.y)
    }

    static func dismantleUIView(_ view: SurfaceView, coordinator: Coordinator) {
        view.coordinator = nil
        coordinator.stopMomentum()
        coordinator.endHorizontalScroll(cancelled: true)
        coordinator.detach()
        coordinator.endDrag()
    }

    /// Observe the whole touch sequence. A second finger cancels a hold even if neither finger moves.
    /// On the video, use a single pair sample for simultaneous pan and pinch, including view-only sessions.
    @MainActor
    final class SurfaceView: UIView {
        weak var coordinator: Coordinator?
        override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
        private(set) var peak = 0
        private var multiStart: (center: CGPoint, radius: CGFloat)?
        private var multiSent = false
        private(set) var startedOnImage = false
        private var epoch: UInt64 = 0
        private var installedEpoch: UInt64?
        private var heldGrant: UInt64?
        private weak var heldLink: RemoteLink?
        private var pair: (center: CGPoint, distance: CGFloat)?

        var current: Bool { coordinator?.owner.viewport.gestureEpoch == epoch }
        var authorized: Bool {
            guard current, let heldGrant, let heldLink, let session = coordinator?.owner.session else { return false }
            return session.connected && session.controlling && session.viewer === heldLink && heldLink.epoch == heldGrant
        }

        func beginSequence() {
            guard let owner = coordinator?.owner else { return }
            coordinator?.stopMomentum()
            epoch = owner.viewport.gestureEpoch
            heldLink = owner.session.connected && owner.session.controlling ? owner.session.viewer : nil
            heldGrant = heldLink?.epoch
        }

        func synchronizeGestures() {
            guard let coordinator, installedEpoch != coordinator.owner.viewport.gestureEpoch else { return }
            installedEpoch = coordinator.owner.viewport.gestureEpoch
            // Cancel even a pending single tap waiting for a possible second tap.
            heldGrant = nil
            pair = nil
            for recognizer in gestureRecognizers ?? [] where recognizer.isEnabled {
                recognizer.isEnabled = false
                recognizer.isEnabled = true
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let renderer = coordinator?.video else { return }
            // A transformed view's frame is undefined. Resize its unscaled bounds on rotation.
            renderer.bounds = CGRect(origin: .zero, size: bounds.size)
            renderer.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let coordinator else { return }
            let active = event?.touches(for: self) ?? touches
            let viewport = coordinator.owner.viewport
            if active.count == touches.count {
                peak = 0
                multiStart = nil
                multiSent = false
                pair = nil
                beginSequence()
                startedOnImage = active.count == 1 && active.first.map {
                    viewport.position($0.location(in: self), in: bounds.size) != nil
                } == true
            }
            if active.count > peak { multiStart = nil }
            peak = max(peak, active.count)
            if peak > 1 { coordinator.endDrag() }
            if peak >= 3 {
                coordinator.endHorizontalScroll(cancelled: true)
                coordinator.stopMomentum()
            }
            if peak >= 3 { samplePad(active) } else { samplePair(active) }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let active = event?.touches(for: self) else { return }
            if peak == 2 { samplePair(active) }
            else if peak >= 3 { samplePad(active) }
        }

        // Track the same set until the first lift. The two-finger scroll
        // recognizer may already have started before the third finger lands.
        private func samplePad(_ touches: Set<UITouch>) {
            guard !multiSent, authorized, let owner = coordinator?.owner, owner.pad,
                  owner.viewport.gestures, owner.viewport.dragOwner == nil,
                  touches.count == peak, (3...5).contains(peak) else { return }
            let points = touches.map { $0.location(in: self) }
            let n = CGFloat(peak)
            let center = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x / n, y: $0.y + $1.y / n) }
            let radius = points.reduce(CGFloat.zero) { $0 + hypot($1.x - center.x, $1.y - center.y) / n }
            guard let start = multiStart else { multiStart = (center, radius); return }
            let dx = center.x - start.center.x, dy = center.y - start.center.y
            guard owner.session.desktopControl,
                  let action = PadGesture.resolve(fingers: peak, dx: dx, dy: dy,
                                                  initial: start.radius, radius: radius) else { return }
            multiSent = true
            coordinator?.stopMomentum()
            switch action {
            case .launchpad:
                owner.session.openLaunchpad()
                owner.viewport.hint = "启动台"
            case .applications:
                owner.viewport.showApplications = true
            case .desktop(let command):
                owner.session.sendDesktopAction(command)
                owner.viewport.hint = LocalizedStringKey(command.title)
            }
            UISelectionFeedbackGenerator().selectionChanged()
        }

        private func samplePair(_ touches: Set<UITouch>) {
            guard peak == 2, touches.count == 2, current, let coordinator, !coordinator.owner.pad else { return }
            var iterator = touches.makeIterator()
            guard let a = iterator.next()?.location(in: self), let b = iterator.next()?.location(in: self) else { return }
            let center = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let distance = hypot(a.x - b.x, a.y - b.y)
            defer { pair = (center, distance) }
            guard let previous = pair, previous.distance >= 1, distance >= 1 else { return }
            let viewport = coordinator.owner.viewport
            let factor = distance / previous.distance
            viewport.transform(by: factor, from: previous.center, to: center, viewport: bounds.size)
            if viewport.zoom <= 1 { viewport.expansion = 0 }
            else if viewport.expansion < 1 || viewport.zoom < 1.75 {
                viewport.expansion = min(1, max(0, viewport.expansion + log(factor) / log(1.75)))
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            if multiSent && current { coordinator?.owner.viewport.hint = nil }
            if pair != nil, let viewport = coordinator?.owner.viewport {
                withAnimation(.easeOut(duration: 0.16)) {
                    viewport.expansion = viewport.expansion > 0.25 ? 1 : 0
                }
            }
            pair = nil
            coordinator?.endDrag()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            if multiSent && current { coordinator?.owner.viewport.hint = nil }
            pair = nil
            startedOnImage = false
            coordinator?.endDrag()
        }
    }

    @MainActor
    final class Coordinator: NSObject, RTCVideoViewDelegate {
        var owner: MobileSurface
        var video: RTCMTLVideoView?
        private var momentum: Task<Void, Never>?
        private var horizontalScroll = false
        private var momentumStarted = false
        func stopMomentum() {
            momentum?.cancel()
            momentum = nil
            if momentumStarted {
                momentumStarted = false
                if controls { owner.session.scroll(dx: 0, dy: 0, phase: .momentumEnded) }
            }
        }

        func endHorizontalScroll(cancelled: Bool) {
            guard horizontalScroll else { return }
            horizontalScroll = false
            if controls { owner.session.scroll(dx: 0, dy: 0, phase: cancelled ? .cancelled : .ended) }
        }
        private weak var externalWheel: UIPanGestureRecognizer?
        #if ONEBOARD_REMOTE_UI_TESTS && targetEnvironment(simulator)
        private var observedScrolls = 0
        private var hovering = false
        @objc private func observeHover(_ gesture: UIHoverGestureRecognizer) {
            hovering = gesture.state == .began || gesture.state == .changed
            gesture.view?.accessibilityValue = "hover=\(hovering ? 1 : 0),wheel=\(observedScrolls)"
        }
        #endif
        private var track: RTCVideoTrack?
        private var dragging = false
        private var dragEpoch: UInt64 = 0
        private var last = CGPoint.zero

        init(owner: MobileSurface) { self.owner = owner }

        func install(in view: UIView) {
            // A fast double tap can be coalesced by UIKit. Emit exactly two complete clicks
            // for the recognized pair, with no extra single-tap callback.
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            let double = UITapGestureRecognizer(target: self, action: #selector(tapped))
            double.numberOfTapsRequired = 2
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(dragged))
            hold.minimumPressDuration = 0.35
            hold.allowableMovement = 8
            let pan = UIPanGestureRecognizer(target: self, action: #selector(moved))
            pan.maximumNumberOfTouches = 1
            pan.require(toFail: hold)
            tap.require(toFail: double)
            for recognizer in [tap, double] {
                recognizer.require(toFail: hold)
                recognizer.require(toFail: pan)
            }
            [tap, double, hold, pan].forEach(view.addGestureRecognizer)
            if owner.pad {
                let context = UITapGestureRecognizer(target: self, action: #selector(rightClick))
                context.numberOfTouchesRequired = 2
                view.addGestureRecognizer(context)
                let second = UILongPressGestureRecognizer(target: self, action: #selector(dragged))
                second.numberOfTapsRequired = 1
                second.minimumPressDuration = 0.14
                second.allowableMovement = 12
                view.addGestureRecognizer(second)
                double.require(toFail: second)
                pan.require(toFail: second)
                let wheel = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
                wheel.minimumNumberOfTouches = 2
                wheel.maximumNumberOfTouches = 2
                view.addGestureRecognizer(wheel)
                let indirect = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
                indirect.allowedTouchTypes = []
                indirect.allowedScrollTypesMask = .all
                view.addGestureRecognizer(indirect)
                externalWheel = indirect
                #if ONEBOARD_REMOTE_UI_TESTS && targetEnvironment(simulator)
                view.accessibilityValue = "hover=0,wheel=0"
                view.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(observeHover)))
                #endif
                context.require(toFail: wheel)
            }
            for recognizer in view.gestureRecognizers ?? [] {
                recognizer.cancelsTouchesInView = false
                recognizer.delaysTouchesBegan = false
            }
        }

        func attach(_ newTrack: RTCVideoTrack?, in canvas: UIView) {
            guard newTrack !== track else { return }
            detach()
            guard let newTrack else { return }
            let renderer = RTCMTLVideoView(frame: canvas.bounds)
            renderer.isUserInteractionEnabled = false
            renderer.videoContentMode = .scaleAspectFit
            renderer.delegate = self
            canvas.insertSubview(renderer, at: 0)
            video = renderer
            track = newTrack
            canvas.setNeedsLayout()
            syncMetalFrameRate(targetFPS: owner.session.confirmedVideoFPS ?? owner.session.videoFrameRate.rawValue)
            newTrack.add(renderer)
        }

        func syncMetalFrameRate(targetFPS: Int) {
            guard let video, let metal = video.subviews.compactMap({ $0 as? MTKView }).first else { return }
            let screenMax = video.window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond
            let preferred = max(60, min(screenMax, targetFPS >= 90 ? 120 : 60))
            if metal.preferredFramesPerSecond != preferred {
                metal.preferredFramesPerSecond = preferred
            }
        }

        func detach() {
            if let video {
                video.delegate = nil
                track?.remove(video)
                video.removeFromSuperview()
            }
            video = nil
            track = nil
        }

        nonisolated func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
            let id = ObjectIdentifier(videoView as AnyObject)
            DispatchQueue.main.async { [weak self] in
                guard let self, let renderer = self.video, ObjectIdentifier(renderer) == id else { return }
                let viewport = self.owner.viewport
                guard size != viewport.media else { return }
                let old = viewport.media
                viewport.media = size
                self.owner.session.markFirstFrameDisplayed()
                if old.width == 0 || abs(old.width / max(1, old.height) - size.width / max(1, size.height)) > 0.02 {
                    self.endDrag()
                    viewport.endGesture()
                    self.owner.session.releaseAll()
                    viewport.fit()
                }
            }
        }

        private var controls: Bool {
            owner.session.connected && owner.session.controlling &&
            (owner.session.padOnly || (owner.viewport.media.width > 0 && owner.viewport.media.height > 0))
        }

        @objc private func rightClick(_ gesture: UITapGestureRecognizer) {
            guard controls, let view = gesture.view as? SurfaceView, view.authorized, view.peak == 2 else { return }
            owner.viewport.click(1, session: owner.session)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }

        @objc private func tapped(_ gesture: UITapGestureRecognizer) {
            guard controls, owner.viewport.dragOwner == nil,
                  let view = gesture.view as? SurfaceView, view.authorized, view.peak == 1 else { return }
            if !owner.pad {
                guard view.startedOnImage,
                      let point = owner.viewport.position(gesture.location(in: view), in: view.bounds.size)
                else { return }
                owner.viewport.pointer = point
            }
            for _ in 0..<gesture.numberOfTapsRequired {
                owner.viewport.click(0, session: owner.session)
            }
        }

        @objc private func moved(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view as? SurfaceView, view.current, view.peak == 1,
                  gesture.state != .cancelled, gesture.state != .failed else { return }
            let delta = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            if owner.pad {
                if controls, view.authorized, owner.viewport.dragOwner == nil { relative(delta, in: view.bounds.size) }
            } else {
                owner.viewport.shift(delta, viewport: view.bounds.size)
            }
        }

        private func relative(_ delta: CGPoint, in viewport: CGSize) {
            let old = owner.viewport.pointer
            let point = CGPoint(x: min(1, max(0, old.x + delta.x / max(160, viewport.width))),
                                y: min(1, max(0, old.y + delta.y / max(120, viewport.height))))
            owner.viewport.pointer = point
            owner.session.move(x: point.x, y: point.y)
        }

        @objc private func dragged(_ gesture: UIGestureRecognizer) {
            guard controls, let view = gesture.view as? SurfaceView, view.authorized,
                  view.peak == 1, owner.pad || view.startedOnImage else {
                endDrag()
                return
            }
            let location = gesture.location(in: view)
            if dragging && dragEpoch != owner.viewport.gestureEpoch {
                dragging = false
                return
            }
            if gesture.state == .began {
                guard owner.viewport.dragOwner == nil else { return }
                if !owner.pad {
                    guard let point = owner.viewport.position(location, in: view.bounds.size) else { return }
                    owner.viewport.pointer = point
                }
                dragging = true
                owner.viewport.dragOwner = self
                dragEpoch = owner.viewport.gestureEpoch
                last = location
                let point = owner.viewport.pointer
                owner.session.button(x: point.x, y: point.y, button: 0, down: true)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                owner.viewport.hint = "正在拖动"
            } else if gesture.state == .changed, dragging {
                if owner.pad {
                    relative(CGPoint(x: location.x - last.x, y: location.y - last.y), in: view.bounds.size)
                } else if let point = owner.viewport.position(location, in: view.bounds.size) {
                    owner.viewport.pointer = point
                    owner.session.move(x: point.x, y: point.y)
                } else {
                    endDrag()
                }
                last = location
            } else { endDrag() }
        }

        func endDrag() {
            guard dragging else { return }
            dragging = false
            guard dragEpoch == owner.viewport.gestureEpoch else { return }
            owner.viewport.dragOwner = nil
            owner.viewport.hint = nil
            let point = owner.viewport.pointer
            if controls { owner.session.button(x: point.x, y: point.y, button: 0, down: false) }
            else { owner.session.releaseAll() }
        }

        @objc private func scrolled(_ gesture: UIPanGestureRecognizer) {
            #if ONEBOARD_REMOTE_UI_TESTS && targetEnvironment(simulator)
            if gesture === externalWheel && gesture.state == .began {
                observedScrolls += 1
                gesture.view?.accessibilityValue = "hover=\(hovering ? 1 : 0),wheel=\(observedScrolls)"
            }
            #endif
            guard controls, owner.viewport.dragOwner == nil, let view = gesture.view as? SurfaceView,
                  gesture === externalWheel || (view.authorized && view.peak == 2) else {
                if gesture !== externalWheel && (gesture.view as? SurfaceView)?.authorized != true { horizontalScroll = false }
                if owner.viewport.dragOwner == nil { owner.viewport.hint = nil }
                return
            }
            let delta = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            if gesture.state == .began {
                if gesture !== externalWheel { horizontalScroll = abs(delta.x) > abs(delta.y) }
                owner.viewport.hint = "双指滚动"
                let point = owner.viewport.pointer
                owner.session.move(x: point.x, y: point.y)
            }
            if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
                owner.viewport.hint = nil
                let phased = gesture !== externalWheel && horizontalScroll
                if phased { endHorizontalScroll(cancelled: gesture.state != .ended) }
                if gesture.state == .ended, gesture !== externalWheel, view.peak == 2 {
                    var speed = gesture.velocity(in: view)
                    stopMomentum()
                    momentum = Task { [weak self, weak view] in
                        defer {
                            if !Task.isCancelled, let self {
                                if view?.authorized != true { self.momentumStarted = false }
                                self.stopMomentum()
                            }
                        }
                        for _ in 0..<32 {
                            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                            guard let self, view?.authorized == true, view?.peak == 2, self.controls,
                                  self.owner.viewport.dragOwner == nil,
                                  max(abs(speed.x), abs(speed.y)) > 32 else { return }
                            let phase: RemoteScrollPhase = phased ? (self.momentumStarted ? .momentumChanged : .momentumBegan) : .wheel
                            self.momentumStarted = phased
                            self.owner.session.scroll(dx: Int(speed.x * 0.016), dy: Int(speed.y * 0.016), phase: phase)
                            speed.x *= 0.87
                            speed.y *= 0.87
                        }
                    }
                }
            } else {
                let phase: RemoteScrollPhase = gesture !== externalWheel && horizontalScroll ?
                    (gesture.state == .began ? .began : .changed) : .wheel
                owner.session.scroll(dx: Int(delta.x.rounded()), dy: Int(delta.y.rounded()), phase: phase)
            }
        }
    }
}
