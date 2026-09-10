import Foundation
import CoreGraphics

/// 一次临时显示的归位条件。事件送达与应用响应分开记录；不因缺少响应重复点击。
/// 独立于 AX、截图与鼠标投递，可用实际窗口快照验证整个生命周期。
struct OrganizerInteractionSession {
    struct Window: Equatable {
        let id: CGWindowID
        let pid: pid_t
        let layer: Int
        let frame: CGRect
    }

    enum Progress: Equatable {
        case waiting
        case menuOpen
        case finished
    }

    let item: OrganizedMenuItem
    let returnNeighbor: CGWindowID?
    private let previousWindows: [CGWindowID: Window]
    private let previousFrontmostPID: pid_t?
    private var started: TimeInterval
    private var menuIDs: Set<CGWindowID> = []
    private var returnRequested = false

    mutating func requestReturn() { returnRequested = true }
    mutating func beginClick(now: TimeInterval) { started = now }

    init(item: OrganizedMenuItem, returnNeighbor: CGWindowID?, windows: [Window], frontmostPID: pid_t?, now: TimeInterval) {
        self.item = item
        self.returnNeighbor = returnNeighbor
        previousWindows = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        previousFrontmostPID = frontmostPID
        started = now
    }

    mutating func observe(windows: [Window], frontmostPID: pid_t?, now: TimeInterval) -> Progress {
        if returnRequested { return .finished }
        // 托管宿主可能拥有其它系统菜单，只有来源应用的窗口可证明第三方项响应。
        let targetPID = item.applicationPID ?? item.pid
        let owned = windows.filter { $0.pid == targetPID && $0.id != item.id }
        let changed = owned.filter { previousWindows[$0.id] != $0 }
        // 移动目标会挤动同一应用的其它状态项，它们不是弹出的菜单。
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        let menus = owned.filter { $0.layer > 0 && $0.layer != statusLayer && $0.frame.height > 1 }
        let opened = Set(menus.filter { previousWindows[$0.id] != $0 }.map(\.id))
        menuIDs.formUnion(opened)
        if menus.contains(where: { menuIDs.contains($0.id) }) { return .menuOpen }
        if !menuIDs.isEmpty { return .finished }
        if changed.contains(where: { $0.layer == 0 }) { return .finished }
        if frontmostPID == targetPID && frontmostPID != previousFrontmostPID { return .finished }
        // 固定尺寸的状态切换可能没有新窗口。超时仅结束临时显示，不推断点击成功或补发。
        return now - started >= 1 ? .finished : .waiting
    }
}
