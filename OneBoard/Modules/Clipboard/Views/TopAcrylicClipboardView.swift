import AppKit
import SwiftUI

private final class TopClipboardDockPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum TopClipboardFilter: String, CaseIterable {
    case all = "全部"
    case text = "文本"
    case image = "图片"
    case link = "链接"
    case file = "文件"
    case favorites = "收藏"
}

@MainActor
final class TopAcrylicClipboardState: ObservableObject {
    @Published var filter: TopClipboardFilter = .all
    @Published var selectedIndex: Int = 0
    @Published var quickLookEntry: ClipboardEntry?
}

@MainActor
final class TopAcrylicClipboardWindowManager {
    static let shared = TopAcrylicClipboardWindowManager()

    private var panel: NSPanel?
    private var quickLookPanel: NSPanel?
    private var localKeyMonitor: Any?
    private var localWheelMonitor: Any?
    private let viewModel = ClipboardListViewModel()
    private let state = TopAcrylicClipboardState()
    private var onCloseCallback: (() -> Void)?

    private init() {}

    var isVisible: Bool { panel?.isVisible == true }

    func prewarm() {
        Task {
            await viewModel.loadEntries()
            let imageEntries = viewModel.entries.filter(\.isImage).prefix(10)
            for entry in imageEntries {
                if TopClipboardImageCache.shared.image(for: entry.id) != nil { continue }
                let rawData = entry.data
                let entryID = entry.id
                let img = await Task.detached(priority: .utility) {
                    NSImage(data: rawData)?.resized(maxSize: NSSize(width: 420, height: 160))
                }.value
                if let img { TopClipboardImageCache.shared.store(img, for: entryID) }
            }
            _ = ensurePanel()
        }
    }

    func show(onClose: @escaping () -> Void) {
        if let panel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        onCloseCallback = onClose

        let vm = self.viewModel
        state.filter = .all
        state.selectedIndex = 0
        state.quickLookEntry = nil
        Task { await vm.loadEntries() }

        let panel = ensurePanel()
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let horizontalInset: CGFloat = 16
        let panelWidth = max(560, visible.width - horizontalInset * 2)
        let panelHeight: CGFloat = 296
        let frame = NSRect(
            x: visible.minX + horizontalInset,
            y: visible.maxY - panelHeight - 6,
            width: panelWidth,
            height: panelHeight
        )
        panel.setFrame(frame, display: false)

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak panel] in
            if panel?.firstResponder is NSTextView {
                panel?.makeFirstResponder(nil)
            }
        }
        installMonitors(for: panel, viewModel: vm)
    }

    @discardableResult
    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(
            x: visible.minX + 16,
            y: visible.maxY - 296 - 6,
            width: max(560, visible.width - 32),
            height: 296
        )
        let rootView = TopAcrylicClipboardView(
            viewModel: viewModel,
            state: state,
            onPaste: { [weak self] entry in
                self?.viewModel.selectAndPaste(entry)
                self?.close(notify: true)
            },
            onQuickLook: { [weak self] entry in
                self?.toggleQuickLook(for: entry)
            },
            onClose: { [weak self] in
                self?.close(notify: true)
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]

        let panel = TopClipboardDockPanel(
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
        self.panel = panel
        return panel
    }

    func panelContains(_ point: NSPoint) -> Bool {
        if let panel, panel.isVisible, NSPointInRect(point, panel.frame) { return true }
        if let ql = quickLookPanel, ql.isVisible, NSPointInRect(point, ql.frame) { return true }
        return false
    }

    func close(notify: Bool = false) {
        closeQuickLook()
        panel?.orderOut(nil)
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let localWheelMonitor {
            NSEvent.removeMonitor(localWheelMonitor)
            self.localWheelMonitor = nil
        }
        if notify {
            let cb = onCloseCallback
            onCloseCallback = nil
            cb?()
        } else {
            onCloseCallback = nil
        }
    }

    private func installMonitors(for panel: NSPanel, viewModel: ClipboardListViewModel) {
        localWheelMonitor = HorizontalWheelScrollSupport.installMonitor(for: panel)
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel || event.window === self.quickLookPanel else {
                return event
            }
            let filtered = TopAcrylicClipboardView.filteredEntries(
                from: viewModel.entries,
                filter: self.state.filter
            )
            let isEditingSearch = (self.panel?.firstResponder is NSTextView)

            switch event.keyCode {
            case 53: // Esc
                if self.quickLookPanel?.isVisible == true {
                    self.closeQuickLook()
                } else {
                    self.close(notify: true)
                }
                return nil
            case 123 where !isEditingSearch: // Left arrow
                if !filtered.isEmpty {
                    self.state.selectedIndex = max(0, self.state.selectedIndex - 1)
                }
                return nil
            case 124 where !isEditingSearch: // Right arrow
                if !filtered.isEmpty {
                    self.state.selectedIndex = min(filtered.count - 1, self.state.selectedIndex + 1)
                }
                return nil
            case 36: // Enter
                if !filtered.isEmpty {
                    let idx = min(max(0, self.state.selectedIndex), filtered.count - 1)
                    viewModel.selectAndPaste(filtered[idx])
                    self.close(notify: true)
                    return nil
                }
                return event
            case 49 where !isEditingSearch: // Space
                if !filtered.isEmpty {
                    let idx = min(max(0, self.state.selectedIndex), filtered.count - 1)
                    self.toggleQuickLook(for: filtered[idx])
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    private func toggleQuickLook(for entry: ClipboardEntry) {
        if quickLookPanel?.isVisible == true {
            closeQuickLook()
            return
        }
        state.quickLookEntry = entry

        let qlPanel = TopClipboardDockPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        qlPanel.level = .floating
        qlPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        qlPanel.backgroundColor = .clear
        qlPanel.isOpaque = false
        qlPanel.hasShadow = true
        qlPanel.center()
        qlPanel.contentView = NSHostingView(
            rootView: TopClipboardQuickLookView(
                entry: entry,
                onPaste: { [weak self] in
                    self?.viewModel.selectAndPaste(entry)
                    self?.close(notify: true)
                },
                onClose: { [weak self] in
                    self?.closeQuickLook()
                }
            )
        )
        qlPanel.makeKeyAndOrderFront(nil)
        self.quickLookPanel = qlPanel
    }

    private func closeQuickLook() {
        quickLookPanel?.close()
        quickLookPanel = nil
        state.quickLookEntry = nil
    }
}

struct TopAcrylicClipboardView: View {
    @ObservedObject var viewModel: ClipboardListViewModel
    @ObservedObject var state: TopAcrylicClipboardState
    let onPaste: (ClipboardEntry) -> Void
    let onQuickLook: (ClipboardEntry) -> Void
    let onClose: () -> Void

    @State private var confirmClear = false

    private var filteredEntries: [ClipboardEntry] {
        Self.filteredEntries(from: viewModel.entries, filter: state.filter)
    }

    static func isLinkEntry(_ entry: ClipboardEntry) -> Bool {
        guard !entry.isImage,
              let text = entry.plainText?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return text.hasPrefix("http://") || text.hasPrefix("https://")
    }

    static func isFileEntry(_ entry: ClipboardEntry) -> Bool {
        entry.contentType == "fileURL"
    }

    static func filteredEntries(from entries: [ClipboardEntry], filter: TopClipboardFilter) -> [ClipboardEntry] {
        switch filter {
        case .all:
            return entries
        case .text:
            return entries.filter { !$0.isImage && !isFileEntry($0) && !isLinkEntry($0) }
        case .image:
            return entries.filter(\.isImage)
        case .link:
            return entries.filter(isLinkEntry)
        case .file:
            return entries.filter(isFileEntry)
        case .favorites:
            return entries.filter(\.isPinned)
        }
    }

    /// 基于条目标识生成非周期性错落挂绳长度与自然倾角，避免机械锯齿感。
    static func organicHangingMetrics(seed: String) -> (cordLength: CGFloat, tiltDegrees: Double) {
        var hash: UInt64 = 14695981039346656037
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let u1 = Double(hash % 1000) / 1000.0
        let u2 = Double(((hash >> 17) ^ (hash >> 5)) % 1000) / 1000.0
        let cordLength = CGFloat(10.0 + u1 * 34.0).rounded()
        let tiltDegrees = ((u2 - 0.5) * 2.8 * 100).rounded() / 100.0
        return (cordLength, tiltDegrees)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            controlCapsule
                .padding(.leading, 8)

            if filteredEntries.isEmpty {
                emptyPill
                    .padding(.leading, 8)
                Spacer(minLength: 0)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        ZStack(alignment: .topLeading) {
                            RopeCurveShape(nodeCount: filteredEntries.count, nodeWidth: 216, spacing: 16)
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(0.60),
                                            FeaturePalette.accent.opacity(0.55),
                                            Color.white.opacity(0.32)
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ),
                                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                                )
                                .frame(height: 30)
                                .padding(.top, 8)

                            HStack(alignment: .top, spacing: 16) {
                                ForEach(Array(filteredEntries.enumerated()), id: \.offset) { index, entry in
                                    let seed = "\(entry.id ?? Int64(index))-\(entry.createdAt.timeIntervalSince1970)-\(entry.previewText.prefix(16))"
                                    let metrics = Self.organicHangingMetrics(seed: seed)
                                    RopeClipboardNode(
                                        entry: entry,
                                        metrics: metrics,
                                        isSelected: index == state.selectedIndex,
                                        onSelect: {
                                            state.selectedIndex = index
                                        },
                                        onSelectAndPaste: {
                                            state.selectedIndex = index
                                            onPaste(entry)
                                        },
                                        onTogglePin: {
                                            Task { await viewModel.togglePin(entry) }
                                        },
                                        onQuickLook: {
                                            state.selectedIndex = index
                                            onQuickLook(entry)
                                        },
                                        onDelete: {
                                            Task { await viewModel.delete(entry) }
                                        }
                                    )
                                    .id(index)
                                }
                            }
                            .padding(.horizontal, 14)
                        }
                        .background(Color.black.opacity(0.001))
                        .contentShape(Rectangle())
                        .padding(.vertical, 2)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: state.selectedIndex) { _, next in
                        withAnimation(.easeOut(duration: 0.16)) {
                            proxy.scrollTo(next, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.clear)
        .onChange(of: viewModel.searchText) { _, _ in
            state.selectedIndex = 0
            Task { await viewModel.performSearch() }
        }
        .onChange(of: state.filter) { _, _ in
            state.selectedIndex = 0
        }
    }

    private var controlCapsule: some View {
        HStack(spacing: 6) {
            ForEach(TopClipboardFilter.allCases, id: \.self) { item in
                let isSelected = state.filter == item
                Button {
                    state.filter = item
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

            Divider().frame(height: 12).padding(.horizontal, 2)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField(L10n.tr("搜索剪贴板"), text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .frame(width: 160)
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.clearSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.07), in: Capsule())

            if !filteredEntries.isEmpty {
                Button {
                    let idx = min(max(0, state.selectedIndex), filteredEntries.count - 1)
                    onQuickLook(filteredEntries[idx])
                } label: {
                    Image(systemName: "eye")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 22)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("速览"))
            }

            if !viewModel.entries.isEmpty {
                Button {
                    if confirmClear {
                        Task { await viewModel.clearAll() }
                        confirmClear = false
                    } else {
                        confirmClear = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                            confirmClear = false
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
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
                .help(L10n.tr("清空剪贴板历史"))
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L10n.tr("关闭 Esc"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.45))
        )
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }

    private var emptyPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Text(L10n.tr("暂无匹配的剪贴板记录"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.45))
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8))
    }
}

private struct RopeCurveShape: Shape {
    let nodeCount: Int
    let nodeWidth: CGFloat
    let spacing: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let span = nodeWidth + spacing
        let totalWidth = max(rect.width, CGFloat(max(1, nodeCount)) * span + 28)
        path.move(to: CGPoint(x: 0, y: 6))
        var x: CGFloat = 0
        var index = 0
        while x < totalWidth {
            let nextX = min(totalWidth, x + span)
            let midX = (x + nextX) / 2
            let sag: CGFloat = (index % 2 == 0) ? 16 : 11
            path.addQuadCurve(to: CGPoint(x: nextX, y: 6), control: CGPoint(x: midX, y: sag))
            x = nextX
            index += 1
        }
        return path
    }
}

private final class TopClipboardImageCache {
    static let shared = TopClipboardImageCache()
    private let cache = NSCache<NSNumber, NSImage>()
    private init() { cache.countLimit = 80 }
    func image(for id: Int64?) -> NSImage? {
        guard let id else { return nil }
        return cache.object(forKey: NSNumber(value: id))
    }
    func store(_ image: NSImage, for id: Int64?) {
        guard let id else { return }
        cache.setObject(image, forKey: NSNumber(value: id))
    }
}

private struct RopeClipboardNode: View {
    let entry: ClipboardEntry
    let metrics: (cordLength: CGFloat, tiltDegrees: Double)
    let isSelected: Bool
    let onSelect: () -> Void
    let onSelectAndPaste: () -> Void
    let onTogglePin: () -> Void
    let onQuickLook: () -> Void
    let onDelete: () -> Void

    @State private var hovered = false
    @State private var decodedThumbnail: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var relativeTimeText: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: entry.createdAt, relativeTo: Date())
    }

    private var appDisplayName: String {
        guard let bundleId = entry.sourceAppBundleId, !bundleId.isEmpty else { return "系统" }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleId.components(separatedBy: ".").last ?? bundleId
    }

    var body: some View {
        VStack(spacing: 0) {
            Circle()
                .fill(isSelected || hovered ? FeaturePalette.accent : Color.white.opacity(0.85))
                .frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 1))
                .padding(.top, 12)

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.65), Color.white.opacity(0.25)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 1.5, height: metrics.cordLength)

            Text(relativeTimeText)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background((isSelected || hovered ? FeaturePalette.accent.opacity(0.88) : Color.black.opacity(0.55)), in: Capsule())
                .padding(.bottom, 4)

            cardView
                .rotationEffect(.degrees((hovered || isSelected) ? 0 : metrics.tiltDegrees), anchor: .top)
                .offset(y: hovered ? 2 : 0)
        }
        .frame(width: 216, alignment: .top)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isSelected)
        .task(id: entry.id) {
            guard entry.isImage else { return }
            if let cached = TopClipboardImageCache.shared.image(for: entry.id) {
                decodedThumbnail = cached
                return
            }
            let rawData = entry.data
            let entryID = entry.id
            let img = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let full = NSImage(data: rawData) else { return nil }
                return full.resized(maxSize: NSSize(width: 420, height: 160))
            }.value
            if let img {
                TopClipboardImageCache.shared.store(img, for: entryID)
                decodedThumbnail = img
            }
        }
    }

    private var cardView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(appDisplayName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if hovered || entry.isPinned {
                    Button(action: onTogglePin) {
                        Image(systemName: entry.isPinned ? "star.fill" : "star")
                            .font(.system(size: 10.5))
                            .foregroundStyle(entry.isPinned ? Color.yellow : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                if hovered {
                    Button(action: onQuickLook) {
                        Image(systemName: "eye")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("速览"))

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.red.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("删除"))
                }
            }

            Group {
                if entry.isImage {
                    if let img = decodedThumbnail ?? TopClipboardImageCache.shared.image(for: entry.id) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 196, height: 70)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                            .frame(width: 196, height: 70)
                    }
                } else {
                    Text(entry.plainText ?? entry.previewText)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.92))
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                HStack {
                    Text(entry.contentTypeEnum?.displayName ?? "文本")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: onSelectAndPaste)
            .onTapGesture(count: 1, perform: onSelect)
        }
        .padding(10)
        .frame(width: 216, height: 142)
        .clipped()
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.46))
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    isSelected ? FeaturePalette.accent : (hovered ? Color.white.opacity(0.5) : Color.white.opacity(0.3)),
                    lineWidth: isSelected ? 1.6 : 0.85
                )
        )
        .shadow(color: .black.opacity(isSelected || hovered ? 0.24 : 0.14), radius: isSelected || hovered ? 14 : 9, y: 4)
    }
}

private struct TopClipboardQuickLookView: View {
    let entry: ClipboardEntry
    let onPaste: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.tr("剪贴板速览"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if entry.isImage, let img = entry.nsImage {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ScrollView {
                    Text(entry.plainText ?? entry.previewText)
                        .font(.system(size: 12.5))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack {
                Spacer()
                Button(L10n.tr("Enter 粘贴到当前应用"), action: onPaste)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 520, height: 340)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.45))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.9)
        )
    }
}
