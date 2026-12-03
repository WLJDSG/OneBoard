import AppKit
import AVFoundation
import AVKit
import SwiftUI

struct AcrylicVisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

struct HorizontalWheelScrollMath {
    static func nextTargetX(
        currentX: CGFloat,
        currentTargetX: CGFloat,
        hasActiveAnimation: Bool,
        deltaX: CGFloat,
        maxX: CGFloat
    ) -> CGFloat {
        let clampedMax = max(0, maxX)
        let base: CGFloat
        if hasActiveAnimation {
            let remaining = currentTargetX - currentX
            let sameDirection = (remaining > 0 && deltaX > 0) || (remaining < 0 && deltaX < 0)
            base = sameDirection ? currentTargetX : currentX
        } else {
            base = currentX
        }
        return min(clampedMax, max(0, base + deltaX))
    }

    static func step(
        currentX: CGFloat,
        targetX: CGFloat,
        dt: TimeInterval,
        tau: TimeInterval = 0.065
    ) -> (x: CGFloat, finished: Bool) {
        let clampedDt = max(0, min(dt, 0.05))
        let alpha = 1.0 - exp(-clampedDt / max(0.001, tau))
        let next = currentX + (targetX - currentX) * CGFloat(alpha)
        if abs(targetX - next) < 0.5 {
            return (targetX, true)
        }
        return (next, false)
    }
}

@MainActor
final class HorizontalWheelScrollMonitor {
    private var eventMonitor: Any?
    private let controller: HorizontalWheelScrollController

    fileprivate init(eventMonitor: Any?, controller: HorizontalWheelScrollController) {
        self.eventMonitor = eventMonitor
        self.controller = controller
    }

    func cancelAnimation() {
        controller.cancelAnimation()
    }

    func invalidate() {
        controller.cancelAnimation()
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}

@MainActor
private final class HorizontalWheelScrollController {
    private weak var panel: NSPanel?
    private weak var cachedScrollView: NSScrollView?
    private var targetX: CGFloat = 0
    private var lastTickTime: CFTimeInterval = 0
    private var timer: Timer?
    private var isAnimating = false
    private let onDiscreteScrollActivityChanged: ((Bool) -> Void)?

    init(panel: NSPanel, onDiscreteScrollActivityChanged: ((Bool) -> Void)?) {
        self.panel = panel
        self.onDiscreteScrollActivityChanged = onDiscreteScrollActivityChanged
    }

    func handleScrollEvent(_ event: NSEvent) -> NSEvent? {
        guard let panel, panel.isVisible, event.window === panel else { return event }
        if abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) {
            cancelAnimation()
            return event
        }
        guard let scrollView = resolveScrollView() else { return event }
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        let clip = scrollView.contentView
        let docWidth = scrollView.documentView?.bounds.width ?? 0
        let maxX = max(0, docWidth - clip.bounds.width)
        guard maxX > 0 else {
            cancelAnimation()
            return event
        }

        if event.hasPreciseScrollingDeltas {
            cancelAnimation()
            var origin = clip.bounds.origin
            origin.x = min(maxX, max(0, origin.x - event.scrollingDeltaY))
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
            return nil
        }

        let delta = -event.scrollingDeltaY * 28
        let currentX = clip.bounds.origin.x
        targetX = HorizontalWheelScrollMath.nextTargetX(
            currentX: currentX,
            currentTargetX: targetX,
            hasActiveAnimation: isAnimating,
            deltaX: delta,
            maxX: maxX
        )

        if !isAnimating {
            isAnimating = true
            lastTickTime = CACurrentMediaTime()
            onDiscreteScrollActivityChanged?(true)
            // 立即响应首帧，再由按需定时器平滑追随
            advanceFrame(dt: 1.0 / 120.0)
            if isAnimating {
                startTimerIfNeeded()
            }
        }
        return nil
    }

    func cancelAnimation() {
        timer?.invalidate()
        timer = nil
        if isAnimating {
            isAnimating = false
            onDiscreteScrollActivityChanged?(false)
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let newTimer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        newTimer.tolerance = 0.002
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = now - lastTickTime
        lastTickTime = now
        advanceFrame(dt: dt)
    }

    private func advanceFrame(dt: TimeInterval) {
        guard let panel, panel.isVisible, let scrollView = resolveScrollView() else {
            cancelAnimation()
            return
        }
        let clip = scrollView.contentView
        let docWidth = scrollView.documentView?.bounds.width ?? 0
        let maxX = max(0, docWidth - clip.bounds.width)
        guard maxX > 0 else {
            cancelAnimation()
            return
        }
        let clampedTarget = min(maxX, max(0, targetX))
        targetX = clampedTarget
        let result = HorizontalWheelScrollMath.step(
            currentX: clip.bounds.origin.x,
            targetX: clampedTarget,
            dt: dt
        )
        var origin = clip.bounds.origin
        origin.x = result.x
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        if result.finished {
            cancelAnimation()
        }
    }

    private func resolveScrollView() -> NSScrollView? {
        guard let contentView = panel?.contentView else { return nil }
        if let cached = cachedScrollView,
           cached.isDescendant(of: contentView),
           let doc = cached.documentView,
           doc.bounds.width > cached.bounds.width + 1 {
            return cached
        }
        let found = Self.findHorizontalScrollView(in: contentView)
        cachedScrollView = found
        return found
    }

    private static func findHorizontalScrollView(in view: NSView) -> NSScrollView? {
        if let sv = view as? NSScrollView,
           let doc = sv.documentView,
           doc.bounds.width > sv.bounds.width + 1 {
            sv.hasHorizontalScroller = false
            sv.hasVerticalScroller = false
            return sv
        }
        for sub in view.subviews {
            if let found = findHorizontalScrollView(in: sub) { return found }
        }
        return nil
    }
}

/// 隐藏横向滚动条并将鼠标滚轮纵向增量转发为横向滚动，同时保证透明间隙可命中。
@MainActor
enum HorizontalWheelScrollSupport {
    static func installMonitor(
        for panel: NSPanel,
        onDiscreteScrollActivityChanged: ((Bool) -> Void)? = nil
    ) -> HorizontalWheelScrollMonitor {
        let controller = HorizontalWheelScrollController(
            panel: panel,
            onDiscreteScrollActivityChanged: onDiscreteScrollActivityChanged
        )
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            controller.handleScrollEvent(event)
        }
        return HorizontalWheelScrollMonitor(eventMonitor: monitor, controller: controller)
    }
}

private final class TimelineDockPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ScreenshotHistoryTimelineWindowManager {
    static let shared = ScreenshotHistoryTimelineWindowManager()

    private var panel: NSPanel?
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var localWheelMonitor: HorizontalWheelScrollMonitor?

    private init() {}

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        if isVisible {
            close()
        } else {
            show()
        }
    }

    func show() {
        ScreenshotHistoryStore.shared.reload()
        if let panel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let horizontalInset: CGFloat = 16
        let panelWidth = max(480, visible.width - horizontalInset * 2)
        let panelHeight: CGFloat = 214
        let frame = NSRect(
            x: visible.minX + horizontalInset,
            y: visible.minY + 12,
            width: panelWidth,
            height: panelHeight
        )

        let hostingView = NSHostingView(
            rootView: ScreenshotHistoryTimelineView(
                onSelectRecord: { [weak self] record in
                    self?.close()
                    if record.isRecording {
                        RecordingPreviewWindowManager.shared.show(record: record)
                    } else {
                        ScreenshotViewModel.shared.openHistoryRecordForEditing(record)
                    }
                },
                onClose: { [weak self] in
                    self?.close()
                }
            )
        )
        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]

        let panel = TimelineDockPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView = hostingView

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            if !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.close()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel, event.keyCode == 53 else { return event }
            self.close()
            return nil
        }
        localWheelMonitor = HorizontalWheelScrollSupport.installMonitor(for: panel)
    }

    func close() {
        panel?.close()
        panel = nil
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let localWheelMonitor {
            localWheelMonitor.invalidate()
            self.localWheelMonitor = nil
        }
    }
}

private enum TimelineFilter: String, CaseIterable {
    case all = "全部"
    case annotated = "有标注"
    case long = "长截图"
    case recording = "录屏"
}

struct ScreenshotHistoryTimelineView: View {
    @ObservedObject private var store = ScreenshotHistoryStore.shared
    @State private var filter: TimelineFilter = .all
    @State private var confirmClear = false

    let onSelectRecord: (ScreenshotHistoryRecord) -> Void
    let onClose: () -> Void

    private var filteredRecords: [ScreenshotHistoryRecord] {
        switch filter {
        case .all: return store.records
        case .annotated: return store.records.filter(\.hasAnnotations)
        case .long: return store.records.filter(\.isLongScreenshot)
        case .recording: return store.records.filter(\.isRecording)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            filterCapsule
                .padding(.leading, 8)

            if filteredRecords.isEmpty {
                emptyPill
                    .padding(.leading, 8)
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    ZStack(alignment: .bottomLeading) {
                        // 串联全部节点的发光时间线
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        FeaturePalette.accent.opacity(0.9),
                                        FeaturePalette.accent.opacity(0.4),
                                        Color.primary.opacity(0.18)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(height: 2)
                            .padding(.horizontal, 36)
                            .padding(.bottom, 25)

                        HStack(alignment: .bottom, spacing: 16) {
                            ForEach(filteredRecords) { record in
                                TimelineHistoryNode(
                                    record: record,
                                    onOpen: { onSelectRecord(record) },
                                    onCopy: { copyRecord(record) },
                                    onDelete: { store.delete(id: record.id) }
                                )
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                    .background(Color.black.opacity(0.001))
                    .contentShape(Rectangle())
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(Color.clear)
    }

    private var filterCapsule: some View {
        HStack(spacing: 4) {
            ForEach(TimelineFilter.allCases, id: \.self) { item in
                let isSelected = filter == item
                Button {
                    filter = item
                } label: {
                    Text(L10n.tr(item.rawValue))
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? FeaturePalette.text : Color.primary.opacity(0.84))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(isSelected ? Color.primary.opacity(0.14) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !store.records.isEmpty {
                Divider().frame(height: 12).padding(.horizontal, 2)
                Button {
                    if confirmClear {
                        store.clearAll()
                        confirmClear = false
                    } else {
                        confirmClear = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                            confirmClear = false
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        AnnotationVectorIcon(kind: .clear, size: 12)
                        if confirmClear {
                            Text(L10n.tr("确认清空"))
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                    }
                    .foregroundStyle(Color.red.opacity(0.88))
                    .padding(.horizontal, 6)
                    .frame(height: 22)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("清空全部历史截图"))
            }

            Button {
                onClose()
                SettingsWindowManager.shared.show(selectedTab: .history)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L10n.tr("历史保留设置"))

            Button(action: onClose) {
                AnnotationVectorIcon(kind: .close, size: 11)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L10n.tr("关闭 Esc"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.48))
        )
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }

    private var emptyPill: some View {
        HStack(spacing: 8) {
            AnnotationVectorIcon(kind: .history, size: 14)
                .foregroundStyle(.secondary)
            Text(L10n.tr("暂无截图历史，完成一次截图后会自动出现在这里"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    private func copyRecord(_ record: ScreenshotHistoryRecord) {
        if record.isRecording, let url = store.videoURL(for: record) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
            return
        }
        guard let data = store.renderedPNGData(for: record) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
    }
}

private struct TimelineHistoryNode: View {
    let record: ScreenshotHistoryRecord
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    @State private var hovered = false
    @State private var thumbnail: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var relativeTimeText: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: record.updatedAt, relativeTo: Date())
    }

    var body: some View {
        VStack(spacing: 0) {
            cardView
                .offset(y: hovered ? -4 : 0)

            Rectangle()
                .fill(hovered ? FeaturePalette.accent : Color.primary.opacity(0.25))
                .frame(width: 1.5, height: 10)

            Circle()
                .fill(hovered ? FeaturePalette.accent : Color(nsColor: .windowBackgroundColor))
                .frame(width: 9, height: 9)
                .overlay(
                    Circle()
                        .strokeBorder(hovered ? Color.white : Color.primary.opacity(0.38), lineWidth: 2)
                )
                .scaleEffect(hovered ? 1.22 : 1.0)
                .shadow(color: hovered ? FeaturePalette.accent.opacity(0.45) : .clear, radius: 4)
                .frame(width: 14, height: 14)

            Text(relativeTimeText)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background((hovered ? FeaturePalette.accent.opacity(0.88) : Color.black.opacity(0.58)), in: Capsule())
                .padding(.top, 2)
        }
        .frame(width: 158, height: 162, alignment: .bottom)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .task(id: record.updatedAt) {
            thumbnail = ScreenshotHistoryStore.shared.renderedImage(for: record)
        }
    }

    private var cardView: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(0.06))
                    .frame(height: 84)
                    .overlay {
                        if let img = thumbnail ?? ScreenshotHistoryStore.shared.renderedImage(for: record) {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 144, height: 84)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }

                HStack(spacing: 4) {
                    if record.isRecording {
                        Text("▶ \(record.formattedDuration)")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.88), in: Capsule())
                    }
                    if !record.layers.isEmpty {
                        Text(L10n.format("%@ 处标注", String(record.layers.count)))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(FeaturePalette.accent.opacity(0.92), in: Capsule())
                    }
                    if record.isLongScreenshot {
                        Text(L10n.tr("长图"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.teal.opacity(0.92), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if hovered {
                        HStack(spacing: 4) {
                            if record.isRecording, let url = ScreenshotHistoryStore.shared.videoURL(for: record) {
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 22, height: 22)
                                        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .help(L10n.tr("在访达中显示"))
                            }
                            miniActionButton(icon: .copy, tint: FeaturePalette.accent, help: record.isRecording ? "复制文件" : "复制", action: onCopy)
                            miniActionButton(icon: .clear, tint: .red, help: "删除", action: onDelete)
                        }
                    }
                }
                .padding(5)
            }

            HStack {
                Text(record.pixelSizeDescription)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.92))
                Spacer()
                Text(record.sourceAction)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.75))
            }
            .padding(.horizontal, 2)
        }
        .padding(7)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.48))
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(hovered ? FeaturePalette.accent.opacity(0.7) : Color.white.opacity(0.32), lineWidth: hovered ? 1.2 : 0.8)
        )
        .shadow(color: .black.opacity(hovered ? 0.22 : 0.14), radius: hovered ? 14 : 9, y: 4)
    }

    private func miniActionButton(icon: AnnotationVectorKind, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AnnotationVectorIcon(kind: icon, size: 11)
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(L10n.tr(help))
    }
}

@MainActor
final class RecordingPreviewWindowManager {
    static let shared = RecordingPreviewWindowManager()
    private var panel: NSPanel?
    private var player: AVPlayer?

    private init() {}

    func show(record: ScreenshotHistoryRecord) {
        close()
        guard let url = ScreenshotHistoryStore.shared.videoURL(for: record) else {
            let alert = NSAlert()
            alert.messageText = L10n.tr("录屏文件不存在")
            alert.informativeText = L10n.tr("桌面上的原始 MP4 文件已被移动或删除。")
            alert.runModal()
            return
        }
        let player = AVPlayer(url: url)
        self.player = player

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.center()
        panel.contentView = NSHostingView(
            rootView: RecordingPreviewPopupView(
                player: player,
                record: record,
                videoURL: url,
                onClose: { [weak self] in self?.close() }
            )
        )
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
        player.play()
    }

    func close() {
        player?.pause()
        player = nil
        panel?.close()
        panel = nil
    }
}

private struct RecordingPreviewPopupView: View {
    let player: AVPlayer
    let record: ScreenshotHistoryRecord
    let videoURL: URL
    let onClose: () -> Void
    @State private var savedToDesktop = false
    @State private var copiedFile = false
    @State private var videoDuration: Double = 1.0
    @State private var showTrimBar = false
    @State private var trimStart: Double = 0.0
    @State private var trimEnd: Double = 1.0
    @State private var isExportingTrim = false
    @State private var showGIFBar = false
    @State private var gifFPS: Int = 15
    @State private var gifMaxWidth: Int = 960
    @State private var gifApplyTrim = false
    @State private var isExportingGIF = false
    @State private var gifProgress: Double = 0
    @State private var gifTask: Task<Void, Never>?
    @State private var statusMessage: String?
    @State private var statusIsError = false

    private var desktopDirectory: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                    Text("\(L10n.tr("录屏预览")) · \(record.formattedDuration)")
                        .font(.system(size: 13, weight: .semibold))
                }
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showTrimBar.toggle()
                        if showTrimBar { showGIFBar = false }
                    }
                } label: {
                    Label(L10n.tr("裁剪"), systemImage: "scissors")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(showTrimBar ? FeaturePalette.accent : nil)

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showGIFBar.toggle()
                        if showGIFBar { showTrimBar = false }
                    }
                } label: {
                    Label(L10n.tr("导出 GIF"), systemImage: "sparkles.rectangle.stack")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(showGIFBar ? FeaturePalette.accent : nil)

                Button(savedToDesktop ? L10n.tr("已保存到桌面") : L10n.tr("保存到桌面")) {
                    if let exported = ScreenshotHistoryStore.shared.exportRecordingToDesktop(for: record) {
                        savedToDesktop = true
                        NSWorkspace.shared.activateFileViewerSelecting([exported])
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(copiedFile ? L10n.tr("已复制") : L10n.tr("复制文件")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([videoURL as NSURL])
                    copiedFile = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedFile = false }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(L10n.tr("删除"), role: .destructive) {
                    ScreenshotHistoryStore.shared.delete(id: record.id)
                    onClose()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            AVPlayerRepresentable(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if showTrimBar {
                trimControlBar
            }
            if showGIFBar {
                gifControlBar
            }
            if let statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(statusIsError ? Color.orange : Color.green)
                    Text(statusMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(statusIsError ? Color.orange : .secondary)
                        .lineLimit(1)
                    Spacer()
                }
            }
        }
        .padding(14)
        .frame(width: 700, height: 500)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.45))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.30), lineWidth: 0.9)
        )
        .task {
            let asset = AVURLAsset(url: videoURL)
            if let dur = try? await asset.load(.duration).seconds, dur.isFinite, dur > 0.2 {
                videoDuration = dur
                trimStart = 0
                trimEnd = dur
            }
        }
        .onDisappear {
            gifTask?.cancel()
            gifTask = nil
        }
    }

    private var trimControlBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text(L10n.tr("起点"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { trimStart },
                        set: { trimStart = min($0, max(0, trimEnd - 0.2)) }
                    ),
                    in: 0...max(0.2, videoDuration)
                )
                Text(formatTime(trimStart))
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 48, alignment: .trailing)

                Text(L10n.tr("终点"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { trimEnd },
                        set: { trimEnd = max($0, min(videoDuration, trimStart + 0.2)) }
                    ),
                    in: 0...max(0.2, videoDuration)
                )
                Text(formatTime(trimEnd))
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 48, alignment: .trailing)

                Button {
                    runLosslessTrim()
                } label: {
                    if isExportingTrim {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(L10n.tr("无损裁剪"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isExportingTrim || videoDuration < 0.25)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var gifControlBar: some View {
        HStack(spacing: 10) {
            Picker(L10n.tr("帧率"), selection: $gifFPS) {
                Text("10 fps").tag(10)
                Text("15 fps").tag(15)
                Text("24 fps").tag(24)
            }
            .pickerStyle(.segmented)
            .frame(width: 195)

            Picker(L10n.tr("宽度"), selection: $gifMaxWidth) {
                Text("720p").tag(720)
                Text("960p").tag(960)
                Text("1280p").tag(1280)
            }
            .pickerStyle(.segmented)
            .frame(width: 185)

            if trimStart > 0.05 || trimEnd < videoDuration - 0.05 {
                Toggle(L10n.tr("用裁剪区间"), isOn: $gifApplyTrim)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
            }

            Spacer()

            if isExportingGIF {
                ProgressView(value: gifProgress)
                    .frame(width: 80)
                Button(L10n.tr("取消")) {
                    gifTask?.cancel()
                    gifTask = nil
                    isExportingGIF = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button(L10n.tr("开始导出")) {
                    runGIFExport()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func runLosslessTrim() {
        isExportingTrim = true
        statusMessage = nil
        statusIsError = false
        let range = RecordingTrimRange(startSeconds: trimStart, endSeconds: trimEnd)
        let baseName = videoURL.deletingPathExtension().lastPathComponent
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        let destURL = desktopDirectory.appendingPathComponent("\(baseName)_trimmed_\(stamp).mp4")

        Task {
            do {
                let output = try await RecordingTrimService.trimVideo(
                    sourceURL: videoURL,
                    range: range,
                    outputURL: destURL
                )
                isExportingTrim = false
                statusIsError = false
                statusMessage = L10n.format("已保存无损裁剪视频到桌面：%@", output.lastPathComponent)
                NSWorkspace.shared.activateFileViewerSelecting([output])
            } catch {
                isExportingTrim = false
                statusIsError = true
                statusMessage = error.localizedDescription
            }
        }
    }

    private func runGIFExport() {
        gifTask?.cancel()
        isExportingGIF = true
        gifProgress = 0
        statusMessage = nil
        statusIsError = false

        let trimRange: RecordingTrimRange? = gifApplyTrim
            ? RecordingTrimRange(startSeconds: trimStart, endSeconds: trimEnd)
            : nil
        let options = RecordingGIFExportOptions(
            fps: gifFPS,
            maxWidth: gifMaxWidth,
            loopCount: 0,
            trimRange: trimRange
        )
        let baseName = videoURL.deletingPathExtension().lastPathComponent
        let stamp = Int(Date().timeIntervalSince1970) % 100_000
        let destURL = desktopDirectory.appendingPathComponent("\(baseName)_\(stamp).gif")

        gifTask = Task {
            do {
                let output = try await RecordingGIFExporter.exportGIF(
                    from: videoURL,
                    options: options,
                    outputURL: destURL
                ) { progress in
                    Task { @MainActor in
                        gifProgress = progress
                    }
                }
                isExportingGIF = false
                statusIsError = false
                statusMessage = L10n.format("已导出 GIF 到桌面：%@", output.lastPathComponent)
                NSWorkspace.shared.activateFileViewerSelecting([output])
            } catch {
                isExportingGIF = false
                if (error as? RecordingGIFExportError) != .cancelled {
                    statusIsError = true
                    statusMessage = error.localizedDescription
                }
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%d:%04.1f", mins, secs)
    }
}

private struct AVPlayerRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        nsView.player = player
    }
}
