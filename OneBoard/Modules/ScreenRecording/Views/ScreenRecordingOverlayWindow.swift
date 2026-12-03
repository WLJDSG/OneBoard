import AppKit
import SwiftUI

private final class RecordingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private enum RecordingResizeHandle: CaseIterable {
    case topLeft, topCenter, topRight, middleRight, bottomRight, bottomCenter, bottomLeft, middleLeft

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .topCenter: return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .middleRight: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottomCenter: return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .middleLeft: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    func resizedRect(from start: CGRect, delta: CGSize, minSize: CGFloat = 40) -> CGRect {
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY

        switch self {
        case .topLeft:
            minX = min(maxX - minSize, start.minX + delta.width)
            minY = min(maxY - minSize, start.minY + delta.height)
        case .topCenter:
            minY = min(maxY - minSize, start.minY + delta.height)
        case .topRight:
            maxX = max(minX + minSize, start.maxX + delta.width)
            minY = min(maxY - minSize, start.minY + delta.height)
        case .middleRight:
            maxX = max(minX + minSize, start.maxX + delta.width)
        case .bottomRight:
            maxX = max(minX + minSize, start.maxX + delta.width)
            maxY = max(minY + minSize, start.maxY + delta.height)
        case .bottomCenter:
            maxY = max(minY + minSize, start.maxY + delta.height)
        case .bottomLeft:
            minX = min(maxX - minSize, start.minX + delta.width)
            maxY = max(minY + minSize, start.maxY + delta.height)
        case .middleLeft:
            minX = min(maxX - minSize, start.minX + delta.width)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

struct RecordingWindowCandidate: Equatable {
    let windowID: CGWindowID
    let frame: CGRect
}

@MainActor
final class ScreenRecordingOverlayController {
    static let shared = ScreenRecordingOverlayController()

    private var overlayPanels: [CGDirectDisplayID: NSPanel] = [:]
    private var screensByDisplayID: [CGDirectDisplayID: NSScreen] = [:]
    private var activeDisplayID: CGDirectDisplayID?
    private var controlBarPanel: NSPanel?
    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?
    private var activeScreen: NSScreen?

    private var activeOverlayPanel: NSPanel? {
        guard let activeDisplayID else { return overlayPanels.values.first }
        return overlayPanels[activeDisplayID]
    }

    private init() {}

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? CGMainDisplayID()
    }

    func toggleOrStart() {
        let engine = ScreenRecordingEngine.shared
        switch engine.state {
        case .recording:
            Task { await stopAndCleanup() }
        case .selecting, .preparing:
            cancelSelection()
        case .idle:
            beginSelection()
        case .finishing:
            break
        }
    }

    static func visibleWindowCandidates(on screen: NSScreen, excludingWindowIDs: Set<CGWindowID> = []) -> [RecordingWindowCandidate] {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return [RecordingWindowCandidate(windowID: 0, frame: screen.frame)]
        }
        let dockPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").map(\.processIdentifier))
        let screenFrames = NSScreen.screens.map(\.frame)
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        var result: [RecordingWindowCandidate] = []
        for info in rawList {
            if let pid = info[kCGWindowOwnerPID as String] as? pid_t, dockPIDs.contains(pid) { continue }
            let wid = (info[kCGWindowNumber as String] as? CGWindowID) ?? 0
            if wid != 0 && excludingWindowIDs.contains(wid) { continue }
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  layer >= 0, layer <= NSWindow.Level.screenSaver.rawValue else { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0 { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  cgRect.width >= 40, cgRect.height >= 40 else { continue }
            let appKitY = primaryMaxY - cgRect.maxY
            let appKitRect = CGRect(x: cgRect.minX, y: appKitY, width: cgRect.width, height: cgRect.height)
            if (layer == NSWindow.Level.statusBar.rawValue || layer == NSWindow.Level.mainMenu.rawValue),
               screenFrames.contains(where: { appKitRect.maxY >= $0.maxY - 1 && appKitRect.minY >= $0.maxY - 64 }) {
                continue
            }
            let clipped = appKitRect.intersection(screen.frame)
            guard !clipped.isNull, clipped.width >= 40, clipped.height >= 40 else { continue }
            result.append(RecordingWindowCandidate(windowID: wid, frame: clipped))
        }
        if result.last?.frame != screen.frame {
            result.append(RecordingWindowCandidate(windowID: 0, frame: screen.frame))
        }
        return result
    }

    static func hitWindowCandidate(at globalPoint: CGPoint, in candidates: [RecordingWindowCandidate]) -> RecordingWindowCandidate? {
        candidates.first { ScreenshotWindowCandidate.containsInclusive($0.frame, point: globalPoint) }
    }

    func beginSelection() {
        cancelSelection()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        RecordingAnnotationStore.shared.reset()
        ScreenRecordingEngine.shared.state = .selecting

        let mouseLocation = NSEvent.mouseLocation
        let initialScreen = screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main ?? screens[0]
        let initialDisplayID = Self.displayID(for: initialScreen)
        activeScreen = initialScreen
        activeDisplayID = initialDisplayID
        ScreenRecordingEngine.shared.config.screenDisplayID = initialDisplayID

        NSApp.activate(ignoringOtherApps: true)

        // 为每一块已连接的显示器创建全屏遮罩窗口，支持多屏同时遮罩与跨屏自由选区
        for screen in screens {
            let displayID = Self.displayID(for: screen)
            screensByDisplayID[displayID] = screen
            let candidates = Self.visibleWindowCandidates(on: screen)

            let panel = RecordingOverlayPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = NSWindow.Level(Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true

            let initialCandidate = screen.frame.contains(mouseLocation)
                ? Self.hitWindowCandidate(at: mouseLocation, in: candidates)
                : nil

            let canvas = ScreenRecordingSelectionView(
                displayID: displayID,
                screenFrame: screen.frame,
                candidates: candidates,
                initialHoveredCandidate: initialCandidate,
                onSelectionFinished: { [weak self] rect in
                    self?.didFinishSelection(rect, on: displayID)
                },
                onRegionChanged: { [weak self] rect in
                    self?.repositionControlBar(near: rect)
                }
            )
            panel.contentView = NSHostingView(rootView: canvas)
            if displayID == initialDisplayID {
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFrontRegardless()
            }
            overlayPanels[displayID] = panel
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Esc
                let store = RecordingAnnotationStore.shared
                if store.pendingTextPoint != nil {
                    store.cancelPendingText()
                    return nil
                }
                if ScreenRecordingEngine.shared.state.isRecording {
                    if store.isDrawingEnabled {
                        self.setDrawingEnabled(false)
                    } else {
                        Task { @MainActor in await self.stopAndCleanup() }
                    }
                    return nil
                }
                self.cancelSelection()
                return nil
            }
            return event
        }
    }

    private func didFinishSelection(_ rect: CGRect, on displayID: CGDirectDisplayID) {
        guard rect.width >= 20, rect.height >= 20 else {
            cancelSelection()
            return
        }
        activeDisplayID = displayID
        if let screen = screensByDisplayID[displayID] {
            activeScreen = screen
        }
        ScreenRecordingEngine.shared.config.screenDisplayID = displayID
        ScreenRecordingEngine.shared.config.region = rect
        ScreenRecordingEngine.shared.state = .preparing(rect)
        for (id, panel) in overlayPanels where id != displayID {
            panel.ignoresMouseEvents = true
        }
        showControlBar(near: rect)
    }

    private func repositionControlBar(near region: CGRect) {
        guard let panel = controlBarPanel, let screen = activeScreen ?? NSScreen.main else { return }
        panel.setFrame(controlBarFrame(near: region, on: screen), display: false)
    }

    private func controlBarFrame(near region: CGRect, on screen: NSScreen) -> NSRect {
        // 固定宽裕容器尺寸，避免录制切换或展开画笔条时 NSPanel 调整窗口大小导致闪烁
        let barWidth: CGFloat = 420
        let barHeight: CGFloat = 104
        var barX = region.midX - barWidth / 2
        barX = min(max(screen.frame.minX + 12, barX), screen.frame.maxX - barWidth - 12)
        var barY = region.minY - barHeight - 8
        if barY < screen.frame.minY + 12 {
            barY = min(screen.frame.maxY - barHeight - 8, region.maxY + 8)
        }
        return NSRect(x: barX, y: barY, width: barWidth, height: barHeight)
    }

    private func showControlBar(near region: CGRect) {
        controlBarPanel?.close()
        guard let screen = activeScreen ?? NSScreen.main else { return }

        let barFrame = controlBarFrame(near: region, on: screen)
        let panel = RecordingOverlayPanel(
            contentRect: barFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView = NSHostingView(
            rootView: ScreenRecordingControlBarView(
                onStart: { [weak self] in
                    Task { @MainActor in await self?.startRecording() }
                },
                onStop: { [weak self] in
                    Task { @MainActor in await self?.stopAndCleanup() }
                },
                onCancel: { [weak self] in
                    self?.cancelSelection()
                },
                onToggleDrawing: { [weak self] enabled in
                    self?.setDrawingEnabled(enabled)
                }
            )
        )
        panel.makeKeyAndOrderFront(nil)
        controlBarPanel = panel
    }

    private func setDrawingEnabled(_ enabled: Bool) {
        RecordingAnnotationStore.shared.isDrawingEnabled = enabled
        if !enabled {
            RecordingAnnotationStore.shared.cancelPendingText()
        }
        activeOverlayPanel?.ignoresMouseEvents = !enabled
        if enabled {
            activeOverlayPanel?.makeKeyAndOrderFront(nil)
            controlBarPanel?.orderFrontRegardless()
        }
    }

    private func startRecording() async {
        // 开始录制后关闭非目标显示器的遮罩，让用户在副屏自由操作；目标屏保留透明标注与点击波纹层
        for (id, panel) in overlayPanels where id != activeDisplayID {
            panel.close()
            overlayPanels.removeValue(forKey: id)
        }
        activeOverlayPanel?.ignoresMouseEvents = true
        // 仅排除控制条自身，保留目标屏 overlayPanel 以便标注与点击波纹真实录进视频
        var excluded: Set<Int> = []
        if let num = controlBarPanel?.windowNumber, num > 0 { excluded.insert(num) }

        await ScreenRecordingEngine.shared.startRecording(excludedWindowNumbers: excluded)
        if !ScreenRecordingEngine.shared.state.isRecording {
            cleanupWindows()
            return
        }
        if ScreenRecordingEngine.shared.config.showKeystrokes {
            KeystrokeOverlayMonitor.shared.startIfAuthorized()
        }
        installClickRippleMonitor()
    }

    private func installClickRippleMonitor() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let screen = self.activeScreen ?? NSScreen.main,
                      ScreenRecordingEngine.shared.state.isRecording,
                      !ScreenRecordingEngine.shared.isPaused,
                      !RecordingAnnotationStore.shared.isDrawingEnabled else {
                    return
                }
                let pt = NSEvent.mouseLocation
                if let bar = self.controlBarPanel, NSPointInRect(pt, bar.frame) { return }
                let region = ScreenRecordingEngine.shared.config.region
                guard region.contains(pt) else { return }
                let localPt = CGPoint(x: pt.x - screen.frame.minX, y: screen.frame.maxY - pt.y)
                RecordingAnnotationStore.shared.addRipple(at: localPt)
            }
        }
    }

    func stopAndCleanup() async {
        await ScreenRecordingEngine.shared.stopRecording()
        cleanupWindows()
    }

    func cancelSelection() {
        ScreenRecordingEngine.shared.cancel()
        cleanupWindows()
    }

    private func cleanupWindows() {
        KeystrokeOverlayMonitor.shared.stop()
        RecordingAnnotationStore.shared.reset()
        for panel in overlayPanels.values {
            panel.close()
        }
        overlayPanels.removeAll()
        screensByDisplayID.removeAll()
        activeDisplayID = nil
        activeScreen = nil
        controlBarPanel?.close()
        controlBarPanel = nil
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
    }
}

private struct ScreenRecordingSelectionView: View {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let candidates: [RecordingWindowCandidate]
    let initialHoveredCandidate: RecordingWindowCandidate?
    let onSelectionFinished: (CGRect) -> Void
    let onRegionChanged: (CGRect) -> Void

    @ObservedObject private var engine = ScreenRecordingEngine.shared
    @ObservedObject private var annStore = RecordingAnnotationStore.shared
    @ObservedObject private var keystrokeMonitor = KeystrokeOverlayMonitor.shared
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var resizeStartRect: CGRect?
    @State private var moveStartRect: CGRect?
    @State private var hoveredCandidate: RecordingWindowCandidate?
    @State private var pointerMonitor: Any?

    init(
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        candidates: [RecordingWindowCandidate],
        initialHoveredCandidate: RecordingWindowCandidate?,
        onSelectionFinished: @escaping (CGRect) -> Void,
        onRegionChanged: @escaping (CGRect) -> Void
    ) {
        self.displayID = displayID
        self.screenFrame = screenFrame
        self.candidates = candidates
        self.initialHoveredCandidate = initialHoveredCandidate
        self.onSelectionFinished = onSelectionFinished
        self.onRegionChanged = onRegionChanged
        _hoveredCandidate = State(initialValue: initialHoveredCandidate)
    }

    private var isTargetDisplay: Bool {
        engine.config.screenDisplayID == displayID
    }

    private var activeRectInView: CGRect? {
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

    private func toLocalRect(_ globalRect: CGRect) -> CGRect {
        let localY = screenFrame.maxY - globalRect.maxY
        return CGRect(x: globalRect.minX - screenFrame.minX, y: localY, width: globalRect.width, height: globalRect.height)
    }

    private func toGlobalRect(_ localRect: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.minX + localRect.minX,
            y: screenFrame.maxY - localRect.maxY,
            width: localRect.width,
            height: localRect.height
        )
    }

    private func applyLocalRect(_ localRect: CGRect) {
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
}

private struct RecordingAnnotationsCanvasView: View {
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

private struct RecordingAnnotationCanvasRepresentable: NSViewRepresentable {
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

    private func update(_ view: RecordingAnnotationNSView) {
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

private final class RecordingAnnotationNSView: NSView {
    var clipRect: CGRect = .zero
    var items: [RecordingAnnotationItem] = []
    var annotationsVisible: Bool = true
    var isDrawingEnabled: Bool = false
    var pendingTextPoint: CGPoint?
    weak var store: RecordingAnnotationStore?

    private var draftItem: RecordingAnnotationItem?
    private var startPoint: CGPoint = .zero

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

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(clipRect.minX, point.x), clipRect.maxX),
            y: min(max(clipRect.minY, point.y), clipRect.maxY)
        )
    }

    private func draw(item: RecordingAnnotationItem, in ctx: CGContext) {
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

    private func nsColor(for hex: String) -> NSColor {
        switch hex.uppercased() {
        case "#3B82F6": return NSColor(srgbRed: 0.23, green: 0.51, blue: 0.96, alpha: 1)
        case "#F59E0B": return NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1)
        case "#10B981": return NSColor(srgbRed: 0.06, green: 0.73, blue: 0.51, alpha: 1)
        default: return NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1)
        }
    }
}

private struct RecordingRipplePulseView: View {
    @State private var expanded = false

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

private struct ScreenRecordingControlBarView: View {
    @ObservedObject private var engine = ScreenRecordingEngine.shared
    @ObservedObject private var annStore = RecordingAnnotationStore.shared
    @ObservedObject private var keystrokeMonitor = KeystrokeOverlayMonitor.shared
    let onStart: () -> Void
    let onStop: () -> Void
    let onCancel: () -> Void
    let onToggleDrawing: (Bool) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)

            if engine.state.isRecording && annStore.isDrawingEnabled {
                annotationStrip
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            primaryHUD
        }
        .frame(width: 420, height: 104, alignment: .bottom)
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.16), value: annStore.isDrawingEnabled)
    }

    private var primaryHUD: some View {
        HStack(spacing: 4) {
            if engine.state.isRecording {
                HStack(spacing: 7) {
                    Circle()
                        .fill(engine.isPaused ? Color.orange : Color.red)
                        .frame(width: 7, height: 7)
                    Text(engine.formattedElapsed)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 6)

                hudDivider

                iconButton(
                    systemName: engine.isPaused ? "play.fill" : "pause.fill",
                    isOn: engine.isPaused,
                    help: engine.isPaused ? L10n.tr("继续录制") : L10n.tr("暂停录制")
                ) {
                    engine.togglePause()
                }

                iconButton(
                    systemName: "pencil.tip",
                    isOn: annStore.isDrawingEnabled,
                    help: L10n.tr("标注画笔")
                ) {
                    onToggleDrawing(!annStore.isDrawingEnabled)
                }

                iconButton(
                    systemName: "keyboard",
                    isOn: engine.config.showKeystrokes,
                    help: L10n.tr("按键回显")
                ) {
                    engine.config.showKeystrokes.toggle()
                    if engine.config.showKeystrokes {
                        KeystrokeOverlayMonitor.shared.startIfAuthorized()
                    } else {
                        KeystrokeOverlayMonitor.shared.stop()
                    }
                }

                hudDivider

                shutterButton(isRecording: true, action: onStop)
            } else {
                iconButton(systemName: "speaker.wave.2.fill", isOn: engine.config.captureSystemAudio, help: L10n.tr("系统音频")) {
                    engine.config.captureSystemAudio.toggle()
                }
                iconButton(systemName: "mic.fill", isOn: engine.config.captureMicrophone, help: L10n.tr("麦克风")) {
                    engine.config.captureMicrophone.toggle()
                }
                iconButton(systemName: "keyboard", isOn: engine.config.showKeystrokes, help: L10n.tr("按键回显")) {
                    engine.config.showKeystrokes.toggle()
                }

                hudDivider

                HStack(spacing: 2) {
                    fpsSegment(30)
                    fpsSegment(60)
                }
                .padding(2)
                .background(.white.opacity(0.07), in: Capsule())

                hudDivider

                shutterButton(isRecording: false, action: onStart)

                iconButton(systemName: "xmark", isOn: false, help: L10n.tr("取消")) {
                    onCancel()
                }
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 44)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(white: 0.09).opacity(0.62))
        )
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.36), radius: 16, y: 6)
    }

    private var annotationStrip: some View {
        HStack(spacing: 3) {
            drawToolButton(.pen, systemName: "pencil.tip", help: "画笔")
            drawToolButton(.arrow, systemName: "arrow.up.right", help: "箭头")
            drawToolButton(.rectangle, systemName: "rectangle", help: "矩形")
            drawToolButton(.text, systemName: "textformat", help: "文字")

            hudDivider

            ForEach(RecordingAnnotationStore.colorSwatches, id: \.self) { hex in
                let selected = annStore.activeColorHex == hex
                Button {
                    annStore.activeColorHex = hex
                } label: {
                    Circle()
                        .fill(RecordingAnnotationItem(tool: .pen, colorHex: hex).swiftUIColor)
                        .frame(width: 14, height: 14)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white, lineWidth: selected ? 2 : 0)
                                .padding(-2)
                        )
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }

            hudDivider

            iconButton(systemName: "arrow.uturn.backward", isOn: false, help: L10n.tr("撤销")) {
                annStore.undo()
            }
            iconButton(
                systemName: annStore.annotationsVisible ? "eye" : "eye.slash",
                isOn: !annStore.annotationsVisible,
                help: annStore.annotationsVisible ? L10n.tr("隐藏全部标注") : L10n.tr("显示全部标注")
            ) {
                annStore.toggleVisibility()
            }
            iconButton(systemName: "trash", isOn: false, help: L10n.tr("清空标注")) {
                annStore.clear()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(white: 0.09).opacity(0.65))
        )
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
    }

    private var hudDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 3)
    }

    private func drawToolButton(_ tool: RecordingStrokeTool, systemName: String, help: String) -> some View {
        iconButton(systemName: systemName, isOn: annStore.activeTool == tool, help: L10n.tr(help)) {
            annStore.activeTool = tool
            if tool != .text {
                annStore.cancelPendingText()
            }
        }
    }

    private func iconButton(systemName: String, isOn: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isOn ? Color(red: 0.58, green: 0.77, blue: 1.0) : .white.opacity(0.76))
                .frame(width: 30, height: 30)
                .background(isOn ? FeaturePalette.accent.opacity(0.24) : Color.clear, in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func shutterButton(isRecording: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(.white.opacity(0.12))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.86), lineWidth: 1.5))
                    .frame(width: 30, height: 30)
                RoundedRectangle(cornerRadius: isRecording ? 3 : 9, style: .continuous)
                    .fill(Color(red: 1.0, green: 0.23, blue: 0.19))
                    .frame(width: isRecording ? 11 : 18, height: isRecording ? 11 : 18)
            }
        }
        .buttonStyle(.plain)
        .help(isRecording ? L10n.tr("停止录制") : L10n.tr("开始录制"))
    }

    private func fpsSegment(_ value: Int) -> some View {
        let selected = engine.config.fps == value
        return Button {
            engine.config.fps = value
        } label: {
            Text(value == 60 ? "60 fps" : "30")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(selected ? .white : .white.opacity(0.58))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(selected ? .white.opacity(0.18) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
