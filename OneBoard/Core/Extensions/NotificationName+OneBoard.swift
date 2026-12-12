import Foundation

// 权限与系统能力状态通知由宿主发布、多个独立 Target 订阅，定义在 OneBoardCore 以避免相互依赖。
public extension Notification.Name {
    static let permissionFlowCompleted = Notification.Name("OneBoardPermissionFlowCompleted")
    static let systemCapabilityStatusDidChange = Notification.Name("OneBoardSystemCapabilityStatusDidChange")
}
