import AppKit
import SwiftUI

@MainActor
private final class LaunchpadDragOverlayState: ObservableObject {
    @Published var item: LaunchpadItem?
    @Published var location: CGPoint?
    var title: String = ""
    var icon: NSImage?
    var folderPreviewIcons: [NSImage] = []
    @Published var iconSize: CGFloat = 72
    @Published var tileSize: CGSize = CGSize(width: 112, height: 108)
    @Published var scale: CGFloat = 1.0
    @Published var opacity: Double = 1.0
    @Published var shadowOpacity: Double = 0
    @Published var isDraggingOutsidePendingFolder = false
    @Published var isLandingIntoPendingFolder = false
    var isLanding = false
}

@MainActor
private final class LaunchpadMergeHighlightState: ObservableObject {
    @Published var targetID: String?
}

@MainActor
private final class LaunchpadDragCoordinator: ObservableObject {
    let overlayState = LaunchpadDragOverlayState()
    let mergeHighlightState = LaunchpadMergeHighlightState()
    var dragSessionID: UInt64 = 0
    var grabOffset: CGSize = .zero
    var hoverMergeTargetID: String?
    var mergeDwellTargetID: String?
    var mergeHighlightTask: Task<Void, Never>?
    var mergeDwellTask: Task<Void, Never>?
    var pendingOutsideCancelTask: Task<Void, Never>?
    var edgeFlipTask: Task<Void, Never>?
    var edgeFlipDirection: Int = 0
    var hasEnteredPendingFolderCard = false
    var didReorderDuringDrag = false
    var lastReorderTime: TimeInterval = 0
    var lastHitTestLocation: CGPoint = .zero
    var lastHitTestTime: TimeInterval = 0
    nonisolated(unsafe) private var eventMonitor: Any?
    private var landingTask: Task<Void, Never>?

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func currentWindowPointer() -> CGPoint? {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.level == .screenSaver }) else {
            return nil
        }
        let screenLoc = NSEvent.mouseLocation
        return CGPoint(
            x: screenLoc.x - window.frame.minX,
            y: window.frame.maxY - screenLoc.y
        )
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

    func cancelLanding() {
        landingTask?.cancel()
        landingTask = nil
        overlayState.isLanding = false
    }

    func scheduleLandingCompletion(after nanoseconds: UInt64 = 195_000_000, action: @escaping @MainActor () -> Void) {
        landingTask?.cancel()
        landingTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            action()
        }
    }
}

private struct LaunchpadDragPreviewTile: View, Equatable {
    let item: LaunchpadItem
    let title: String
    let icon: NSImage?
    let folderPreviewIcons: [NSImage]
    let iconSize: CGFloat

    static func == (lhs: LaunchpadDragPreviewTile, rhs: LaunchpadDragPreviewTile) -> Bool {
        lhs.item == rhs.item
            && lhs.title == rhs.title
            && lhs.icon === rhs.icon
            && lhs.iconSize == rhs.iconSize
            && lhs.folderPreviewIcons.count == rhs.folderPreviewIcons.count
            && zip(lhs.folderPreviewIcons, rhs.folderPreviewIcons).allSatisfy { $0 === $1 }
    }

    var body: some View {
        VStack(spacing: 8) {
            Group {
                switch item {
                case .app:
                    if let icon {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                    } else {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(.white.opacity(0.15))
                    }
                case .folder:
                    let gridPadding = max(7, iconSize * 0.11)
                    let gridSpacing = max(3, iconSize * 0.055)
                    let miniCell = max(10, (iconSize - gridPadding * 2 - gridSpacing * 2) / 3)
                    let cornerRadius = max(14, iconSize * 0.23)

                    ZStack {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.22), .white.opacity(0.11)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [.white.opacity(0.36), .white.opacity(0.14)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: 1
                                    )
                            )

                        VStack(alignment: .leading, spacing: gridSpacing) {
                            ForEach(0..<3, id: \.self) { row in
                                HStack(spacing: gridSpacing) {
                                    ForEach(0..<3, id: \.self) { col in
                                        let idx = row * 3 + col
                                        if idx < folderPreviewIcons.count {
                                            Image(nsImage: folderPreviewIcons[idx])
                                                .resizable()
                                                .interpolation(.high)
                                                .frame(width: miniCell, height: miniCell)
                                                .clipShape(RoundedRectangle(cornerRadius: max(3, miniCell * 0.22), style: .continuous))
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(gridPadding)
                    }
                    .drawingGroup()
                }
            }
            .frame(width: iconSize, height: iconSize)

            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: 112)
    }
}

private struct LaunchpadDragOverlayView: View {
    let viewModel: LaunchpadViewModel
    @ObservedObject var state: LaunchpadDragOverlayState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let item = state.item, let loc = state.location {
            LaunchpadDragPreviewTile(
                item: item,
                title: state.title,
                icon: state.icon,
                folderPreviewIcons: state.folderPreviewIcons,
                iconSize: state.iconSize
            )
            .equatable()
            .drawingGroup()
            .frame(width: state.tileSize.width, height: state.tileSize.height)
            .scaleEffect(state.scale)
            .opacity(state.opacity)
            .shadow(color: .black.opacity(state.shadowOpacity), radius: 14, y: 6)
            .position(loc)
            .allowsHitTesting(false)
        }
    }
}

private struct LaunchpadBackdropLayer: View {
    @ObservedObject var motion: LaunchpadMotionState
    let onTap: () -> Void

    var body: some View {
        LinearGradient(
            colors: [
                .black.opacity(0.16),
                .black.opacity(0.10),
                .black.opacity(0.22),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .opacity(Double(motion.presentationProgress))
    }
}

private struct LaunchpadMainContentWrapper<Content: View>: View {
    @ObservedObject var motion: LaunchpadMotionState
    let hasOpenedFolder: Bool
    let reduceMotion: Bool
    let content: Content

    init(
        motion: LaunchpadMotionState,
        hasOpenedFolder: Bool,
        reduceMotion: Bool,
        @ViewBuilder content: () -> Content
    ) {
        self.motion = motion
        self.hasOpenedFolder = hasOpenedFolder
        self.reduceMotion = reduceMotion
        self.content = content()
    }

    var body: some View {
        let effectiveFolderProgress: CGFloat = hasOpenedFolder ? motion.folderProgress : 0
        let presentationScale: CGFloat = reduceMotion ? 1.0 : (1.12 - 0.12 * motion.presentationProgress)
        let folderScale: CGFloat = reduceMotion ? 1.0 : (1.0 - 0.08 * effectiveFolderProgress)
        let folderFade: Double = 1.0 - 0.86 * Double(effectiveFolderProgress)
        let combinedOpacity = Double(motion.presentationProgress) * folderFade

        content
            .scaleEffect(presentationScale * folderScale)
            .opacity(combinedOpacity)
    }
}

private struct LaunchpadHorizontalOffsetLayer<Content: View>: View {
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

private struct LaunchpadPagerView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    let paging: LaunchpadPagingOffsetState
    let mergeHighlightState: LaunchpadMergeHighlightState
    let containerSize: CGSize
    let geometry: LaunchpadGridGeometry
    let canDrag: Bool
    let onBeginDrag: (LaunchpadItem, CGPoint, CGPoint) -> Void
    let onFinishDrag: (LaunchpadItem) -> Void
    let onOpenFolder: (LaunchpadFolder) -> Void
    let onTapBackground: () -> Void

    var body: some View {
        let pages = viewModel.layoutState.pages
        let minPage = max(0, viewModel.currentPage - 1)
        let maxPage = min(pages.count - 1, viewModel.currentPage + 1)

        LaunchpadHorizontalOffsetLayer(paging: paging) {
            ZStack(alignment: .top) {
                if !pages.isEmpty, minPage <= maxPage {
                    ForEach(minPage...maxPage, id: \.self) { pageIndex in
                        LaunchpadPageGridView(
                            viewModel: viewModel,
                            mergeHighlightState: mergeHighlightState,
                            items: pages[pageIndex],
                            geometry: geometry,
                            canDrag: canDrag,
                            onBeginDrag: onBeginDrag,
                            onFinishDrag: onFinishDrag,
                            onOpenFolder: onOpenFolder
                        )
                        .frame(width: containerSize.width, height: containerSize.height, alignment: .top)
                        .offset(x: CGFloat(pageIndex - viewModel.currentPage) * containerSize.width)
                    }
                }
            }
            .frame(width: containerSize.width, height: containerSize.height)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTapBackground)
        }
    }
}

private struct LaunchpadPageGridView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    @ObservedObject var mergeHighlightState: LaunchpadMergeHighlightState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let items: [LaunchpadItem]
    let geometry: LaunchpadGridGeometry
    let canDrag: Bool
    let onBeginDrag: (LaunchpadItem, CGPoint, CGPoint) -> Void
    let onFinishDrag: (LaunchpadItem) -> Void
    let onOpenFolder: (LaunchpadFolder) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isBeingDragged = viewModel.draggingItemID == item.id
                let isMergeLit = mergeHighlightState.targetID == item.id
                let centerInGrid = geometry.tileCenter(at: index)
                let props = LaunchpadTileView.makeProps(viewModel: viewModel, item: item)

                LaunchpadTileView(
                    viewModel: viewModel,
                    item: item,
                    title: props.title,
                    icon: props.icon,
                    folderPreviewIcons: props.folderPreviewIcons,
                    iconSize: geometry.iconSize,
                    isSelected: viewModel.selectedItemID == item.id,
                    isMergeHighlighted: isMergeLit,
                    onOpenFolder: onOpenFolder
                )
                .equatable()
                .frame(width: geometry.tileWidth, height: geometry.tileHeight)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.35)
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("launchpadRoot")))
                        .onChanged { value in
                            guard canDrag else { return }
                            if case .second(true, let drag) = value {
                                if viewModel.draggingItemID == nil {
                                    onBeginDrag(
                                        item,
                                        drag?.startLocation ?? centerInGrid,
                                        drag?.location ?? centerInGrid
                                    )
                                }
                            }
                        }
                        .onEnded { _ in
                            guard viewModel.draggingItemID == item.id else { return }
                            onFinishDrag(item)
                        }
                )
                .opacity(isBeingDragged ? 0 : 1)
                .allowsHitTesting(!isBeingDragged)
                .position(centerInGrid)
                .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: index)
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
    @State private var rootContainerSize: CGSize = CGSize(width: 1440, height: 900)
    @State private var gridContainerSize: CGSize = CGSize(width: 1440, height: 734)
    @State private var gridTopOffset: CGFloat = 112
    @StateObject private var dragCoordinator = LaunchpadDragCoordinator()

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
                hasOpenedFolder: viewModel.activeFolder != nil,
                reduceMotion: reduceMotion
            ) {
                VStack(spacing: 0) {
                    topSearchPill
                        .padding(.top, 42)
                        .padding(.bottom, 20)

                    gridArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    bottomPageDots
                        .padding(.bottom, 34)
                }
                .coordinateSpace(name: "launchpadContent")
            }

            if let folder = viewModel.activeFolder {
                LaunchpadFolderOverlayView(
                    viewModel: viewModel,
                    motion: viewModel.motion,
                    folder: folder,
                    rootSize: rootContainerSize,
                    isPendingMerge: viewModel.pendingFolderSession.map { !$0.isSettled } ?? false,
                    isDraggingOutsidePendingCard: dragCoordinator.overlayState.isDraggingOutsidePendingFolder,
                    isLandingIntoPendingCard: dragCoordinator.overlayState.isLandingIntoPendingFolder,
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
                            startLocation: screenPoint,
                            location: screenPoint,
                            didReorderInitially: true
                        )
                    }
                )
                .zIndex(10)
            }

            LaunchpadDragOverlayView(viewModel: viewModel, state: dragCoordinator.overlayState)
                .zIndex(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .onChange(of: viewModel.openedFolderID) { _, newValue in
            if newValue != nil {
                isSearchFocused = false
            } else if viewModel.pendingFolderSession == nil {
                DispatchQueue.main.async {
                    isSearchFocused = true
                }
            }
        }
        .onChange(of: viewModel.searchQuery) { _, _ in
            viewModel.syncSelectionForSearchQuery()
        }
        .onChange(of: viewModel.draggingItemID) { _, newValue in
            if newValue == nil && dragCoordinator.overlayState.item != nil && !dragCoordinator.overlayState.isLanding {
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
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))

            TextField("", text: $viewModel.searchQuery, prompt: Text(L10n.tr("搜索")).foregroundStyle(.white.opacity(0.56)))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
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
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 280, height: 36)
        .background(
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                Capsule(style: .continuous)
                    .fill(.white.opacity(0.10))
            }
            .environment(\.colorScheme, .dark)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.30), .white.opacity(0.14)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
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

            let contentMinY = geo.frame(in: .named("launchpadContent")).minY
            Group {
                if !trimmed.isEmpty {
                    ScrollView(.vertical, showsIndicators: false) {
                        searchResultsGrid(
                            items: viewModel.filteredApps.map { .app(bundleID: $0.bundleID) },
                            geometry: geometry
                        )
                        .padding(.vertical, 12)
                    }
                    .scrollIndicators(.hidden)
                    .hideAppKitScrollIndicators()
                } else {
                    LaunchpadPagerView(
                        viewModel: viewModel,
                        paging: viewModel.motion.paging,
                        mergeHighlightState: dragCoordinator.mergeHighlightState,
                        containerSize: geo.size,
                        geometry: geometry,
                        canDrag: canDrag,
                        onBeginDrag: { item, startLocation, location in
                            beginMainGridDrag(
                                item: item,
                                iconSize: geometry.iconSize,
                                startLocation: startLocation,
                                location: location,
                                didReorderInitially: false
                            )
                        },
                        onFinishDrag: { item in
                            finishDrag(draggedItem: item)
                        },
                        onOpenFolder: { folder in
                            openFolderFromGrid(folder)
                        },
                        onTapBackground: {
                            viewModel.onDismiss?()
                        }
                    )
                }
            }
            .onAppear {
                gridContainerSize = geo.size
                gridTopOffset = contentMinY
            }
            .onChange(of: geo.size) { _, newSize in
                gridContainerSize = newSize
                gridTopOffset = contentMinY
            }
            .onChange(of: contentMinY) { _, newMinY in
                gridTopOffset = newMinY
            }
        }
        .clipped()
    }

    private var searchQueryText: String {
        viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func openFolderFromGrid(_ folder: LaunchpadFolder) {
        let idx = viewModel.itemIndexOnCurrentPage(id: LaunchpadItem.folder(folder).id)
        let geometry = currentGridGeometry
        let anchor = idx.map {
            geometry.rootPoint(fromGridPoint: geometry.iconCenter(at: $0), gridTopOffset: gridTopOffset)
        }
        viewModel.openFolder(folder, anchor: anchor)
    }

    private func searchResultsGrid(items: [LaunchpadItem], geometry: LaunchpadGridGeometry) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(minimum: 56, maximum: geometry.cellWidth), spacing: 14, alignment: .top),
            count: geometry.columns
        )
        return LazyVGrid(columns: columns, spacing: geometry.rowSpacing) {
            ForEach(items) { item in
                let props = LaunchpadTileView.makeProps(viewModel: viewModel, item: item)
                LaunchpadTileView(
                    viewModel: viewModel,
                    item: item,
                    title: props.title,
                    icon: props.icon,
                    folderPreviewIcons: props.folderPreviewIcons,
                    iconSize: geometry.iconSize,
                    isSelected: viewModel.selectedItemID == item.id,
                    isMergeHighlighted: false,
                    onOpenFolder: { _ in }
                )
                .equatable()
            }
        }
        .frame(width: geometry.gridWidth)
        .frame(maxWidth: .infinity)
    }

    private func beginMainGridDrag(
        item: LaunchpadItem,
        iconSize: CGFloat,
        startLocation: CGPoint,
        location: CGPoint,
        didReorderInitially: Bool
    ) {
        guard didReorderInitially || (NSEvent.pressedMouseButtons & 1) != 0 else { return }
        dragCoordinator.cancelLanding()
        dragCoordinator.dragSessionID &+= 1
        let sessionID = dragCoordinator.dragSessionID
        viewModel.draggingItemID = item.id

        let geometry = currentGridGeometry
        let overlay = dragCoordinator.overlayState
        let props = LaunchpadTileView.makeProps(viewModel: viewModel, item: item)
        overlay.title = props.title
        overlay.icon = props.icon
        overlay.folderPreviewIcons = props.folderPreviewIcons
        overlay.item = item
        overlay.iconSize = iconSize
        overlay.tileSize = CGSize(width: geometry.tileWidth, height: geometry.tileHeight)

        let currentPointer = dragCoordinator.currentWindowPointer() ?? location
        if !didReorderInitially,
           let idx = viewModel.itemIndexOnCurrentPage(id: item.id) {
            let startCenter = geometry.rootPoint(fromGridPoint: geometry.tileCenter(at: idx), gridTopOffset: gridTopOffset)
            let rawX = startCenter.x - currentPointer.x
            let rawY = startCenter.y - currentPointer.y
            let maxX = geometry.tileWidth * 0.5
            let maxY = geometry.tileHeight * 0.5
            dragCoordinator.grabOffset = CGSize(
                width: min(maxX, max(-maxX, rawX)),
                height: min(maxY, max(-maxY, rawY))
            )
        } else {
            dragCoordinator.grabOffset = .zero
        }

        let visualCenter = CGPoint(
            x: currentPointer.x + dragCoordinator.grabOffset.width,
            y: currentPointer.y + dragCoordinator.grabOffset.height
        )
        overlay.location = visualCenter
        overlay.scale = didReorderInitially ? 1.10 : 1.05
        overlay.opacity = 1.0
        overlay.isDraggingOutsidePendingFolder = false
        overlay.isLandingIntoPendingFolder = false
        overlay.shadowOpacity = didReorderInitially ? 0.36 : 0

        if !didReorderInitially {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            DispatchQueue.main.async {
                guard dragCoordinator.dragSessionID == sessionID,
                      !overlay.isLanding,
                      overlay.item?.id == item.id else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.88)) {
                    overlay.scale = 1.10
                    overlay.shadowOpacity = 0.36
                }
            }
        }

        dragCoordinator.didReorderDuringDrag = didReorderInitially
        dragCoordinator.lastReorderTime = 0
        dragCoordinator.lastHitTestLocation = visualCenter
        dragCoordinator.lastHitTestTime = 0
        dragCoordinator.hasEnteredPendingFolderCard = false

        dragCoordinator.startEventMonitor(
            onMoved: { pt in
                let center = CGPoint(
                    x: pt.x + dragCoordinator.grabOffset.width,
                    y: pt.y + dragCoordinator.grabOffset.height
                )
                dragCoordinator.overlayState.location = center
                let now = CFAbsoluteTimeGetCurrent()
                let dx = center.x - dragCoordinator.lastHitTestLocation.x
                let dy = center.y - dragCoordinator.lastHitTestLocation.y
                if hypot(dx, dy) >= 2.0 || (now - dragCoordinator.lastHitTestTime) >= 0.014 {
                    dragCoordinator.lastHitTestLocation = center
                    dragCoordinator.lastHitTestTime = now
                    handleDragMoved(
                        draggedItem: item,
                        location: center,
                        containerWidth: rootContainerSize.width
                    )
                }
            },
            onEnded: {
                finishDrag(draggedItem: item)
            }
        )

        handleDragMoved(
            draggedItem: item,
            location: visualCenter,
            containerWidth: rootContainerSize.width
        )
    }

    private func cancelActiveDrag() {
        dragCoordinator.dragSessionID &+= 1
        dragCoordinator.stopEventMonitor()
        dragCoordinator.cancelLanding()
        dragCoordinator.edgeFlipTask?.cancel()
        dragCoordinator.edgeFlipTask = nil
        dragCoordinator.edgeFlipDirection = 0
        dragCoordinator.pendingOutsideCancelTask?.cancel()
        dragCoordinator.pendingOutsideCancelTask = nil
        cancelMergeDwell()
        dragCoordinator.hoverMergeTargetID = nil
        dragCoordinator.hasEnteredPendingFolderCard = false
        dragCoordinator.grabOffset = .zero
        dragCoordinator.lastReorderTime = 0
        dragCoordinator.didReorderDuringDrag = false
        dragCoordinator.overlayState.item = nil
        dragCoordinator.overlayState.location = nil
        dragCoordinator.overlayState.title = ""
        dragCoordinator.overlayState.icon = nil
        dragCoordinator.overlayState.folderPreviewIcons = []
        dragCoordinator.overlayState.scale = 1.0
        dragCoordinator.overlayState.opacity = 1.0
        dragCoordinator.overlayState.shadowOpacity = 0
        dragCoordinator.overlayState.isDraggingOutsidePendingFolder = false
        dragCoordinator.overlayState.isLandingIntoPendingFolder = false
        if viewModel.pendingFolderSession != nil {
            viewModel.cancelPendingFolderSession(immediate: true)
        }
        if viewModel.draggingItemID != nil {
            viewModel.draggingItemID = nil
        }
        viewModel.pruneEmptyPages()
    }

    private func handleDragMoved(draggedItem: LaunchpadItem, location: CGPoint, containerWidth: CGFloat) {
        if let pending = viewModel.pendingFolderSession {
            dragCoordinator.edgeFlipTask?.cancel()
            dragCoordinator.edgeFlipTask = nil
            dragCoordinator.edgeFlipDirection = 0

            let cardRect = LaunchpadFolderOverlayView.cardFrame(
                in: rootContainerSize,
                itemCount: pending.previewFolder.appBundleIDs.count + 1
            )
            if cardRect.contains(location) {
                dragCoordinator.hasEnteredPendingFolderCard = true
                dragCoordinator.pendingOutsideCancelTask?.cancel()
                dragCoordinator.pendingOutsideCancelTask = nil
                if dragCoordinator.overlayState.isDraggingOutsidePendingFolder {
                    dragCoordinator.overlayState.isDraggingOutsidePendingFolder = false
                }
            } else {
                let distanceFromAnchor = hypot(location.x - pending.anchor.x, location.y - pending.anchor.y)
                let isDraggingOutside = dragCoordinator.hasEnteredPendingFolderCard
                    || distanceFromAnchor > currentGridGeometry.iconSize * 1.1
                if !isDraggingOutside {
                    dragCoordinator.pendingOutsideCancelTask?.cancel()
                    dragCoordinator.pendingOutsideCancelTask = nil
                    if dragCoordinator.overlayState.isDraggingOutsidePendingFolder {
                        dragCoordinator.overlayState.isDraggingOutsidePendingFolder = false
                    }
                    return
                }
                if !dragCoordinator.overlayState.isDraggingOutsidePendingFolder {
                    dragCoordinator.overlayState.isDraggingOutsidePendingFolder = true
                }
                if dragCoordinator.pendingOutsideCancelTask == nil {
                    let sessionID = dragCoordinator.dragSessionID
                    dragCoordinator.pendingOutsideCancelTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        guard !Task.isCancelled,
                              dragCoordinator.dragSessionID == sessionID,
                              viewModel.draggingItemID == draggedItem.id,
                              viewModel.pendingFolderSession != nil else { return }
                        let currentLoc = dragCoordinator.overlayState.location ?? location
                        guard !cardRect.contains(currentLoc) else { return }
                        dragCoordinator.pendingOutsideCancelTask = nil
                        dragCoordinator.overlayState.isDraggingOutsidePendingFolder = false
                        viewModel.cancelPendingFolderSession()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.86)) {
                            dragCoordinator.overlayState.scale = 1.10
                            dragCoordinator.overlayState.shadowOpacity = 0.36
                        }
                    }
                }
            }
            return
        }

        let geometry = currentGridGeometry
        let currentItems = viewModel.layoutState.pages.indices.contains(viewModel.currentPage)
            ? viewModel.layoutState.pages[viewModel.currentPage]
            : []
        let draggedIndex = currentItems.firstIndex(where: { $0.id == draggedItem.id })
        let gridPoint = geometry.gridPoint(fromRootPoint: location, gridTopOffset: gridTopOffset)
        let canMerge = draggedItem.id.hasPrefix("app:")
        let activeMergeID = dragCoordinator.hoverMergeTargetID ?? dragCoordinator.mergeHighlightState.targetID
        let activeMergeIndex = activeMergeID.flatMap { id in
            currentItems.firstIndex(where: { $0.id == id })
        }

        let target = geometry.dragTarget(
            gridPoint: gridPoint,
            itemCount: currentItems.count,
            draggedIndex: draggedIndex,
            canMerge: canMerge,
            activeMergeIndex: activeMergeIndex,
            isFolderAtIndex: { idx in
                guard currentItems.indices.contains(idx) else { return false }
                if case .folder = currentItems[idx] { return true }
                return false
            }
        )

        switch target {
        case .merge(let idx):
            guard currentItems.indices.contains(idx) else {
                cancelMergeDwell()
                dragCoordinator.hoverMergeTargetID = nil
                break
            }
            let targetID = currentItems[idx].id
            if dragCoordinator.hoverMergeTargetID != targetID {
                dragCoordinator.hoverMergeTargetID = targetID
                dragCoordinator.mergeHighlightTask?.cancel()
                dragCoordinator.mergeHighlightTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    guard !Task.isCancelled,
                          viewModel.draggingItemID == draggedItem.id,
                          dragCoordinator.hoverMergeTargetID == targetID else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.82)) {
                        dragCoordinator.mergeHighlightState.targetID = targetID
                        dragCoordinator.overlayState.scale = 0.86
                        dragCoordinator.overlayState.shadowOpacity = 0.22
                    }
                }
            }
            let anchor = geometry.rootPoint(fromGridPoint: geometry.iconCenter(at: idx), gridTopOffset: gridTopOffset)
            startMergeDwellIfNeeded(for: targetID, draggedItem: draggedItem, anchor: anchor)

        case .reorder(let targetIndex):
            cancelMergeDwell()
            dragCoordinator.hoverMergeTargetID = nil
            let now = CFAbsoluteTimeGetCurrent()
            if (now - dragCoordinator.lastReorderTime) > 0.035 {
                if viewModel.moveItem(
                    draggedID: draggedItem.id,
                    toPage: viewModel.currentPage,
                    index: targetIndex,
                    persist: false
                ) {
                    dragCoordinator.lastReorderTime = now
                    dragCoordinator.didReorderDuringDrag = true
                }
            }

        case .overSelf, .none:
            cancelMergeDwell()
            dragCoordinator.hoverMergeTargetID = nil
        }

        let canCreateTrailingPage = viewModel.currentPage == viewModel.pageCount - 1
            && currentItems.contains { $0.id != draggedItem.id }
        let desiredFlip: Int
        if location.x < 72 && viewModel.currentPage > 0 {
            desiredFlip = -1
        } else if location.x > containerWidth - 72 && (viewModel.currentPage < viewModel.pageCount - 1 || canCreateTrailingPage) {
            desiredFlip = 1
        } else {
            desiredFlip = 0
        }

        if desiredFlip != dragCoordinator.edgeFlipDirection {
            dragCoordinator.edgeFlipTask?.cancel()
            dragCoordinator.edgeFlipDirection = desiredFlip
            if desiredFlip != 0 {
                let sessionID = dragCoordinator.dragSessionID
                dragCoordinator.edgeFlipTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard !Task.isCancelled,
                          dragCoordinator.dragSessionID == sessionID,
                          viewModel.draggingItemID == draggedItem.id else { return }
                    let nextPage = viewModel.currentPage + desiredFlip
                    if desiredFlip == 1 && !viewModel.layoutState.pages.indices.contains(nextPage) {
                        let latestItems = viewModel.layoutState.pages.indices.contains(viewModel.currentPage)
                            ? viewModel.layoutState.pages[viewModel.currentPage]
                            : []
                        guard latestItems.contains(where: { $0.id != draggedItem.id }) else { return }
                        let createdPage = viewModel.appendEmptyPageForDrag()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)) {
                            _ = viewModel.moveItem(
                                draggedID: draggedItem.id,
                                toPage: createdPage,
                                index: 0,
                                persist: false
                            )
                            viewModel.setPage(createdPage)
                        }
                        dragCoordinator.didReorderDuringDrag = true
                        dragCoordinator.lastReorderTime = CFAbsoluteTimeGetCurrent()
                    } else {
                        guard viewModel.layoutState.pages.indices.contains(nextPage) else { return }
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)) {
                            viewModel.setPage(nextPage)
                        }
                    }
                    dragCoordinator.edgeFlipDirection = 0
                    dragCoordinator.edgeFlipTask = nil
                    try? await Task.sleep(nanoseconds: 160_000_000)
                    guard !Task.isCancelled,
                          dragCoordinator.dragSessionID == sessionID,
                          viewModel.draggingItemID == draggedItem.id else { return }
                    let currentLoc = dragCoordinator.overlayState.location ?? location
                    handleDragMoved(
                        draggedItem: draggedItem,
                        location: currentLoc,
                        containerWidth: rootContainerSize.width
                    )
                }
            }
        }
    }

    private func startMergeDwellIfNeeded(for targetID: String, draggedItem: LaunchpadItem, anchor: CGPoint) {
        guard dragCoordinator.mergeDwellTargetID != targetID else { return }
        dragCoordinator.mergeDwellTask?.cancel()
        dragCoordinator.mergeDwellTargetID = targetID
        let sessionID = dragCoordinator.dragSessionID
        dragCoordinator.mergeDwellTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 480_000_000)
            guard !Task.isCancelled,
                  dragCoordinator.dragSessionID == sessionID,
                  viewModel.draggingItemID == draggedItem.id,
                  dragCoordinator.hoverMergeTargetID == targetID else { return }

            dragCoordinator.edgeFlipTask?.cancel()
            dragCoordinator.edgeFlipTask = nil
            dragCoordinator.edgeFlipDirection = 0
            dragCoordinator.mergeHighlightTask?.cancel()
            dragCoordinator.mergeHighlightTask = nil
            dragCoordinator.mergeDwellTask = nil
            dragCoordinator.mergeDwellTargetID = nil
            dragCoordinator.mergeHighlightState.targetID = nil
            dragCoordinator.hoverMergeTargetID = nil

            if viewModel.openPendingFolder(draggedAppID: draggedItem.id, targetItemID: targetID, anchor: anchor) {
                let itemCount = (viewModel.pendingFolderSession?.previewFolder.appBundleIDs.count ?? 1) + 1
                let cardRect = LaunchpadFolderOverlayView.cardFrame(in: rootContainerSize, itemCount: itemCount)
                dragCoordinator.hasEnteredPendingFolderCard = cardRect.contains(dragCoordinator.overlayState.location ?? anchor)
                dragCoordinator.overlayState.isDraggingOutsidePendingFolder = false
                withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.84)) {
                    dragCoordinator.overlayState.scale = 1.04
                    dragCoordinator.overlayState.shadowOpacity = 0.34
                }
            }
        }
    }

    private func cancelMergeDwell() {
        dragCoordinator.mergeHighlightTask?.cancel()
        dragCoordinator.mergeHighlightTask = nil
        dragCoordinator.mergeDwellTask?.cancel()
        dragCoordinator.mergeDwellTask = nil
        dragCoordinator.mergeDwellTargetID = nil
        if dragCoordinator.mergeHighlightState.targetID != nil {
            withAnimation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.85)) {
                dragCoordinator.mergeHighlightState.targetID = nil
            }
        }
        if viewModel.pendingFolderSession == nil,
           !dragCoordinator.overlayState.isLanding,
           dragCoordinator.overlayState.item != nil,
           dragCoordinator.overlayState.scale != 1.10 {
            withAnimation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.86)) {
                dragCoordinator.overlayState.scale = 1.10
                dragCoordinator.overlayState.shadowOpacity = 0.36
            }
        }
    }

    private func finishDrag(draggedItem: LaunchpadItem) {
        let overlay = dragCoordinator.overlayState
        guard !overlay.isLanding,
              overlay.item?.id == draggedItem.id || viewModel.draggingItemID == draggedItem.id else { return }
        dragCoordinator.dragSessionID &+= 1
        dragCoordinator.stopEventMonitor()
        dragCoordinator.edgeFlipTask?.cancel()
        dragCoordinator.edgeFlipTask = nil
        dragCoordinator.edgeFlipDirection = 0
        dragCoordinator.pendingOutsideCancelTask?.cancel()
        dragCoordinator.pendingOutsideCancelTask = nil
        let mergeID = dragCoordinator.hoverMergeTargetID ?? dragCoordinator.mergeHighlightState.targetID
        let wasDraggingOutsidePending = overlay.isDraggingOutsidePendingFolder
        let dropLocation = overlay.location
        let shouldPersistReorder = dragCoordinator.didReorderDuringDrag
        cancelMergeDwell()
        dragCoordinator.hoverMergeTargetID = nil
        dragCoordinator.hasEnteredPendingFolderCard = false
        dragCoordinator.grabOffset = .zero
        dragCoordinator.lastReorderTime = 0
        dragCoordinator.didReorderDuringDrag = false

        if let pending = viewModel.pendingFolderSession {
            let totalSlots = pending.previewFolder.appBundleIDs.count + 1
            let cardRect = LaunchpadFolderOverlayView.cardFrame(in: rootContainerSize, itemCount: totalSlots)
            let currentLoc = overlay.location ?? .zero
            overlay.isDraggingOutsidePendingFolder = false

            if cardRect.contains(currentLoc) || !wasDraggingOutsidePending {
                let slotCenter = LaunchpadFolderOverlayView.dropSlotCenter(
                    at: pending.previewFolder.appBundleIDs.count,
                    in: rootContainerSize,
                    totalSlotCount: totalSlots
                )
                let targetScale = LaunchpadFolderOverlayView.iconSize / max(1, overlay.iconSize)
                let landingPoint = CGPoint(
                    x: slotCenter.x,
                    y: slotCenter.y - 14 + 12 * targetScale
                )
                if reduceMotion {
                    viewModel.commitPendingFolderSession()
                    overlay.isLanding = false
                    overlay.isLandingIntoPendingFolder = false
                    overlay.item = nil
                    overlay.location = nil
                    overlay.scale = 1.0
                    overlay.opacity = 1.0
                    overlay.shadowOpacity = 0
                    viewModel.draggingItemID = nil
                } else {
                    overlay.isLanding = true
                    overlay.isLandingIntoPendingFolder = true
                    withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.19)) {
                        overlay.location = landingPoint
                        overlay.scale = targetScale
                        overlay.shadowOpacity = 0
                    }
                    dragCoordinator.scheduleLandingCompletion(after: 195_000_000) {
                        viewModel.settlePendingFolderSessionVisually()
                        overlay.isLanding = false
                        overlay.isLandingIntoPendingFolder = false
                        overlay.item = nil
                        overlay.location = nil
                        overlay.scale = 1.0
                        overlay.opacity = 1.0
                        viewModel.draggingItemID = nil
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 45_000_000)
                            viewModel.commitPendingFolderSession()
                        }
                    }
                }
                return
            } else {
                viewModel.cancelPendingFolderSession()
            }
        }

        let resolvedMergeID: String? = {
            if let mergeID { return mergeID }
            guard draggedItem.id.hasPrefix("app:"), let dropLocation else { return nil }
            let geometry = currentGridGeometry
            let gridPoint = geometry.gridPoint(fromRootPoint: dropLocation, gridTopOffset: gridTopOffset)
            let currentItems = viewModel.layoutState.pages.indices.contains(viewModel.currentPage)
                ? viewModel.layoutState.pages[viewModel.currentPage]
                : []
            for (idx, item) in currentItems.enumerated() where item.id != draggedItem.id {
                switch item {
                case .folder:
                    if geometry.folderDropFrame(at: idx).contains(gridPoint) {
                        return item.id
                    }
                case .app:
                    if geometry.mergeFrame(at: idx).contains(gridPoint) {
                        return item.id
                    }
                }
            }
            return nil
        }()

        if let mergeID = resolvedMergeID, draggedItem.id.hasPrefix("app:") {
            if !reduceMotion, let targetIdx = viewModel.itemIndexOnCurrentPage(id: mergeID) {
                let geometry = currentGridGeometry
                let targetCenter = geometry.rootPoint(
                    fromGridPoint: geometry.iconCenter(at: targetIdx),
                    gridTopOffset: gridTopOffset
                )
                overlay.isLanding = true
                withAnimation(.spring(response: 0.18, dampingFraction: 0.86)) {
                    overlay.location = targetCenter
                    overlay.scale = 0.34
                    overlay.opacity = 0
                    overlay.shadowOpacity = 0
                }
                dragCoordinator.scheduleLandingCompletion(after: 155_000_000) {
                    _ = withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        viewModel.mergeIntoFolder(draggedAppID: draggedItem.id, targetItemID: mergeID)
                    }
                    overlay.isLanding = false
                    overlay.item = nil
                    overlay.location = nil
                    overlay.scale = 1.0
                    overlay.opacity = 1.0
                    viewModel.draggingItemID = nil
                }
            } else {
                overlay.item = nil
                overlay.location = nil
                overlay.scale = 1.0
                overlay.opacity = 1.0
                overlay.shadowOpacity = 0
                viewModel.draggingItemID = nil
                viewModel.mergeIntoFolder(draggedAppID: draggedItem.id, targetItemID: mergeID)
            }
            return
        }

        if shouldPersistReorder {
            viewModel.commitLayoutChanges()
        } else {
            viewModel.pruneEmptyPages()
        }

        if let targetIdx = viewModel.itemIndexOnCurrentPage(id: draggedItem.id) {
            let geometry = currentGridGeometry
            let targetCenter = geometry.rootPoint(
                fromGridPoint: geometry.tileCenter(at: targetIdx),
                gridTopOffset: gridTopOffset
            )
            if reduceMotion {
                overlay.isLanding = false
                overlay.item = nil
                overlay.location = nil
                overlay.scale = 1.0
                overlay.opacity = 1.0
                overlay.shadowOpacity = 0
                viewModel.draggingItemID = nil
            } else {
                overlay.isLanding = true
                withAnimation(.spring(response: 0.20, dampingFraction: 0.88)) {
                    overlay.location = targetCenter
                    overlay.scale = 1.0
                    overlay.opacity = 1.0
                    overlay.shadowOpacity = 0
                }
                dragCoordinator.scheduleLandingCompletion(after: 205_000_000) {
                    overlay.isLanding = false
                    overlay.item = nil
                    overlay.location = nil
                    overlay.opacity = 1.0
                    viewModel.draggingItemID = nil
                }
            }
        } else {
            overlay.item = nil
            overlay.location = nil
            overlay.scale = 1.0
            overlay.opacity = 1.0
            overlay.shadowOpacity = 0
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

private struct LaunchpadTileView: View, Equatable {
    struct Props {
        let title: String
        let icon: NSImage?
        let folderPreviewIcons: [NSImage]
    }

    @MainActor
    static func makeProps(viewModel: LaunchpadViewModel, item: LaunchpadItem) -> Props {
        switch item {
        case .app(let bundleID):
            let entry = viewModel.appEntry(for: bundleID)
            return Props(
                title: entry?.localizedName ?? bundleID,
                icon: viewModel.appIcon(for: bundleID),
                folderPreviewIcons: []
            )
        case .folder(let folder):
            let icons = folder.appBundleIDs.prefix(9).compactMap { viewModel.appIcon(for: $0) }
            return Props(
                title: folder.name,
                icon: nil,
                folderPreviewIcons: icons
            )
        }
    }

    let viewModel: LaunchpadViewModel
    let item: LaunchpadItem
    let title: String
    let icon: NSImage?
    let folderPreviewIcons: [NSImage]
    let iconSize: CGFloat
    let isSelected: Bool
    let isMergeHighlighted: Bool
    let onOpenFolder: (LaunchpadFolder) -> Void
    @State private var isHovering = false

    static func == (lhs: LaunchpadTileView, rhs: LaunchpadTileView) -> Bool {
        lhs.item == rhs.item
            && lhs.title == rhs.title
            && lhs.icon === rhs.icon
            && lhs.iconSize == rhs.iconSize
            && lhs.isSelected == rhs.isSelected
            && lhs.isMergeHighlighted == rhs.isMergeHighlighted
            && lhs.folderPreviewIcons.count == rhs.folderPreviewIcons.count
            && zip(lhs.folderPreviewIcons, rhs.folderPreviewIcons).allSatisfy { $0 === $1 }
    }

    var body: some View {
        switch item {
        case .app(let bundleID):
            appTile(bundleID: bundleID)
        case .folder(let folder):
            folderTile(folder: folder)
        }
    }

    private var effectiveHover: Bool {
        isHovering
    }

    private func appTile(bundleID: String) -> some View {
        let folderCorner = max(14, iconSize * 0.23)

        return VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: folderCorner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.22), .white.opacity(0.11)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: folderCorner, style: .continuous)
                            .strokeBorder(.white.opacity(isMergeHighlighted ? 0.72 : 0), lineWidth: 1.5)
                    )
                    .shadow(color: .black.opacity(isMergeHighlighted ? 0.28 : 0), radius: 8, y: 4)
                    .scaleEffect(isMergeHighlighted ? 1.08 : 0.78)
                    .opacity(isMergeHighlighted ? 1 : 0)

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
                .scaleEffect(isMergeHighlighted ? 0.84 : (isSelected ? 1.07 : (effectiveHover ? 1.05 : 1.0)))
                .shadow(
                    color: isSelected ? FeaturePalette.accent.opacity(0.55) : .black.opacity(0.25),
                    radius: isSelected ? 14 : 6,
                    y: isSelected ? 4 : 3
                )
            }
            .frame(width: iconSize, height: iconSize)
            .animation(.easeOut(duration: 0.14), value: effectiveHover)
            .animation(.easeOut(duration: 0.14), value: isSelected)
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isMergeHighlighted)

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
        .onHover { isHovering = $0 && viewModel.draggingItemID == nil }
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
        let gridPadding = max(7, iconSize * 0.11)
        let gridSpacing = max(3, iconSize * 0.055)
        let miniCell = max(10, (iconSize - gridPadding * 2 - gridSpacing * 2) / 3)
        let cornerRadius = max(14, iconSize * 0.23)

        return VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(isMergeHighlighted ? 0.34 : 0.22), .white.opacity(isMergeHighlighted ? 0.18 : 0.11)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(isMergeHighlighted ? 0.85 : 0.36), .white.opacity(isMergeHighlighted ? 0.50 : 0.14)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: isMergeHighlighted ? 2 : 1
                            )
                    )

                VStack(alignment: .leading, spacing: gridSpacing) {
                    ForEach(0..<3, id: \.self) { row in
                        HStack(spacing: gridSpacing) {
                            ForEach(0..<3, id: \.self) { col in
                                let idx = row * 3 + col
                                if idx < folderPreviewIcons.count {
                                    Image(nsImage: folderPreviewIcons[idx])
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: miniCell, height: miniCell)
                                        .clipShape(RoundedRectangle(cornerRadius: max(3, miniCell * 0.22), style: .continuous))
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(gridPadding)
            }
            .drawingGroup()
            .frame(width: iconSize, height: iconSize)
            .scaleEffect(isMergeHighlighted ? 1.10 : (isSelected ? 1.07 : (effectiveHover ? 1.05 : 1.0)))
            .shadow(
                color: isSelected ? FeaturePalette.accent.opacity(0.55) : .black.opacity(0.25),
                radius: isSelected ? 14 : 6,
                y: isSelected ? 4 : 3
            )
            .animation(.easeOut(duration: 0.14), value: effectiveHover)
            .animation(.easeOut(duration: 0.14), value: isSelected)
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isMergeHighlighted)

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
        .onHover { isHovering = $0 && viewModel.draggingItemID == nil }
        .onTapGesture {
            onOpenFolder(folder)
        }
        .contextMenu {
            Button(L10n.tr("打开文件夹")) {
                onOpenFolder(folder)
            }
            Button(L10n.tr("重命名文件夹")) {
                onOpenFolder(folder)
                viewModel.requestFolderTitleEdit()
            }
        }
    }
}
