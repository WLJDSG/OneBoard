import AppKit
import SwiftUI


@MainActor
extension LaunchpadView {
    func beginMainGridDrag(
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

    func cancelActiveDrag() {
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

    func handleDragMoved(draggedItem: LaunchpadItem, location: CGPoint, containerWidth: CGFloat) {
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

    func startMergeDwellIfNeeded(for targetID: String, draggedItem: LaunchpadItem, anchor: CGPoint) {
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

    func cancelMergeDwell() {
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

    func finishDrag(draggedItem: LaunchpadItem) {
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
}
