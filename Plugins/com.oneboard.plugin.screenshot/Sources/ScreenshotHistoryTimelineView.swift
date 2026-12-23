import AppKit
import AVFoundation
import AVKit
import SwiftUI

final class TimelineDockPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ScreenshotHistoryTimelineState: ObservableObject {
    @Published var filter: TimelineFilter = .all
    @Published var selectedRecordID: UUID?

    func filteredRecords(from records: [ScreenshotHistoryRecord]) -> [ScreenshotHistoryRecord] {
        switch filter {
        case .all: return records
        case .annotated: return records.filter(\.hasAnnotations)
        case .long: return records.filter(\.isLongScreenshot)
        case .recording: return records.filter(\.isRecording)
        }
    }

    var currentRecords: [ScreenshotHistoryRecord] {
        filteredRecords(from: ScreenshotHistoryStore.shared.records)
    }

    var selectedRecord: ScreenshotHistoryRecord? {
        let items = currentRecords
        guard let selectedRecordID else { return items.first }
        return items.first(where: { $0.id == selectedRecordID }) ?? items.first
    }

    func syncSelection(preferFirst: Bool = false) {
        let items = currentRecords
        guard let first = items.first else {
            selectedRecordID = nil
            return
        }
        if preferFirst || selectedRecordID == nil || !items.contains(where: { $0.id == selectedRecordID }) {
            selectedRecordID = first.id
        }
    }

    func moveSelection(delta: Int) {
        let items = currentRecords
        guard !items.isEmpty else {
            selectedRecordID = nil
            return
        }
        guard let currentID = selectedRecordID,
              let currentIndex = items.firstIndex(where: { $0.id == currentID }) else {
            selectedRecordID = delta >= 0 ? items.first?.id : items.last?.id
            return
        }
        let nextIndex = max(0, min(items.count - 1, currentIndex + delta))
        selectedRecordID = items[nextIndex].id
    }

    func deleteRecord(_ record: ScreenshotHistoryRecord, in store: ScreenshotHistoryStore) {
        let items = currentRecords
        var nextSelectedID = selectedRecordID
        if selectedRecordID == record.id, let index = items.firstIndex(where: { $0.id == record.id }) {
            if index + 1 < items.count {
                nextSelectedID = items[index + 1].id
            } else if index - 1 >= 0 {
                nextSelectedID = items[index - 1].id
            } else {
                nextSelectedID = nil
            }
        }
        store.delete(id: record.id)
        selectedRecordID = nextSelectedID
    }

    func copyRecord(_ record: ScreenshotHistoryRecord) {
        let store = ScreenshotHistoryStore.shared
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

@MainActor
final class ScreenshotHistoryTimelineWindowManager {
    static let shared = ScreenshotHistoryTimelineWindowManager()

    let timelineState = ScreenshotHistoryTimelineState()
    var panel: NSPanel?
    var globalMouseMonitor: Any?
    var localMouseMonitor: Any?
    var localKeyMonitor: Any?
    var localWheelMonitor: HorizontalWheelScrollMonitor?
    private var previousExternalApplication: NSRunningApplication?

    init() {}

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        if isVisible {
            close(restoreFocus: true)
        } else {
            show()
        }
    }

    private func openRecord(_ record: ScreenshotHistoryRecord) {
        close(restoreFocus: false)
        if record.isRecording {
            RecordingPreviewWindowManager.shared.show(record: record)
        } else {
            ScreenshotViewModel.shared.openHistoryRecordForEditing(record)
        }
    }

    func show() {
        ScreenshotHistoryStore.shared.reload()
        if let panel, panel.isVisible {
            timelineState.syncSelection()
            PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .transientPopover, activateApp: true)
            return
        }

        timelineState.filter = .all
        timelineState.syncSelection(preferFirst: true)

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
                state: timelineState,
                onSelectRecord: { [weak self] record in
                    self?.openRecord(record)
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

        previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        self.panel = panel
        PluginAuxiliaryWindowFocus.registerWindow(
            panel,
            role: .transientPopover,
            windowID: "ScreenshotHistoryTimeline",
            dismissHandler: { [weak self] in
                self?.close(restoreFocus: false)
            }
        )
        PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: .transientPopover, activateApp: true)

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            if !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.close(restoreFocus: false)
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            if event.window !== panel,
               event.window?.level != .popUpMenu,
               !NSPointInRect(NSEvent.mouseLocation, panel.frame) {
                self.close(restoreFocus: false)
            }
            return event
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53 {
                self.close(restoreFocus: true)
                return nil
            }
            if (event.keyCode == 123 || event.keyCode == 126) && modifiers.isEmpty {
                self.timelineState.moveSelection(delta: -1)
                return nil
            }
            if (event.keyCode == 124 || event.keyCode == 125) && modifiers.isEmpty {
                self.timelineState.moveSelection(delta: 1)
                return nil
            }
            if (event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49) && modifiers.isEmpty {
                if let record = self.timelineState.selectedRecord {
                    self.openRecord(record)
                    return nil
                }
            }
            if event.keyCode == 8 && modifiers == [.command] {
                if let record = self.timelineState.selectedRecord {
                    self.timelineState.copyRecord(record)
                    return nil
                }
            }
            if (event.keyCode == 51 || event.keyCode == 117) && modifiers.isEmpty {
                if let record = self.timelineState.selectedRecord {
                    self.timelineState.deleteRecord(record, in: ScreenshotHistoryStore.shared)
                    return nil
                }
            }
            return event
        }
        localWheelMonitor = HorizontalWheelScrollSupport.installMonitor(for: panel)
    }

    func close(restoreFocus: Bool = true) {
        let old = panel
        let previous = previousExternalApplication
        previousExternalApplication = nil
        old?.close()
        old?.contentView = nil
        panel = nil
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let localWheelMonitor {
            localWheelMonitor.invalidate()
            self.localWheelMonitor = nil
        }
        if let old {
            PluginAuxiliaryWindowFocus.endPresentation(window: old, restoreFocus: restoreFocus, previous: previous)
            PluginAuxiliaryWindowFocus.unregisterWindow(old)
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
    @ObservedObject var state: ScreenshotHistoryTimelineState
    @State var confirmClear = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    let onSelectRecord: (ScreenshotHistoryRecord) -> Void
    let onClose: () -> Void

    var filteredRecords: [ScreenshotHistoryRecord] {
        state.filteredRecords(from: store.records)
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
                ScrollViewReader { proxy in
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
                                        isSelected: state.selectedRecordID == record.id,
                                        onOpen: { onSelectRecord(record) },
                                        onCopy: { state.copyRecord(record) },
                                        onDelete: { state.deleteRecord(record, in: store) }
                                    )
                                    .id(record.id)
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
                    .onChange(of: state.selectedRecordID) { _, id in
                        guard let id else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(Color.clear)
        .onAppear {
            state.syncSelection(preferFirst: true)
        }
        .onChange(of: store.records) { _, _ in
            state.syncSelection()
        }
        .onChange(of: state.filter) { _, _ in
            state.syncSelection(preferFirst: true)
        }
    }

    var filterCapsule: some View {
        HStack(spacing: 4) {
            ForEach(TimelineFilter.allCases, id: \.self) { item in
                let isSelected = state.filter == item
                Button {
                    state.filter = item
                } label: {
                    Text(L10n.tr(item.rawValue))
                        .font(pluginThemeFont(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? FeaturePalette.accent : Color.primary.opacity(0.84))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(isSelected ? FeaturePalette.accent.opacity(0.16) : Color.clear, in: Capsule())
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
                                .font(pluginThemeFont(size: 10.5, weight: .semibold))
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
}

struct TimelineHistoryNode: View {
    let record: ScreenshotHistoryRecord
    let isSelected: Bool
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

    var isHighlighted: Bool {
        isSelected || hovered
    }

    var body: some View {
        VStack(spacing: 0) {
            cardView
                .offset(y: isSelected ? -5 : (hovered ? -2 : 0))

            Rectangle()
                .fill(isHighlighted ? FeaturePalette.accent : Color.primary.opacity(0.25))
                .frame(width: 1.5, height: 10)

            Circle()
                .fill(isHighlighted ? FeaturePalette.accent : Color(nsColor: .windowBackgroundColor))
                .frame(width: 9, height: 9)
                .overlay(
                    Circle()
                        .strokeBorder(isHighlighted ? Color.white : Color.primary.opacity(0.38), lineWidth: 2)
                )
                .scaleEffect(isSelected ? 1.28 : (hovered ? 1.18 : 1.0))
                .shadow(color: isHighlighted ? FeaturePalette.accent.opacity(isSelected ? 0.55 : 0.4) : .clear, radius: isSelected ? 5 : 4)
                .frame(width: 14, height: 14)

            Text(relativeTimeText)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background((isHighlighted ? FeaturePalette.accent.opacity(isSelected ? 0.96 : 0.84) : Color.black.opacity(0.58)), in: Capsule())
                .padding(.top, 2)
        }
        .frame(width: 158, height: 162, alignment: .bottom)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isSelected)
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
                    if hovered || isSelected {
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
                .strokeBorder(
                    isSelected ? FeaturePalette.accent : (hovered ? FeaturePalette.accent.opacity(0.65) : Color.white.opacity(0.32)),
                    lineWidth: isSelected ? 1.8 : (hovered ? 1.2 : 0.8)
                )
        )
        .shadow(
            color: isSelected ? FeaturePalette.accent.opacity(0.28) : .black.opacity(hovered ? 0.22 : 0.14),
            radius: isSelected ? 14 : (hovered ? 12 : 9),
            y: 4
        )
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

