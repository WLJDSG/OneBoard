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
        dragCoordinator.cancelLanding()
        dragCoordinator.mergeHighlightState.placement.reset()
        dragCoordinator.dragSessionID &+= 1
        let sessionID = dragCoordinator.dragSessionID
        if !viewModel.selectedIDs.isEmpty && !viewModel.selectedIDs.contains(item.id) {
            viewModel.selectedIDs = []
        }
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

        let currentPointer = location
        if !didReorderInitially,
           let idx = viewModel.itemIndexOnCurrentPage(id: item.id) {
            let startCenter = geometry.rootPoint(fromGridPoint: geometry.tileCenter(at: idx), gridTopOffset: gridTopOffset)
            let rawX = startCenter.x - startLocation.x
            let rawY = startCenter.y - startLocation.y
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
        overlay.flights = []
        overlay.gathered = reduceMotion || didReorderInitially
        if viewModel.selectedIDs.count > 1, viewModel.selectedIDs.contains(item.id) {
            let page = viewModel.layoutState.pages[viewModel.currentPage]
            for (index, member) in page.enumerated() where viewModel.selectedIDs.contains(member.id) {
                let center = geometry.rootPoint(fromGridPoint: geometry.tileCenter(at: index), gridTopOffset: gridTopOffset)
                let flight = LaunchpadStackFlight(id: member.id,
                    icon: member.id == item.id ? props.icon : LaunchpadTileView.makeProps(viewModel: viewModel, item: member).icon,
                    offset: LaunchpadStackFlight.offset(from: visualCenter, to: center))
                if member.id == item.id { overlay.flights.insert(flight, at: 0) }
                else { overlay.flights.append(flight) }
            }
        }
        overlay.location = visualCenter
        overlay.scale = didReorderInitially ? 1.10 : (overlay.flights.isEmpty ? 1.05 : 1)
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
                if !overlay.flights.isEmpty {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) {
                        overlay.gathered = true
                        overlay.scale = 1.10
                    }
                    return
                }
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
        dragCoordinator.mergeHighlightState.placement.reset()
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
        let placement = dragCoordinator.mergeHighlightState.placement
        if placement.projection?.page != viewModel.currentPage {
            placement.projection = LaunchpadDragProjection(page: viewModel.currentPage,
                items: currentItems, draggedID: draggedItem.id, selection: viewModel.selectedIDs,
                capacity: viewModel.layoutState.itemsPerPage)
        }
        guard var preview = placement.projection else { return }
        let gridPoint = geometry.gridPoint(fromRootPoint: location, gridTopOffset: gridTopOffset)
        let target = preview.target(at: gridPoint, geometry: geometry,
            canMerge: draggedItem.id.hasPrefix("app:"), hover: dragCoordinator.hoverMergeTargetID)
        switch target {
        case .merge(let idx):
            guard let targetID = preview.item(at: idx)?.id else { return }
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
            if viewModel.selectedIDs.count < 2 {
                startMergeDwellIfNeeded(for: targetID, draggedItem: draggedItem, anchor: anchor)
            }

        case .reorder, .overSelf, .none:
            if case .reorder(let index) = target {
                preview.shift(to: index)
                if preview.gap != placement.projection?.gap { placement.projection = preview }
            }
            cancelMergeDwell()
            dragCoordinator.hoverMergeTargetID = nil
        }

        let canCreateTrailingPage = viewModel.currentPage == viewModel.pageCount - 1
            && currentItems.contains { $0.id != draggedItem.id && !viewModel.selectedIDs.contains($0.id) }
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
                        guard latestItems.contains(where: { $0.id != draggedItem.id && !viewModel.selectedIDs.contains($0.id) }) else { return }
                        let createdPage = viewModel.appendEmptyPageForDrag()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)) {
                            viewModel.setPage(createdPage)
                        }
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
           (dragCoordinator.overlayState.flights.isEmpty || dragCoordinator.overlayState.gathered),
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
        let placement = dragCoordinator.mergeHighlightState.placement
        let preview = placement.projection
        let highlighted = dragCoordinator.hoverMergeTargetID
        let wasDraggingOutsidePending = overlay.isDraggingOutsidePendingFolder
        let dropLocation = overlay.location
        var shouldPersistReorder = dragCoordinator.didReorderDuringDrag
        cancelMergeDwell()
        dragCoordinator.hoverMergeTargetID = nil
        dragCoordinator.hasEnteredPendingFolderCard = false
        dragCoordinator.grabOffset = .zero
        dragCoordinator.lastReorderTime = 0
        dragCoordinator.didReorderDuringDrag = false

        if let pending = viewModel.pendingFolderSession {
            placement.reset()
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

        // 预览和落点共用同一个投影，始终合并到光标下可见的那个应用。
        let geometry = currentGridGeometry
        let target = dropLocation.flatMap { location in
            preview?.target(at: geometry.gridPoint(fromRootPoint: location, gridTopOffset: gridTopOffset),
                geometry: geometry, canMerge: draggedItem.id.hasPrefix("app:"), hover: highlighted)
        }
        if case .merge(let targetIdx) = target, preview?.page == viewModel.currentPage,
           let mergeID = preview?.item(at: targetIdx)?.id {
            if !reduceMotion {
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
                    placement.reset()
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
                placement.reset()
                viewModel.mergeIntoFolder(draggedAppID: draggedItem.id, targetItemID: mergeID)
            }
            return
        }

        placement.reset()
        if var preview, preview.page == viewModel.currentPage {
            if case .reorder(let index) = target { preview.shift(to: index) }
            if let index = preview.insertionIndex(batch: viewModel.selectedIDs.count > 1),
               viewModel.moveItem(draggedID: draggedItem.id, toPage: preview.page, index: index, persist: false) {
                shouldPersistReorder = true
            }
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
            if !reduceMotion && overlay.flights.count > 1 {
                let session = dragCoordinator.dragSessionID
                let anchor = geometry.tileCenter(at: targetIdx)
                let page = viewModel.layoutState.pages[viewModel.currentPage]
                let slots = Dictionary(uniqueKeysWithValues: page.enumerated().map { ($1.id, $0) })
                overlay.isLanding = true
                withAnimation(.smooth(duration: 0.18), completionCriteria: .logicallyComplete) {
                    for index in overlay.flights.indices {
                        guard let slot = slots[overlay.flights[index].id] else { continue }
                        overlay.flights[index].offset = LaunchpadStackFlight.offset(
                            from: anchor, to: geometry.tileCenter(at: slot))
                    }
                    overlay.location = targetCenter
                    overlay.gathered = false
                    overlay.scale = 1
                    overlay.shadowOpacity = 0
                } completion: {
                    guard dragCoordinator.dragSessionID == session, overlay.isLanding else { return }
                    overlay.isLanding = false
                    overlay.item = nil
                    overlay.location = nil
                    viewModel.draggingItemID = nil
                }
                return
            }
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
