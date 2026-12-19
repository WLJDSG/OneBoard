import AppKit
import SwiftUI

struct ScreenRecordingSelectionView: View {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let candidates: [RecordingWindowCandidate]
    let initialHoveredCandidate: RecordingWindowCandidate?
    let onStartGuide: () -> Void
    let onSelectionFinished: (CGRect) -> Void
    let onRegionChanged: (CGRect) -> Void

    @ObservedObject var engine = ScreenRecordingEngine.shared
    @ObservedObject var annStore = RecordingAnnotationStore.shared
    @ObservedObject var keystrokeMonitor = KeystrokeOverlayMonitor.shared
    @State var dragStart: CGPoint?
    @State var dragCurrent: CGPoint?
    @State var resizeStartRect: CGRect?
    @State var moveStartRect: CGRect?
    @State var hoveredCandidate: RecordingWindowCandidate?
    @State var pointerMonitor: Any?

    init(
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        candidates: [RecordingWindowCandidate],
        initialHoveredCandidate: RecordingWindowCandidate?,
        onStartGuide: @escaping () -> Void,
        onSelectionFinished: @escaping (CGRect) -> Void,
        onRegionChanged: @escaping (CGRect) -> Void
    ) {
        self.displayID = displayID
        self.screenFrame = screenFrame
        self.candidates = candidates
        self.initialHoveredCandidate = initialHoveredCandidate
        self.onStartGuide = onStartGuide
        self.onSelectionFinished = onSelectionFinished
        self.onRegionChanged = onRegionChanged
        _hoveredCandidate = State(initialValue: initialHoveredCandidate)
    }

    var isTargetDisplay: Bool {
        engine.config.screenDisplayID == displayID
    }

    var activeRectInView: CGRect? {
        switch engine.state {
        case .selecting:
            if let start = dragStart, let current = dragCurrent {
                return CGRect(
                    x: min(start.x, current.x),
                    y: min(start.y, current.y),
                    width: abs(current.x - start.x),
                    height: abs(current.y - start.y)
                )
            }
            if let cand = hoveredCandidate {
                return toLocalRect(cand.frame)
            }
            return nil
        case .preparing, .recording:
            guard isTargetDisplay else { return nil }
            return toLocalRect(engine.config.region)
        default:
            return nil
        }
    }

    func toLocalRect(_ globalRect: CGRect) -> CGRect {
        let localY = screenFrame.maxY - globalRect.maxY
        return CGRect(x: globalRect.minX - screenFrame.minX, y: localY, width: globalRect.width, height: globalRect.height)
    }

    func toGlobalRect(_ localRect: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.minX + localRect.minX,
            y: screenFrame.maxY - localRect.maxY,
            width: localRect.width,
            height: localRect.height
        )
    }

    func applyLocalRect(_ localRect: CGRect) {
        let clamped = CGRect(
            x: max(0, min(screenFrame.width - 40, localRect.minX)),
            y: max(0, min(screenFrame.height - 40, localRect.minY)),
            width: max(40, min(screenFrame.width - localRect.minX, localRect.width)),
            height: max(40, min(screenFrame.height - localRect.minY, localRect.height))
        )
        let global = toGlobalRect(clamped)
        engine.config.region = global
        engine.state = .preparing(global)
        onRegionChanged(global)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                let full = Path(CGRect(origin: .zero, size: size))
                context.fill(full, with: .color(Color.black.opacity(engine.state.isRecording ? 0.34 : 0.40)))
                if let rect = activeRectInView {
                    context.blendMode = .clear
                    context.fill(Path(rect), with: .color(.black))
                }
            }
            .allowsHitTesting(false)

            if let rect = activeRectInView {
                // macOS 原生风格细白线选区边框（录制中与准备态统一，无红色方框）
                Rectangle()
                    .strokeBorder(
                        (hoveredCandidate != nil && !engine.state.isRecording && dragStart == nil)
                            ? Color(red: 0.58, green: 0.77, blue: 1.0)
                            : Color.white.opacity(0.90),
                        lineWidth: 1.5
                    )
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)

                if case .preparing = engine.state {
                    // 独立左上角分辨率胶囊，固定单行不换行
                    Text("\(Int(rect.width)) × \(Int(rect.height))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                                .overlay(Color.black.opacity(0.45))
                        )
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
                        .position(x: min(screenFrame.width - 56, max(56, rect.minX + 46)), y: max(18, rect.minY - 16))
                        .allowsHitTesting(false)

                    Rectangle()
                        .fill(Color.white.opacity(0.001))
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .gesture(
                            DragGesture(minimumDistance: 2)
                                .onChanged { value in
                                    let base = moveStartRect ?? rect
                                    if moveStartRect == nil { moveStartRect = rect }
                                    applyLocalRect(base.offsetBy(dx: value.translation.width, dy: value.translation.height))
                                }
                                .onEnded { _ in moveStartRect = nil }
                        )

                    ForEach(RecordingResizeHandle.allCases, id: \.self) { handle in
                        let pt = handle.point(in: rect)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.42), lineWidth: 1.2))
                            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                            .position(pt)
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { value in
                                        let base = resizeStartRect ?? rect
                                        if resizeStartRect == nil { resizeStartRect = rect }
                                        applyLocalRect(handle.resizedRect(from: base, delta: value.translation))
                                    }
                                    .onEnded { _ in resizeStartRect = nil }
                            )
                    }
                }

                // 录制期标注层与点击波纹（仅在选区内渲染）
                if engine.state.isRecording {
                    RecordingAnnotationsCanvasView(
                        clipRect: rect,
                        store: annStore
                    )

                    if engine.config.showKeystrokes && !keystrokeMonitor.badges.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(keystrokeMonitor.badges) { badge in
                                Text(badge.displayText)
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.72), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                            }
                        }
                        .position(x: rect.midX, y: max(rect.minY + 24, rect.maxY - 28))
                        .allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard case .selecting = engine.state else { return }
                    let dist = hypot(value.translation.width, value.translation.height)
                    if dist >= 4 {
                        dragStart = value.startLocation
                        dragCurrent = value.location
                    }
                }
                .onEnded { value in
                    guard case .selecting = engine.state else { return }
                    let dist = hypot(value.translation.width, value.translation.height)
                    if dist < 4, let cand = hoveredCandidate {
                        onSelectionFinished(cand.frame)
                        return
                    }
                    let localRect = CGRect(
                        x: min(value.startLocation.x, value.location.x),
                        y: min(value.startLocation.y, value.location.y),
                        width: abs(value.location.x - value.startLocation.x),
                        height: abs(value.location.y - value.startLocation.y)
                    )
                    onSelectionFinished(toGlobalRect(localRect))
                }
        )
        // 放在零距离选区手势外，按钮点击不能同时选中下面的窗口。
        .overlay(alignment: .top) {
            if case .selecting = engine.state, dragStart == nil {
                recordingChoice
                    .padding(.top, max(44, (NSScreen.screens.first {
                        ScreenRecordingOverlayController.displayID(for: $0) == displayID
                    }?.safeAreaInsets.top ?? 0) + 12))
            }
        }
        .onAppear {
            hoveredCandidate = ScreenRecordingOverlayController.hitWindowCandidate(at: NSEvent.mouseLocation, in: candidates)
            pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
                guard case .selecting = engine.state, dragStart == nil else { return event }
                let pt = NSEvent.mouseLocation
                hoveredCandidate = ScreenRecordingOverlayController.hitWindowCandidate(at: pt, in: candidates)
                return event
            }
        }
        .onDisappear {
            if let pointerMonitor {
                NSEvent.removeMonitor(pointerMonitor)
                self.pointerMonitor = nil
            }
        }
    }

    private var recordingChoice: some View {
        HStack(spacing: 14) {
            Label(L10n.tr("拖选区域或点选窗口录制视频"), systemImage: "rectangle.dashed")
                .font(.system(size: 12))
            Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 22)
            Button(action: onStartGuide) {
                Label(L10n.tr("录制操作指南"), systemImage: "list.number")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Color(red: 0.43, green: 0.76, blue: 0.69), in: Capsule())
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
            .help(L10n.tr("每次点击截取所在屏幕，自动标注点击位置"))
        }
        .foregroundStyle(.white)
        .padding(.leading, 18).padding(.trailing, 8).frame(height: 46)
        .background(Color(white: 0.13), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.7))
    }
}

struct RecordingAnnotationsCanvasView: View {
    let clipRect: CGRect
    @ObservedObject var store: RecordingAnnotationStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            RecordingAnnotationCanvasRepresentable(
                clipRect: clipRect,
                items: store.items,
                annotationsVisible: store.annotationsVisible,
                isDrawingEnabled: store.isDrawingEnabled,
                pendingTextPoint: store.pendingTextPoint,
                store: store
            )
            .allowsHitTesting(store.isDrawingEnabled)

            if store.annotationsVisible {
                ForEach(store.items.filter { $0.tool == .text }) { item in
                    Text(item.text)
                        .font(.system(size: item.fontSize, weight: .semibold))
                        .foregroundStyle(item.swiftUIColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .position(item.origin)
                        .allowsHitTesting(false)
                }
            }

            // 鼠标点击扩散波纹
            ForEach(store.ripples) { ripple in
                RecordingRipplePulseView()
                    .position(ripple.point)
                    .allowsHitTesting(false)
            }

            if store.isDrawingEnabled, let textPoint = store.pendingTextPoint {
                HStack(spacing: 6) {
                    TextField(L10n.tr("输入标注文字…"), text: $store.pendingTextDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 170)
                        .onSubmit { store.commitPendingText() }

                    Button {
                        store.commitPendingText()
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(FeaturePalette.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                        .overlay(Color.black.opacity(0.60))
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8))
                .position(
                    x: min(clipRect.maxX - 110, max(clipRect.minX + 110, textPoint.x)),
                    y: min(clipRect.maxY - 24, max(clipRect.minY + 24, textPoint.y))
                )
            }
        }
        .clipShape(Path(clipRect))
    }
}

struct RecordingAnnotationCanvasRepresentable: NSViewRepresentable {
    let clipRect: CGRect
    let items: [RecordingAnnotationItem]
    let annotationsVisible: Bool
    let isDrawingEnabled: Bool
    let pendingTextPoint: CGPoint?
    let store: RecordingAnnotationStore

    func makeNSView(context: Context) -> RecordingAnnotationNSView {
        let view = RecordingAnnotationNSView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: RecordingAnnotationNSView, context: Context) {
        update(nsView)
    }

    func update(_ view: RecordingAnnotationNSView) {
        let needsRedraw = view.clipRect != clipRect
            || view.items != items
            || view.annotationsVisible != annotationsVisible
        view.clipRect = clipRect
        view.items = items
        view.annotationsVisible = annotationsVisible
        view.isDrawingEnabled = isDrawingEnabled
        view.pendingTextPoint = pendingTextPoint
        view.store = store
        if needsRedraw {
            view.needsDisplay = true
        }
    }
}

final class RecordingAnnotationNSView: NSView {
    var clipRect: CGRect = .zero
    var items: [RecordingAnnotationItem] = []
    var annotationsVisible: Bool = true
    var isDrawingEnabled: Bool = false
    var pendingTextPoint: CGPoint?
    weak var store: RecordingAnnotationStore?

    var draftItem: RecordingAnnotationItem?
    var startPoint: CGPoint = .zero

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isDrawingEnabled, clipRect.contains(point) else { return nil }
        if let textPoint = pendingTextPoint {
            let cx = min(clipRect.maxX - 110, max(clipRect.minX + 110, textPoint.x))
            let cy = min(clipRect.maxY - 24, max(clipRect.minY + 24, textPoint.y))
            let pillRect = CGRect(x: cx - 120, y: cy - 26, width: 240, height: 52)
            if pillRect.contains(point) { return nil }
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard let store, isDrawingEnabled else { return }
        let pt = clamped(convert(event.locationInWindow, from: nil))
        if store.activeTool == .text {
            store.pendingTextPoint = pt
            store.pendingTextDraft = ""
            return
        }
        startPoint = pt
        draftItem = RecordingAnnotationItem(
            tool: store.activeTool,
            colorHex: store.activeColorHex,
            points: [pt, pt]
        )
        setNeedsDisplay(clipRect)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var draft = draftItem else { return }
        let pt = clamped(convert(event.locationInWindow, from: nil))
        if draft.tool == .pen {
            if let last = draft.points.last, hypot(pt.x - last.x, pt.y - last.y) < 1.2 {
                return
            }
            draft.points.append(pt)
        } else {
            draft.points = [startPoint, pt]
        }
        draftItem = draft
        setNeedsDisplay(clipRect)
    }

    override func mouseUp(with event: NSEvent) {
        guard let finished = draftItem else { return }
        draftItem = nil
        store?.items.append(finished)
        store?.annotationsVisible = true
        setNeedsDisplay(clipRect)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard annotationsVisible, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: clipRect)
        for item in items where item.tool != .text {
            draw(item: item, in: ctx)
        }
        if let draft = draftItem {
            draw(item: draft, in: ctx)
        }
        ctx.restoreGState()
    }

    func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(clipRect.minX, point.x), clipRect.maxX),
            y: min(max(clipRect.minY, point.y), clipRect.maxY)
        )
    }

    func draw(item: RecordingAnnotationItem, in ctx: CGContext) {
        let color = nsColor(for: item.colorHex).cgColor
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch item.tool {
        case .pen:
            guard item.points.count >= 2 else { return }
            ctx.setLineWidth(3)
            ctx.beginPath()
            ctx.move(to: item.points[0])
            for pt in item.points.dropFirst() {
                ctx.addLine(to: pt)
            }
            ctx.strokePath()
        case .rectangle:
            guard let start = item.points.first, let end = item.points.last else { return }
            let rect = CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            )
            let path = CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.setLineWidth(2.8)
            ctx.addPath(path)
            ctx.strokePath()
        case .arrow:
            guard let start = item.points.first, let end = item.points.last else { return }
            ctx.setLineWidth(3)
            ctx.beginPath()
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()

            let angle = atan2(end.y - start.y, end.x - start.x)
            let headLen: CGFloat = 13
            let p1 = CGPoint(x: end.x - headLen * cos(angle - .pi / 6), y: end.y - headLen * sin(angle - .pi / 6))
            let p2 = CGPoint(x: end.x - headLen * cos(angle + .pi / 6), y: end.y - headLen * sin(angle + .pi / 6))
            ctx.beginPath()
            ctx.move(to: end)
            ctx.addLine(to: p1)
            ctx.addLine(to: p2)
            ctx.closePath()
            ctx.fillPath()
        case .text:
            break
        }
    }

    func nsColor(for hex: String) -> NSColor {
        switch hex.uppercased() {
        case "#3B82F6": return NSColor(srgbRed: 0.23, green: 0.51, blue: 0.96, alpha: 1)
        case "#F59E0B": return NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1)
        case "#10B981": return NSColor(srgbRed: 0.06, green: 0.73, blue: 0.51, alpha: 1)
        default: return NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1)
        }
    }
}

struct RecordingRipplePulseView: View {
    @State var expanded = false

    var body: some View {
        Circle()
            .strokeBorder(Color(red: 0.38, green: 0.65, blue: 0.98).opacity(expanded ? 0 : 0.92), lineWidth: 2)
            .background(Circle().fill(Color.blue.opacity(expanded ? 0 : 0.14)))
            .frame(width: expanded ? 48 : 14, height: expanded ? 48 : 14)
            .onAppear {
                withAnimation(.easeOut(duration: 0.52)) {
                    expanded = true
                }
            }
    }
}

