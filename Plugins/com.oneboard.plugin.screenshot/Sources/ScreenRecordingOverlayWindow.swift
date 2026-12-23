import AppKit
import SwiftUI

final class RecordingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum RecordingResizeHandle: CaseIterable {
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

    var overlayPanels: [CGDirectDisplayID: NSPanel] = [:]
    var screensByDisplayID: [CGDirectDisplayID: NSScreen] = [:]
    var activeDisplayID: CGDirectDisplayID?
    var controlBarPanel: NSPanel?
    var localKeyMonitor: Any?
    var globalClickMonitor: Any?
    var activeScreen: NSScreen?

    var activeOverlayPanel: NSPanel? {
        guard let activeDisplayID else { return overlayPanels.values.first }
        return overlayPanels[activeDisplayID]
    }
    private var previousExternalApplication: NSRunningApplication?

    init() {}

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? CGMainDisplayID()
    }

    func toggleOrStart() {
        if StepGuideRecorder.shared.isRecording {
            StepGuideRecorder.shared.stopRecordingAndOpenEditor()
            return
        }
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
        cancelSelection(restoreFocus: false)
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

        previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        PluginAuxiliaryWindowFocus.postWillActivate()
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
                onStartGuide: { [weak self] in
                    guard let self, case .selecting = ScreenRecordingEngine.shared.state else { return }
                    self.cancelSelection()
                    StepGuideRecorder.shared.startRecording()
                },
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

    func didFinishSelection(_ rect: CGRect, on displayID: CGDirectDisplayID) {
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

    func repositionControlBar(near region: CGRect) {
        guard let panel = controlBarPanel, let screen = activeScreen ?? NSScreen.main else { return }
        panel.setFrame(controlBarFrame(near: region, on: screen), display: false)
    }

    func controlBarFrame(near region: CGRect, on screen: NSScreen) -> NSRect {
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

    func showControlBar(near region: CGRect) {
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

    func setDrawingEnabled(_ enabled: Bool) {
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

    func startRecording() async {
        // 开始录制后关闭非目标显示器的遮罩，让用户在副屏自由操作；目标屏保留透明标注与点击波纹层
        for (id, panel) in overlayPanels where id != activeDisplayID {
            panel.close()
            overlayPanels.removeValue(forKey: id)
        }
        activeOverlayPanel?.ignoresMouseEvents = true
        // 仅排除控制条自身，保留目标屏 overlayPanel 以便标注与点击波纹真实录进视频
        var excluded: Set<Int> = []
        if let num = controlBarPanel?.windowNumber, num > 0 { excluded.insert(num) }

        let generation = ScreenRecordingEngine.shared.sessionGeneration
        await ScreenRecordingEngine.shared.startRecording(excludedWindowNumbers: excluded)
        guard generation == ScreenRecordingEngine.shared.sessionGeneration else { return }
        if !ScreenRecordingEngine.shared.state.isRecording {
            cleanupWindows()
            return
        }
        if ScreenRecordingEngine.shared.config.showKeystrokes {
            KeystrokeOverlayMonitor.shared.startIfAuthorized()
        }
        installClickRippleMonitor()
    }

    func installClickRippleMonitor() {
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

    func cancelSelection(restoreFocus: Bool = true) {
        let hadPanels = !overlayPanels.isEmpty || controlBarPanel != nil
        let previous = previousExternalApplication
        previousExternalApplication = nil
        ScreenRecordingEngine.shared.cancel()
        cleanupWindows()
        if hadPanels {
            PluginAuxiliaryWindowFocus.postDidClose(restoreFocus: restoreFocus, previous: previous)
        }
    }

    func cleanupWindows() {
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

