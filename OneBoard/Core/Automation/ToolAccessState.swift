import Foundation
import OneBoardMCPTransport

public enum AccessTool: String, CaseIterable, Identifiable, Sendable, Codable {
    // Host (4)
    case format = "text.format_json"
    case plugins = "plugin.list"
    case hostStatus = "host.status"
    case hostOpen = "host.open"
    case hostSetAppearance = "host.set_appearance"
    // Text tools (additional 2)
    case textTransform = "text.transform"
    case textOpenTool = "text.open_tool"
    // Todo (4)
    case read = "todo.get"
    case todoList = "todo.list"
    case create = "todo.create"
    case complete = "todo.set_completed"
    // Calendar (2)
    case calendarInfo = "calendar.info"
    case calendarOpen = "calendar.open"
    // Clipboard (2)
    case clipboardSearch = "clipboard.search"
    case clipboardOpen = "clipboard.open"
    // Screenshot (3)
    case screenshotOCR = "screenshot.ocr"
    case screenshotCapture = "screenshot.capture"
    case screenshotTranslate = "screenshot.translate"
    // File processing (2)
    case fileArchiveList = "file.archive_list"
    case fileProcessOpen = "file.process_open"
    // File staging (2)
    case stagingOpen = "staging.open"
    case transferOpen = "transfer.open"
    // Finder (1)
    case finderStatus = "finder.status"
    // Launcher (2)
    case launcherSearch = "launcher.search"
    case launcherOpen = "launcher.open"
    // Local intelligence (2)
    case knowledgeSearch = "knowledge.search"
    case knowledgeOpen = "knowledge.open"
    // Screen memory (2)
    case screenMemoryStatus = "screen_memory.status"
    case screenMemoryOpen = "screen_memory.open"
    // AI hub (2)
    case aiStatus = "ai.status"
    case aiOpen = "ai.open"
    // System status (1)
    case systemStatus = "system.status"
    // Theme studio (2)
    case themeList = "theme.list"
    case themeOpen = "theme.open"
    // App uninstaller (2)
    case appsList = "apps.list"
    case appsOpen = "apps.open"
    // Gateway (2)
    case gatewayStatus = "gateway.status"
    case gatewayOpen = "gateway.open"
    // Network capture (2)
    case captureStatus = "capture.status"
    case captureOpen = "capture.open"
    // Remote desktop (2)
    case remoteStatus = "remote.status"
    case remoteOpen = "remote.open"
    // Mouse scrolling (2)
    case scrollingStatus = "scrolling.status"
    case scrollingSetEnabled = "scrolling.set_enabled"

    public var id: Self { self }
    public var title: String {
        switch self {
        case .format: L10n.tr("格式化 JSON")
        case .plugins: L10n.tr("查看插件列表")
        case .hostStatus: L10n.tr("查看宿主状态")
        case .hostOpen: L10n.tr("打开设置页面")
        case .hostSetAppearance: L10n.tr("切换外观模式")
        case .textTransform: L10n.tr("文本处理工具")
        case .textOpenTool: L10n.tr("打开文本工具箱")
        case .read: L10n.tr("读取待办")
        case .todoList: L10n.tr("查看待办列表")
        case .create: L10n.tr("新建待办")
        case .complete: L10n.tr("更改完成状态")
        case .calendarInfo: L10n.tr("查询日历信息")
        case .calendarOpen: L10n.tr("打开日历面板")
        case .clipboardSearch: L10n.tr("搜索剪贴板历史")
        case .clipboardOpen: L10n.tr("打开剪贴板")
        case .screenshotOCR: L10n.tr("图片文字识别")
        case .screenshotCapture: L10n.tr("发起截图或录屏")
        case .screenshotTranslate: L10n.tr("打开翻译面板")
        case .fileArchiveList: L10n.tr("查看目录或文件信息")
        case .fileProcessOpen: L10n.tr("打开文件处理")
        case .stagingOpen: L10n.tr("打开文件暂存")
        case .transferOpen: L10n.tr("打开局域网互传")
        case .finderStatus: L10n.tr("查看访达增强状态")
        case .launcherSearch: L10n.tr("搜索已安装应用")
        case .launcherOpen: L10n.tr("打开搜索或启动台")
        case .knowledgeSearch: L10n.tr("检索本地知识库")
        case .knowledgeOpen: L10n.tr("打开本地知识库")
        case .screenMemoryStatus: L10n.tr("查看屏幕记忆状态")
        case .screenMemoryOpen: L10n.tr("打开屏幕记忆")
        case .aiStatus: L10n.tr("查看 AI 中心状态")
        case .aiOpen: L10n.tr("打开 AI 中心")
        case .systemStatus: L10n.tr("查看系统资源")
        case .themeList: L10n.tr("查看主题列表")
        case .themeOpen: L10n.tr("打开外观与主题")
        case .appsList: L10n.tr("列出已安装应用")
        case .appsOpen: L10n.tr("打开应用管理")
        case .gatewayStatus: L10n.tr("查看网关状态")
        case .gatewayOpen: L10n.tr("打开网关面板")
        case .captureStatus: L10n.tr("查看抓包状态")
        case .captureOpen: L10n.tr("打开网络抓包")
        case .remoteStatus: L10n.tr("查看远程桌面状态")
        case .remoteOpen: L10n.tr("打开远程桌面设置")
        case .scrollingStatus: L10n.tr("查看滚轮增强状态")
        case .scrollingSetEnabled: L10n.tr("开关滚轮增强")
        }
    }
}

public struct AccessItem: Identifiable, Hashable, Sendable {
    public let id, title: String
    public let completed: Bool
    public let revision: Int
    public init(id: String, title: String, completed: Bool, revision: Int) {
        self.id = id
        self.title = title
        self.completed = completed
        self.revision = revision
    }
}

public struct AccessGrant: Sendable {
    public var tools = Set<AccessTool>()
    public var item: AccessItem?
    public var minutes = false
    public var rememberCreation = false
    public var needsItem: Bool { !tools.isDisjoint(with: [.read, .complete]) }
    func allowed(verified: Bool, eligible: Set<AccessTool>, items: [AccessItem]) -> Bool {
        !tools.isEmpty && tools.isSubset(of: eligible)
            && (item == nil || (needsItem && items.contains(item!)))
    }
    public var summary: String {
        AccessTool.allCases.filter(tools.contains).map(\.title).joined(separator: L10n.tr("、"))
    }
}

public struct AccessClient: Sendable, Identifiable {
    public let id: UUID
    public let signature: String?
    public let profile: String?
    public let entry: UUID?
    public let subject: UUID

    init(_ channel: MCPChannel) {
        id = channel.id
        subject = channel.subject
        signature = channel.client.map { "\($0.identifier) · \($0.team)" }
        profile = channel.greeting.profile?.title
        entry = channel.greeting.entry
    }

    public var verified: Bool { signature != nil }
    public var title: String { signature ?? L10n.tr("未验证客户端") }
}

public struct AccessConnection: Identifiable, Sendable {
    public var id: UUID { client.id }
    public let client: AccessClient
    public let grant: AccessGrant
    public let deadline: Date
}

public struct AccessRequest: Identifiable, Sendable {
    public let id = UUID()
    public let client: AccessClient
    public let expires: Date
    public let editing: Bool
    public let eligible: Set<AccessTool>
    public internal(set) var items: [AccessItem] = []
    public internal(set) var grant = AccessGrant()

    public var canGrant: Bool {
        grant.allowed(verified: client.verified, eligible: eligible, items: items)
    }
}

public struct AccessConfirmation: Identifiable, Sendable {
    public let id: UUID
    public let client: AccessClient
    public let tool: AccessTool
    public let title: String
    public let completed: Bool?
    public let sync: Bool
    public let canRemember: Bool
    public let expires: Date
}

public struct AccessActivity: Identifiable, Codable, Sendable {
    public enum Operation: String, Codable, Sendable {
        case pair, grant, revoke, disconnect, unknown
        case format = "text.format_json", plugins = "plugin.list", read = "todo.get"
        case create = "todo.create", complete = "todo.set_completed"
        case hostStatus = "host.status", hostOpen = "host.open", hostSetAppearance = "host.set_appearance"
        case textTransform = "text.transform", textOpenTool = "text.open_tool", todoList = "todo.list"
        case calendarInfo = "calendar.info", calendarOpen = "calendar.open"
        case clipboardSearch = "clipboard.search", clipboardOpen = "clipboard.open"
        case screenshotOCR = "screenshot.ocr", screenshotCapture = "screenshot.capture", screenshotTranslate = "screenshot.translate"
        case fileArchiveList = "file.archive_list", fileProcessOpen = "file.process_open"
        case stagingOpen = "staging.open", transferOpen = "transfer.open", finderStatus = "finder.status"
        case launcherSearch = "launcher.search", launcherOpen = "launcher.open"
        case knowledgeSearch = "knowledge.search", knowledgeOpen = "knowledge.open"
        case screenMemoryStatus = "screen_memory.status", screenMemoryOpen = "screen_memory.open"
        case aiStatus = "ai.status", aiOpen = "ai.open", systemStatus = "system.status"
        case themeList = "theme.list", themeOpen = "theme.open"
        case appsList = "apps.list", appsOpen = "apps.open"
        case gatewayStatus = "gateway.status", gatewayOpen = "gateway.open"
        case captureStatus = "capture.status", captureOpen = "capture.open"
        case remoteStatus = "remote.status", remoteOpen = "remote.open"
        case scrollingStatus = "scrolling.status", scrollingSetEnabled = "scrolling.set_enabled"
    }
    public enum Decision: String, Codable, Sendable { case allow, deny, revoke, end }
    public let id: UUID
    public let time: Date
    public let subject: UUID
    public let action: Operation
    public let decision: Decision
    public let outcome: String
    public let elapsedMS: Int

    var safe: Bool {
        (outcome == "OK" || AutomationFailure.Code(rawValue: outcome) != nil) && elapsedMS >= 0
    }
}

/// 本机偏好和匿名审计分开于用户业务数据。只保存签名主体的创建权限和撤权状态，不保存条目和请求正文。
struct ToolAccessState: Codable, Sendable {
    let domain: UUID
    var enabled: Bool
    var activity: [AccessActivity]
    var creators: Set<UUID>?
    var blocked: Set<UUID>?
    var blockAnonymous: Bool?

    func permits(_ subject: UUID, verified: Bool) -> Bool {
        verified ? blocked?.contains(subject) != true : blockAnonymous != true
    }

    func initialGrant(for subject: UUID, verified: Bool, eligible: Set<AccessTool>, local: Bool) -> AccessGrant {
        var grant = AccessGrant()
        guard permits(subject, verified: verified) else { return grant }
        grant.tools = eligible
        if verified, local, creators?.contains(subject) == true, eligible.contains(.create) {
            grant.rememberCreation = true
        }
        return grant
    }

    mutating func remember(_ subject: UUID, allowed: Bool) {
        if allowed { creators = (creators ?? []).union([subject]) }
        else { creators?.remove(subject) }
    }

    mutating func revoke(_ subject: UUID, verified: Bool) {
        if verified {
            creators?.remove(subject)
            blocked = (blocked ?? []).union([subject])
        } else { blockAnonymous = true }
    }

    init() { domain = UUID(); enabled = false; activity = [] }

    static let retention: TimeInterval = 7 * 86_400
    mutating func prune(now: Date) {
        activity = Array(activity.lazy.filter {
            $0.safe && $0.time <= now && $0.time > now.addingTimeInterval(-Self.retention)
        }.suffix(1000))
    }
}
