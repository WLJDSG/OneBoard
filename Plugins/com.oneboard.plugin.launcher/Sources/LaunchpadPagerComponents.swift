import AppKit
import SwiftUI


struct LaunchpadBackdropLayer: View {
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

struct LaunchpadMainContentWrapper<Content: View>: View {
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

struct LaunchpadHorizontalOffsetLayer<Content: View>: View {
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

struct LaunchpadPagerView: View {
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

struct LaunchpadPageGridView: View {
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
