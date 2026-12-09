import AppKit
import ImageIO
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
    @Published var scrollRequestToken: Int = 0
    @Published var isWheelScrolling: Bool = false
    @Published var quickLookEntry: ClipboardEntry?

    func selectByMouse(_ index: Int) {
        selectedIndex = index
    }

    func selectByKeyboard(_ index: Int) {
        selectedIndex = index
        scrollRequestToken &+= 1
    }

    func resetSelectionToStart() {
        selectedIndex = 0
        scrollRequestToken &+= 1
    }
}

@MainActor
enum TopClipboardMetadataCache {
    private static var appNameCache: [String: String] = [:]
    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    static func appDisplayName(for bundleId: String?) -> String {
        guard let bundleId, !bundleId.isEmpty else { return "系统" }
        if let cached = appNameCache[bundleId] {
            return cached
        }
        let resolved: String
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            resolved = url.deletingPathExtension().lastPathComponent
        } else {
            resolved = bundleId.components(separatedBy: ".").last ?? bundleId
        }
        appNameCache[bundleId] = resolved
        return resolved
    }

    static func relativeTime(for date: Date, relativeTo now: Date = Date()) -> String {
        relativeDateFormatter.localizedString(for: date, relativeTo: now)
    }

    static func cardPreviewText(for entry: ClipboardEntry, maxCharacters: Int = 240) -> String {
        let source = entry.plainText ?? entry.previewText
        guard source.count > maxCharacters else { return source }
        return String(source.prefix(maxCharacters))
    }
}

struct TopClipboardDisplayItem: Identifiable {
    let stableID: Int64
    let index: Int
    let entry: ClipboardEntry
    let metrics: (cordLength: CGFloat, tiltDegrees: Double)
    let appDisplayName: String
    let relativeTimeText: String
    let cardPreviewText: String

    var id: Int64 { stableID }
}

@MainActor
final class TopAcrylicClipboardWindowManager {
    static let shared = TopAcrylicClipboardWindowManager()

    private var panel: NSPanel?
    private var quickLookPanel: NSPanel?
    private var localKeyMonitor: Any?
    private var localWheelMonitor: HorizontalWheelScrollMonitor?
    private let viewModel = ClipboardListViewModel()
    private let state = TopAcrylicClipboardState()
    private var onCloseCallback: (() -> Void)?

    private init() {}

    var isVisible: Bool { panel?.isVisible == true }

    func prewarm() {
        Task {
            await viewModel.loadEntries()
            let repo = ClipboardRepository()
            let imageEntries = viewModel.entries.filter(\.isImage).prefix(20)
            for entry in imageEntries {
                if TopClipboardImageCache.shared.image(for: entry.id) != nil { continue }
                let rawData = await repo.resolveData(for: entry)
                guard !rawData.isEmpty else { continue }
                let entryID = entry.id
                let img = await Task.detached(priority: .utility) {
                    TopClipboardImageCache.decodeThumbnail(from: rawData)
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
        state.resetSelectionToStart()
        state.isWheelScrolling = false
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

        NotificationCenter.default.post(name: .oneBoardWillActivateAuxiliaryWindow, object: nil)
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
            localWheelMonitor.invalidate()
            self.localWheelMonitor = nil
        }
        state.isWheelScrolling = false
        if notify {
            let cb = onCloseCallback
            onCloseCallback = nil
            cb?()
        } else {
            onCloseCallback = nil
        }
    }

    private func installMonitors(for panel: NSPanel, viewModel: ClipboardListViewModel) {
        localWheelMonitor = HorizontalWheelScrollSupport.installMonitor(for: panel) { [weak self] active in
            self?.state.isWheelScrolling = active
        }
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
                    self.localWheelMonitor?.cancelAnimation()
                    self.state.selectByKeyboard(max(0, self.state.selectedIndex - 1))
                }
                return nil
            case 124 where !isEditingSearch: // Right arrow
                if !filtered.isEmpty {
                    self.localWheelMonitor?.cancelAnimation()
                    self.state.selectByKeyboard(min(filtered.count - 1, self.state.selectedIndex + 1))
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

    nonisolated static func imagePixelSize(from data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = props[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else {
            return nil
        }
        let orientation = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        if orientation >= 5 && orientation <= 8 {
            return CGSize(width: height, height: width)
        }
        return CGSize(width: width, height: height)
    }

    static func quickLookPanelSize(
        for entry: ClipboardEntry,
        imagePixelSize: CGSize?,
        in visibleFrame: NSRect
    ) -> NSSize {
        if entry.isImage {
            let maxW = min(1160, floor(visibleFrame.width * 0.78))
            let maxH = min(820, floor(visibleFrame.height * 0.76))
            let minW = min(680, maxW)
            let minH = min(460, maxH)
            let chromeW: CGFloat = 32
            let chromeH: CGFloat = 108

            if let px = imagePixelSize, px.width > 0, px.height > 0 {
                let availW = max(200, maxW - chromeW)
                let availH = max(200, maxH - chromeH)
                let scale = min(availW / px.width, availH / px.height)
                let fittedW = ceil(px.width * min(scale, 1.0)) + chromeW
                let fittedH = ceil(px.height * min(scale, 1.0)) + chromeH
                let finalW = min(maxW, max(minW, fittedW))
                let finalH = min(maxH, max(minH, fittedH))
                return NSSize(width: finalW, height: finalH)
            }
            return NSSize(width: min(920, maxW), height: min(640, maxH))
        }

        let width = min(780, max(560, floor(visibleFrame.width * 0.62)))
        let height = min(560, max(400, floor(visibleFrame.height * 0.66)))
        return NSSize(
            width: min(width, max(320, visibleFrame.width - 32)),
            height: min(height, max(280, visibleFrame.height - 32))
        )
    }

    private func toggleQuickLook(for entry: ClipboardEntry) {
        if quickLookPanel?.isVisible == true {
            if state.quickLookEntry?.id == entry.id {
                closeQuickLook()
                return
            }
            closeQuickLook()
        }
        state.quickLookEntry = entry

        let screen = panel?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let resolvedImageData = entry.isImage ? ClipboardRepository().resolveDataSync(for: entry) : Data()
        let pixelSize = entry.isImage ? Self.imagePixelSize(from: resolvedImageData) : nil
        let size = Self.quickLookPanelSize(for: entry, imagePixelSize: pixelSize, in: visible)

        let originX = visible.midX - size.width / 2
        let idealY = visible.midY - size.height / 2
        let originY = min(max(visible.minY + 12, idealY), visible.maxY - size.height - 12)
        let frame = NSRect(x: originX, y: originY, width: size.width, height: size.height)

        let qlPanel = TopClipboardDockPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        qlPanel.level = .floating
        qlPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        qlPanel.backgroundColor = .clear
        qlPanel.isOpaque = false
        qlPanel.hasShadow = true
        qlPanel.contentView = NSHostingView(
            rootView: TopClipboardQuickLookView(
                entry: entry,
                pixelSize: pixelSize,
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
    @State private var displayItems: [TopClipboardDisplayItem] = []

    private var filteredEntries: [ClipboardEntry] {
        Self.filteredEntries(from: viewModel.entries, filter: state.filter)
    }

    private func rebuildDisplayItems(from entries: [ClipboardEntry]? = nil) {
        let source = entries ?? viewModel.entries
        let filtered = Self.filteredEntries(from: source, filter: state.filter)
        let now = Date()
        displayItems = filtered.enumerated().map { index, entry in
            let stableID = entry.id ?? Int64(-index - 1)
            let seed = "\(stableID)-\(entry.createdAt.timeIntervalSince1970)-\(entry.previewText.prefix(16))"
            return TopClipboardDisplayItem(
                stableID: stableID,
                index: index,
                entry: entry,
                metrics: Self.organicHangingMetrics(seed: seed),
                appDisplayName: TopClipboardMetadataCache.appDisplayName(for: entry.sourceAppBundleId),
                relativeTimeText: TopClipboardMetadataCache.relativeTime(for: entry.createdAt, relativeTo: now),
                cardPreviewText: TopClipboardMetadataCache.cardPreviewText(for: entry)
            )
        }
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

            if displayItems.isEmpty {
                emptyPill
                    .padding(.leading, 8)
                Spacer(minLength: 0)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 16) {
                            ForEach(displayItems) { item in
                                RopeClipboardNode(
                                    item: item,
                                    isSelected: item.index == state.selectedIndex,
                                    isWheelScrolling: state.isWheelScrolling,
                                    onSelect: {
                                        state.selectByMouse(item.index)
                                    },
                                    onSelectAndPaste: {
                                        state.selectByMouse(item.index)
                                        onPaste(item.entry)
                                    },
                                    onTogglePin: {
                                        Task { await viewModel.togglePin(item.entry) }
                                    },
                                    onQuickLook: {
                                        state.selectByMouse(item.index)
                                        onQuickLook(item.entry)
                                    },
                                    onDelete: {
                                        Task { await viewModel.delete(item.entry) }
                                    }
                                )
                                .id(item.stableID)
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(alignment: .topLeading) {
                            RopeCurveShape(nodeCount: displayItems.count, nodeWidth: 216, spacing: 16)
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
                                .frame(
                                    width: max(1, CGFloat(max(1, displayItems.count)) * (216 + 16) + 28),
                                    height: 30
                                )
                                .padding(.top, 8)
                                .allowsHitTesting(false)
                        }
                        .background(Color.black.opacity(0.001))
                        .contentShape(Rectangle())
                        .padding(.vertical, 2)
                    }
                    .scrollIndicators(.hidden)
                    .hideAppKitScrollIndicators()
                    .onChange(of: state.scrollRequestToken) { _, _ in
                        guard !displayItems.isEmpty else { return }
                        let safeIndex = min(max(0, state.selectedIndex), displayItems.count - 1)
                        let targetID = displayItems[safeIndex].stableID
                        withAnimation(.easeOut(duration: 0.16)) {
                            proxy.scrollTo(targetID, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.clear)
        .onAppear {
            rebuildDisplayItems()
        }
        .onReceive(viewModel.$entries) { entries in
            rebuildDisplayItems(from: entries)
        }
        .onChange(of: viewModel.searchText) { _, _ in
            state.resetSelectionToStart()
            Task { await viewModel.performSearch() }
        }
        .onChange(of: state.filter) { _, _ in
            state.resetSelectionToStart()
            rebuildDisplayItems()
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
    private let cache: NSCache<NSNumber, NSImage> = {
        let cache = NSCache<NSNumber, NSImage>()
        cache.countLimit = 80
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    private init() {}

    func image(for id: Int64?) -> NSImage? {
        guard let id else { return nil }
        return cache.object(forKey: NSNumber(value: id))
    }

    func store(_ image: NSImage, for id: Int64?) {
        guard let id else { return }
        let cost = max(1, Int(image.size.width * image.size.height * 4))
        cache.setObject(image, forKey: NSNumber(value: id), cost: cost)
    }

    nonisolated static func decodeThumbnail(from data: Data, maxPixelSize: Int = 420) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ) else {
            return nil
        }
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

private struct RopeClipboardNode: View {
    let item: TopClipboardDisplayItem
    let isSelected: Bool
    let isWheelScrolling: Bool
    let onSelect: () -> Void
    let onSelectAndPaste: () -> Void
    let onTogglePin: () -> Void
    let onQuickLook: () -> Void
    let onDelete: () -> Void

    @State private var hovered = false
    @State private var decodedThumbnail: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var entry: ClipboardEntry { item.entry }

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
                .frame(width: 1.5, height: item.metrics.cordLength)

            Text(item.relativeTimeText)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background((isSelected || hovered ? FeaturePalette.accent.opacity(0.88) : Color.black.opacity(0.55)), in: Capsule())
                .padding(.bottom, 4)

            cardView
                .rotationEffect(.degrees((hovered || isSelected) ? 0 : item.metrics.tiltDegrees), anchor: .top)
                .offset(y: hovered ? 2 : 0)
        }
        .frame(width: 216, alignment: .top)
        .contentShape(Rectangle())
        .onHover { hovering in
            if !isWheelScrolling || !hovering {
                hovered = hovering
            }
        }
        .onChange(of: isWheelScrolling) { _, scrolling in
            if scrolling && hovered {
                hovered = false
            }
        }
        .animation(reduceMotion || isWheelScrolling ? nil : .easeOut(duration: 0.16), value: hovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isSelected)
        .task(id: item.stableID) {
            guard entry.isImage else {
                decodedThumbnail = nil
                return
            }
            if let cached = TopClipboardImageCache.shared.image(for: entry.id) {
                decodedThumbnail = cached
                return
            }
            let rawData = await ClipboardRepository().resolveData(for: entry)
            guard !rawData.isEmpty, !Task.isCancelled else { return }
            let entryID = entry.id
            let img = await Task.detached(priority: .userInitiated) {
                TopClipboardImageCache.decodeThumbnail(from: rawData)
            }.value
            guard !Task.isCancelled else { return }
            if let img {
                TopClipboardImageCache.shared.store(img, for: entryID)
                decodedThumbnail = img
            }
        }
    }

    private var cardView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(item.appDisplayName)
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
                    Text(item.cardPreviewText)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.92))
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                HStack(spacing: 6) {
                    Text(entry.contentTypeEnum?.displayName ?? "文本")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    if entry.isImage, !(entry.ocrText ?? "").isEmpty {
                        Text("OCR")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(FeaturePalette.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(FeaturePalette.accent.opacity(0.14), in: Capsule())
                    }
                    Spacer()
                    if entry.isImage {
                        Button {
                            ClipboardImageQuickActions.copyOCRText(for: entry)
                        } label: {
                            Image(systemName: "text.viewfinder")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("复制图中文字"))

                        Button {
                            ClipboardImageQuickActions.explainErrorWithAI(for: entry)
                        } label: {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("AI 解释报错"))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: onSelectAndPaste)
            .simultaneousGesture(TapGesture(count: 1).onEnded { onSelect() })
        }
        .padding(10)
        .frame(width: 216, height: 142)
        .clipped()
        .background(
            Color(nsColor: .windowBackgroundColor).opacity(0.62)
                .background(.ultraThinMaterial)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    isSelected ? FeaturePalette.accent : (hovered ? Color.white.opacity(0.5) : Color.white.opacity(0.3)),
                    lineWidth: isSelected ? 1.6 : 0.85
                )
        )
        .compositingGroup()
        .shadow(color: .black.opacity(isSelected || hovered ? 0.20 : 0.12), radius: isSelected || hovered ? 9 : 5, y: 3)
    }
}

private struct TopClipboardQuickLookView: View {
    let entry: ClipboardEntry
    let pixelSize: CGSize?
    let onPaste: () -> Void
    let onClose: () -> Void

    @State private var decodedImage: NSImage?
    @State private var actualSizeMode = false
    @State private var copiedOCRText = false

    private var actualImageDisplaySize: CGSize {
        if let pixelSize, pixelSize.width > 0, pixelSize.height > 0 {
            let scale = NSScreen.main?.backingScaleFactor ?? 2.0
            return CGSize(
                width: max(1, pixelSize.width / scale),
                height: max(1, pixelSize.height / scale)
            )
        }
        if let decodedImage, decodedImage.size.width > 0, decodedImage.size.height > 0 {
            return decodedImage.size
        }
        return CGSize(width: 480, height: 320)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(L10n.tr("剪贴板速览"))
                    .font(.system(size: 14, weight: .semibold))
                if entry.isImage, let pixelSize, pixelSize.width > 0, pixelSize.height > 0 {
                    Text("\(Int(pixelSize.width)) × \(Int(pixelSize.height))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                Spacer()
                if entry.isImage {
                    Button {
                        ClipboardImageQuickActions.copyOCRText(for: entry)
                        copiedOCRText = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedOCRText = false }
                    } label: {
                        Text(copiedOCRText ? L10n.tr("已复制") : L10n.tr("复制文字"))
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        ClipboardImageQuickActions.explainErrorWithAI(for: entry)
                        onClose()
                    } label: {
                        Text(L10n.tr("AI 解释报错"))
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        actualSizeMode.toggle()
                    } label: {
                        Text(actualSizeMode ? L10n.tr("适应窗口") : L10n.tr("1:1 原图"))
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if entry.isImage {
                if let img = decodedImage ?? TopClipboardImageCache.shared.image(for: entry.id) {
                    if actualSizeMode {
                        let size = actualImageDisplaySize
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: img)
                                .resizable()
                                .frame(width: size.width, height: size.height)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onTapGesture(count: 2) { actualSizeMode.toggle() }
                    } else {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .onTapGesture(count: 2) { actualSizeMode.toggle() }
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    Text(entry.plainText ?? entry.previewText)
                        .font(.system(size: 13))
                        .lineSpacing(3)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            AcrylicVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.45))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.9)
        )
        .task(id: entry.id) {
            guard entry.isImage else {
                decodedImage = nil
                return
            }
            let rawData = await ClipboardRepository().resolveData(for: entry)
            guard !rawData.isEmpty, !Task.isCancelled else { return }
            let img = await Task.detached(priority: .userInitiated) {
                NSImage(data: rawData)
            }.value
            guard !Task.isCancelled else { return }
            decodedImage = img
        }
    }
}
