import AppKit
import SwiftUI

/// 滚轮每次一月；触控板每个手势一月，惯性事件不继续翻页。
struct CalendarMonthScrollState {
    private var accumulated: CGFloat = 0
    private var didMove = false
    private var lastTimestamp: TimeInterval = -.infinity

    mutating func monthOffset(deltaX: CGFloat, deltaY: CGFloat, precise: Bool,
                              phase: NSEvent.Phase, momentum: NSEvent.Phase,
                              timestamp: TimeInterval) -> Int? {
        guard momentum.isEmpty else { return nil }
        if phase.contains(.began) || (phase.isEmpty && timestamp - lastTimestamp > 0.25) {
            accumulated = 0
            didMove = false
        }
        lastTimestamp = timestamp
        if phase.contains(.ended) || phase.contains(.cancelled) { return nil }
        guard abs(deltaY) > abs(deltaX), deltaY != 0 else { return nil }
        if !precise { return deltaY > 0 ? -1 : 1 }
        guard !didMove else { return nil }
        accumulated += deltaY
        guard abs(accumulated) >= 12 else { return nil }
        didMove = true
        return accumulated > 0 ? -1 : 1
    }
}

struct CalendarMonthScrollView: NSViewRepresentable {
    let onMove: (Int) -> Void
    var onDragChanged: ((CGFloat) -> Void)? = nil
    var onDragEnded: ((CGFloat) -> Void)? = nil

    func makeNSView(context: Context) -> ScrollRegion {
        ScrollRegion(onMove: onMove, onDragChanged: onDragChanged, onDragEnded: onDragEnded)
    }

    func updateNSView(_ view: ScrollRegion, context: Context) {
        view.onMove = onMove
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
    }

    final class ScrollRegion: NSView {
        var onMove: (Int) -> Void
        var onDragChanged: ((CGFloat) -> Void)?
        var onDragEnded: ((CGFloat) -> Void)?
        private var monitor: Any?
        private var state = CalendarMonthScrollState()
        private var verticalDragOffset: CGFloat = 0
        private var isTrackingGesture = false

        init(onMove: @escaping (Int) -> Void,
             onDragChanged: ((CGFloat) -> Void)? = nil,
             onDragEnded: ((CGFloat) -> Void)? = nil) {
            self.onMove = onMove
            self.onDragChanged = onDragChanged
            self.onDragEnded = onDragEnded
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            state = CalendarMonthScrollState()
            verticalDragOffset = 0
            isTrackingGesture = false
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }

                // 触控板精确手势：支持实时跟手纵向位移，忽略惯性阶段避免连翻多月。
                if event.hasPreciseScrollingDeltas, event.phase != [] || event.momentumPhase != [] {
                    if !event.momentumPhase.isEmpty {
                        return nil
                    }
                    if event.phase.contains(.began) {
                        self.isTrackingGesture = true
                        self.verticalDragOffset = 0
                    }
                    if event.phase.contains(.changed) || event.phase.contains(.began) {
                        guard abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) || self.isTrackingGesture else {
                            return event
                        }
                        self.isTrackingGesture = true
                        self.verticalDragOffset += event.scrollingDeltaY
                        self.onDragChanged?(self.verticalDragOffset)
                        return nil
                    }
                    if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                        if self.isTrackingGesture {
                            let finalOffset = self.verticalDragOffset
                            self.verticalDragOffset = 0
                            self.isTrackingGesture = false
                            self.onDragEnded?(finalOffset)
                        }
                        return nil
                    }
                    return nil
                }

                // 离散鼠标滚轮
                if let offset = self.state.monthOffset(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                                                      precise: event.hasPreciseScrollingDeltas, phase: event.phase,
                                                      momentum: event.momentumPhase, timestamp: event.timestamp) {
                    self.onMove(offset)
                }
                return nil
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
