import AppKit
import SwiftUI


@MainActor
final class LaunchpadDragOverlayState: ObservableObject {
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
final class LaunchpadMergeHighlightState: ObservableObject {
    @Published var targetID: String?
}

@MainActor
final class LaunchpadDragCoordinator: ObservableObject {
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

struct LaunchpadDragPreviewTile: View, Equatable {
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

struct LaunchpadDragOverlayView: View {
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

