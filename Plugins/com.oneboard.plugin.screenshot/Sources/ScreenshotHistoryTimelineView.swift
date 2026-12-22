import AppKit
import AVFoundation
import AVKit
import SwiftUI

final class TimelineDockPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ScreenshotHistoryTimelineWindowManager {
    static let shared = ScreenshotHistoryTimelineWindowManager()

    var panel: NSPanel?
    var globalMouseMonitor: Any?
    var localKeyMonitor: Any?
    var localWheelMonitor: HorizontalWheelScrollMonitor?

    init() {}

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
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]

        let panel = TimelineDockPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView = hostingView

        NotificationCenter.default.post(name: .oneBoardWillActivateAuxiliaryWindow, object: nil)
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
        panel?.contentView = nil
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

enum TimelineFilter: String, CaseIterable {
    case all = "全部"
    case annotated = "有标注"
    case long = "长截图"
    case recording = "录屏"
}

struct ScreenshotHistoryTimelineView: View {
    @ObservedObject var store = ScreenshotHistoryStore.shared
    @State var filter: TimelineFilter = .all
    @State var confirmClear = false

    let onSelectRecord: (ScreenshotHistoryRecord) -> Void
    let onClose: () -> Void

    var filteredRecords: [ScreenshotHistoryRecord] {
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

            let items = filteredRecords
            if items.isEmpty {
                emptyPill
                    .opacity(store.initialLoadPending ? 0 : 1)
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

                        LazyHStack(alignment: .bottom, spacing: 16) {
                            ForEach(items) { record in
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
                .hideAppKitScrollIndicators()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(Color.clear)
    }

    var filterCapsule: some View {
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
                PluginHostBridge.openSettings(tab: "screenshotHistory")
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

    var emptyPill: some View {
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

    func copyRecord(_ record: ScreenshotHistoryRecord) {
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

struct TimelineHistoryNode: View {
    let record: ScreenshotHistoryRecord
    let onOpen: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    @State var hovered = false
    @State var thumbnail: NSImage?
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    private static let timeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    var relativeTimeText: String {
        Self.timeFormatter.localizedString(for: record.updatedAt, relativeTo: Date())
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
        .task(id: record) {
            let image = await ScreenshotHistoryStore.shared.thumbnailImage(for: record)
            if !Task.isCancelled { thumbnail = image }
        }
        .onDisappear { thumbnail = nil }
    }

    var cardView: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(0.06))
                    .frame(height: 84)
                    .overlay {
                        if let img = thumbnail ?? ScreenshotHistoryStore.shared.cachedThumbnail(for: record) {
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

    func miniActionButton(icon: AnnotationVectorKind, tint: Color, help: String, action: @escaping () -> Void) -> some View {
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

