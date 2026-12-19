import AppKit
import SwiftUI


@MainActor
final class LaunchpadDragState: ObservableObject {
    @Published var id: String?
}

@MainActor
final class LaunchpadDragOverlayState: ObservableObject {
    @Published var item: LaunchpadItem? {
        didSet { if item == nil { flights = [] } }
    }
    @Published var location: CGPoint?
    var title: String = ""
    var flights: [LaunchpadStackFlight] = []
    @Published var gathered = false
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
    let placement = LaunchpadPlacementState()
}

@MainActor
final class LaunchpadPlacementState: ObservableObject {
    @Published var projection: LaunchpadDragProjection?

    func reset() {
        if projection != nil { projection = nil }
    }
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

    func startEventMonitor(
        onMoved: @escaping @MainActor (CGPoint) -> Void,
        onEnded: @escaping @MainActor () -> Void
    ) {
        stopEventMonitor()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .mouseMoved]) { event in
            MainActor.assumeIsolated {
                if event.type == .leftMouseUp || (event.type == .mouseMoved && (NSEvent.pressedMouseButtons & 1) == 0) {
                    if event.type == .leftMouseUp, let window = event.window {
                        onMoved(CGPoint(x: event.locationInWindow.x, y: window.frame.height - event.locationInWindow.y))
                    }
                    onEnded()
                    return
                }
                if event.type == .leftMouseDragged, let window = event.window {
                    let point = event.locationInWindow
                    onMoved(CGPoint(x: point.x, y: window.frame.height - point.y))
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

/// 起点和终点都以抓住的格子为原点。鼠标只移动外层，内层按应用 ID 插值。
struct LaunchpadStackFlight: Identifiable {
    let id: String
    let icon: NSImage?
    var offset: CGSize

    static func offset(from anchor: CGPoint, to center: CGPoint) -> CGSize {
        CGSize(width: center.x - anchor.x, height: center.y - anchor.y)
    }
}

private struct LaunchpadStackView: View {
    let flights: [LaunchpadStackFlight]
    let gathered: Bool
    let iconSize: CGFloat
    let tileSize: CGSize

    var body: some View {
        ZStack {
            ForEach(Array(flights.enumerated()), id: \.element.id) { rank, flight in
                let side: CGFloat = rank == 1 ? -1 : rank == 2 ? 1 : 0
                let fan = CGSize(width: side * iconSize * 0.33, height: -abs(side) * iconSize * 0.13)
                Group {
                    if let icon = flight.icon {
                        Image(nsImage: icon).resizable()
                    } else {
                        RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.15))
                    }
                }
                .frame(width: iconSize, height: iconSize)
                .scaleEffect(1.07)
                .rotationEffect(.degrees(gathered ? side * 15 : 0))
                .opacity(gathered && rank > 2 ? 0 : 1)
                .offset(y: -14)
                .offset(gathered ? fan : flight.offset)
                .zIndex(-Double(rank))
            }
        }
        .frame(width: tileSize.width, height: tileSize.height)
        .overlay(alignment: .top) {
            Text(String(flights.count))
                .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(.red, in: Circle())
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .offset(x: iconSize * 0.54, y: -8)
                .opacity(gathered ? 1 : 0)
        }
    }
}

struct LaunchpadDragOverlayView: View {
    @ObservedObject var state: LaunchpadDragOverlayState
    @ObservedObject var dragState: LaunchpadDragState
    let onCancel: () -> Void

    var body: some View {
        if let item = state.item, let loc = state.location {
            Group {
                if state.flights.count > 1 {
                    LaunchpadStackView(flights: state.flights, gathered: state.gathered,
                                       iconSize: state.iconSize, tileSize: state.tileSize)
                } else {
                    LaunchpadDragPreviewTile(item: item, title: state.title, icon: state.icon,
                        folderPreviewIcons: state.folderPreviewIcons, iconSize: state.iconSize)
                        .equatable()
                        .frame(width: state.tileSize.width, height: state.tileSize.height)
                        .shadow(color: .black.opacity(state.shadowOpacity), radius: 14, y: 6)
                }
            }
            .scaleEffect(state.scale)
            .opacity(state.opacity)
            .onChange(of: dragState.id) { _, id in
                if id == nil && !state.isLanding { onCancel() }
            }
            .position(loc)
            .allowsHitTesting(false)
        }
    }
}

