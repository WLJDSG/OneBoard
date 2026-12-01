import CoreGraphics
import Foundation

/// 启动台高频动画状态：与业务 ViewModel 隔离，避免翻页/缩放时全树图标重建。
@MainActor
final class LaunchpadMotionState: ObservableObject {
    /// 窗口进出进度：0 = 隐藏，1 = 完整展示。
    @Published var presentationProgress: CGFloat = 0
    /// 是否正在进行触控板四指/五指跟手捏合。
    @Published var isInteractivePinching = false
    /// 水平翻页实时偏移量（pt）。
    @Published var pageOffsetX: CGFloat = 0
    /// 是否正在进行双指水平翻页拖拽。
    @Published var isDraggingPage = false
    /// 翻页松手吸附时的归一化初速度。
    @Published var pageSnapVelocity: Double = 0
    /// 文件夹展开进度：0 = 收起，1 = 展开。
    @Published var folderProgress: CGFloat = 0
}
