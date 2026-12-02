import AppKit
import SwiftUI

@MainActor
private final class FolderDragCoordinator: ObservableObject {
    var didReorder = false
    var lastReorderTime: TimeInterval = 0
    var edgeFlipDirection: Int = 0
    var edgeFlipTask: Task<Void, Never>?
    nonisolated(unsafe) private var eventMonitor: Any?

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func startEventMonitor(
        onMoved: @escaping @MainActor (CGPoint) -> Void,
        onEnded: @escaping @MainActor () -> Void
    ) {
        stopEventMonitor()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .mouseMoved]) { event in
            MainActor.assumeIsolated {
                if event.type == .leftMouseUp || (NSEvent.pressedMouseButtons & 1) == 0 {
                    onEnded()
                    return
                }
                if let window = event.window ?? NSApp.keyWindow {
                    let screenLoc = NSEvent.mouseLocation
                    let point = CGPoint(
                        x: screenLoc.x - window.frame.minX,
                        y: window.frame.maxY - screenLoc.y
                    )
                    onMoved(point)
                }
            }
            return event
        }
    }

    func stopEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}

private struct FolderHorizontalOffsetLayer<Content: View>: View {
    @ObservedObject var paging: LaunchpadPagingOffsetState
    let content: Content

    init(paging: LaunchpadPagingOffsetState, @ViewBuilder content: () -> Content) {
        self.paging = paging
        self.content = content()
    }

    var body: some View {
        let isPagingActive = paging.isDraggingPage || abs(paging.pageOffsetX) > 0.5
        content
            .offset(x: paging.pageOffsetX)
            .allowsHitTesting(!isPagingActive || paging.pageOffsetX == 0)
    }
}

/// 全屏启动台文件夹展开浮层：GPU 零重绘暗色幕布、同步原位弹簧缩放展开/收起、顶部可编辑标题、水平分页、0.5s 拖出自动关闭并无缝继续主网格摆放。
struct LaunchpadFolderOverlayView: View {
    static let itemsPerPage = LaunchpadViewModel.folderItemsPerPage
    static let cardWidth: CGFloat = 600
    static let iconSize: CGFloat = 76
    static let cellWidth: CGFloat = 112
    static let hSpacing: CGFloat = 24
    static let rowHeight: CGFloat = 114
    static let vSpacing: CGFloat = 24
    static let horizontalPadding: CGFloat = (cardWidth - (4 * cellWidth + 3 * hSpacing)) / 2
    static let topPadding: CGFloat = 32
    static let bottomPaddingSinglePage: CGFloat = 32
    static let bottomPaddingMultiPage: CGFloat = 20
    static let pageDotsAreaHeight: CGFloat = 26

    @ObservedObject var viewModel: LaunchpadViewModel
    @ObservedObject var motion: LaunchpadMotionState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let folder: LaunchpadFolder
    let rootSize: CGSize
    let isPendingMerge: Bool
    let isDraggingOutsidePendingCard: Bool
    let isLandingIntoPendingCard: Bool
    let onExtractToMainGrid: (String, CGPoint) -> Void

    @State private var folderName: String
    @State private var isHoveringTitle = false
    @State private var draggingBundleID: String?
    @State private var dragLocation: CGPoint?
    @State private var extractedToMainGrid = false
    @State private var outsideExitTask: Task<Void, Never>?
    @StateObject private var dragCoordinator = FolderDragCoordinator()
    @FocusState private var isEditingTitle: Bool

    init(
        viewModel: LaunchpadViewModel,
        motion: LaunchpadMotionState,
        folder: LaunchpadFolder,
        rootSize: CGSize,
        isPendingMerge: Bool = false,
        isDraggingOutsidePendingCard: Bool = false,
        isLandingIntoPendingCard: Bool = false,
        onExtractToMainGrid: @escaping (String, CGPoint) -> Void
    ) {
        self.viewModel = viewModel
        self.motion = motion
        self.folder = folder
        self.rootSize = rootSize
        self.isPendingMerge = isPendingMerge
        self.isDraggingOutsidePendingCard = isDraggingOutsidePendingCard
        self.isLandingIntoPendingCard = isLandingIntoPendingCard
        self.onExtractToMainGrid = onExtractToMainGrid
        _folderName = State(initialValue: folder.name)
    }

    static func cardFrame(in rootSize: CGSize, itemCount: Int) -> CGRect {
        let pageCount = max(1, Int(ceil(Double(max(1, itemCount)) / Double(itemsPerPage))))
        let cardHeight: CGFloat
        if pageCount > 1 {
            cardHeight = 3 * rowHeight + 2 * vSpacing + topPadding + pageDotsAreaHeight + bottomPaddingMultiPage
        } else {
            let rowCount = max(1, Int(ceil(Double(max(1, itemCount)) / 4.0)))
            cardHeight = CGFloat(rowCount) * rowHeight + CGFloat(max(0, rowCount - 1)) * vSpacing + topPadding + bottomPaddingSinglePage
        }
        let x = (rootSize.width - cardWidth) / 2
        let y = (rootSize.height - cardHeight) / 2 + 26
        return CGRect(x: x, y: y, width: cardWidth, height: cardHeight)
    }

    static func dropSlotCenter(at index: Int, in rootSize: CGSize, totalSlotCount: Int) -> CGPoint {
        let cardRect = cardFrame(in: rootSize, itemCount: totalSlotCount)
        let columns = 4
        let localIndex = max(0, index) % itemsPerPage
        let col = localIndex % columns
        let row = localIndex / columns
        let x = cardRect.minX + horizontalPadding + CGFloat(col) * (cellWidth + hSpacing) + cellWidth / 2
        let y = cardRect.minY + topPadding + CGFloat(row) * (rowHeight + vSpacing) + rowHeight / 2
        return CGPoint(x: x, y: y)
    }

    static func reorderTargetIndex(
        at overlayPoint: CGPoint,
        in rootSize: CGSize,
        totalCount: Int,
        currentPage: Int,
        draggedIndex: Int?
    ) -> Int? {
        guard totalCount > 1 else { return nil }
        let cardRect = cardFrame(in: rootSize, itemCount: totalCount)
        guard cardRect.contains(overlayPoint) else { return nil }
        let colStride = cellWidth + hSpacing
        let rowStride = rowHeight + vSpacing
        let col = min(3, max(0, Int(floor((overlayPoint.x - (cardRect.minX + horizontalPadding) + hSpacing / 2) / colStride))))
        let row = min(2, max(0, Int(floor((overlayPoint.y - (cardRect.minY + topPadding) + vSpacing / 2) / rowStride))))
        let rawIndex = max(0, currentPage) * itemsPerPage + row * 4 + col
        let clamped = min(max(0, rawIndex), totalCount - 1)
        if draggedIndex == clamped {
            return nil
        }
        return clamped
    }

    private func computedCardFrame(in rootSize: CGSize) -> CGRect {
        Self.cardFrame(in: rootSize, itemCount: folder.appBundleIDs.count + (isPendingMerge ? 1 : 0))
    }

    private var isDraggingOutsideCard: Bool {
        guard let loc = dragLocation else { return false }
        return !computedCardFrame(in: rootSize).contains(loc)
    }

    var body: some View {
        let p = motion.folderProgress
        let displaySlotCount = folder.appBundleIDs.count + (isPendingMerge ? 1 : 0)
        let cardRect = Self.cardFrame(in: rootSize, itemCount: displaySlotCount)
        let cardCenter = CGPoint(x: cardRect.midX, y: cardRect.midY)
        let anchor = viewModel.folderSourceAnchor ?? cardCenter
        let offsetFromCenter = CGSize(
            width: (1 - p) * (anchor.x - cardCenter.x),
            height: (1 - p) * (anchor.y - cardCenter.y)
        )
        let cardScale: CGFloat = reduceMotion ? 1.0 : (0.18 + 0.82 * p)
        let outsideScale: CGFloat = (isDraggingOutsideCard || isDraggingOutsidePendingCard) ? 0.96 : 1.0
        let titleP: Double = reduceMotion ? Double(p) : max(0, min(1, (Double(p) - 0.38) / 0.52))

        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .opacity(Double(p))
                .allowsHitTesting(!isPendingMerge)
                .onTapGesture {
                    guard !isPendingMerge else { return }
                    commitTitle()
                    isEditingTitle = false
                    viewModel.requestCloseFolder()
                }

            folderGlassCard
                .scaleEffect(cardScale * outsideScale)
                .offset(offsetFromCenter)
                .opacity(min(1.0, Double(p) * 2.2))
                .animation(.spring(response: 0.24, dampingFraction: 0.85), value: isDraggingOutsideCard || isDraggingOutsidePendingCard)
                .position(cardCenter)
                .allowsHitTesting(!isPendingMerge)

            titleHeader
                .position(x: cardRect.midX, y: cardRect.minY - 46)
                .opacity(titleP)
                .offset(y: reduceMotion ? 0 : CGFloat((1 - titleP) * 10))
                .allowsHitTesting(!isPendingMerge)

            if !extractedToMainGrid, let draggingID = draggingBundleID, let loc = dragLocation {
                folderAppTileContent(bundleID: draggingID, isSelected: false)
                    .scaleEffect(1.12)
                    .shadow(color: .black.opacity(0.42), radius: 18, y: 8)
                    .position(loc)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: rootSize.width, height: rootSize.height)
        .coordinateSpace(name: "folderOverlay")
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(10)) {
                viewModel.triggerFolderOpenAnimationIfNeeded()
            }
        }
        .onChange(of: folder.id) { _, _ in
            folderName = folder.name
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(10)) {
                viewModel.triggerFolderOpenAnimationIfNeeded()
            }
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
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) {
                isEditingTitle = true
            }
        }
        .onDisappear {
            outsideExitTask?.cancel()
            outsideExitTask = nil
            dragCoordinator.edgeFlipTask?.cancel()
            dragCoordinator.edgeFlipTask = nil
            dragCoordinator.stopEventMonitor()
            commitTitle()
        }
    }

    private var titleHeader: some View {
        TextField(L10n.tr("文件夹名称"), text: $folderName)
            .textFieldStyle(.plain)
            .font(.system(size: 30, weight: .medium))
            .foregroundStyle(.white.opacity(0.96))
            .shadow(color: .black.opacity(0.28), radius: 8, y: 2)
            .multilineTextAlignment(.center)
            .focused($isEditingTitle)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 120, maxWidth: 380)
            .onSubmit {
                commitTitle()
                isEditingTitle = false
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(.white.opacity(isEditingTitle ? 0.16 : (isHoveringTitle ? 0.10 : 0.0)))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(.white.opacity(isEditingTitle ? 0.38 : 0.0), lineWidth: 1)
            )
            .animation(.easeOut(duration: 0.15), value: isHoveringTitle)
            .animation(.easeOut(duration: 0.15), value: isEditingTitle)
            .onHover { isHoveringTitle = $0 }
            .help(L10n.tr("编辑文件夹名称"))
    }

    private var folderGlassCard: some View {
        let bundleIDs = folder.appBundleIDs
        let displayCount = bundleIDs.count + (isPendingMerge ? 1 : 0)
        let pageCount = max(1, Int(ceil(Double(max(1, displayCount)) / Double(Self.itemsPerPage))))
        let currentPage = min(viewModel.folderCurrentPage, pageCount - 1)
        let minPage = max(0, currentPage - 1)
        let maxPage = min(pageCount - 1, currentPage + 1)
        let singlePageRowCount = max(1, Int(ceil(Double(max(1, displayCount)) / 4.0)))
        let pagerHeight: CGFloat = pageCount > 1
            ? (3 * Self.rowHeight + 2 * Self.vSpacing)
            : (CGFloat(singlePageRowCount) * Self.rowHeight + CGFloat(max(0, singlePageRowCount - 1)) * Self.vSpacing)

        return VStack(spacing: 0) {
            FolderHorizontalOffsetLayer(paging: motion.folderPaging) {
                ZStack(alignment: .topLeading) {
                    ForEach(minPage...maxPage, id: \.self) { pageIndex in
                        folderPageGrid(
                            pageIndex: pageIndex,
                            bundleIDs: bundleIDs
                        )
                        .frame(width: Self.cardWidth, height: pagerHeight, alignment: .topLeading)
                        .offset(x: CGFloat(pageIndex - currentPage) * Self.cardWidth)
                    }
                }
            }
            .frame(width: Self.cardWidth, height: pagerHeight, alignment: .topLeading)
            .clipped()

            if pageCount > 1 {
                folderPageDots(pageCount: pageCount, currentPage: currentPage)
                    .padding(.top, 6)
            }
        }
        .padding(.top, Self.topPadding)
        .padding(.bottom, pageCount > 1 ? Self.bottomPaddingMultiPage : Self.bottomPaddingSinglePage)
        .frame(width: Self.cardWidth, height: Self.cardFrame(in: rootSize, itemCount: displayCount).height)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.16), .white.opacity(0.08)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            .environment(\.colorScheme, .dark)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.38), .white.opacity(0.16), .white.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.32), radius: 34, y: 16)
        .onTapGesture {
            if isEditingTitle {
                commitTitle()
                isEditingTitle = false
            }
        }
    }

    private func folderPageGrid(pageIndex: Int, bundleIDs: [String]) -> some View {
        let start = pageIndex * Self.itemsPerPage
        let end = min(bundleIDs.count, start + Self.itemsPerPage)
        let pageBundleIDs = start < end ? Array(bundleIDs[start..<end]) : []
        let colStride = Self.cellWidth + Self.hSpacing
        let rowStride = Self.rowHeight + Self.vSpacing

        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(pageBundleIDs.enumerated()), id: \.element) { localIndex, bundleID in
                let col = localIndex % 4
                let row = localIndex / 4
                let x = Self.horizontalPadding + CGFloat(col) * colStride + Self.cellWidth / 2
                let y = CGFloat(row) * rowStride + Self.rowHeight / 2
                folderAppTile(bundleID: bundleID)
                    .frame(width: Self.cellWidth, height: Self.rowHeight)
                    .position(x: x, y: y)
                    .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86), value: localIndex)
            }
            if isPendingMerge && bundleIDs.count >= start && bundleIDs.count < start + Self.itemsPerPage {
                let localIndex = bundleIDs.count - start
                let col = localIndex % 4
                let row = localIndex / 4
                let x = Self.horizontalPadding + CGFloat(col) * colStride + Self.cellWidth / 2
                let y = CGFloat(row) * rowStride + Self.rowHeight / 2
                pendingDropSlot
                    .frame(width: Self.cellWidth, height: Self.rowHeight)
                    .position(x: x, y: y)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func folderPageDots(pageCount: Int, currentPage: Int) -> some View {
        HStack(spacing: 8) {
            ForEach(0..<pageCount, id: \.self) { index in
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                        viewModel.setFolderPage(index)
                    }
                } label: {
                    Circle()
                        .fill(Color.white.opacity(index == currentPage ? 0.95 : 0.34))
                        .frame(width: 7, height: 7)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 20)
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
                LongPressGesture(minimumDuration: 0.35)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("folderOverlay")))
                    .onChanged { value in
                        guard !extractedToMainGrid else { return }
                        if case .second(true, let drag) = value {
                            if draggingBundleID == nil {
                                guard (NSEvent.pressedMouseButtons & 1) != 0 else { return }
                                draggingBundleID = bundleID
                                dragCoordinator.didReorder = false
                                dragCoordinator.lastReorderTime = 0
                                dragCoordinator.edgeFlipDirection = 0
                                dragCoordinator.edgeFlipTask?.cancel()
                                dragCoordinator.edgeFlipTask = nil
                                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                                dragCoordinator.startEventMonitor(
                                    onMoved: { pt in
                                        handleFolderDragMoved(bundleID: bundleID, location: pt)
                                    },
                                    onEnded: {
                                        finishFolderDrag(bundleID: bundleID)
                                    }
                                )
                            }
                            if let loc = drag?.location ?? currentOverlayPointer() {
                                handleFolderDragMoved(bundleID: bundleID, location: loc)
                            }
                        }
                    }
                    .onEnded { _ in
                        finishFolderDrag(bundleID: bundleID)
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

    private func currentOverlayPointer() -> CGPoint? {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.level == .screenSaver }) else {
            return nil
        }
        let screenLoc = NSEvent.mouseLocation
        return CGPoint(
            x: screenLoc.x - window.frame.minX,
            y: window.frame.maxY - screenLoc.y
        )
    }

    private func handleFolderDragMoved(bundleID: String, location: CGPoint) {
        guard !extractedToMainGrid, draggingBundleID == bundleID else { return }
        dragLocation = location
        evaluateOutsideDragTimer(bundleID: bundleID, location: location)

        let cardRect = computedCardFrame(in: rootSize)
        guard cardRect.contains(location) else {
            dragCoordinator.edgeFlipTask?.cancel()
            dragCoordinator.edgeFlipTask = nil
            dragCoordinator.edgeFlipDirection = 0
            return
        }

        let currentFolder = viewModel.openedFolder ?? folder
        let totalCount = currentFolder.appBundleIDs.count
        let draggedIndex = currentFolder.appBundleIDs.firstIndex(of: bundleID)
        let now = CFAbsoluteTimeGetCurrent()
        if (now - dragCoordinator.lastReorderTime) > 0.04,
           let targetIdx = Self.reorderTargetIndex(
               at: location,
               in: rootSize,
               totalCount: totalCount,
               currentPage: viewModel.folderCurrentPage,
               draggedIndex: draggedIndex
           ) {
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86)) {
                if viewModel.moveAppInFolder(bundleID: bundleID, folderID: currentFolder.id, toIndex: targetIdx, persist: false) {
                    dragCoordinator.didReorder = true
                    dragCoordinator.lastReorderTime = now
                }
            }
        }

        let pageCount = viewModel.folderPageCount
        let desiredFlip: Int
        if pageCount > 1 {
            if location.x < cardRect.minX + 44 && viewModel.folderCurrentPage > 0 {
                desiredFlip = -1
            } else if location.x > cardRect.maxX - 44 && viewModel.folderCurrentPage < pageCount - 1 {
                desiredFlip = 1
            } else {
                desiredFlip = 0
            }
        } else {
            desiredFlip = 0
        }

        if desiredFlip != dragCoordinator.edgeFlipDirection {
            dragCoordinator.edgeFlipTask?.cancel()
            dragCoordinator.edgeFlipDirection = desiredFlip
            if desiredFlip != 0 {
                dragCoordinator.edgeFlipTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard !Task.isCancelled,
                          draggingBundleID == bundleID,
                          !extractedToMainGrid else { return }
                    let nextPage = viewModel.folderCurrentPage + desiredFlip
                    guard nextPage >= 0 && nextPage < viewModel.folderPageCount else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.88)) {
                        viewModel.setFolderPage(nextPage)
                    }
                    dragCoordinator.edgeFlipDirection = 0
                    dragCoordinator.edgeFlipTask = nil
                    if let currentLoc = dragLocation {
                        handleFolderDragMoved(bundleID: bundleID, location: currentLoc)
                    }
                }
            }
        }
    }

    private func finishFolderDrag(bundleID: String) {
        dragCoordinator.stopEventMonitor()
        dragCoordinator.edgeFlipTask?.cancel()
        dragCoordinator.edgeFlipTask = nil
        dragCoordinator.edgeFlipDirection = 0
        outsideExitTask?.cancel()
        outsideExitTask = nil
        guard !extractedToMainGrid else { return }
        guard draggingBundleID == bundleID else { return }
        let shouldRemove = isDraggingOutsideCard
        let shouldPersist = dragCoordinator.didReorder
        draggingBundleID = nil
        dragLocation = nil
        dragCoordinator.didReorder = false
        if shouldRemove {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                viewModel.moveAppOutOfFolder(bundleID: bundleID, folderID: folder.id)
                viewModel.requestCloseFolder()
            }
        } else if shouldPersist {
            viewModel.commitLayoutChanges()
        }
    }

    private func evaluateOutsideDragTimer(bundleID: String, location: CGPoint) {
        let outside = !computedCardFrame(in: rootSize).contains(location)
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
                dragCoordinator.stopEventMonitor()
                dragCoordinator.edgeFlipTask?.cancel()
                dragCoordinator.edgeFlipTask = nil
                draggingBundleID = nil
                dragLocation = nil
                dragCoordinator.didReorder = false
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    viewModel.moveAppOutOfFolder(bundleID: bundleID, folderID: folder.id, persist: true)
                    viewModel.requestCloseFolder()
                }
                return
            }
            extractedToMainGrid = true
            dragCoordinator.stopEventMonitor()
            dragCoordinator.edgeFlipTask?.cancel()
            dragCoordinator.edgeFlipTask = nil
            let currentLoc = dragLocation ?? location
            draggingBundleID = nil
            dragLocation = nil
            dragCoordinator.didReorder = false
            onExtractToMainGrid(bundleID, currentLoc)
        }
    }

    private func folderAppTileContent(bundleID: String, isSelected: Bool) -> some View {
        let entry = viewModel.appEntry(for: bundleID)
        let title = entry?.localizedName ?? bundleID
        let icon = viewModel.appIcon(for: bundleID)

        return FolderAppTileVisual(
            title: title,
            icon: icon,
            iconSize: Self.iconSize,
            cellWidth: Self.cellWidth,
            rowHeight: Self.rowHeight,
            isSelected: isSelected
        )
    }

    private var pendingDropSlot: some View {
        let isHighlighted = !isDraggingOutsidePendingCard
        return VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    .white.opacity(isHighlighted ? 0.65 : 0.28),
                    style: StrokeStyle(lineWidth: 1.8, dash: [5, 4])
                )
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(.white.opacity(isHighlighted ? 0.14 : 0.05))
                )
                .frame(width: Self.iconSize, height: Self.iconSize)
                .scaleEffect(isHighlighted ? 1.04 : 0.96)
                .animation(.spring(response: 0.22, dampingFraction: 0.84), value: isHighlighted)

            Text(L10n.tr("松手落位"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(isHighlighted ? 0.72 : 0.40))
                .lineLimit(1)
        }
        .frame(width: Self.cellWidth, height: Self.rowHeight)
        .opacity(isLandingIntoPendingCard ? 0 : 1)
        .animation(.easeOut(duration: 0.12), value: isLandingIntoPendingCard)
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

private struct FolderAppTileVisual: View {
    let title: String
    let icon: NSImage?
    let iconSize: CGFloat
    let cellWidth: CGFloat
    let rowHeight: CGFloat
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(.white.opacity(0.15))
                }
            }
            .frame(width: iconSize, height: iconSize)
            .scaleEffect(isSelected ? 1.07 : (isHovering ? 1.05 : 1.0))
            .shadow(
                color: isSelected ? FeaturePalette.accent.opacity(0.55) : .black.opacity(0.22),
                radius: isSelected ? 14 : 8,
                y: isSelected ? 4 : 4
            )
            .animation(.easeOut(duration: 0.15), value: isHovering)
            .animation(.easeOut(duration: 0.15), value: isSelected)

            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.94))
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
        .frame(width: cellWidth, height: rowHeight)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}
