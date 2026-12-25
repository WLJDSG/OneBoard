import AppKit
import ImageIO
import SwiftUI

struct TopAcrylicClipboardView: View {
    @ObservedObject var viewModel: ClipboardListViewModel
    @ObservedObject var state: TopAcrylicClipboardState
    let onPaste: (ClipboardEntry) -> Void
    let onQuickLook: (ClipboardEntry) -> Void
    let onClose: () -> Void

    @State var confirmClear = false
    @State var displayItems: [TopClipboardDisplayItem] = []

    var filteredEntries: [ClipboardEntry] {
        Self.filteredEntries(from: viewModel.entries, filter: state.filter)
    }

    func rebuildDisplayItems(from entries: [ClipboardEntry]? = nil) {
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

    var controlCapsule: some View {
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
                TopClipboardSearchInput(
                    text: $viewModel.searchText,
                    placeholder: L10n.tr("搜索剪贴板"),
                    onRegisterField: { state.searchField = $0 }
                )
                .frame(width: 160, height: 16)
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.clearSearch()
                        if let field = state.searchField {
                            field.window?.makeFirstResponder(field)
                        }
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
            .contentShape(Capsule())
            .onTapGesture {
                if let field = state.searchField {
                    field.window?.makeFirstResponder(field)
                }
            }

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

    var emptyPill: some View {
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

final class TopClipboardSearchField: NSTextField, NSTextFieldDelegate {
    var onTextChange: ((String) -> Void)?

    func controlTextDidChange(_ notification: Notification) {
        onTextChange?(stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) ||
            commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            return true
        }
        return false
    }
}

private struct TopClipboardSearchInput: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onRegisterField: (NSTextField) -> Void

    func makeNSView(context: Context) -> TopClipboardSearchField {
        let field = TopClipboardSearchField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 11.5)
        field.textColor = .labelColor
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.delegate = field
        field.onTextChange = { [self] newValue in
            if text != newValue {
                text = newValue
            }
        }
        onRegisterField(field)
        return field
    }

    func updateNSView(_ field: TopClipboardSearchField, context: Context) {
        field.placeholderString = placeholder
        field.onTextChange = { [self] newValue in
            if text != newValue {
                text = newValue
            }
        }
        if field.stringValue != text && (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
        onRegisterField(field)
    }
}

