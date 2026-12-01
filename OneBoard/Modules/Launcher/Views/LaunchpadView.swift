import AppKit
import SwiftUI

@MainActor
private final class LaunchpadDragOverlayState: ObservableObject {
    @Published var item: LaunchpadItem?
    @Published var location: CGPoint?
    @Published var iconSize: CGFloat = 72
    @Published var scale: CGFloat = 1.0
    @Published var shadowOpacity: Double = 0
    @Published var isLanding = false
    nonisolated(unsafe) private var eventMonitor: Any?
    private var landingTask: Task<Void, Never>?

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
            if event.type == .leftMouseUp || (NSEvent.pressedMouseButtons & 1) == 0 {
                Task { @MainActor in
                    onEnded()
                }
                return event
            }
            if let window = event.window ?? NSApp.keyWindow {
                let screenLoc = NSEvent.mouseLocation
                let point = CGPoint(
                    x: screenLoc.x - window.frame.minX,
                    y: window.frame.maxY - screenLoc.y
                )
                Task { @MainActor in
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

    func cancelLanding() {
        landingTask?.cancel()
        landingTask = nil
        isLanding = false
    }

    func scheduleLandingCompletion(after nanoseconds: UInt64 = 220_000_000, action: @escaping @MainActor () -> Void) {
        landingTask?.cancel()
        landingTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            action()
        }
    }
}

private struct LaunchpadDragOverlayView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    @ObservedObject var state: LaunchpadDragOverlayState

    var body: some View {
        if let item = state.item, let loc = state.location {
            LaunchpadTileView(
                viewModel: viewModel,
                item: item,
                iconSize: state.iconSize,
                isSelected: false,
                isMergeHighlighted: false
            )
            .scaleEffect(state.scale)
            .shadow(color: .black.opacity(state.shadowOpacity), radius: 18, y: 8)
            .position(loc)
            .allowsHitTesting(false)
        }
    }
}

private struct LaunchpadBackdropLayer: View {
    @ObservedObject var motion: LaunchpadMotionState
    let onTap: () -> Void

    var body: some View {
        ZStack {
            LaunchpadVisualEffectBackdrop()
                .ignoresSafeArea()
                .onTapGesture(perform: onTap)

            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.10, blue: 0.22, opacity: 0.50),
                    Color(red: 0.04, green: 0.08, blue: 0.18, opacity: 0.44),
                    Color(red: 0.06, green: 0.12, blue: 0.24, opacity: 0.52),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .opacity(Double(motion.presentationProgress))
    }
}

private struct LaunchpadMainContentWrapper<Content: View>: View {
    @ObservedObject var motion: LaunchpadMotionState
    let hasOpenedFolder: Bool
    let reduceMotion: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        let effectiveFolderProgress: CGFloat = hasOpenedFolder ? motion.folderProgress : 0
        let presentationScale: CGFloat = reduceMotion ? 1.0 : (1.12 - 0.12 * motion.presentationProgress)
        let folderScale: CGFloat = reduceMotion ? 1.0 : (1.0 - 0.06 * effectiveFolderProgress)
        let combinedOpacity = Double(motion.presentationProgress) * Double(1.0 - 0.70 * effectiveFolderProgress)

        content()
            .scaleEffect(presentationScale * folderScale)
            .opacity(combinedOpacity)
    }
}

private struct LaunchpadPagerView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    @ObservedObject var motion: LaunchpadMotionState
    let containerSize: CGSize
    let geometry: LaunchpadGridGeometry
    let gridTopOffset: CGFloat
    let canDrag: Bool
    let hoverMergeTargetID: String?
    let mergeReadyTargetID: String?
    let mergePulseOn: Bool
    let onBeginDrag: (LaunchpadItem, CGPoint) -> Void
    let onFinishDrag: (LaunchpadItem) -> Void
    let onTapBackground: () -> Void

    var body: some View {
        let pages = viewModel.layoutState.pages
        let minPage = max(0, viewModel.currentPage - 1)
        let maxPage = min(pages.count - 1, viewModel.currentPage + 1)
        let isPagingActive = motion.isDraggingPage || abs(motion.pageOffsetX) > 0.5

        ZStack(alignment: .top) {
            if !pages.isEmpty, minPage <= maxPage {
                ForEach(minPage...maxPage, id: \.self) { pageIndex in
                    LaunchpadPageGridView(
                        viewModel: viewModel,
                        items: pages[pageIndex],
                        geometry: geometry,
                        gridTopOffset: gridTopOffset,
                        canDrag: canDrag,
                        hoverMergeTargetID: hoverMergeTargetID,
                        mergeReadyTargetID: mergeReadyTargetID,
                        mergePulseOn: false,
                        onBeginDrag: onBeginDrag,
                        onFinishDrag: onFinishDrag
                    )
                    .frame(width: containerSize.width, height: containerSize.height, alignment: .top)
                    .offset(x: CGFloat(pageIndex - viewModel.currentPage) * containerSize.width + motion.pageOffsetX)
                }
            }
        }
        .frame(width: containerSize.width, height: containerSize.height)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTapBackground)
        .allowsHitTesting(!isPagingActive || motion.pageOffsetX == 0)
    }
}

private struct LaunchpadPageGridView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    let items: [LaunchpadItem]
    let geometry: LaunchpadGridGeometry
    let gridTopOffset: CGFloat
    let canDrag: Bool
    let hoverMergeTargetID: String?
    let mergeReadyTargetID: String?
    let mergePulseOn: Bool
    let onBeginDrag: (LaunchpadItem, CGPoint) -> Void
    let onFinishDrag: (LaunchpadItem) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isBeingDragged = viewModel.draggingItemID == item.id
                let isMergeLit = (hoverMergeTargetID == item.id) && (mergeReadyTargetID == item.id || mergePulseOn)
                let centerInGrid = geometry.tileCenter(at: index)
                let centerInRoot = geometry.rootPoint(fromGridPoint: centerInGrid, gridTopOffset: gridTopOffset)

                LaunchpadTileView(
                    viewModel: viewModel,
                    item: item,
                    iconSize: geometry.iconSize,
                    isSelected: viewModel.selectedItemID == item.id,
                    isMergeHighlighted: isMergeLit,
                    tileCenter: centerInRoot
                )
                .frame(width: geometry.tileWidth, height: geometry.tileHeight)
                .opacity(isBeingDragged ? 0.14 : 1)
                .position(centerInGrid)
                .animation(.spring(response: 0.26, dampingFraction: 0.84), value: index)
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.18)
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("launchpadRoot")))
                        .onChanged { value in
                            guard canDrag else { return }
                            if case .second(true, let drag?) = value {
                                if viewModel.draggingItemID == nil {
                                    onBeginDrag(item, drag.location)
                                }
                            }
                        }
                        .onEnded { _ in
                            guard viewModel.draggingItemID == item.id else { return }
                            onFinishDrag(item)
                        }
                )
            }
        }
        .frame(width: geometry.containerSize.width, height: geometry.containerSize.height)
    }
}

/// 全屏启动台视图：深邃午夜蓝渐变玻璃背景、顶部搜索胶囊、多页横向网格、iOS/macOS 原生风格动效。
struct LaunchpadView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isSearchFocused: Bool
    @State private var hoverMergeTargetID: String?
    @State private var mergeDwellTargetID: String?
    @State private var mergeReadyTargetID: String?
    @State private var mergeDwellTask: Task<Void, Never>?
    @State private var rootContainerSize: CGSize = CGSize(width: 1440, height: 900)
    @State private var gridContainerSize: CGSize = CGSize(width: 1440, height: 734)
    @State private var gridTopOffset: CGFloat = 112
    @StateObject private var dragOverlayState = LaunchpadDragOverlayState()
    @State private var didReorderDuringDrag = false
    @State private var lastReorderTargetID: String?
    @State private var lastReorderTime: TimeInterval = 0
    @State private var edgeFlipTask: Task<Void, Never>?
    @State private var edgeFlipDirection: Int = 0

    var body: some View {
        ZStack {
            LaunchpadBackdropLayer(motion: viewModel.motion) {
                if viewModel.openedFolderID != nil {
                    viewModel.requestCloseFolder()
                } else {
                    viewModel.onDismiss?()
                }
            }

            LaunchpadMainContentWrapper(
                motion: viewModel.motion,
                hasOpenedFolder: viewModel.openedFolder != nil,
                reduceMotion: reduceMotion
            ) {
                VStack(spacing: 0) {
                    topSearchPill
                        .padding(.top, 46)
                        .padding(.bottom, 22)

                    gridArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    bottomPageDots
                        .padding(.bottom, 34)
                }
            }

            if let folder = viewModel.openedFolder {
                LaunchpadFolderOverlayView(
                    viewModel: viewModel,
                    motion: viewModel.motion,
                    folder: folder,
                    onExtractToMainGrid: { bundleID, screenPoint in
                        let isMouseStillDown = (NSEvent.pressedMouseButtons & 1) != 0
                        guard isMouseStillDown else {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                viewModel.moveAppOutOfFolder(bundleID: bundleID, folderID: folder.id, persist: true)
                                viewModel.requestCloseFolder(immediate: true)
                            }
                            return
                        }
                        let item = LaunchpadItem.app(bundleID: bundleID)
                        let geometry = currentGridGeometry
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            viewModel.moveAppOutOfFolder(bundleID: bundleID, folderID: folder.id, persist: false)
                            viewModel.requestCloseFolder(immediate: true)
                        }
                        beginMainGridDrag(
                            item: item,
                            iconSize: geometry.iconSize,
                            location: screenPoint,
                            didReorderInitially: true
                        )
                    }
                )
                .zIndex(10)
            }

            LaunchpadDragOverlayView(viewModel: viewModel, state: dragOverlayState)
                .zIndex(20)
        }
        .coordinateSpace(name: "launchpadRoot")
        .background(
            GeometryReader { rootGeo in
                Color.clear
                    .onAppear { rootContainerSize = rootGeo.size }
                    .onChange(of: rootGeo.size) { _, newSize in rootContainerSize = newSize }
            }
        )
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onChange(of: viewModel.focusSearchTrigger) { _, _ in
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onChange(of: viewModel.searchQuery) { _, _ in
            viewModel.syncSelectionForSearchQuery()
        }
        .onChange(of: viewModel.draggingItemID) { _, newValue in
            if newValue == nil && dragOverlayState.item != nil && !dragOverlayState.isLanding {
                cancelActiveDrag()
            }
        }
        .onDisappear {
            cancelActiveDrag()
        }
    }

    private var currentGridGeometry: LaunchpadGridGeometry {
        LaunchpadGridGeometry(
            containerSize: gridContainerSize,
            columns: viewModel.columns,
            rows: viewModel.rows
        )
    }

    private var topSearchPill: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))

            TextField("", text: $viewModel.searchQuery, prompt: Text(L10n.tr("搜索")).foregroundStyle(.white.opacity(0.5)))
                .textFieldStyle(.plain)
                .font(.system(size: 15.5))
                .foregroundStyle(.white)
                .focused($isSearchFocused)
                .onSubmit {
                    if let first = viewModel.filteredApps.first {
                        viewModel.launchApp(bundleID: first.bundleID)
                    }
                }

            if !viewModel.searchQuery.isEmpty {
                Button {
                    viewModel.searchQuery = ""
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .frame(width: 380, height: 44)
        .background(
            Capsule(style: .continuous)
                .fill(.white.opacity(0.13))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var gridArea: some View {
        let trimmed = searchQueryText
        GeometryReader { geo in
            let geometry = LaunchpadGridGeometry(
                containerSize: geo.size,
                columns: viewModel.columns,
                rows: viewModel.rows
            )
            let canDrag = trimmed.isEmpty && viewModel.openedFolderID == nil

            Group {
                if !trimmed.isEmpty {
                    ScrollView {
                        searchResultsGrid(
                            items: viewModel.filteredApps.map { .app(bundleID: $0.bundleID) },
                            geometry: geometry
                        )
                        .padding(.vertical, 12)
                    }
                    .scrollIndicators(.hidden)
                } else {
                    LaunchpadPagerView(
                        viewModel: viewModel,
                        motion: viewModel.motion,
                        containerSize: geo.size,
                        geometry: geometry,
                        gridTopOffset: gridTopOffset,
                        canDrag: canDrag,
                        hoverMergeTargetID: hoverMergeTargetID,
                        mergeReadyTargetID: mergeReadyTargetID,
                        mergePulseOn: false,
                        onBeginDrag: { item, location in
                            beginMainGridDrag(
                                item: item,
                                iconSize: geometry.iconSize,
                                location: location,
                                didReorderInitially: false
                            )
                        },
                        onFinishDrag: { item in
                            finishDrag(draggedItem: item)
                        },
                        onTapBackground: {
                            viewModel.onDismiss?()
                        }
                    )
                }
            }
            .onAppear {
                gridContainerSize = geo.size
                gridTopOffset = geo.frame(in: .named("launchpadRoot")).minY
            }
            .onChange(of: geo.size) { _, newSize in
                gridContainerSize = newSize
                gridTopOffset = geo.frame(in: .named("launchpadRoot")).minY
            }
        }
        .clipped()
    }

    private var searchQueryText: String {
        viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func searchResultsGrid(items: [LaunchpadItem], geometry: LaunchpadGridGeometry) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(minimum: 56, maximum: geometry.cellWidth), spacing: 14, alignment: .top),
            count: geometry.columns
        )
        return LazyVGrid(columns: columns, spacing: geometry.rowSpacing) {
            ForEach(items) { item in
                LaunchpadTileView(
                    viewModel: viewModel,
                    item: item,
                    iconSize: geometry.iconSize,
                    isSelected: viewModel.selectedItemID == item.id,
                    isMergeHighlighted: false,
                    tileCenter: nil
                )
            }
        }
        .frame(width: geometry.gridWidth)
        .frame(maxWidth: .infinity)
    }

    private func beginMainGridDrag(
        item: LaunchpadItem,
        iconSize: CGFloat,
        location: CGPoint,
        didReorderInitially: Bool
    ) {
        dragOverlayState.cancelLanding()
        viewModel.draggingItemID = item.id
        dragOverlayState.item = item
        dragOverlayState.iconSize = iconSize

        let geometry = currentGridGeometry
        if !didReorderInitially,
           let idx = viewModel.itemIndexOnCurrentPage(id: item.id) {
            let startCenter = geometry.rootPoint(fromGridPoint: geometry.tileCenter(at: idx), gridTopOffset: gridTopOffset)
            dragOverlayState.location = startCenter
            dragOverlayState.scale = 1.0
            dragOverlayState.shadowOpacity = 0
            withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                dragOverlayState.location = location
                dragOverlayState.scale = 1.12
                dragOverlayState.shadowOpacity = 0.45
            }
        } else {
            dragOverlayState.location = location
            dragOverlayState.scale = 1.12
            dragOverlayState.shadowOpacity = 0.45
        }

        didReorderDuringDrag = didReorderInitially
        lastReorderTargetID = nil
        lastReorderTime = 0

        dragOverlayState.startEventMonitor(
            onMoved: { pt in
                dragOverlayState.location = pt
                handleDragMoved(
                    draggedItem: item,
                    location: pt,
                    containerWidth: rootContainerSize.width
                )
            },
            onEnded: {
                finishDrag(draggedItem: item)
            }
        )

        handleDragMoved(
            draggedItem: item,
            location: location,
            containerWidth: rootContainerSize.width
        )
    }

    private func cancelActiveDrag() {
        dragOverlayState.stopEventMonitor()
        dragOverlayState.cancelLanding()
        edgeFlipTask?.cancel()
        edgeFlipTask = nil
        edgeFlipDirection = 0
        cancelMergeDwell()
        hoverMergeTargetID = nil
        lastReorderTargetID = nil
        lastReorderTime = 0
        didReorderDuringDrag = false
        dragOverlayState.item = nil
        dragOverlayState.location = nil
        dragOverlayState.scale = 1.0
        dragOverlayState.shadowOpacity = 0
        if viewModel.draggingItemID != nil {
            viewModel.draggingItemID = nil
        }
    }

    private func handleDragMoved(draggedItem: LaunchpadItem, location: CGPoint, containerWidth: CGFloat) {
        let geometry = currentGridGeometry
        let currentItems = viewModel.layoutState.pages.indices.contains(viewModel.currentPage)
            ? viewModel.layoutState.pages[viewModel.currentPage]
            : []
        let gridPoint = geometry.gridPoint(fromRootPoint: location, gridTopOffset: gridTopOffset)

        if let hit = geometry.hitTest(gridPoint: gridPoint, itemCount: currentItems.count) {
            let targetItem = currentItems[hit.index]
            let targetID = targetItem.id
            if targetID != draggedItem.id {
                if draggedItem.id.hasPrefix("app:"), hit.isInMergeZone {
                    hoverMergeTargetID = targetID
                    lastReorderTargetID = nil
                    if mergeReadyTargetID != targetID {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.80)) {
                            mergeReadyTargetID = targetID
                        }
                    }
                    let anchor = geometry.rootPoint(fromGridPoint: geometry.tileCenter(at: hit.index), gridTopOffset: gridTopOffset)
                    startMergeDwellIfNeeded(for: targetID, draggedItem: draggedItem, anchor: anchor)
                } else {
                    cancelMergeDwell()
                    hoverMergeTargetID = nil
                    let now = CFAbsoluteTimeGetCurrent()
                    if lastReorderTargetID != targetID && (now - lastReorderTime) > 0.22 {
                        lastReorderTargetID = targetID
                        lastReorderTime = now
                        didReorderDuringDrag = true
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            viewModel.moveItem(draggedID: draggedItem.id, before: targetID, persist: false)
                        }
                    }
                }
            } else {
                cancelMergeDwell()
                hoverMergeTargetID = nil
                lastReorderTargetID = nil
            }
        } else {
            cancelMergeDwell()
            hoverMergeTargetID = nil
            lastReorderTargetID = nil
        }

        let desiredFlip: Int
        if location.x < 72 && viewModel.currentPage > 0 {
            desiredFlip = -1
        } else if location.x > containerWidth - 72 && viewModel.currentPage < viewModel.pageCount - 1 {
            desiredFlip = 1
        } else {
            desiredFlip = 0
        }

        if desiredFlip != edgeFlipDirection {
            edgeFlipTask?.cancel()
            edgeFlipDirection = desiredFlip
            if desiredFlip != 0 {
                edgeFlipTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        viewModel.setPage(viewModel.currentPage + desiredFlip)
                    }
                    edgeFlipDirection = 0
                }
            }
        }
    }

    private func startMergeDwellIfNeeded(for targetID: String, draggedItem: LaunchpadItem, anchor: CGPoint) {
        guard mergeDwellTargetID != targetID else { return }
        mergeDwellTask?.cancel()
        mergeDwellTargetID = targetID
        mergeDwellTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled,
                  viewModel.draggingItemID == draggedItem.id,
                  hoverMergeTargetID == targetID else { return }

            dragOverlayState.stopEventMonitor()
            edgeFlipTask?.cancel()
            edgeFlipTask = nil
            edgeFlipDirection = 0
            mergeDwellTask = nil
            mergeDwellTargetID = nil
            mergeReadyTargetID = nil
            hoverMergeTargetID = nil
            dragOverlayState.item = nil
            dragOverlayState.location = nil
            dragOverlayState.scale = 1.0
            dragOverlayState.shadowOpacity = 0
            lastReorderTargetID = nil
            lastReorderTime = 0
            didReorderDuringDrag = false
            viewModel.draggingItemID = nil

            if let folder = viewModel.mergeIntoFolder(draggedAppID: draggedItem.id, targetItemID: targetID) {
                viewModel.openFolder(folder, anchor: anchor)
            }
        }
    }

    private func cancelMergeDwell() {
        mergeDwellTask?.cancel()
        mergeDwellTask = nil
        mergeDwellTargetID = nil
        if mergeReadyTargetID != nil {
            withAnimation(.spring(response: 0.20, dampingFraction: 0.85)) {
                mergeReadyTargetID = nil
            }
        }
    }

    private func finishDrag(draggedItem: LaunchpadItem) {
        guard !dragOverlayState.isLanding,
              dragOverlayState.item?.id == draggedItem.id || viewModel.draggingItemID == draggedItem.id else { return }
        dragOverlayState.stopEventMonitor()
        edgeFlipTask?.cancel()
        edgeFlipTask = nil
        edgeFlipDirection = 0
        let mergeID = hoverMergeTargetID
        let shouldPersistReorder = didReorderDuringDrag
        cancelMergeDwell()
        hoverMergeTargetID = nil
        lastReorderTargetID = nil
        lastReorderTime = 0
        didReorderDuringDrag = false

        if let mergeID, draggedItem.id.hasPrefix("app:") {
            dragOverlayState.item = nil
            dragOverlayState.location = nil
            dragOverlayState.scale = 1.0
            dragOverlayState.shadowOpacity = 0
            viewModel.draggingItemID = nil
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                viewModel.mergeIntoFolder(draggedAppID: draggedItem.id, targetItemID: mergeID)
            }
            return
        }

        if shouldPersistReorder {
            viewModel.commitLayoutChanges()
        }

        if let targetIdx = viewModel.itemIndexOnCurrentPage(id: draggedItem.id) {
            let geometry = currentGridGeometry
            let targetCenter = geometry.rootPoint(
                fromGridPoint: geometry.tileCenter(at: targetIdx),
                gridTopOffset: gridTopOffset
            )
            dragOverlayState.isLanding = true
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                dragOverlayState.location = targetCenter
                dragOverlayState.scale = 1.0
                dragOverlayState.shadowOpacity = 0
            }
            dragOverlayState.scheduleLandingCompletion(after: 220_000_000) {
                dragOverlayState.isLanding = false
                dragOverlayState.item = nil
                dragOverlayState.location = nil
                viewModel.draggingItemID = nil
            }
        } else {
            dragOverlayState.item = nil
            dragOverlayState.location = nil
            dragOverlayState.scale = 1.0
            dragOverlayState.shadowOpacity = 0
            viewModel.draggingItemID = nil
        }
    }

    @ViewBuilder
    private var bottomPageDots: some View {
        let trimmed = viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, viewModel.pageCount > 1 {
            HStack(spacing: 10) {
                ForEach(0..<viewModel.pageCount, id: \.self) { index in
                    Button {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                            viewModel.setPage(index)
                        }
                    } label: {
                        Circle()
                            .fill(Color.white.opacity(index == viewModel.currentPage ? 0.95 : 0.34))
                            .frame(width: 8, height: 8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 20)
        } else {
            Spacer().frame(height: 20)
        }
    }
}

private struct LaunchpadTileView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    let item: LaunchpadItem
    let iconSize: CGFloat
    let isSelected: Bool
    let isMergeHighlighted: Bool
    var tileCenter: CGPoint? = nil
    @State private var isHovering = false

    var body: some View {
        switch item {
        case .app(let bundleID):
            appTile(bundleID: bundleID)
        case .folder(let folder):
            folderTile(folder: folder)
        }
    }

    private func appTile(bundleID: String) -> some View {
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
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.white.opacity(0.15))
                }
            }
            .frame(width: iconSize, height: iconSize)
            .scaleEffect(isMergeHighlighted ? 1.08 : (isSelected ? 1.07 : (isHovering ? 1.05 : 1.0)))
            .shadow(
                color: isSelected ? FeaturePalette.accent.opacity(0.55) : .black.opacity(0.25),
                radius: isSelected ? 14 : 6,
                y: isSelected ? 4 : 3
            )
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.white.opacity(isMergeHighlighted ? 0.24 : 0))
                    .padding(-7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(isMergeHighlighted ? 0.55 : 0), lineWidth: 1.5)
                    .padding(-7)
            )
            .animation(.easeOut(duration: 0.14), value: isHovering)
            .animation(.easeOut(duration: 0.14), value: isSelected)
            .animation(.spring(response: 0.22, dampingFraction: 0.80), value: isMergeHighlighted)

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
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: 112)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture {
            viewModel.launchApp(bundleID: bundleID)
        }
        .contextMenu {
            Button(L10n.format("打开 %@", title)) {
                viewModel.launchApp(bundleID: bundleID)
            }
            Button(L10n.tr("在 Finder 中显示")) {
                viewModel.revealInFinder(bundleID: bundleID)
            }
            if viewModel.isAppRunning(bundleID: bundleID) {
                Button(L10n.tr("退出应用")) {
                    viewModel.quitApp(bundleID: bundleID)
                }
            }
            Divider()
            Button(L10n.tr("从启动台隐藏"), role: .destructive) {
                viewModel.hideApp(bundleID: bundleID)
            }
        }
    }

    private func folderTile(folder: LaunchpadFolder) -> some View {
        let previewIDs = Array(folder.appBundleIDs.prefix(9))
        let gridPadding = max(7, iconSize * 0.11)
        let gridSpacing = max(3, iconSize * 0.055)
        let miniCell = max(10, (iconSize - gridPadding * 2 - gridSpacing * 2) / 3)
        let miniColumns = Array(repeating: GridItem(.fixed(miniCell), spacing: gridSpacing), count: 3)
        let cornerRadius = max(14, iconSize * 0.23)

        return VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.24), .white.opacity(0.12)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .background(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(.black.opacity(0.22))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(.white.opacity(isMergeHighlighted ? 0.85 : 0.30), lineWidth: isMergeHighlighted ? 2 : 1)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 4)

                LazyVGrid(columns: miniColumns, spacing: gridSpacing) {
                    ForEach(previewIDs, id: \.self) { bundleID in
                        if let icon = viewModel.appIcon(for: bundleID) {
                            Image(nsImage: icon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: miniCell, height: miniCell)
                                .clipShape(RoundedRectangle(cornerRadius: max(3, miniCell * 0.22), style: .continuous))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(gridPadding)
            }
            .frame(width: iconSize, height: iconSize)
            .scaleEffect(isMergeHighlighted ? 1.10 : (isSelected ? 1.07 : (isHovering ? 1.05 : 1.0)))
            .shadow(
                color: isSelected ? FeaturePalette.accent.opacity(0.55) : .black.opacity(0.25),
                radius: isSelected ? 14 : 6,
                y: isSelected ? 4 : 3
            )
            .animation(.easeOut(duration: 0.14), value: isHovering)
            .animation(.easeOut(duration: 0.14), value: isSelected)

            Text(folder.name)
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
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: 112)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture {
            viewModel.openFolder(folder, anchor: tileCenter)
        }
        .contextMenu {
            Button(L10n.tr("打开文件夹")) {
                viewModel.openFolder(folder, anchor: tileCenter)
            }
            Button(L10n.tr("重命名文件夹")) {
                viewModel.openFolder(folder, anchor: tileCenter)
                viewModel.requestFolderTitleEdit()
            }
        }
    }
}

private struct LaunchpadVisualEffectBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
