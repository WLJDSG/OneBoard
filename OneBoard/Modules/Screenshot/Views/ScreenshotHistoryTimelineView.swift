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

/// 隐藏横向滚动条并将鼠标滚轮纵向增量转发为横向滚动，同时保证透明间隙可命中。
@MainActor
enum HorizontalWheelScrollSupport {
    static func installMonitor(for panel: NSPanel) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak panel] event in
            guard let panel, panel.isVisible, event.window === panel else { return event }
            guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
                  let contentView = panel.contentView,
                  let scrollView = findHorizontalScrollView(in: contentView) else {
                return event
            }
            scrollView.hasHorizontalScroller = false
            scrollView.hasVerticalScroller = false
            let clip = scrollView.contentView
            let docWidth = scrollView.documentView?.bounds.width ?? 0
            let maxX = max(0, docWidth - clip.bounds.width)
            guard maxX > 0 else { return event }
            let delta = event.hasPreciseScrollingDeltas ? -event.scrollingDeltaY : -event.scrollingDeltaY * 14
            var origin = clip.bounds.origin
            origin.x = min(maxX, max(0, origin.x + delta))
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
            return nil
        }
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
    private var localWheelMonitor: Any?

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
            NSEvent.removeMonitor(localWheelMonitor)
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
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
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

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                    Text("\(L10n.tr("录屏预览")) · \(record.formattedDuration)")
                        .font(.system(size: 13, weight: .semibold))
                }
                Spacer()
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
        }
        .padding(14)
        .frame(width: 640, height: 420)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.45))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.30), lineWidth: 0.9)
        )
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
