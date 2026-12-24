import Foundation
import OneBoardMCPTransport

public enum AccessTool: String, CaseIterable, Identifiable, Sendable, Codable {
    // Host (11)
    case format = "text.format_json"
    case plugins = "plugin.list"
    case hostStatus = "host.status"
    case hostOpen = "host.open"
    case hostSetAppearance = "host.set_appearance"
    case accessSelf = "access.self"
    case settingsPages = "host.settings_pages"
    case shortcutsList = "host.shortcuts_list"
    case menuLayout = "host.menu_layout"
    case servicesHealth = "host.services_health"
    case storageSummary = "host.storage_summary"
    case updatesState = "host.updates_state"
    case syncState = "host.sync_state"
    case pluginDetail = "host.plugin_detail"
    case shortcutCheck = "host.shortcut_check"
    case jobStatus = "job.status"
    case jobCancel = "job.cancel"
    // Text tools (additional 3)
    case textTransform = "text.transform"
    case textOpenTool = "text.open_tool"
    case textCapabilities = "text.capabilities"
    case textQR = "text.qr"
    // Todo (7)
    case read = "todo.get"
    case todoList = "todo.list"
    case create = "todo.create"
    case complete = "todo.set_completed"
    case todoQuery = "todo.query"
    case todoUpdate = "todo.update"
    case todoReminderPreview = "todo.reminder_preview"
    // Calendar (6) + Weather (2)
    case calendarInfo = "calendar.info"
    case calendarOpen = "calendar.open"
    case weatherPlaces = "weather.places"
    case weatherForecast = "weather.forecast"
    case calendarHolidays = "calendar.holidays"
    case calendarCountdowns = "calendar.countdowns"
    case calendarEvents = "calendar.events"
    case calendarCreateAllDay = "calendar.create_all_day"
    // Clipboard (5)
    case clipboardSearch = "clipboard.search"
    case clipboardOpen = "clipboard.open"
    case clipboardItems = "clipboard.items"
    case clipboardCopy = "clipboard.copy"
    case clipboardPin = "clipboard.pin"
    // Screenshot (8)
    case screenshotOCR = "screenshot.ocr"
    case screenshotCapture = "screenshot.capture"
    case screenshotTranslate = "screenshot.translate"
    case screenshotBegin = "screenshot.begin"
    case screenshotResult = "screenshot.result"
    case screenshotHistory = "screenshot.history"
    case screenshotEdit = "screenshot.edit"
    case screenshotTranslatePreview = "screenshot.translate_preview"
    // File processing (5)
    case fileArchiveList = "file.archive_list"
    case fileProcessOpen = "file.process_open"
    case fileOperations = "file.operations"
    case filePlan = "file.plan"
    case fileRun = "file.run"
    // File staging (7)
    case stagingOpen = "staging.open"
    case stagingAdd = "staging.add"
    case stagingList = "staging.list"
    case stagingRemove = "staging.remove"
    case transferPrepare = "transfer.prepare"
    case transferOpen = "transfer.open"
    case transferStatus = "transfer.status"
    // Finder (4)
    case finderStatus = "finder.status"
    case finderState = "finder.state"
    case finderTemplates = "finder.templates"
    case finderPreview = "finder.preview"
    // Launcher (5)
    case launcherSearch = "launcher.search"
    case launcherOpen = "launcher.open"
    case launcherCommands = "launcher.commands"
    case launcherReveal = "launcher.reveal"
    case launcherLayout = "launcher.layout"
    // Local intelligence (5)
    case knowledgeSearch = "knowledge.search"
    case knowledgeOpen = "knowledge.open"
    case knowledgeIndexStatus = "knowledge.index_status"
    case knowledgeFiles = "knowledge.files"
    case knowledgeIndexPreview = "knowledge.index_preview"
    // Screen memory (3)
    case screenMemoryStatus = "screen_memory.status"
    case screenMemoryState = "screen_memory.state"
    case screenMemoryOpen = "screen_memory.open"
    // AI hub (5)
    case aiStatus = "ai.status"
    case aiOpen = "ai.open"
    case aiModels = "ai.models"
    case aiQuota = "ai.quota"
    case aiProxyState = "ai.proxy_state"
    // System status (3)
    case systemStatus = "system.status"
    case systemMetrics = "system.metrics"
    case systemPanel = "system.panel"
    // Theme studio (11)
    case themeList = "theme.list"
    case themeOpen = "theme.open"
    case themeCatalog = "theme.catalog"
    case themePreview = "theme.preview"
    case themeApply = "theme.apply"
    case themeValidate = "theme.validate"
    case themeGet = "theme.get"
    case themeSchema = "theme.schema"
    case themeDraftPatch = "theme.draft_patch"
    case themeSave = "theme.save"
    case themeImportAsset = "theme.import_asset"
    // App uninstaller (5)
    case appsList = "apps.list"
    case appsOpen = "apps.open"
    case appsQuery = "apps.query"
    case appsResiduePreview = "apps.residue_preview"
    case appsHelperStatus = "apps.helper_status"
    // Gateway (3)
    case gatewayStatus = "gateway.status"
    case gatewayHealth = "gateway.health"
    case gatewayOpen = "gateway.open"
    // Network capture (4)
    case captureStatus = "capture.status"
    case captureState = "capture.state"
    case captureOpen = "capture.open"
    case captureSummary = "capture.summary"
    // Remote desktop (3)
    case remoteStatus = "remote.status"
    case remoteState = "remote.state"
    case remoteOpen = "remote.open"
    // Mouse scrolling (4)
    case scrollingStatus = "scrolling.status"
    case scrollingSetEnabled = "scrolling.set_enabled"
    case scrollingSettings = "scrolling.settings"
    case scrollingUpdate = "scrolling.update"
    // Host P2 (4)
    case settingsRead = "host.settings_read"
    case settingsPatch = "host.settings_patch"
    case menuUpdate = "host.menu_update"
    case widgetSnapshot = "host.widget_snapshot"

    public var id: Self { self }
    public var title: String {
        switch self {
        case .format: L10n.tr("格式化 JSON")
        case .plugins: L10n.tr("查看插件列表")
        case .hostStatus: L10n.tr("查看宿主状态")
        case .hostOpen: L10n.tr("打开设置页面")
        case .hostSetAppearance: L10n.tr("切换外观模式")
        case .accessSelf: L10n.tr("查看自身授权范围")
        case .settingsPages: L10n.tr("查看设置页面列表")
        case .shortcutsList: L10n.tr("查看快捷键映射")
        case .menuLayout: L10n.tr("查看菜单栏布局")
        case .servicesHealth: L10n.tr("查看服务健康状态")
        case .storageSummary: L10n.tr("查看存储摘要")
        case .updatesState: L10n.tr("查看版本与更新状态")
        case .syncState: L10n.tr("查看云同步状态")
        case .pluginDetail: L10n.tr("查看插件详情")
        case .shortcutCheck: L10n.tr("检查快捷键状态")
        case .jobStatus: L10n.tr("查看后台任务状态")
        case .jobCancel: L10n.tr("取消后台任务")
        case .textTransform: L10n.tr("文本处理工具")
        case .textOpenTool: L10n.tr("打开文本工具箱")
        case .textCapabilities: L10n.tr("查看文本工具能力")
        case .textQR: L10n.tr("识别二维码图片")
        case .read: L10n.tr("读取待办")
        case .todoList: L10n.tr("查看待办列表")
        case .create: L10n.tr("新建待办")
        case .complete: L10n.tr("更改完成状态")
        case .todoQuery: L10n.tr("筛选待办列表")
        case .todoUpdate: L10n.tr("更新待办内容与属性")
        case .todoReminderPreview: L10n.tr("预览待办提醒同步")
        case .calendarInfo: L10n.tr("查询日历信息")
        case .calendarOpen: L10n.tr("打开日历面板")
        case .weatherPlaces: L10n.tr("搜索天气城市")
        case .weatherForecast: L10n.tr("查询天气预报")
        case .calendarHolidays: L10n.tr("查询法定节假日")
        case .calendarCountdowns: L10n.tr("读取倒数日列表")
        case .calendarEvents: L10n.tr("读取系统日历日程")
        case .calendarCreateAllDay: L10n.tr("创建全天日历事件")
        case .clipboardSearch: L10n.tr("搜索剪贴板历史")
        case .clipboardOpen: L10n.tr("打开剪贴板")
        case .clipboardItems: L10n.tr("列出剪贴板元数据")
        case .clipboardCopy: L10n.tr("复制剪贴板历史项")
        case .clipboardPin: L10n.tr("置顶或取消置顶剪贴板")
        case .screenshotOCR: L10n.tr("图片文字识别")
        case .screenshotCapture: L10n.tr("发起截图或录屏")
        case .screenshotTranslate: L10n.tr("打开翻译面板")
        case .screenshotBegin: L10n.tr("发起截图会话")
        case .screenshotResult: L10n.tr("查询截图会话状态")
        case .screenshotHistory: L10n.tr("读取截图历史元数据")
        case .screenshotEdit: L10n.tr("打开截图标注编辑器")
        case .screenshotTranslatePreview: L10n.tr("预览图片翻译")
        case .fileArchiveList: L10n.tr("查看目录或文件信息")
        case .fileProcessOpen: L10n.tr("打开文件处理")
        case .fileOperations: L10n.tr("查看文件处理能力")
        case .filePlan: L10n.tr("生成文件处理计划")
        case .fileRun: L10n.tr("执行文件处理计划")
        case .stagingOpen: L10n.tr("打开文件暂存")
        case .stagingAdd: L10n.tr("添加文件到暂存")
        case .stagingList: L10n.tr("列出暂存架文件")
        case .stagingRemove: L10n.tr("从暂存架移出文件")
        case .transferPrepare: L10n.tr("准备局域网互传文件")
        case .transferOpen: L10n.tr("打开局域网互传")
        case .transferStatus: L10n.tr("查看局域网互传状态")
        case .finderStatus: L10n.tr("查看访达增强状态")
        case .finderState: L10n.tr("读取访达扩展状态")
        case .finderTemplates: L10n.tr("查看新建文件模板")
        case .finderPreview: L10n.tr("预览访达右键操作")
        case .launcherSearch: L10n.tr("搜索已安装应用")
        case .launcherOpen: L10n.tr("打开搜索或启动台")
        case .launcherCommands: L10n.tr("搜索启动器命令")
        case .launcherReveal: L10n.tr("聚焦启动器候选")
        case .launcherLayout: L10n.tr("查看启动台布局摘要")
        case .knowledgeSearch: L10n.tr("检索本地知识库")
        case .knowledgeOpen: L10n.tr("打开本地知识库")
        case .knowledgeIndexStatus: L10n.tr("查看知识库索引状态")
        case .knowledgeFiles: L10n.tr("检索已索引文件")
        case .knowledgeIndexPreview: L10n.tr("打开知识库索引审批")
        case .screenMemoryStatus: L10n.tr("查看屏幕记忆状态")
        case .screenMemoryState: L10n.tr("读取屏幕记忆运行态")
        case .screenMemoryOpen: L10n.tr("打开屏幕记忆")
        case .aiStatus: L10n.tr("查看 AI 中心状态")
        case .aiOpen: L10n.tr("打开 AI 中心")
        case .aiModels: L10n.tr("查看可见 AI 模型")
        case .aiQuota: L10n.tr("查看已缓存 AI 额度")
        case .aiProxyState: L10n.tr("查看 AI 代理状态")
        case .systemStatus: L10n.tr("查看系统资源")
        case .systemMetrics: L10n.tr("采样系统指标")
        case .systemPanel: L10n.tr("打开系统状态面板")
        case .themeList: L10n.tr("查看主题列表")
        case .themeOpen: L10n.tr("打开外观与主题")
        case .themeCatalog: L10n.tr("查看已安装主题目录")
        case .themePreview: L10n.tr("预览主题草稿")
        case .themeApply: L10n.tr("应用已安装主题")
        case .themeValidate: L10n.tr("校验主题包文件")
        case .themeGet: L10n.tr("读取主题定义与源码")
        case .themeSchema: L10n.tr("查看主题架构与图标清单")
        case .themeDraftPatch: L10n.tr("实时预览主题补丁")
        case .themeSave: L10n.tr("保存自定义主题草稿")
        case .themeImportAsset: L10n.tr("导入主题图片素材")
        case .appsList: L10n.tr("列出已安装应用")
        case .appsOpen: L10n.tr("打开应用管理")
        case .appsQuery: L10n.tr("查询已安装应用详情")
        case .appsResiduePreview: L10n.tr("预览应用残留文件")
        case .appsHelperStatus: L10n.tr("查看清理助手状态")
        case .gatewayStatus: L10n.tr("查看网关状态")
        case .gatewayHealth: L10n.tr("读取网关健康状态")
        case .gatewayOpen: L10n.tr("打开网关面板")
        case .captureStatus: L10n.tr("查看抓包状态")
        case .captureState: L10n.tr("读取抓包运行态")
        case .captureOpen: L10n.tr("打开网络抓包")
        case .captureSummary: L10n.tr("查看离线抓包统计")
        case .remoteStatus: L10n.tr("查看远程桌面状态")
        case .remoteState: L10n.tr("读取远程桌面连接态")
        case .remoteOpen: L10n.tr("打开远程桌面设置")
        case .scrollingStatus: L10n.tr("查看滚轮增强状态")
        case .scrollingSetEnabled: L10n.tr("开关滚轮增强")
        case .scrollingSettings: L10n.tr("读取滚轮增强配置")
        case .scrollingUpdate: L10n.tr("更新滚轮增强配置")
        case .settingsRead: L10n.tr("读取非敏感宿主偏好")
        case .settingsPatch: L10n.tr("更新非敏感宿主偏好")
        case .menuUpdate: L10n.tr("调整菜单栏布局顺序")
        case .widgetSnapshot: L10n.tr("读取小组件快照摘要")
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

public struct AccessConfirmationField: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let value: String
    public let isPath: Bool

    public init(id: String, label: String, value: String, isPath: Bool = false) {
        self.id = id
        self.label = label
        self.value = value
        self.isPath = isPath
    }
}

public struct AccessConfirmation: Identifiable, Sendable {
    public let id: UUID
    public let client: AccessClient
    public let tool: AccessTool
    public let title: String
    public let details: [AccessConfirmationField]
    public let completed: Bool?
    public let sync: Bool
    public let canRemember: Bool
    public let expires: Date

    public init(
        id: UUID,
        client: AccessClient,
        tool: AccessTool,
        title: String,
        details: [AccessConfirmationField] = [],
        completed: Bool?,
        sync: Bool,
        canRemember: Bool,
        expires: Date
    ) {
        self.id = id
        self.client = client
        self.tool = tool
        self.title = title
        self.details = details
        self.completed = completed
        self.sync = sync
        self.canRemember = canRemember
        self.expires = expires
    }
}

public struct AccessActivity: Identifiable, Codable, Sendable {
    public enum Operation: String, Codable, Sendable {
        case pair, grant, revoke, disconnect, unknown
        case format = "text.format_json", plugins = "plugin.list", read = "todo.get"
        case create = "todo.create", complete = "todo.set_completed"
        case hostStatus = "host.status", hostOpen = "host.open", hostSetAppearance = "host.set_appearance"
        case accessSelf = "access.self", settingsPages = "host.settings_pages", shortcutsList = "host.shortcuts_list"
        case menuLayout = "host.menu_layout", servicesHealth = "host.services_health"
        case storageSummary = "host.storage_summary", updatesState = "host.updates_state"
        case syncState = "host.sync_state", pluginDetail = "host.plugin_detail", shortcutCheck = "host.shortcut_check"
        case jobStatus = "job.status", jobCancel = "job.cancel"
        case textTransform = "text.transform", textOpenTool = "text.open_tool", textCapabilities = "text.capabilities", textQR = "text.qr", todoList = "todo.list"
        case calendarInfo = "calendar.info", calendarOpen = "calendar.open"
        case weatherPlaces = "weather.places", weatherForecast = "weather.forecast"
        case clipboardSearch = "clipboard.search", clipboardOpen = "clipboard.open"
        case screenshotOCR = "screenshot.ocr", screenshotCapture = "screenshot.capture", screenshotTranslate = "screenshot.translate"
        case fileArchiveList = "file.archive_list", fileProcessOpen = "file.process_open"
        case stagingOpen = "staging.open", stagingAdd = "staging.add", transferOpen = "transfer.open", transferStatus = "transfer.status", finderStatus = "finder.status"
        case launcherSearch = "launcher.search", launcherOpen = "launcher.open"
        case knowledgeSearch = "knowledge.search", knowledgeOpen = "knowledge.open"
        case screenMemoryStatus = "screen_memory.status", screenMemoryState = "screen_memory.state", screenMemoryOpen = "screen_memory.open"
        case aiStatus = "ai.status", aiOpen = "ai.open", systemStatus = "system.status", systemMetrics = "system.metrics", systemPanel = "system.panel"
        case themeList = "theme.list", themeOpen = "theme.open"
        case appsList = "apps.list", appsOpen = "apps.open"
        case gatewayStatus = "gateway.status", gatewayHealth = "gateway.health", gatewayOpen = "gateway.open"
        case captureStatus = "capture.status", captureState = "capture.state", captureOpen = "capture.open"
        case remoteStatus = "remote.status", remoteState = "remote.state", remoteOpen = "remote.open"
        case scrollingStatus = "scrolling.status", scrollingSetEnabled = "scrolling.set_enabled"
        case scrollingSettings = "scrolling.settings", scrollingUpdate = "scrolling.update"
        case todoQuery = "todo.query", todoUpdate = "todo.update", todoReminderPreview = "todo.reminder_preview"
        case calendarHolidays = "calendar.holidays", calendarCountdowns = "calendar.countdowns"
        case calendarEvents = "calendar.events", calendarCreateAllDay = "calendar.create_all_day"
        case clipboardItems = "clipboard.items", clipboardCopy = "clipboard.copy", clipboardPin = "clipboard.pin"
        case screenshotBegin = "screenshot.begin", screenshotResult = "screenshot.result"
        case screenshotHistory = "screenshot.history", screenshotEdit = "screenshot.edit", screenshotTranslatePreview = "screenshot.translate_preview"
        case fileOperations = "file.operations", filePlan = "file.plan", fileRun = "file.run"
        case stagingList = "staging.list", stagingRemove = "staging.remove", transferPrepare = "transfer.prepare"
        case finderState = "finder.state", finderTemplates = "finder.templates", finderPreview = "finder.preview"
        case launcherCommands = "launcher.commands", launcherReveal = "launcher.reveal", launcherLayout = "launcher.layout"
        case knowledgeIndexStatus = "knowledge.index_status", knowledgeFiles = "knowledge.files", knowledgeIndexPreview = "knowledge.index_preview"
        case aiModels = "ai.models", aiQuota = "ai.quota", aiProxyState = "ai.proxy_state"
        case themeCatalog = "theme.catalog", themePreview = "theme.preview", themeApply = "theme.apply", themeValidate = "theme.validate"
        case themeGet = "theme.get", themeSchema = "theme.schema", themeDraftPatch = "theme.draft_patch", themeSave = "theme.save", themeImportAsset = "theme.import_asset"
        case appsQuery = "apps.query", appsResiduePreview = "apps.residue_preview", appsHelperStatus = "apps.helper_status"
        case captureSummary = "capture.summary"
        case settingsRead = "host.settings_read", settingsPatch = "host.settings_patch"
        case menuUpdate = "host.menu_update", widgetSnapshot = "host.widget_snapshot"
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
