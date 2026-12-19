import AppKit
import SwiftUI


struct LaunchpadBackdropLayer: View {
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

        content
            .scaleEffect(presentationScale * folderScale)
            .opacity(folderFade)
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
        // 吸附时保留手势开始时的页面，动画结束后再替换相邻页。
        let anchor = viewModel.pagingAnchor.flatMap { abs($0 - viewModel.currentPage) == 1 ? $0 : nil } ?? viewModel.currentPage
        let minPage = max(0, min(viewModel.currentPage, anchor - 1))
        let maxPage = min(pages.count - 1, max(viewModel.currentPage, anchor + 1))

        LaunchpadHorizontalOffsetLayer(paging: paging) {
            ZStack(alignment: .top) {
                if !pages.isEmpty, minPage <= maxPage {
                    ForEach(minPage...maxPage, id: \.self) { pageIndex in
                        LaunchpadPageGridView(
                            viewModel: viewModel,
                            mergeHighlightState: mergeHighlightState,
                            page: pageIndex,
                            items: pages[pageIndex],
                            geometry: geometry,
                            canDrag: canDrag && pageIndex == viewModel.currentPage,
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

/// 选框位置仅在背景层更新，跨过图标边界时才通知网格。
private struct LaunchpadSelectionBackground: View {
    let viewModel: LaunchpadViewModel
    let geometry: LaunchpadGridGeometry
    @GestureState private var marquee: CGRect?

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) {
                if let marquee {
                    Rectangle().fill(Color.accentColor.opacity(0.18))
                        .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: 1))
                        .frame(width: marquee.width, height: marquee.height)
                        .offset(x: marquee.minX, y: marquee.minY)
                        .allowsHitTesting(false)
                }
            }
            .contextMenu { LaunchpadOptions(model: viewModel) }
            .gesture(DragGesture(minimumDistance: 5)
                .updating($marquee) { drag, rect, _ in
                    rect = CGRect(origin: drag.startLocation, size: drag.translation).standardized
                }
                .onChanged { drag in
                    guard viewModel.draggingItemID == nil else { return }
                    let rect = CGRect(origin: drag.startLocation, size: drag.translation).standardized
                    viewModel.selectApps(in: rect, geometry: geometry)
                }
            )
    }
}

/// 仅位置层订阅让位变化，图标、文件夹缩略图和手势保持原来的视图身份。
private struct LaunchpadTilePlacement: ViewModifier {
    @ObservedObject var state: LaunchpadPlacementState
    @ObservedObject var dragState: LaunchpadDragState
    let id: String
    let selected: Bool
    let page: Int
    let index: Int
    let geometry: LaunchpadGridGeometry
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let isBeingDragged = dragState.id == id || (selected && dragState.id != nil)
        let preview = state.projection
        let slot = preview?.page == page ? (preview?.slot(for: index) ?? index) : index
        content
            .opacity(!isBeingDragged && slot < geometry.rows * geometry.columns ? 1 : 0)
            .allowsHitTesting(!isBeingDragged)
            .position(geometry.tileCenter(at: slot))
            .animation(reduceMotion || isBeingDragged ? nil : .smooth(duration: 0.18), value: preview?.slot(for: index))
    }
}

struct LaunchpadPageGridView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    @ObservedObject var mergeHighlightState: LaunchpadMergeHighlightState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let page: Int
    let items: [LaunchpadItem]
    let geometry: LaunchpadGridGeometry
    let canDrag: Bool
    let onBeginDrag: (LaunchpadItem, CGPoint, CGPoint) -> Void
    let onFinishDrag: (LaunchpadItem) -> Void
    let onOpenFolder: (LaunchpadFolder) -> Void

    private struct Tile: Identifiable {
        let id: String
        let index: Int
        let item: LaunchpadItem
    }

    private var tiles: [Tile] {
        let keys = viewModel.tileKeys[page].flatMap { $0.count == items.count ? $0 : nil }
        return items.enumerated().map { index, item in
            Tile(id: keys?[index] ?? item.id, index: index, item: item)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LaunchpadSelectionBackground(viewModel: viewModel, geometry: geometry)
                .allowsHitTesting(canDrag)
            ForEach(tiles) { tile in
                let index = tile.index
                let item = tile.item
                let selected = viewModel.selectedIDs.contains(item.id)
                let isMergeLit = mergeHighlightState.targetID == item.id
                let props = LaunchpadTileView.makeProps(viewModel: viewModel, item: item)

                LaunchpadTileView(
                    viewModel: viewModel,
                    item: item,
                    title: props.title,
                    icon: props.icon,
                    folderPreviewIcons: props.folderPreviewIcons,
                    iconSize: geometry.iconSize,
                    isSelected: selected || viewModel.selectedItemID == item.id,
                    isMergeHighlighted: isMergeLit,
                    onOpenFolder: onOpenFolder
                )
                .equatable()
                .overlay(alignment: .topTrailing) {
                    if viewModel.numbered && index < 9 {
                        LaunchpadNumber(number: index + 1, editing: viewModel.editingSearch)
                    }
                }
                .frame(width: geometry.tileWidth, height: geometry.tileHeight)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .named("launchpadRoot"))
                        .onChanged { drag in
                            guard canDrag, viewModel.draggingItemID == nil else { return }
                            onBeginDrag(item, drag.startLocation, drag.location)
                        }
                        .onEnded { _ in
                            guard viewModel.draggingItemID == item.id else { return }
                            onFinishDrag(item)
                        }
                )
                .modifier(LaunchpadTilePlacement(state: mergeHighlightState.placement,
                    dragState: viewModel.dragState, id: item.id, selected: selected,
                    page: page, index: index, geometry: geometry, reduceMotion: reduceMotion))
                .transition(.asymmetric(insertion: .offset(x: geometry.cellWidth * 0.32, y: 0).combined(with: .opacity),
                                        removal: .offset(x: -geometry.cellWidth * 0.18, y: 0).combined(with: .opacity)))
            }
        }
        .animation(reduceMotion || page != viewModel.currentPage ? nil :
                    .timingCurve(0.22, 0.78, 0.22, 1, duration: 0.40), value: viewModel.sortRevision)
        .frame(width: geometry.containerSize.width, height: geometry.containerSize.height)
    }
}

/// 全屏启动台视图：深邃午夜蓝渐变玻璃背景、顶部搜索胶囊、多页横向网格、iOS/macOS 原生风格动效。
