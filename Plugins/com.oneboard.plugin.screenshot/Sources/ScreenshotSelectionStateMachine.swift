import CoreGraphics
import Foundation

/// 截图选区与标注流程的纯函数状态机：将事件流转与 AppKit 视图渲染解耦，便于单元测试验证边界状态。
enum ScreenshotOverlayFlowPhase: Equatable, Sendable {
    case idle
    case selecting(anchor: CGPoint, current: CGPoint)
    case selected(rect: CGRect)
    case annotating(rect: CGRect)
    case finished(rect: CGRect, action: ScreenshotSelectionAction)
    case cancelled
}

enum ScreenshotSelectionFlowEvent: Equatable, Sendable {
    case beginDrag(at: CGPoint)
    case updateDrag(to: CGPoint)
    case endDrag(minSide: CGFloat)
    case selectWindow(rect: CGRect)
    case enterAnnotation
    case exitAnnotation
    case complete(action: ScreenshotSelectionAction)
    case cancel
}

enum ScreenshotSelectionStateMachine {
    static func reduce(
        _ phase: ScreenshotOverlayFlowPhase,
        event: ScreenshotSelectionFlowEvent
    ) -> ScreenshotOverlayFlowPhase {
        switch (phase, event) {
        case (.finished, _), (.cancelled, _):
            return phase

        case (_, .cancel):
            return .cancelled

        case (.idle, .beginDrag(let point)), (.selected, .beginDrag(let point)):
            return .selecting(anchor: point, current: point)

        case (.selecting(let anchor, _), .updateDrag(let point)):
            return .selecting(anchor: anchor, current: point)

        case (.selecting(let anchor, let current), .endDrag(let minSide)):
            let rect = CGRect(
                x: min(anchor.x, current.x),
                y: min(anchor.y, current.y),
                width: abs(current.x - anchor.x),
                height: abs(current.y - anchor.y)
            )
            if rect.width >= minSide && rect.height >= minSide {
                return .selected(rect: rect)
            }
            return .idle

        case (.idle, .selectWindow(let rect)), (.selected, .selectWindow(let rect)):
            guard rect.width > 0 && rect.height > 0 else { return phase }
            return .selected(rect: rect)

        case (.selected(let rect), .enterAnnotation):
            return .annotating(rect: rect)

        case (.annotating(let rect), .exitAnnotation):
            return .selected(rect: rect)

        case (.selected(let rect), .complete(let action)),
             (.annotating(let rect), .complete(let action)):
            return .finished(rect: rect, action: action)

        default:
            return phase
        }
    }
}
