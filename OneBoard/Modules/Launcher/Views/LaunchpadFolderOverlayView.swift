import AppKit
import SwiftUI

/// 全屏启动台文件夹展开浮层：GPU 零重绘暗色幕布、同步原位弹簧缩放展开/收起、顶部可编辑标题、0.5s 拖出自动关闭并无缝继续主网格摆放。
struct LaunchpadFolderOverlayView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    @ObservedObject var motion: LaunchpadMotionState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let folder: LaunchpadFolder
    let onExtractToMainGrid: (String, CGPoint) -> Void

    @State private var folderName: String
    @State private var isHoveringTitle = false
    @State private var rootOverlaySize: CGSize = CGSize(width: 1440, height: 900)
    @State private var draggingBundleID: String?
    @State private var dragLocation: CGPoint?
    @State private var extractedToMainGrid = false
    @State private var outsideExitTask: Task<Void, Never>?
    @FocusState private var isEditingTitle: Bool

    init(
        viewModel: LaunchpadViewModel,
        motion: LaunchpadMotionState,
        folder: LaunchpadFolder,
        onExtractToMainGrid: @escaping (String, CGPoint) -> Void
    ) {
        self.viewModel = viewModel
        self.motion = motion
        self.folder = folder
        self.onExtractToMainGrid = onExtractToMainGrid
        _folderName = State(initialValue: folder.name)
    }

    private func computedCardFrame(in rootSize: CGSize) -> CGRect {
        let cardWidth: CGFloat = 530
        let rowCount = max(1, Int(ceil(Double(folder.appBundleIDs.count) / 4.0)))
        let cardHeight: CGFloat = rowCount > 3
            ? 408
            : (CGFloat(rowCount) * 104 + CGFloat(max(0, rowCount - 1)) * 20 + 60)
        let titleAndSpacing: CGFloat = 68
        let totalHeight = cardHeight + titleAndSpacing
        let x = (rootSize.width - cardWidth) / 2
        let y = (rootSize.height - totalHeight) / 2 + titleAndSpacing
        return CGRect(x: x, y: y, width: cardWidth, height: cardHeight)
    }

    private var isDraggingOutsideCard: Bool {
        guard let loc = dragLocation else { return false }
        return !computedCardFrame(in: rootOverlaySize).contains(loc)
    }

    var body: some View {
        let p = motion.folderProgress
        GeometryReader { rootGeo in
            let center = CGPoint(x: rootGeo.size.width / 2, y: rootGeo.size.height / 2)
            let anchor = viewModel.folderSourceAnchor ?? center
            let offsetFromCenter = CGSize(
                width: (1 - p) * (anchor.x - center.x) * 0.72,
                height: (1 - p) * (anchor.y - center.y) * 0.72
            )
            let cardScale: CGFloat = reduceMotion ? 1.0 : (0.28 + 0.72 * p)

            ZStack {
                Color(red: 0.02, green: 0.05, blue: 0.12, opacity: 0.52)
                    .ignoresSafeArea()
                    .opacity(Double(p))
                    .onTapGesture {
                        commitTitle()
                        viewModel.requestCloseFolder()
                    }

                VStack(spacing: 22) {
                    titleHeader

                    folderGlassCard
                        .scaleEffect(isDraggingOutsideCard ? 0.96 : 1.0)
                        .animation(.spring(response: 0.24, dampingFraction: 0.85), value: isDraggingOutsideCard)
                }
                .compositingGroup()
                .scaleEffect(cardScale)
                .offset(offsetFromCenter)
                .opacity(Double(p))

                if !extractedToMainGrid, let draggingID = draggingBundleID, let loc = dragLocation {
                    folderAppTileContent(bundleID: draggingID, isSelected: false)
                        .scaleEffect(1.12)
                        .shadow(color: .black.opacity(0.42), radius: 18, y: 8)
                        .position(loc)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: rootGeo.size.width, height: rootGeo.size.height)
            .coordinateSpace(name: "folderOverlay")
            .onAppear { rootOverlaySize = rootGeo.size }
            .onChange(of: rootGeo.size) { _, newSize in rootOverlaySize = newSize }
        }
        .onChange(of: folder.name) { _, newName in
            if !isEditingTitle {
                folderName = newName
            }
        }
        .onChange(of: isEditingTitle) { _, focused in
            if !focused {
                commitTitle()
            }
        }
        .onChange(of: viewModel.focusFolderTitleTrigger) { _, _ in
            DispatchQueue.main.async {
                isEditingTitle = true
            }
        }
        .onDisappear {
            outsideExitTask?.cancel()
            commitTitle()
        }
    }

    private var titleHeader: some View {
        HStack(spacing: 8) {
            TextField(L10n.tr("文件夹名称"), text: $folderName)
                .textFieldStyle(.plain)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                .multilineTextAlignment(.center)
                .focused($isEditingTitle)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 110, maxWidth: 340)
                .onSubmit {
                    commitTitle()
                    isEditingTitle = false
                }

            Button {
                isEditingTitle = true
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(isHoveringTitle || isEditingTitle ? 0.95 : 0.60))
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L10n.tr("编辑文件夹名称"))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(
            Capsule(style: .continuous)
                .fill(Color(red: 0.08, green: 0.14, blue: 0.28, opacity: isEditingTitle ? 0.85 : (isHoveringTitle ? 0.62 : 0.36)))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(.white.opacity(isEditingTitle ? 0.48 : 0.18), lineWidth: 1)
        )
        .onHover { isHoveringTitle = $0 }
        .onTapGesture {
            isEditingTitle = true
        }
    }

    private var folderGlassCard: some View {
        let columns = Array(repeating: GridItem(.fixed(102), spacing: 18), count: 4)
        let rowCount = max(1, Int(ceil(Double(folder.appBundleIDs.count) / 4.0)))
        let needsScroll = rowCount > 3

        return Group {
            if needsScroll {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(folder.appBundleIDs, id: \.self) { bundleID in
                            folderAppTile(bundleID: bundleID)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(height: 360)
                .scrollIndicators(.hidden)
            } else {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(folder.appBundleIDs, id: \.self) { bundleID in
                        folderAppTile(bundleID: bundleID)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(width: 530)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.18, green: 0.26, blue: 0.42, opacity: 0.72),
                            Color(red: 0.10, green: 0.16, blue: 0.29, opacity: 0.68),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.white.opacity(0.26), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.38), radius: 30, y: 14)
        .onTapGesture {
            if isEditingTitle {
                commitTitle()
                isEditingTitle = false
            }
        }
    }

    private func folderAppTile(bundleID: String) -> some View {
        let entry = viewModel.appEntry(for: bundleID)
        let title = entry?.localizedName ?? bundleID
        let isSelected = viewModel.selectedFolderAppBundleID == bundleID
        let isDragged = draggingBundleID == bundleID

        return folderAppTileContent(bundleID: bundleID, isSelected: isSelected)
            .opacity(isDragged ? 0.15 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                if isEditingTitle {
                    commitTitle()
                    isEditingTitle = false
                }
                viewModel.launchApp(bundleID: bundleID)
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.18)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("folderOverlay")))
                    .onChanged { value in
                        guard !extractedToMainGrid else { return }
                        if case .second(true, let drag?) = value {
                            if draggingBundleID == nil {
                                draggingBundleID = bundleID
                            }
                            dragLocation = drag.location
                            evaluateOutsideDragTimer(bundleID: bundleID, location: drag.location)
                        }
                    }
                    .onEnded { _ in
                        outsideExitTask?.cancel()
                        outsideExitTask = nil
                        guard !extractedToMainGrid else { return }
                        guard draggingBundleID == bundleID else { return }
                        let shouldRemove = isDraggingOutsideCard
                        draggingBundleID = nil
                        dragLocation = nil
                        if shouldRemove {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                viewModel.moveAppOutOfFolder(bundleID: bundleID, folderID: folder.id)
                                viewModel.requestCloseFolder()
                            }
                        }
                    }
            )
            .contextMenu {
                Button(L10n.format("打开 %@", title)) {
                    viewModel.launchApp(bundleID: bundleID)
                }
                Button(L10n.tr("移出文件夹")) {
                    viewModel.moveAppOutOfFolder(bundleID: bundleID, folderID: folder.id)
                }
                Button(L10n.tr("在 Finder 中显示")) {
                    viewModel.revealInFinder(bundleID: bundleID)
                }
                Divider()
                Button(L10n.tr("从启动台隐藏"), role: .destructive) {
                    viewModel.hideApp(bundleID: bundleID)
                }
            }
    }

    private func evaluateOutsideDragTimer(bundleID: String, location: CGPoint) {
        let outside = !computedCardFrame(in: rootOverlaySize).contains(location)
        if !outside {
            outsideExitTask?.cancel()
            outsideExitTask = nil
            return
        }
        guard outsideExitTask == nil else { return }
        outsideExitTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, draggingBundleID == bundleID, !extractedToMainGrid else { return }
            if (NSEvent.pressedMouseButtons & 1) == 0 {
                draggingBundleID = nil
                dragLocation = nil
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    viewModel.moveAppOutOfFolder(bundleID: bundleID, folderID: folder.id, persist: true)
                    viewModel.requestCloseFolder()
                }
                return
            }
            extractedToMainGrid = true
            let currentLoc = dragLocation ?? location
            draggingBundleID = nil
            dragLocation = nil
            onExtractToMainGrid(bundleID, currentLoc)
        }
    }

    private func folderAppTileContent(bundleID: String, isSelected: Bool) -> some View {
        let entry = viewModel.appEntry(for: bundleID)
        let title = entry?.localizedName ?? bundleID
        let icon = viewModel.appIcon(for: bundleID)

        return VStack(spacing: 8) {
            Group {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                } else {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(.white.opacity(0.15))
                }
            }
            .frame(width: 68, height: 68)
            .scaleEffect(isSelected ? 1.07 : 1.0)
            .shadow(
                color: isSelected ? FeaturePalette.accent.opacity(0.55) : .black.opacity(0.25),
                radius: isSelected ? 14 : 6,
                y: isSelected ? 4 : 2
            )
            .animation(.easeOut(duration: 0.14), value: isSelected)

            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.92))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? FeaturePalette.accent : Color.clear)
                )
                .shadow(color: .black.opacity(isSelected ? 0 : 0.35), radius: 2, y: 1)
        }
        .frame(width: 96)
    }

    private func commitTitle() {
        let cleaned = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            folderName = folder.name
            return
        }
        viewModel.renameFolder(id: folder.id, newName: cleaned)
    }
}
