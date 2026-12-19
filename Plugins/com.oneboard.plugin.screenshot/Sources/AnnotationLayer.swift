import AppKit

/// 标注工具类型
enum AnnotationTool: String, CaseIterable, Codable {
    case cursor
    case rectangle
    case ellipse
    case arrow
    case line
    case text        // 智能文字（单击纯文字 / 拖拽框选拉出箭头批注）
    case number
    case mosaic
    case callout

    static let toolbarTools: [AnnotationTool] = [
        .rectangle, .ellipse, .arrow, .line, .text, .number, .mosaic
    ]

    var isStroke: Bool {
        switch self {
        case .rectangle, .ellipse, .line, .arrow: return true
        default: return false
        }
    }

    var displayName: String {
        switch self {
        case .cursor: return "移动"
        case .rectangle: return "框选"
        case .ellipse: return "圆形"
        case .arrow: return "箭头"
        case .line: return "直线"
        case .text: return "文字"
        case .number: return "编号"
        case .mosaic: return "打码"
        case .callout: return "框选标注"
        }
    }

    var iconName: String {
        switch self {
        case .cursor: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .text: return "textformat"
        case .number: return "1.circle"
        case .mosaic: return "square.grid.3x3.fill"
        case .callout: return "rectangle.and.pencil.and.ellipsis"
        }
    }
}

struct CodableColor: Codable, Equatable {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat
    var alpha: CGFloat

    init(_ color: NSColor) {
        let converted = color.usingColorSpace(.deviceRGB) ?? color
        self.red = converted.redComponent
        self.green = converted.greenComponent
        self.blue = converted.blueComponent
        self.alpha = converted.alphaComponent
    }

    var nsColor: NSColor {
        NSColor(deviceRed: red, green: green, blue: blue, alpha: alpha)
    }
}

struct PersistedAnnotationLayer: Codable, Identifiable, Equatable {
    let id: UUID
    var tool: AnnotationTool
    var rect: CGRect
    var color: CodableColor
    var text: String?
    var numberValue: Int?
    var fontSize: CGFloat
    var lineWidth: CGFloat
    var startPoint: CGPoint?
    var endPoint: CGPoint?
    var calloutRect: CGRect?

    func toAnnotationLayer() -> AnnotationLayer {
        AnnotationLayer(
            id: id,
            tool: tool,
            rect: rect,
            color: color.nsColor,
            text: text,
            numberValue: numberValue,
            fontSize: fontSize,
            lineWidth: lineWidth,
            startPoint: startPoint,
            endPoint: endPoint,
            calloutRect: calloutRect
        )
    }
}

/// 标注图层数据
struct AnnotationLayer: Identifiable {
    let id: UUID
    var tool: AnnotationTool
    var rect: CGRect
    var color: NSColor
    var text: String?
    var numberValue: Int?
    var fontSize: CGFloat
    var lineWidth: CGFloat
    var startPoint: CGPoint?
    var endPoint: CGPoint?
    var calloutRect: CGRect?

    init(
        id: UUID = UUID(),
        tool: AnnotationTool,
        rect: CGRect,
        color: NSColor = .systemRed,
        text: String? = nil,
        numberValue: Int? = nil,
        fontSize: CGFloat = 18,
        lineWidth: CGFloat = 2.0,
        startPoint: CGPoint? = nil,
        endPoint: CGPoint? = nil,
        calloutRect: CGRect? = nil
    ) {
        self.id = id
        self.tool = tool
        self.rect = rect
        self.color = color
        self.text = text
        self.numberValue = numberValue
        self.fontSize = fontSize
        self.lineWidth = lineWidth
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.calloutRect = calloutRect
    }

    var segmentStart: CGPoint { startPoint ?? CGPoint(x: rect.minX, y: rect.minY) }
    var segmentEnd: CGPoint { endPoint ?? CGPoint(x: rect.maxX, y: rect.maxY) }

    mutating func resizeNumber(to diameter: CGFloat) {
        rect = CGRect(x: rect.midX - diameter / 2, y: rect.midY - diameter / 2,
                      width: diameter, height: diameter)
        fontSize = max(12, diameter * 0.52)
    }

    func persisted() -> PersistedAnnotationLayer {
        PersistedAnnotationLayer(
            id: id,
            tool: tool,
            rect: rect,
            color: CodableColor(color),
            text: text,
            numberValue: numberValue,
            fontSize: fontSize,
            lineWidth: lineWidth,
            startPoint: startPoint,
            endPoint: endPoint,
            calloutRect: calloutRect
        )
    }
}

/// 截图结果（含选区位置）
struct ScreenshotResult {
    let image: NSImage
    /// 框选区域（屏幕坐标系）
    let selectionRect: CGRect
    let action: ScreenshotSelectionAction
    let baseImage: NSImage?
    let layers: [AnnotationLayer]
    let displaySize: CGSize?
    let isLongScreenshot: Bool

    init(
        image: NSImage,
        selectionRect: CGRect,
        action: ScreenshotSelectionAction = .annotate(.cursor),
        baseImage: NSImage? = nil,
        layers: [AnnotationLayer] = [],
        displaySize: CGSize? = nil,
        isLongScreenshot: Bool = false
    ) {
        self.image = image
        self.selectionRect = selectionRect
        self.action = action
        self.baseImage = baseImage
        self.layers = layers
        self.displaySize = displaySize
        self.isLongScreenshot = isLongScreenshot
    }
}
