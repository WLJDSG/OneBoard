import AppKit
import SwiftUI


struct LaunchpadView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @FocusState var isSearchFocused: Bool
    @State var rootContainerSize: CGSize = CGSize(width: 1440, height: 900)
    @State var gridContainerSize: CGSize = CGSize(width: 1440, height: 734)
    @State var gridTopOffset: CGFloat = 112
    @StateObject var dragCoordinator = LaunchpadDragCoordinator()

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

    var currentGridGeometry: LaunchpadGridGeometry {
        LaunchpadGridGeometry(
            containerSize: gridContainerSize,
            columns: viewModel.columns,
            rows: viewModel.rows
        )
    }

    var topSearchPill: some View {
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
    var gridArea: some View {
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

    var searchQueryText: String {
        viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func openFolderFromGrid(_ folder: LaunchpadFolder) {
        let idx = viewModel.itemIndexOnCurrentPage(id: LaunchpadItem.folder(folder).id)
        let geometry = currentGridGeometry
        let anchor = idx.map {
            geometry.rootPoint(fromGridPoint: geometry.iconCenter(at: $0), gridTopOffset: gridTopOffset)
        }
        viewModel.openFolder(folder, anchor: anchor)
    }

    func searchResultsGrid(items: [LaunchpadItem], geometry: LaunchpadGridGeometry) -> some View {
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

    @ViewBuilder
    var bottomPageDots: some View {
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

