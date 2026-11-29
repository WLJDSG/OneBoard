import SwiftUI

/// 截图标注与操作栏统一矢量图标（原生 macOS SF Symbols 分层渲染，清晰锐利）。
enum AnnotationVectorKind: Equatable {
    case cursor
    case rectangle
    case ellipse
    case arrow
    case line
    case text
    case number
    case mosaic
    case callout
    case eyedropper
    case applyAll
    case undo
    case redo
    case clear
    case longCapture
    case save
    case pin
    case ocr
    case translate
    case check
    case close
    case minus
    case plus
    case history
    case copy
}

struct AnnotationVectorIcon: View {
    let kind: AnnotationVectorKind
    var size: CGFloat = 15
    var strokeWidth: CGFloat = 1.7

    private var symbolName: String {
        switch kind {
        case .cursor: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .text: return "textformat"
        case .number: return "1.circle"
        case .mosaic: return "checkerboard.rectangle"
        case .callout: return "text.bubble"
        case .eyedropper: return "eyedropper"
        case .applyAll: return "wand.and.stars"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .clear: return "trash"
        case .longCapture: return "rectangle.expand.vertical"
        case .save: return "square.and.arrow.down"
        case .pin: return "pin"
        case .ocr: return "text.viewfinder"
        case .translate: return "character.bubble"
        case .check: return "checkmark"
        case .close: return "xmark"
        case .minus: return "minus"
        case .plus: return "plus"
        case .history: return "clock.arrow.circlepath"
        case .copy: return "doc.on.doc"
        }
    }

    var body: some View {
        Group {
            if kind == .text {
                Text("T")
                    .font(.system(size: size + 1, weight: .semibold, design: .serif))
            } else {
                Image(systemName: symbolName)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: max(11, size - 1), weight: .medium))
            }
        }
        .frame(width: size + 2, height: size + 2)
        .accessibilityHidden(true)
    }
}

extension AnnotationTool {
    var vectorIconKind: AnnotationVectorKind {
        switch self {
        case .cursor: return .cursor
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .arrow: return .arrow
        case .line: return .line
        case .text: return .text
        case .number: return .number
        case .mosaic: return .mosaic
        case .callout: return .callout
        }
    }
}
