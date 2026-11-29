import AppKit
import SwiftUI

enum RecordingStrokeTool: String, CaseIterable, Equatable {
    case pen
    case arrow
    case rectangle
    case text
}

struct RecordingAnnotationItem: Identifiable, Equatable {
    let id: UUID
    var tool: RecordingStrokeTool
    var colorHex: String
    var points: [CGPoint]
    var text: String
    var origin: CGPoint
    var fontSize: CGFloat

    init(
        id: UUID = UUID(),
        tool: RecordingStrokeTool,
        colorHex: String,
        points: [CGPoint] = [],
        text: String = "",
        origin: CGPoint = .zero,
        fontSize: CGFloat = 17
    ) {
        self.id = id
        self.tool = tool
        self.colorHex = colorHex
        self.points = points
        self.text = text
        self.origin = origin
        self.fontSize = fontSize
    }

    var swiftUIColor: Color {
        switch colorHex.uppercased() {
        case "#3B82F6": return Color(red: 0.23, green: 0.51, blue: 0.96)
        case "#F59E0B": return Color(red: 0.96, green: 0.62, blue: 0.04)
        case "#10B981": return Color(red: 0.06, green: 0.73, blue: 0.51)
        default: return Color(red: 1.0, green: 0.23, blue: 0.19)
        }
    }
}

struct RecordingClickRipple: Identifiable, Equatable {
    let id: UUID
    let point: CGPoint
    let createdAt: Date

    init(id: UUID = UUID(), point: CGPoint, createdAt: Date = Date()) {
        self.id = id
        self.point = point
        self.createdAt = createdAt
    }
}

@MainActor
final class RecordingAnnotationStore: ObservableObject {
    static let shared = RecordingAnnotationStore()

    static let colorSwatches: [String] = ["#FF3B30", "#3B82F6", "#F59E0B", "#10B981"]

    @Published var isDrawingEnabled: Bool = false
    @Published var annotationsVisible: Bool = true
    @Published var activeTool: RecordingStrokeTool = .pen
    @Published var activeColorHex: String = "#FF3B30"
    @Published var items: [RecordingAnnotationItem] = []
    @Published var activeDraftItem: RecordingAnnotationItem?
    @Published var pendingTextPoint: CGPoint?
    @Published var pendingTextDraft: String = ""
    @Published var ripples: [RecordingClickRipple] = []

    private init() {}

    func reset() {
        isDrawingEnabled = false
        annotationsVisible = true
        activeTool = .pen
        activeColorHex = "#FF3B30"
        items = []
        activeDraftItem = nil
        pendingTextPoint = nil
        pendingTextDraft = ""
        ripples = []
    }

    func toggleVisibility() {
        annotationsVisible.toggle()
    }

    func undo() {
        if pendingTextPoint != nil {
            pendingTextPoint = nil
            pendingTextDraft = ""
            return
        }
        guard !items.isEmpty else { return }
        items.removeLast()
    }

    func clear() {
        items.removeAll()
        activeDraftItem = nil
        pendingTextPoint = nil
        pendingTextDraft = ""
    }

    func commitPendingText() {
        guard let point = pendingTextPoint else { return }
        let trimmed = pendingTextDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingTextPoint = nil
        pendingTextDraft = ""
        guard !trimmed.isEmpty else { return }
        items.append(
            RecordingAnnotationItem(
                tool: .text,
                colorHex: activeColorHex,
                text: trimmed,
                origin: point
            )
        )
        annotationsVisible = true
    }

    func cancelPendingText() {
        pendingTextPoint = nil
        pendingTextDraft = ""
    }

    func addRipple(at point: CGPoint) {
        let ripple = RecordingClickRipple(point: point)
        ripples.append(ripple)
        let id = ripple.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.ripples.removeAll { $0.id == id }
        }
    }
}
