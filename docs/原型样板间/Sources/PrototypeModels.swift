import SwiftUI

/// 原型功能生命周期状态：
/// - `launched`：已上线基线，默认以 1:1 正式版形态干净展示，不叠任何「新增」角标。
/// - `iterating`：本次正在修改或新增的功能；确认并开发上线后必须改回 `.launched`。
/// - `planned`：尚未进入开发的远期规划草案。
enum PrototypeFeatureStatus: Equatable {
    case launched
    case iterating(String)
    case planned(String)

    var badgeText: String? {
        switch self {
        case .launched: return nil
        case .iterating(let label): return "迭代中 · \(label)"
        case .planned(let label): return "规划 · \(label)"
        }
    }

    var badgeColor: Color {
        switch self {
        case .launched: return .clear
        case .iterating: return SettingsPalette.accent
        case .planned: return .orange
        }
    }
}

enum PrototypeSurface: String, CaseIterable, Identifiable {
    case settings = "settings"
    case screenMemory = "screenMemory"
    case textTools = "textTools"
    case launcherAndMenu = "launcherAndMenu"
    case clipboardAndShelf = "clipboardAndShelf"
    case notchShelf = "notchShelf"
    case fileProcessing = "fileProcessing"
    case scheduleWidgetsRecording = "scheduleWidgetsRecording"
    case networkAndCapture = "networkAndCapture"
    case appUninstaller = "appUninstaller"
    case quickLook = "quickLook"
    case remoteDesktop

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .settings: return "设置"
        case .screenMemory: return "回想·知识库"
        case .textTools: return "工具箱"
        case .launcherAndMenu: return "菜单与搜索"
        case .clipboardAndShelf: return "剪贴板"
        case .notchShelf: return "刘海暂存"
        case .fileProcessing: return "文件处理"
        case .scheduleWidgetsRecording: return "日程·组件·录屏"
        case .networkAndCapture: return "网络抓包"
        case .appUninstaller: return "卸载清理"
        case .quickLook: return "快速预览"
        case .remoteDesktop: return "远程桌面"
        }
    }

    var icon: String {
        switch self {
        case .settings: return "gearshape.fill"
        case .screenMemory: return "books.vertical.fill"
        case .textTools: return "wrench.and.screwdriver.fill"
        case .launcherAndMenu: return "magnifyingglass"
        case .clipboardAndShelf: return "doc.on.clipboard.fill"
        case .notchShelf: return "menubar.arrow.up.rectangle"
        case .fileProcessing: return "wand.and.stars"
        case .scheduleWidgetsRecording: return "rectangle.3.group.fill"
        case .networkAndCapture: return "antenna.radiowaves.left.and.right"
        case .appUninstaller: return "trash.slash.fill"
        case .quickLook: return "doc.richtext"
        case .remoteDesktop: return "display.2"
        }
    }
}

enum ProtoSettingsTab: String, CaseIterable, Identifiable {
    case history, translation, schedule, files
    case launcher, contextMenu, mouseScrolling, macStatus, gateway
    case aiModels, aiAccounts, intelligence
    case plugins, appSettings, appearance, hotkeys, authorization, storage, iCloud, about
    case samplePlugin, menuLayout, recordings, memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .history: return "历史记录"
        case .translation: return "翻译与识图"
        case .schedule: return "日程"
        case .files: return "文件与访达"
        case .launcher: return "启动与交互"
        case .contextMenu: return "右键菜单"
        case .mouseScrolling: return "鼠标滚动"
        case .macStatus: return "Mac 状态"
        case .gateway: return "网关"
        case .aiModels: return "Agent 客户端"
        case .aiAccounts: return "供应商"
        case .intelligence: return "本地知识库"
        case .plugins: return "插件"
        case .appSettings: return "通用"
        case .appearance: return "外观与主题"
        case .hotkeys: return "快捷键"
        case .menuLayout: return "菜单栏"
        case .recordings: return "截图与录屏"
        case .memory: return "屏幕记忆"
        case .samplePlugin: return "文本格式化助手"
        case .authorization: return "授权"
        case .storage: return "数据与备份"
        case .iCloud: return "iCloud 备份"
        case .about: return "关于"
        }
    }

    var systemImage: String {
        switch self {
        case .history: return "clock.arrow.circlepath"
        case .translation: return "character.bubble.fill"
        case .schedule: return "calendar.badge.clock"
        case .files: return "tray.full.fill"
        case .launcher: return "square.grid.3x3.fill"
        case .contextMenu: return "contextualmenu.and.cursorarrow"
        case .mouseScrolling: return "computermouse.fill"
        case .macStatus: return "cpu.fill"
        case .gateway: return "network"
        case .aiModels: return "sparkles.rectangle.stack.fill"
        case .aiAccounts: return "square.stack.3d.up.fill"
        case .intelligence: return "books.vertical.fill"
        case .plugins: return "puzzlepiece.extension.fill"
        case .appSettings: return "slider.horizontal.3"
        case .appearance: return "paintbrush.fill"
        case .hotkeys: return "keyboard.fill"
        case .menuLayout: return "menubar.rectangle"
        case .recordings: return "viewfinder"
        case .memory: return "clock.arrow.circlepath"
        case .samplePlugin: return "wand.and.stars"
        case .authorization: return "lock.shield.fill"
        case .storage: return "externaldrive.badge.icloud"
        case .iCloud: return "icloud.fill"
        case .about: return "info.circle.fill"
        }
    }

    var iconColor: Color {
        switch self {
        case .history: return .indigo
        case .translation: return .teal
        case .schedule: return .red
        case .files: return .orange
        case .launcher: return .indigo
        case .contextMenu: return .teal
        case .mouseScrolling: return .blue
        case .macStatus: return .purple
        case .gateway: return .cyan
        case .aiModels: return .indigo
        case .aiAccounts: return .blue
        case .intelligence: return .purple
        case .plugins: return .purple
        case .appSettings: return .gray
        case .appearance: return .pink
        case .hotkeys: return .purple
        case .menuLayout: return .blue
        case .recordings: return .cyan
        case .memory: return .pink
        case .samplePlugin: return .teal
        case .authorization: return .blue
        case .storage: return .blue
        case .iCloud: return .cyan
        case .about: return .gray
        }
    }

    var settingsTab: SettingsTab {
        SettingsTab(title: title, systemImage: systemImage, iconColor: iconColor)
    }
}

enum QuickLaunchModifierPreset: String, CaseIterable, Identifiable {
    case option = "⌥"
    case controlOption = "⌃⌥"
    case optionShift = "⌥⇧"
    case commandOption = "⌘⌥"

    var id: String { rawValue }
}

enum ProtoTextTool: String, CaseIterable, Identifiable {
    case polish = "润色"
    case summarize = "摘要"
    case explainError = "解释报错"
    case jwt = "JWT"
    case json = "JSON 格式化"
    case timestamp = "时间戳"
    case crypto = "加解密与编码"
    case diff = "文本 Diff 对比"
    case regex = "正则实时测试"
    case cron = "Cron 表达式解析"
    case uuidUlid = "UUID / ULID"
    case sanitizeAndTable = "脱敏与洗表"
    case qrGen = "二维码生成"
    case qrScan = "二维码扫码"
    case ip = "本机 IP"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .polish: return "pencil.line"
        case .summarize: return "text.alignleft"
        case .explainError: return "exclamationmark.bubble"
        case .jwt: return "checkmark.shield"
        case .json: return "curlybraces"
        case .timestamp: return "clock"
        case .crypto: return "lock"
        case .diff: return "arrow.left.arrow.right.square"
        case .regex: return "textformat.abc"
        case .cron: return "clock.arrow.2.circlepath"
        case .uuidUlid: return "number.square"
        case .sanitizeAndTable: return "shield.lefthalf.filled"
        case .qrGen: return "qrcode"
        case .qrScan: return "qrcode.viewfinder"
        case .ip: return "network"
        }
    }

    var color: Color {
        switch self {
        case .polish: return .indigo
        case .summarize: return .teal
        case .explainError: return .orange
        case .jwt: return .green
        case .json: return .cyan
        case .timestamp: return .orange
        case .crypto: return .purple
        case .diff: return .blue
        case .regex: return .purple
        case .cron: return .orange
        case .uuidUlid: return .teal
        case .sanitizeAndTable: return .mint
        case .qrGen: return .indigo
        case .qrScan: return .green
        case .ip: return .blue
        }
    }
}

enum ProtoToolCategory: String, CaseIterable, Identifiable {
    case ai, developer, network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ai: return "AI 文本"
        case .developer: return "开发工具"
        case .network: return "网络"
        }
    }

    var icon: String {
        switch self {
        case .ai: return "sparkles"
        case .developer: return "curlybraces"
        case .network: return "network"
        }
    }

    var color: Color {
        switch self {
        case .ai: return .purple
        case .developer: return .indigo
        case .network: return .cyan
        }
    }

    var tools: [ProtoTextTool] {
        switch self {
        case .ai: return [.polish, .summarize, .explainError]
        case .developer: return [.jwt, .json, .timestamp, .crypto, .diff, .regex, .cron, .uuidUlid, .sanitizeAndTable, .qrGen, .qrScan]
        case .network: return [.ip]
        }
    }

    static func category(for tool: ProtoTextTool) -> ProtoToolCategory {
        allCases.first { $0.tools.contains(tool) } ?? .ai
    }
}

struct ProtoTodoItem: Identifiable {
    let id: String
    var title: String
    var dueLabel: String
    var priority: Int
    var isDone: Bool
}

struct ProtoKeyBinding {
    var title: String
    var symbol: String
    var color: Color
}

struct ProtoKnowledgeFact {
    var category: String
    var color: Color
    var pinned: Bool
    var title: String
    var summary: String
    var detail: String
    var source: String
}

enum ProtoPluginRuntime: String {
    case builtin = "内置"
    case native = "原生"
    case js = "JS"
}

enum ProtoPluginSectionTab: String, CaseIterable, Identifiable {
    case installed = "已安装"
    case market = "插件市场"
    case developer = "开发者"
    var id: String { rawValue }
    static var primaryTabs: [ProtoPluginSectionTab] { [.installed, .market] }
}

struct ProtoMarketplaceSource: Identifiable, Hashable {
    let id: String
    var name: String
    var url: String
    var isOfficial: Bool
}

enum ProtoIconTheme: String {
    case azure, indigo, teal, coral, emerald, violet, rose, amber, slate

    var topColor: Color {
        switch self {
        case .azure:   return Color(red: 0.22, green: 0.52, blue: 0.92)
        case .indigo:  return Color(red: 0.31, green: 0.40, blue: 0.90)
        case .teal:    return Color(red: 0.13, green: 0.63, blue: 0.71)
        case .coral:   return Color(red: 0.88, green: 0.43, blue: 0.32)
        case .emerald: return Color(red: 0.17, green: 0.62, blue: 0.44)
        case .violet:  return Color(red: 0.49, green: 0.37, blue: 0.90)
        case .rose:    return Color(red: 0.80, green: 0.33, blue: 0.48)
        case .amber:   return Color(red: 0.84, green: 0.55, blue: 0.18)
        case .slate:   return Color(red: 0.36, green: 0.41, blue: 0.49)
        }
    }

    var bottomColor: Color {
        switch self {
        case .azure:   return Color(red: 0.14, green: 0.38, blue: 0.75)
        case .indigo:  return Color(red: 0.21, green: 0.28, blue: 0.72)
        case .teal:    return Color(red: 0.08, green: 0.46, blue: 0.55)
        case .coral:   return Color(red: 0.74, green: 0.29, blue: 0.20)
        case .emerald: return Color(red: 0.12, green: 0.47, blue: 0.33)
        case .violet:  return Color(red: 0.35, green: 0.24, blue: 0.74)
        case .rose:    return Color(red: 0.65, green: 0.22, blue: 0.37)
        case .amber:   return Color(red: 0.69, green: 0.41, blue: 0.10)
        case .slate:   return Color(red: 0.24, green: 0.28, blue: 0.35)
        }
    }
}

struct ProtoPluginItem: Identifiable {
    let id: String
    var name: String
    var summary: String
    var icon: String
    var color: Color
    var iconTheme: ProtoIconTheme = .azure
    var version: String
    var latestVersion: String?
    var runtime: ProtoPluginRuntime
    var category: String
    var sourceID: String = "official"
    var isOfficial: Bool
    var sizeMB: Double
    var permissions: [String]
    var highlights: [String] = []
    var usageSteps: [String] = []
    var previewCaptions: [String] = []
    var hasPreviewVideo: Bool = false
    var author: String = "OneBoard"
    var isInstalled: Bool
    var isEnabled: Bool

    var formattedSize: String {
        if runtime == .builtin || sizeMB <= 0 {
            return "内置"
        }
        if sizeMB < 1.0 {
            return "\(max(1, Int((sizeMB * 1000).rounded()))) KB"
        }
        return String(format: "%.1f MB", sizeMB)
    }
}

struct ProtoDevPluginItem: Identifiable {
    let id: String
    var name: String
    var path: String
    var version: String
    var watching: Bool
    var lastReload: String
}

@MainActor
final class PrototypeState: ObservableObject {
    @Published var darkMode = false
    /// 默认关闭：所有已上线模块以干净的 1:1 正式版形态展示；仅当有进行中的迭代项时打开查看标注。
    @Published var highlightIteratingOnly = false
    @Published var surface: PrototypeSurface = .settings
    @Published var showcaseOverlay: String = ""
    let appVersion: String

    // 外观与主题 & 动态侧边栏原型状态
    @Published var workspace = false
    @Published var accessSection = ToolAccessPreview.Section.system
    @Published var toolAccess = ToolAccessPreview()
    @Published var panel = PanelLayout()
    @Published var workspaceFocus = ""
    @Published var filePane = "右键菜单"
    @Published var finderScene = "文件"
    @Published var deviceTransfer = false
    @Published var transferFolder = "下载"
    @Published var confirmTransfer = true
    @Published var quickPreview = true
    @Published var quickPreviewStyle = "列表"
    @Published var previewDocuments = true
    @Published var sidebarEditing = false
    @Published var selectedThemeID = "oneboard.default"
    @Published var styleDensity = "standard"
    @Published var styleCorner = "standard"
    @Published var styleMaterial = "solid"
    @Published var styleSidebarIcon = "colorfulBadge"
    @Published var hiddenSidebarTabs: Set<ProtoSettingsTab> = []
    @Published var sidebarGroups: [(id: String, title: String, tabs: [ProtoSettingsTab])] = PrototypeState.defaultSidebarGroups
    @Published var samplePluginAutoFormat = true
    @Published var samplePluginIndentStyle = "2 个空格"
    @Published var samplePluginMaxLines = 200.0
    @Published var samplePluginCustomPrefix = "OB-"

    // 真实窗口 Figma 实时画布原型状态
    @Published var figmaCanvasActive = false
    @Published var figmaSelectedNode: String = "sidebar"
    @Published var figmaShowCSSDrawer = false
    @Published var figmaSidebarPosition: String = "left"
    @Published var figmaSidebarWidth: Double = 214
    @Published var figmaContentTwoColumn = false
    @Published var figmaCardStyle: String = "glass"
    @Published var figmaButtonStyle: String = "pill"
    @Published var figmaShowDockZones = false
    @Published var figmaCSSCode: String = """
    :root {
      --accent: #385CE0;
      --canvas: #F5F5F5;
      --surface: #FFFFFF;
    }
    sidebar {
      position: left;
      width: 214px;
      icon-shape: roundedSquare;
    }
    card {
      style: glass;
      radius: rounded;
    }
    button {
      style: pill;
    }
    """

    static let coreLockedTabs: Set<ProtoSettingsTab> = [.appSettings, .appearance, .plugins]
    static let defaultSidebarGroups: [(id: String, title: String, tabs: [ProtoSettingsTab])] = [
        ("dailyTools", "日常工具", [.history, .translation, .schedule, .files]),
        ("system", "系统增强", [.launcher, .macStatus, .gateway]),
        ("aiHub", "AI 中心", [.aiModels, .aiAccounts, .intelligence]),
        ("extensions", "扩展", [.samplePlugin]),
        ("app", "应用", [.plugins, .appearance, .appSettings, .hotkeys, .authorization, .storage]),
    ]

    func resetSidebarLayout() {
        sidebarGroups = Self.defaultSidebarGroups
        hiddenSidebarTabs = []
        pluginToastMessage = "已恢复默认侧边栏分组与顺序"
    }

    func toggleHidden(_ tab: ProtoSettingsTab) {
        guard !Self.coreLockedTabs.contains(tab) else { return }
        if hiddenSidebarTabs.contains(tab) {
            hiddenSidebarTabs.remove(tab)
        } else {
            hiddenSidebarTabs.insert(tab)
            if selectedSettingsTab == tab {
                selectedSettingsTab = .appearance
            }
        }
    }

    func moveTab(_ tab: ProtoSettingsTab, inGroup groupID: String, delta: Int) {
        guard let gIdx = sidebarGroups.firstIndex(where: { $0.id == groupID }),
              let tIdx = sidebarGroups[gIdx].tabs.firstIndex(of: tab) else { return }
        let newIdx = tIdx + delta
        guard newIdx >= 0, newIdx < sidebarGroups[gIdx].tabs.count else { return }
        var tabs = sidebarGroups[gIdx].tabs
        tabs.swapAt(tIdx, newIdx)
        sidebarGroups[gIdx].tabs = tabs
    }

    @Published var selectedSettingsTab: ProtoSettingsTab = .hotkeys
    @Published var secureInputLocked = false
    @Published var secureInputAppName = "Google Chrome"
    @Published var modifierPreset: QuickLaunchModifierPreset = .controlOption
    @Published var editingKeycap: String? = nil
    @Published var keyBindings: [String: ProtoKeyBinding] = [
        "1": .init(title: "录屏", symbol: "record.circle.fill", color: .red),
        "3": .init(title: "回想", symbol: "books.vertical.fill", color: .purple),
        "4": .init(title: "网络抓包", symbol: "antenna.radiowaves.left.and.right", color: .cyan),
        "Q": .init(title: "解释选中报错", symbol: "ladybug.fill", color: .orange),
        "T": .init(title: "翻译", symbol: "character.bubble.fill", color: .teal),
        "A": .init(title: "截图", symbol: "viewfinder", color: .blue),
        "G": .init(title: "网关", symbol: "network", color: .cyan),
        "H": .init(title: "截图历史", symbol: "clock.arrow.circlepath", color: .indigo),
        "L": .init(title: "启动台", symbol: "square.grid.3x3.fill", color: .purple),
        "V": .init(title: "剪贴板", symbol: "doc.on.clipboard.fill", color: .indigo),
        "Space": .init(title: "快捷搜索", symbol: "magnifyingglass", color: .blue),
    ]

    @Published var clipboardMaxItems = 200
    @Published var clipboardRetentionDays = 30
    @Published var screenshotRetentionDays = 30
    @Published var screenshotMaxCount = 100
    @Published var translationSourceLang = "自动检测"
    @Published var translationTargetLang = "简体中文"
    @Published var ocrLanguage = "中文（简体）"
    @Published var translationService = "AI 翻译"
    @Published var ocrService = "Apple Vision（离线）"
    @Published var weatherLocationGranted = false
    @Published var calendarWeekStart = "周一"
    @Published var calendarShowInMenuBar = true
    @Published var calendarSyncApple = false
    @Published var todoRetentionDays = -1
    @Published var todoNotifyEnabled = true
    @Published var todoSyncReminders = true
    @Published var commandPaletteEnabled = true
    @Published var launchpadEnabled = true
    @Published var fileSearchEnabled = true
    @Published var fileSearchScope = "主目录（~）"
    @Published var pinchEnabled = true
    @Published var gridPreset = "标准 7×5"
    @Published var toolOrder = ["terminal", "link", "plus.square", "text.viewfinder", "doc.zipper", "folder.badge.plus", "doc.text.magnifyingglass", "book.closed"]
    @Published var contextMenuMasterEnabled = true
    @Published var nestedTools = Set<String>()
    @Published var contextMenuPackEnabled = true
    @Published var contextMenuExtractEnabled = true
    @Published var contextMenuArchivePreviewEnabled = true
    var finderProcessingAvailable: Bool {
        pluginItems.contains { $0.id == "com.oneboard.plugin.file-processing" && $0.isInstalled && $0.isEnabled }
    }
    @Published var contextMenuExtensionInstalled = true
    @Published var contextMenuNewFileEnabled = true
    @Published var contextMenuTerminalEnabled = true
    @Published var contextMenuPreferredTerminal = "Terminal"
    @Published var contextMenuCopyPathEnabled = true
    @Published var contextMenuCopyPathFormat = "原始路径"
    @Published var contextMenuOcrEnabled = true
    @Published var contextMenuOcrMode = "识别文字"
    @Published var contextMenuKnowledgeBaseEnabled = true
    @Published var contextMenuKnowledgeBaseAutoIndex = true
    @Published var contextMenuEnabledFileTypes = ["txt", "md", "docx", "xlsx", "json"]
    @Published var contextMenuCustomExtension = ""
    @Published var contextMenuPreviewScene = "选中文件"
    @Published var stagedFileCount = 2
    @Published var stagingNotchEnabled = true
    @Published var stagingDragExpand = true
    @Published var stagingAutoRemove = false
    @Published var filesFocusBottom = false
    @Published var uninstallAutoDetect = true
    @Published var uninstallIncludeSystemDirs = true
    @Published var mouseScrollMasterEnabled = true
    @Published var smoothScrollEnabled = true
    @Published var reverseScrollEnabled = false
    @Published var scrollMinStep: Double = 24
    @Published var scrollSpeed: Double = 1.6
    @Published var scrollDuration: Double = 0.45
    @Published var mouseScrollPreset = "标准"
    @Published var showMouseScrollAdvanced = false
    @Published var macStatusShowInMenuBar = true
    @Published var macStatusMenuMode = "上传 / 下载速度"
    @Published var usbWiFiBatteryEnabled = true
    @Published var lowBatteryAlertEnabled = true
    @Published var lowBatteryThreshold = 20
    @Published var appAppearanceMode = "跟随系统"
    @Published var appLanguage = "简体中文"
    @Published var launchAtLogin = true
    @Published var replaceSpotlightEnabled = true
    @Published var iCloudBackupEnabled = true
    @Published var iCloudIncludeKnowledgeBase = true
    @Published var autoCheckUpdates = true
    @Published var selectedGateway = "公司透明代理 (10.0.1.1)"
    @Published var selectedAIProfile = "Claude Code · Anthropic 官方"

    // 本地知识库设置与三标签窗口状态
    @Published var kbActiveTab = "回想"
    @Published var kbRecordingEnabled = true
    @Published var kbQuery = "OneBoard 日常开发用什么命令构建最快？"
    @Published var kbSourceFilter = "全部"
    @Published var kbEngineMode = "仅在本机（MLX）"
    @Published var kbEmbeddingModel = "bge-small-zh-v1.5（已就绪）"
    @Published var kbGenerationModel = "Qwen2.5-3B-4bit（推荐 · 已就绪）"
    @Published var kbFileScopeMode = "整个主目录（~）"
    @Published var kbIncludeCodeFiles = false
    @Published var kbSelectedFactIndex = 0
    // 网页去噪离线归档（迭代中）
    @Published var webArchiveDirectory = "~/Documents/OneBoard 网页归档"
    @Published var webArchiveToastState = "done" // hidden | loading | done | unconfigured
    @Published var kbFacts: [ProtoKnowledgeFact] = [
        .init(
            category: "环境与配置",
            color: .blue,
            pinned: true,
            title: "OneBoard 本地开发快速构建通道",
            summary: "日常迭代用 script/dev_app.sh --install（约 17 秒），正式出包走 package_app.sh",
            detail: "日常改代码后优先运行 bash script/dev_app.sh --install，走 debug 增量编译并复用 app 骨架；交付与性能/内存验收统一使用 bash script/package_app.sh 生成 build/OneBoard.dmg。",
            source: "docs/开发与发布/开发流程.md"
        ),
        .init(
            category: "工作习惯",
            color: .purple,
            pinned: true,
            title: "UI 改版先更新高保真原型样板间",
            summary: "先在 docs/原型样板间 更新并确认效果图，上线后收敛回「已上线」基线",
            detail: "涉及界面或布局改动前，直接在 docs/原型样板间 对应页面修改并渲染确认，确认后再改正式源码；功能上线后将样板间对应模块更新为已上线基线，避免残留过时角标。",
            source: "AGENTS.md"
        ),
        .init(
            category: "项目记录",
            color: .teal,
            pinned: false,
            title: "AirPods 三端电量独立展示",
            summary: "桌面小组件使用单环，左右耳电量不同时分别标明读数，充电仓电量显示在名称下方",
            detail: "过滤蓝牙采集负值异常，结构化快照同步至 WidgetKit，并在低电量通知中标明具体单耳或充电仓。",
            source: "CHANGELOG.md"
        ),
    ]

    // 数据与备份（含回想画面与本地 AI 模型占用）
    @Published var dbSizeMB: Double = 142.4
    @Published var screenshotSizeMB: Double = 386.0
    @Published var recallImageSizeMB: Double = 218.5
    @Published var localModelSizeMB: Double = 1840.0
    @Published var captureSizeMB: Double = 64.2
    @Published var cacheSizeMB: Double = 48.6
    @Published var storageActionMessage = "本机数据统一存放在 ~/Library/Application Support/OneBoard"

    // iCloud 备份端到端加密（E2EE）
    @Published var iCloudEncryptionEnabled = true
    @Published var iCloudTouchIDUnlock = true
    @Published var iCloudKDFAlgorithm = "PBKDF2-SHA256 (600k) + AES-256-GCM"
    @Published var showRecoveryKeySheet = false
    @Published var showMasterPasswordSheet = false
    @Published var recoveryKeyText = "OBRK-7F9A-3C2E-81B4-D609-E4A2"

    @Published var selectedTextTool: ProtoTextTool = .diff
    /// 工具箱已落地的正式导航形态：手风琴分类侧栏（B）。
    @Published var toolsLayout = "B"
    @Published var idKind = "UUID v7"
    @Published var idCount = "5"
    @Published var idUppercase = false
    @Published var idNoHyphens = false
    @Published var diffLeft = "import KeyboardShortcuts\nimport AppKit\n\nstruct ShortcutPreset {\n    let key: String\n    let flags: Set<String>\n}\n\nextension ShortcutPreset {\n    static let `default` = Self(key: \"s\", flags: [.option])\n    static let minimal = Self(key: \"s\", flags: [])\n}\n\nfinal class ShortcutStore {\n    var active: ShortcutPreset = .default\n}"
    @Published var diffRight = "import KeyboardShortcuts\nimport AppKit\n\nstruct ShortcutPreset {\n    let key: String\n    let flags: Set<String>\n}\n\nextension ShortcutPreset {\n    static let `default` = Self(key: \"s\", flags: [.option, .shift])\n    static let minimal = Self(key: \"s\", flags: [.command])\n}\n\nfinal class ShortcutStore {\n    var active: ShortcutPreset = .default\n    var onChange: ((ShortcutPreset) -> Void)?\n}"
    @Published var diffUnified = true
    @Published var regexPattern = "[0-9]{4}-[0-9]{2}-[0-9]{2}"
    @Published var regexSample = "发版窗口：2026-12-10 16:30，回归截止：2026-12-12 18:00"
    @Published var cronExpression = "0 9 * * 1-5"
    @Published var generatedIDs: [String] = []
    @Published var qrContent = "oneboard://release/1.0.15"
    @Published var qrCorrection = "M"

    // 命令面板 sh 终端命令速查 & AI 风险解释
    @Published var paletteQuery = "sh 找出当前目录大于100M的文件并删除"
    @Published var shellPortParam = "3000"
    @Published var shellActionFeedback = "⌘↩ 仅粘贴到当前活跃终端窗口，绝不自动发送回车执行"

    // 跨浏览器标签页搜索（Tab Switcher）
    @Published var browserTabSearchEnabled = true
    @Published var selectedBrowserTabID = "tab-1"
    @Published var browserTabActionFeedback = ""

    // 局域网扫码互传桥（LAN Drop Bridge）
    @Published var lanDropActive = true
    @Published var lanDropRemainingSeconds = 298
    @Published var lanDropSelectedInterface = "en0 · 192.168.1.23"
    @Published var lanDropReceiveDir = "~/Downloads/OneBoard 互传"
    @Published var lanDropActiveTab = "received"
    @Published var lanDropActionFeedback = ""

    @Published var clipboardSearch = "ECONNREFUSED"
    @Published var clipboardFilter = "全部"
    @Published var clipboardActionToast = "已通过 Vision 后台索引 18 张截图，搜索零卡顿"

    // 刘海多格式文件快压与媒体提取引擎
    @Published var compressionPreset = "社交速发"
    @Published var customTargetMB = "25 MB"
    @Published var shelfSummary = "压缩完成 · 151.4 MB → 24.6 MB（节省 84%）"
    @Published var shelfFiles: [(name: String, meta: String, isOutput: Bool)] = [
        ("录屏演示.mov", "84.2 MB → 14.1 MB (720p HEVC)", true),
        ("产品截图.png", "6.8 MB → 1.1 MB (HEIC 75%)", true),
        ("报销合同.pdf", "18.4 MB → 4.2 MB (150 DPI)", true),
        ("会议录音.wav", "42.0 MB → 5.2 MB (AAC 64k)", true),
    ]

    // 截图标注与独立翻译窗口状态
    @Published var screenshotTool = "马赛克"
    @Published var translationEngine = "AI 翻译"
    @Published var translationSource = "Secure Event Input blocks global hotkeys on macOS while password fields are focused."
    @Published var translationOutput = "在 macOS 上，当密码输入框获得焦点时，安全输入模式会屏蔽第三方应用的全局快捷键。"

    // 网络抓包工作台 + 独立本地 Mock + 任意两次请求 Diff
    @Published var captureSubTab = "抓包总览"
    @Published var captureLayout = "classic"
    @Published var captureFilter = "全部"
    @Published var mockServerRunning = true
    @Published var mockPort = "8787"
    @Published var mockCORSEnabled = true
    @Published var mockSelectedRouteIndex = 0
    @Published var mockLatencyMs: Double = 120
    @Published var mockStatusCode = 200
    @Published var mockRoutes: [(method: String, path: String, status: Int, delayMs: Int, hits: Int, body: String)] = [
        ("GET", "/api/v1/orders/:id", 200, 120, 14, "{\n  \"code\": 0,\n  \"data\": { \"orderId\": \"ORD-9021\", \"status\": \"paid\", \"amount\": 199.00 }\n}"),
        ("POST", "/api/v1/checkout", 500, 300, 3, "{\n  \"code\": 50001,\n  \"message\": \"模拟库存服务超时（Mock 注入）\"\n}"),
        ("GET", "/api/v1/user/profile", 200, 40, 28, "{\n  \"code\": 0,\n  \"data\": { \"name\": \"OneBoard Dev\", \"plan\": \"pro\" }\n}"),
    ]
    @Published var captureDiffTab = "响应体"
    @Published var captureDiffOnlyChanges = true
    @Published var captureDiffIgnoreNoise = true
    @Published var captureDiffAIHint = "点击「AI 解释差异」将精简 Diff 送入抓包 AI 助手分析接口变更影响"

    @Published var todos: [ProtoTodoItem] = [
        .init(id: "1", title: "验收 AirPods 三端电量小组件与状态面板", dueLabel: "今天", priority: 2, isDone: false),
        .init(id: "2", title: "同步高保真原型样板间至已上线基线", dueLabel: "今天", priority: 2, isDone: true),
        .init(id: "3", title: "验证本地知识库 NAS 目录增量索引", dueLabel: "明天", priority: 1, isDone: false),
        .init(id: "4", title: "完成多 Target 模块化架构拆分", dueLabel: "已完成", priority: 1, isDone: true),
    ]
    @Published var trimStart: Double = 1.4
    @Published var trimEnd: Double = 6.6
    @Published var gifFPS = 15
    @Published var gifWidth = "720px"
    @Published var showKeystrokeOverlay = true

    // 插件与插件市场（迭代中）
    @Published var pluginSectionTab: ProtoPluginSectionTab = .installed
    @Published var pluginInstalledFilter = "全部"
    @Published var installedPluginQuery = ""
    @Published var pluginSearchQuery = ""
    @Published var pluginMarketCategory = "全部"
    @Published var selectedMarketplaceSourceID = "official"
    @Published var selectedMarketPluginID = "com.oneboard.plugin.launcher"
    @Published var selectedInstalledPluginID = "com.oneboard.plugin.screenshot"
    @Published var activeDetailPluginID: String? = nil
    @Published var showDeveloperSheet = false
    @Published var showCorePlugins = false
    @Published var downloadingPluginIDs: Set<String> = []
    @Published var pluginPendingInstallID: String? = nil
    @Published var pluginPendingUninstallID: String? = nil
    @Published var pluginUninstallDeleteData = false
    @Published var pluginCustomURL = ""
    @Published var pluginToastMessage = ""

    @Published var marketplaceSources: [ProtoMarketplaceSource] = [
        .init(id: "official", name: "OneBoard 官方", url: "https://github.com/WLJDSG/OneBoard-Plugins", isOfficial: true),
        .init(id: "community", name: "社区扩展源", url: "https://plugins.oneboard-community.dev/catalog.json", isOfficial: false),
    ]

    let corePluginSummaries: [(name: String, summary: String, icon: String)] = [
        ("软件更新", "应用版本检查与自动更新服务", "arrow.down.circle.fill"),
        ("数据与备份", "本机存储管理与 iCloud 端到端加密备份", "externaldrive.badge.icloud"),
        ("AI 能力与语义模型装配", "统一 AI 路由与宿主能力协议装配", "cpu"),
    ]

    @Published var pluginItems: [ProtoPluginItem] = [
        // OneBoard 官方源（15 个：日常效率 6、系统增强 5、AI 中心 2、开发工具 2）
        .init(id: "com.oneboard.plugin.clipboard", name: "剪贴板", summary: "剪贴板历史、图片 OCR 与顶部速览条", icon: "doc.on.clipboard.fill", color: .indigo, iconTheme: .indigo, version: "1.0.0", latestVersion: nil, runtime: .native, category: "日常效率", sourceID: "official", isOfficial: true, sizeMB: 0.603, permissions: ["辅助功能", "剪贴板"], highlights: ["自动记录文本、图片、文件与富文本剪贴板历史", "内置离线 OCR 识别图片文字", "顶部速览条与快捷键极速粘贴回当前应用"], usageSteps: ["按 ⌥V 呼出顶部剪贴板浮窗，支持关键词与 OCR 文字秒搜", "选中条目按 Enter 直接粘贴到当前聚焦输入框", "在历史记录设置页可调整保留天数与最大条目容量"], previewCaptions: ["剪贴板历史与 OCR 搜索", "快捷粘贴"], hasPreviewVideo: true, isInstalled: true, isEnabled: true),
        .init(id: "com.oneboard.plugin.screenshot", name: "截图、OCR、翻译与录屏", summary: "区域/窗口/长截图与标注、离线与 AI 识别、划词翻译与录屏", icon: "character.bubble.fill", color: .teal, iconTheme: .teal, version: "1.0.0", latestVersion: nil, runtime: .native, category: "日常效率", sourceID: "official", isOfficial: true, sizeMB: 1.3, permissions: ["屏幕录制", "辅助功能"], highlights: ["支持区域截图、窗口吸附、滚动长截图与桌面贴图", "集成离线 Vision OCR 与 AI 多语种划词翻译", "支持高亮按键录屏、时间轴裁剪与导出高清 GIF"], usageSteps: ["按 ⌥A 框选截图区域，内置马赛克、箭头与序号标注", "按 ⌥T 划词即时翻译，或框选区域后直接识别图片文字", "按 ⌥1 录制屏幕区域并支持时间轴裁剪导出 GIF"], previewCaptions: ["截图标注与贴图", "划词翻译与识图", "录屏时间轴裁剪"], hasPreviewVideo: true, isInstalled: true, isEnabled: true),
        .init(id: "com.oneboard.plugin.launcher", name: "全局搜索与启动台", summary: "全局命令面板（⌘Space）、全屏启动台、拼音模糊搜索与手势", icon: "square.grid.3x3.fill", color: .indigo, iconTheme: .indigo, version: "1.0.0", latestVersion: nil, runtime: .native, category: "日常效率", sourceID: "official", isOfficial: true, sizeMB: 0.93, permissions: ["辅助功能"], highlights: ["全局命令面板支持拼音首字母与应用模糊搜索", "内置计算器、汇率/单位换算与终端命令速查", "支持四指捏合呼出全屏启动台与快捷动作直达"], usageSteps: ["按 ⌥Space 或开启「替代系统聚焦搜索 (⌘Space)」呼出命令面板", "输入应用名、本机文件、sh 终端指令或数学表达式直达结果", "在触控板四指/五指捏合展开全屏启动台"], previewCaptions: ["全局命令面板与终端速查", "全屏启动台与密度设置", "快捷键触发配置"], hasPreviewVideo: true, isInstalled: false, isEnabled: false),
        .init(id: "com.oneboard.plugin.file-staging", name: "文件暂存", summary: "灵动岛文件暂存区、拖曳中转与扫码局域网互传", icon: "tray.and.arrow.down.fill", color: .orange, iconTheme: .amber, version: "1.0.5", latestVersion: nil, runtime: .native, category: "日常效率", sourceID: "official", isOfficial: true, sizeMB: 0.748, permissions: ["辅助功能", "本地网络"], highlights: ["屏幕顶部灵动岛拖拽暂存多批文件跨应用投递", "可将暂存文件交给「文件处理」插件", "局域网扫码极速互传文件，无需登录账号"], usageSteps: ["将文件拖曳至屏幕顶部边缘即可展开灵动岛暂存区", "启用「文件处理」后可将暂存文件送入处理窗口", "打开「扫码互传」在手机浏览器扫码收发文件"], previewCaptions: ["顶部灵动岛暂存区", "局域网扫码互传"], hasPreviewVideo: true, isInstalled: false, isEnabled: false),
        .init(id: "com.oneboard.plugin.file-processing", name: "文件处理", summary: "压缩与解压、批量重命名、图片转换、PDF 工具、视频处理与隐私清理", icon: "square.stack.3d.up.fill", color: .blue, iconTheme: .azure, version: "1.0.1", latestVersion: nil, runtime: .native, category: "日常效率", sourceID: "official", isOfficial: true, sizeMB: 7.4, permissions: ["读写已选文件"], highlights: ["预览压缩包并提取指定内容，支持加密与分卷", "批量重命名、转换图片、处理 PDF 和视频"], usageSteps: ["从菜单栏打开文件处理，拖入文件或文件夹", "在访达右键压缩文件或查看压缩包内容"], previewCaptions: [], hasPreviewVideo: false, isInstalled: true, isEnabled: true),
        .init(id: "com.oneboard.plugin.calendar", name: "日历", summary: "菜单栏日历、7 天天气、农历与节假日、倒数日及系统日历同步", icon: "calendar.badge.clock", color: .red, iconTheme: .coral, version: "1.0.4", latestVersion: nil, runtime: .native, category: "日常效率", sourceID: "official", isOfficial: true, sizeMB: 0.855, permissions: ["日历", "网络", "定位服务（可选）"], highlights: ["自动定位或一键切换常用城市，查看 7 天天气，点击天气卡片查看逐小时预报", "菜单栏即点即看月历，完整支持农历与调休节假日", "内置重要事件倒数日与纪念日进度条卡片", "双向同步 macOS 系统日历并支持桌面小组件"], usageSteps: ["点击菜单栏日期图标展开月历与今日日程", "在设置页开启「同步系统日历」并完成一次授权即可双向同步", "可添加倒数日卡片并固定到桌面小组件"], previewCaptions: ["菜单栏月历与农历节假日", "倒数日与系统日程同步"], hasPreviewVideo: false, isInstalled: false, isEnabled: false),
        .init(id: "com.oneboard.plugin.todo", name: "待办", summary: "待办事项、到期提醒与 Apple 提醒事项同步", icon: "checklist", color: .green, iconTheme: .emerald, version: "1.0.0", latestVersion: nil, runtime: .native, category: "日常效率", sourceID: "official", isOfficial: true, sizeMB: 0.548, permissions: ["通知", "提醒事项"], highlights: ["选中任意应用文本通过系统服务一键收入待办", "支持自然语言解析到期时间与系统级提醒通知", "双向同步 Apple 提醒事项与交互式桌面小组件"], usageSteps: ["在菜单栏「日程」面板直接创建待办与设置优先级", "开启「同步系统提醒事项」后支持与 iPhone/iPad 自动同步", "在桌面添加 OneBoard 待办小组件随时勾选完成"], previewCaptions: ["日程待办面板", "交互式桌面小组件"], hasPreviewVideo: false, isInstalled: false, isEnabled: false),

        .init(id: "com.oneboard.plugin.finder-enhancements", name: "访达增强", summary: "访达右键新建文件、打开终端、复制路径与文件夹预览", icon: "tray.full.fill", color: .orange, iconTheme: .amber, version: "1.0.0", latestVersion: nil, runtime: .builtin, category: "系统增强", sourceID: "official", isOfficial: true, sizeMB: 0.0, permissions: ["访达扩展", "文件夹预览"], highlights: ["访达右键一键新建 Markdown、代码或自定义模板文件", "在当前目录快速打开 Terminal / iTerm / Warp / VS Code", "空格键 Quick Look 直接渲染格式化文档并统计文件夹体积"], usageSteps: ["在「授权」页开启「访达扩展」与「文件夹预览」系统扩展", "在访达空白处右键即可新建文件、打开终端或复制路径", "在访达选中文件夹或 Markdown/JSON 按空格直接预览效果"], previewCaptions: ["访达右键与新建类型", "QuickLook 文档渲染与文件夹大小"], hasPreviewVideo: true, isInstalled: true, isEnabled: true),
        .init(id: "com.oneboard.plugin.mouse-scrolling", name: "鼠标滚动", summary: "外接鼠标平滑滚动、方向反转与手感曲线", icon: "computermouse.fill", color: .blue, iconTheme: .azure, version: "1.0.0", latestVersion: nil, runtime: .native, category: "系统增强", sourceID: "official", isOfficial: true, sizeMB: 0.198, permissions: ["辅助功能"], highlights: ["外接鼠标滚轮 120Hz 丝滑惯性插值，告别一格一顿", "独立反转外接鼠标滚轮方向，不影响触控板自然滚动", "提供柔和、标准与跟手三套手感阻尼曲线"], usageSteps: ["在「启动与交互」开启「启用鼠标滚动调整」并授予辅助功能权限", "按需打开「平滑滚动」或「反转滚轮方向」", "选择预设手感或在高级参数中微调步长与阻尼"], previewCaptions: ["鼠标平滑滚动参数面板"], hasPreviewVideo: false, isInstalled: true, isEnabled: false),
        .init(id: "com.oneboard.plugin.system-status", name: "Mac 状态", summary: "菜单栏实时网速、CPU/内存、端口急救箱与多设备电量监控", icon: "cpu.fill", color: .purple, iconTheme: .violet, version: "1.0.0", latestVersion: nil, runtime: .native, category: "系统增强", sourceID: "official", isOfficial: true, sizeMB: 0.471, permissions: ["通知"], highlights: ["菜单栏超紧凑实时监控上下行网速、CPU 与内存占用", "内置占用端口一键查杀急救箱与高耗能进程定位", "局域网同步 iPhone / iPad / AirPods 三端电量"], usageSteps: ["启用后菜单栏实时显示网速或硬件占用指标", "点击菜单栏图标查看 CPU、内存、磁盘与高耗能进程", "展开「端口急救箱」或查看 AirPods 三端电量明细"], previewCaptions: ["状态浮窗与 AirPods 电量", "端口占用查杀与网速监控"], hasPreviewVideo: false, isInstalled: false, isEnabled: false),
        .init(id: "com.oneboard.plugin.gateway", name: "网关", summary: "一键切换多套网络网关与 DNS 配置", icon: "network", color: .cyan, iconTheme: .teal, version: "1.0.0", latestVersion: nil, runtime: .native, category: "系统增强", sourceID: "official", isOfficial: true, sizeMB: 0.321, permissions: ["网关助手"], highlights: ["多套公司 / 家庭 / 旁路由网关与 DNS 方案秒级切换", "托管系统特权 Helper，切换过程无需重复输入管理员密码", "菜单栏直观展示当前出口网关与延迟状态"], usageSteps: ["在「网关」设置页点击「新增网关」添加路由 IP 与 DNS", "首次切换时授权安装网关安全 Helper，后续切换免输密码", "可为「网关」绑定快捷键或从菜单栏快速切换"], previewCaptions: ["当前网络与网关配置列表"], hasPreviewVideo: false, isInstalled: false, isEnabled: false),
        .init(id: "com.oneboard.plugin.app-uninstaller", name: "应用卸载残留清理", summary: "监听移入废纸篓的应用并扫描清理关联残留文件与系统权限", icon: "trash.circle.fill", color: .red, iconTheme: .rose, version: "1.0.0", latestVersion: nil, runtime: .native, category: "系统增强", sourceID: "official", isOfficial: true, sizeMB: 0.286, permissions: ["应用管理", "完全磁盘访问"], highlights: ["自动监听拖入废纸篓的应用并触发智能残留扫描", "精准识别 Preferences、Caches 与 LaunchAgents 关联文件", "支持查看并重置该应用曾申请的系统隐私权限"], usageSteps: ["将任意 .app 拖入废纸篓，自动弹出残留扫描窗口", "勾选需要清理的偏好设置、缓存与后台守护配置", "点击「清理所选残留」完成彻底卸载"], previewCaptions: ["废纸篓残留扫描弹窗", "文件与访达设置集成卡片"], hasPreviewVideo: true, isInstalled: false, isEnabled: false),

        .init(id: "com.oneboard.plugin.ai-hub", name: "AI 模型与账号中心", summary: "统一管理 AI 供应商、本地代理与 Codex / Gemini / Claude 账号", icon: "square.stack.3d.up.fill", color: .blue, iconTheme: .azure, version: "1.0.0", latestVersion: nil, runtime: .native, category: "AI 中心", sourceID: "official", isOfficial: true, sizeMB: 7.2, permissions: [], highlights: ["集中配置 OpenAI / Claude / Gemini / DeepSeek 等多供应商", "内置高性能 Rust ProxyRuntime 代理与多模型路由策略", "实时监测 Codex / Gemini / Claude 官方账号额度与用量"], usageSteps: ["在「供应商」页添加账号或点击「扫描本机账号」快速导入", "在「Agent 客户端」页为 ChatGPT / Claude Code / 内置工具分配模型", "总览面板实时查看各已接入账号 5 小时与 7 天剩余额度"], previewCaptions: ["供应商额度总览", "Agent 客户端模型路由"], hasPreviewVideo: false, isInstalled: true, isEnabled: true),
        .init(id: "com.oneboard.plugin.local-intelligence", name: "本地知识库与屏幕记忆", summary: "回想画面检索、全盘文件索引、网页归档与 MLX 本地问答", icon: "books.vertical.fill", color: .purple, iconTheme: .violet, version: "1.0.0", latestVersion: nil, runtime: .native, category: "AI 中心", sourceID: "official", isOfficial: true, sizeMB: 16.8, permissions: ["屏幕录制", "完全磁盘访问", "自动化"], highlights: ["低功耗定时采集屏幕画面与文字，随时回想检索历史内容", "全盘与 NAS 文档离线向量索引，支持本机 MLX 小模型问答", "一键归档当前浏览器网页为清洁 Markdown 并入库"], usageSteps: ["在「本地知识库」设置页授权屏幕录制并开启回想", "按需下载推荐的本机嵌入与推理模型（MLX 原生）", "按快捷键或点击「打开回想」按自然语言检索画面与文档"], previewCaptions: ["回想时间轴与本机问答", "个人知识库条目详情", "NAS 与本机索引范围"], hasPreviewVideo: true, isInstalled: false, isEnabled: false),

        .init(id: "com.oneboard.plugin.text-tools", name: "文本与密码工具", summary: "JSON、时间戳、编解码、JWT、密码运算、本机 IP 与 AI 文本", icon: "wrench.and.screwdriver.fill", color: .gray, iconTheme: .slate, version: "1.0.0", latestVersion: nil, runtime: .native, category: "开发工具", sourceID: "official", isOfficial: true, sizeMB: 3.1, permissions: [], highlights: ["覆盖 JSON 格式化、JWT 解析、时间戳、正则与 Cron 测试", "内置哈希/AES/RSA 密码运算、文本 Diff 与二维码生成识别", "集成 AI 文本润色、摘要与报错排查，开箱即用"], usageSteps: ["从菜单栏、快捷搜索或快捷键打开开发工具箱", "左侧分类侧栏切换 AI 文本、开发工具或网络工具", "支持直接读取剪贴板或选中文本一键处理"], previewCaptions: ["3 分类手风琴开发工具箱", "文本 Diff 与正则实时测试"], hasPreviewVideo: false, isInstalled: true, isEnabled: true),
        .init(id: "com.oneboard.plugin.network-capture", name: "网络抓包", summary: "HTTP/HTTPS 实时抓包、断点调试、本地 Mock 与工程工作台", icon: "waveform.path.ecg", color: .teal, iconTheme: .teal, version: "1.0.0", latestVersion: nil, runtime: .native, category: "开发工具", sourceID: "official", isOfficial: true, sizeMB: 53.0, permissions: ["网络访问"], highlights: ["全系统 HTTP/HTTPS 流量实时解密捕获与多维度过滤", "支持请求断点拦截修改、本地 Mock 规则与任意两次请求 Diff", "可一键生成结构化 API 排查上下文直接交付 AI 分析"], usageSteps: ["点击菜单栏或按快捷键打开抓包工作台", "启用代理并信任本地根证书后即可实时捕获 HTTPS 请求", "切换「本地 Mock」或「请求 Diff」快速调试与对比响应差异"], previewCaptions: ["实时抓包工作台", "本地 Mock 与请求 Diff"], hasPreviewVideo: true, isInstalled: false, isEnabled: false),

        // 社区扩展源（3 个：效率脚本 2、DevOps 1）
        .init(id: "com.community.json-query", name: "JSONPath 速查", summary: "在命令面板实时提取与过滤剪贴板中的 JSON 字段", icon: "curlybraces", color: .orange, iconTheme: .amber, version: "0.9.3", latestVersion: nil, runtime: .js, category: "效率脚本", sourceID: "community", isOfficial: false, sizeMB: 0.042, permissions: ["剪贴板读取"], highlights: ["在命令面板输入 jp 即时执行 JSONPath 表达式提取字段", "自动识别剪贴板最新 JSON 并支持一键回写结果", "纯 JS 沙箱轻量运行，内存占用低于 2 MB"], author: "Community", isInstalled: false, isEnabled: false),
        .init(id: "com.community.color-picker", name: "屏幕取色与色板", summary: "一键吸取屏幕像素并转换 HEX / RGB / SwiftUI Color", icon: "eyedropper.halffull", color: .pink, iconTheme: .rose, version: "1.1.0", latestVersion: nil, runtime: .js, category: "效率脚本", sourceID: "community", isOfficial: false, sizeMB: 0.068, permissions: ["剪贴板写入"], highlights: ["像素级取色并自动生成 HEX、RGB 与 SwiftUI Color 代码", "保留最近 20 个历史色值方便快速对比复用"], author: "Community", isInstalled: false, isEnabled: false),
        .init(id: "com.community.github-pr", name: "GitHub PR 速览", summary: "快速查看待评审 Pull Request 与 CI 构建状态", icon: "arrow.triangle.pull", color: .purple, iconTheme: .violet, version: "0.8.1", latestVersion: nil, runtime: .js, category: "DevOps", sourceID: "community", isOfficial: false, sizeMB: 0.12, permissions: ["网络访问", "通知"], highlights: ["聚合查看指派给自己的 PR 列表与最新 Checks 状态", "CI 失败时自动推送系统通知并支持一键跳转"], author: "Community", isInstalled: false, isEnabled: false),
    ]
    @Published var devPlugins: [ProtoDevPluginItem] = [
        .init(id: "dev.local.json-query", name: "JSONPath 速查（开发版）", path: "~/Projects/oneboard-json-query", version: "0.9.4-dev", watching: true, lastReload: "00:18:42"),
    ]
    @Published var pluginDevLogs: [String] = [
        "[00:18:40] [Host] JSCore 沙箱就绪 · 已加载 3 个 JS 插件",
        "[00:18:42] [HotReload] dev.local.json-query 重新加载完成 (14ms)",
        "[00:18:45] [IPC] com.oneboard.plugin.knowledge-base 心跳正常 (pid 48210)",
    ]

    func togglePluginEnabled(_ id: String) {
        guard let idx = pluginItems.firstIndex(where: { $0.id == id }) else { return }
        pluginItems[idx].isEnabled.toggle()
        let p = pluginItems[idx]
        pluginDevLogs.append("[00:22:10] [Lifecycle] \(p.id) -> \(p.isEnabled ? "enabled" : "disabled")")
    }

    func installPlugin(_ id: String) {
        guard let idx = pluginItems.firstIndex(where: { $0.id == id }) else { return }
        if workspace { panel.updatePlugin(id, installed: true) }
        pluginItems[idx].isInstalled = true
        pluginItems[idx].isEnabled = true
        let p = pluginItems[idx]
        pluginToastMessage = "已安装并启用「\(p.name)」"
        pluginDevLogs.append("[00:22:15] [Market] SHA-256 校验通过，已安装 \(p.id) v\(p.version)")
    }

    func updatePlugin(_ id: String) {
        guard let idx = pluginItems.firstIndex(where: { $0.id == id }),
              let latest = pluginItems[idx].latestVersion else { return }
        pluginItems[idx].version = latest
        pluginItems[idx].latestVersion = nil
        pluginToastMessage = "已更新「\(pluginItems[idx].name)」至 v\(latest)"
        pluginDevLogs.append("[00:22:18] [Market] 热更新 \(id) -> v\(latest)")
    }

    func uninstallPlugin(_ id: String, deleteData: Bool) {
        guard let idx = pluginItems.firstIndex(where: { $0.id == id }) else { return }
        let name = pluginItems[idx].name
        if workspace { panel.updatePlugin(id, installed: false) }
        pluginItems[idx].isInstalled = false
        pluginItems[idx].isEnabled = false
        pluginToastMessage = deleteData ? "已卸载「\(name)」并清理本地数据" : "已卸载「\(name)」"
        pluginDevLogs.append("[00:22:20] [Lifecycle] 已卸载 \(id)\(deleteData ? "（含 PluginData）" : "")")
    }

    init(appVersion: String = ProcessInfo.processInfo.environment["ONEBOARD_PROTO_VERSION"] ?? "1.0.15") {
        self.appVersion = appVersion
        regenerateIdentifiers()
    }

    func clearTemporaryCaches() {
        let freed = cacheSizeMB
        cacheSizeMB = 1.2
        storageActionMessage = String(format: "已清理临时缓存 %.1f MB（未触碰配置、历史记录与凭据）", max(0, freed - 1.2))
    }

    func vacuumDatabase() {
        let before = dbSizeMB
        dbSizeMB = max(68.0, dbSizeMB * 0.76)
        storageActionMessage = String(format: "已完成 WAL Checkpoint + VACUUM，主数据库 %.1f MB → %.1f MB", before, dbSizeMB)
    }

    func applyMultiFormatCompression(_ preset: String) {
        compressionPreset = preset
        switch preset {
        case "社交速发":
            shelfFiles = [
                ("录屏演示.mov", "84.2 MB → 14.1 MB (720p ≤25MB)", true),
                ("产品截图.png", "6.8 MB → 1.1 MB (HEIC 70%)", true),
                ("报销合同.pdf", "18.4 MB → 4.2 MB (150 DPI)", true),
                ("会议录音.wav", "42.0 MB → 5.2 MB (AAC 64k)", true),
            ]
            shelfSummary = "社交速发完成 · 151.4 MB → 24.6 MB（节省 84%）"
        case "均衡压缩":
            shelfFiles = [
                ("录屏演示.mov", "84.2 MB → 28.6 MB (1080p HEVC)", true),
                ("产品截图.png", "6.8 MB → 2.0 MB (保原尺寸 78%)", true),
                ("报销合同.pdf", "18.4 MB → 6.5 MB (150 DPI)", true),
                ("会议录音.wav", "42.0 MB → 9.4 MB (AAC 128k)", true),
            ]
            shelfSummary = "均衡压缩完成 · 151.4 MB → 46.5 MB（节省 69%）"
        default:
            shelfFiles = [
                ("录屏演示.mov", "84.2 MB → 9.8 MB (720p 低码率)", true),
                ("产品截图.png", "6.8 MB → 0.6 MB (长边 1440px)", true),
                ("报销合同.pdf", "18.4 MB → 2.9 MB (110 DPI)", true),
                ("会议录音.wav", "42.0 MB → 3.8 MB (单声道 64k)", true),
            ]
            shelfSummary = "极限瘦身完成 · 151.4 MB → 17.1 MB（节省 89%）"
        }
    }

    func regenerateIdentifiers() {
        let count = Int(idCount) ?? 5
        generatedIDs = (0..<count).map { _ in
            let raw = UUID().uuidString
            var value: String
            switch idKind {
            case "UUID v4":
                value = raw
            case "ULID":
                let millis = String(Int(Date().timeIntervalSince1970 * 1000), radix: 36).uppercased()
                let padded = String(repeating: "0", count: max(0, 10 - millis.count)) + millis
                value = padded + raw.replacingOccurrences(of: "-", with: "").uppercased().prefix(16)
            default:
                let millis = String(format: "%012llx", UInt64(Date().timeIntervalSince1970 * 1000))
                let tail = raw.replacingOccurrences(of: "-", with: "").lowercased()
                let variant = ["8", "9", "a", "b"][Int.random(in: 0...3)]
                value = "\(millis.prefix(8))-\(millis.dropFirst(8))-7\(tail.prefix(3))-\(variant)\(tail.dropFirst(3).prefix(3))-\(tail.dropFirst(6).prefix(12))"
            }
            if idNoHyphens { value = value.replacingOccurrences(of: "-", with: "") }
            if idUppercase { value = value.uppercased() } else { value = value.lowercased() }
            return value
        }
    }
}

struct PrototypeStatusHighlightModifier: ViewModifier {
    let status: PrototypeFeatureStatus
    let enabled: Bool

    func body(content: Content) -> some View {
        let show = enabled && status != .launched
        content
            .overlay(alignment: .topTrailing) {
                if show, let badge = status.badgeText {
                    Text(badge)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(status.badgeColor, in: Capsule())
                        .offset(x: -8, y: -9)
                }
            }
            .overlay {
                if show {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(status.badgeColor.opacity(0.65), style: StrokeStyle(lineWidth: 1.25, dash: [5, 3]))
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    /// 标记某个区块的原型生命周期状态；上线完成后传 `.launched` 即可收敛为干净的正式基线。
    func prototypeStatus(_ status: PrototypeFeatureStatus, highlightIterating: Bool) -> some View {
        modifier(PrototypeStatusHighlightModifier(status: status, enabled: highlightIterating))
    }
}
