import AppKit
import SwiftUI


struct LaunchpadView: View {
    @ObservedObject var viewModel: LaunchpadViewModel
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var rootContainerSize: CGSize = CGSize(width: 1440, height: 900)
    @State var gridContainerSize: CGSize = CGSize(width: 1440, height: 734)
    @State var gridTopOffset: CGFloat = 112
    @StateObject var dragCoordinator = LaunchpadDragCoordinator()

    var body: some View {
        ZStack {
            LaunchpadBackdropLayer {
                if viewModel.openedFolderID != nil {
                    viewModel.requestCloseFolder()
                } else {
                    viewModel.onDismiss?()
                }
            }
            .contextMenu { LaunchpadOptions(model: viewModel) }

            LaunchpadMainContentWrapper(
                motion: viewModel.motion,
                hasOpenedFolder: viewModel.activeFolder != nil,
                reduceMotion: reduceMotion
            ) {
                VStack(spacing: 0) {
                    topSearchPill
                        .overlay(alignment: .trailing) {
                            Menu { LaunchpadOptions(model: viewModel) } label: {
                                Image(systemName: "ellipsis.circle").font(.title2).foregroundStyle(.white)
                            }.menuStyle(.borderlessButton).environment(\.colorScheme, .dark).fixedSize().offset(x: 54)
                        }
                        .padding(.top, 42)
                        .padding(.bottom, 20)

                    gridArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    bottomPageDots
                        .padding(.bottom, 34)
                }
                .coordinateSpace(name: "launchpadContent")
            }

            if let dialog = viewModel.dialog {
                LaunchpadDialogView(model: viewModel, dialog: dialog).zIndex(30)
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

            LaunchpadDragOverlayView(state: dragCoordinator.overlayState,
                                     dragState: viewModel.dragState, onCancel: cancelActiveDrag)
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
        .onChange(of: viewModel.openedFolderID) { _, folder in
            if folder != nil { viewModel.searchField?.endSearchEditing() }
        }
        .onChange(of: viewModel.searchQuery) { _, _ in
            viewModel.syncSelectionForSearchQuery()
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

            LaunchpadInput(model: viewModel, query: viewModel.searchQuery).frame(height: 22)

            if !viewModel.searchQuery.isEmpty {
                Button {
                    viewModel.searchField?.endSearchEditing()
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
        .frame(width: 400, height: 42)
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
                if !trimmed.isEmpty || viewModel.listMode {
                    LaunchpadResults(model: viewModel, searching: !trimmed.isEmpty, geometry: geometry)
                        .contextMenu { LaunchpadOptions(model: viewModel) }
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
                            if viewModel.selectedIDs.isEmpty { viewModel.onDismiss?() }
                            else { viewModel.selectedIDs = [] }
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

    @ViewBuilder
    var bottomPageDots: some View {
        let trimmed = viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, !viewModel.listMode, viewModel.pageCount > 1 {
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


/// 默认让启动台处理编号，收到首个文本按键后才把原事件交给系统输入法。
final class LaunchpadSearchField: NSTextField, NSTextFieldDelegate {
    weak var model: LaunchpadViewModel?
    private var acceptsInput = false
    override var acceptsFirstResponder: Bool { acceptsInput }

    override func mouseDown(with event: NSEvent) {
        acceptsInput = true
        super.mouseDown(with: event)
        if currentEditor() != nil { model?.editingSearch = true }
    }

    func beginSearch(with event: NSEvent) -> Bool {
        acceptsInput = true
        guard window?.makeFirstResponder(self) == true, let editor = currentEditor() else {
            acceptsInput = false
            return false
        }
        model?.editingSearch = true
        editor.selectedRange = NSRange(location: (stringValue as NSString).length, length: 0)
        editor.keyDown(with: event)
        return true
    }

    func endSearchEditing() {
        acceptsInput = false
        if currentEditor() != nil { window?.makeFirstResponder(nil) }
        if model?.editingSearch == true { model?.editingSearch = false }
    }

    func controlTextDidChange(_ notification: Notification) {
        model?.searchQuery = stringValue
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        acceptsInput = false
        if model?.editingSearch == true { model?.editingSearch = false }
    }
}

private struct LaunchpadInput: NSViewRepresentable {
    let model: LaunchpadViewModel
    let query: String

    func makeNSView(context: Context) -> LaunchpadSearchField {
        let field = LaunchpadSearchField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 16)
        field.textColor = .white
        field.placeholderAttributedString = NSAttributedString(string: L10n.tr("搜索"),
            attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.6)])
        field.delegate = field
        field.model = model
        model.searchField = field
        return field
    }

    func updateNSView(_ field: LaunchpadSearchField, context: Context) {
        if field.stringValue != query && (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = query
        }
    }
}
