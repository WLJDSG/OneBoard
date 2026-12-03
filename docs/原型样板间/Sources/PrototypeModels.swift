import SwiftUI

enum PrototypeSurface: String, CaseIterable, Identifiable {
    case settings = "settings"
    case textTools = "textTools"
    case launcherAndMenu = "launcherAndMenu"
    case clipboardAndShelf = "clipboardAndShelf"
    case notchShelf = "notchShelf"
    case fileProcessing = "fileProcessing"
    case scheduleWidgetsRecording = "scheduleWidgetsRecording"
    case networkAndCapture = "networkAndCapture"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .settings: return "设置窗口"
        case .textTools: return "开发工具箱"
        case .launcherAndMenu: return "菜单与搜索"
        case .clipboardAndShelf: return "剪贴板"
        case .notchShelf: return "刘海暂存"
        case .fileProcessing: return "文件处理"
        case .scheduleWidgetsRecording: return "日程·组件·截图"
        case .networkAndCapture: return "抓包·Mock·Diff"
        }
    }

    var icon: String {
        switch self {
        case .settings: return "gearshape.fill"
        case .textTools: return "wrench.and.screwdriver.fill"
        case .launcherAndMenu: return "magnifyingglass"
        case .clipboardAndShelf: return "doc.on.clipboard.fill"
        case .notchShelf: return "menubar.arrow.up.rectangle"
        case .fileProcessing: return "wand.and.stars"
        case .scheduleWidgetsRecording: return "rectangle.3.group.fill"
        case .networkAndCapture: return "antenna.radiowaves.left.and.right"
        }
    }
}

enum ProtoSettingsTab: String, CaseIterable, Identifiable {
    case history, translation, schedule, files
    case launcher, mouseScrolling, macStatus, gateway
    case aiModels, aiAccounts
    case appSettings, hotkeys, authorization, storage, iCloud, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .history: return "历史记录"
        case .translation: return "翻译与识图"
        case .schedule: return "日程"
        case .files: return "文件与 Finder"
        case .launcher: return "启动器"
        case .mouseScrolling: return "鼠标滚动"
        case .macStatus: return "Mac 状态"
        case .gateway: return "网关"
        case .aiModels: return "Agent 客户端"
        case .aiAccounts: return "供应商"
        case .appSettings: return "App 设置"
        case .hotkeys: return "快捷键"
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
        case .mouseScrolling: return "computermouse.fill"
        case .macStatus: return "cpu.fill"
        case .gateway: return "network"
        case .aiModels: return "sparkles.rectangle.stack.fill"
        case .aiAccounts: return "square.stack.3d.up.fill"
        case .appSettings: return "slider.horizontal.3"
        case .hotkeys: return "keyboard.fill"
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
        case .mouseScrolling: return .blue
        case .macStatus: return .purple
        case .gateway: return .cyan
        case .aiModels: return .indigo
        case .aiAccounts: return .blue
        case .appSettings: return .gray
        case .hotkeys: return .purple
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
    case qrGen = "二维码生成"
    case qrScan = "二维码扫码"
    case ip = "本机 IP"

    var id: String { rawValue }

    var isNewModule: Bool {
        switch self {
        case .diff, .regex, .cron, .uuidUlid, .qrGen, .qrScan: return true
        default: return false
        }
    }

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
        case .developer: return [.jwt, .json, .timestamp, .crypto, .diff, .regex, .cron, .uuidUlid, .qrGen, .qrScan]
        case .network: return [.ip]
        }
    }

    static func category(for tool: ProtoTextTool) -> ProtoToolCategory {
        allCases.first { $0.tools.contains(tool) } ?? .ai
    }
}

struct ProtoTodoItem: Identifiable {    let id: String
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

@MainActor
final class PrototypeState: ObservableObject {
    @Published var darkMode = false
    @Published var highlightNewFeatures = true
    @Published var surface: PrototypeSurface = .settings

    @Published var selectedSettingsTab: ProtoSettingsTab = .hotkeys
    @Published var secureInputLocked = true
    @Published var secureInputAppName = "Google Chrome"
    @Published var modifierPreset: QuickLaunchModifierPreset = .controlOption
    @Published var editingKeycap: String? = nil
    @Published var keyBindings: [String: ProtoKeyBinding] = [
        "1": .init(title: "录屏", symbol: "record.circle.fill", color: .red),
        "3": .init(title: "ChatGPT", symbol: "sparkles", color: .primary),
        "4": .init(title: "哔哩哔哩", symbol: "play.rectangle.fill", color: .pink),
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
    @Published var calendarWeekStart = "周一"
    @Published var calendarShowInMenuBar = true
    @Published var calendarSyncApple = false
    @Published var todoRetentionDays = -1
    @Published var todoNotifyEnabled = true
    @Published var todoSyncReminders = false
    @Published var commandPaletteEnabled = true
    @Published var launchpadEnabled = true
    @Published var fileSearchEnabled = true
    @Published var fileSearchScope = "主目录（~）"
    @Published var pinchEnabled = true
    @Published var gridPreset = "标准 7×5"
    @Published var mouseScrollMasterEnabled = true
    @Published var smoothScrollEnabled = true
    @Published var reverseScrollEnabled = false
    @Published var scrollMinStep: Double = 24
    @Published var scrollSpeed: Double = 1.6
    @Published var scrollDuration: Double = 0.45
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
    @Published var autoCheckUpdates = true
    @Published var selectedGateway = "公司透明代理 (10.0.1.1)"
    @Published var selectedAIProfile = "Claude Code · Anthropic 官方"

    // v1.1 模块一：数据目录统一收口与存储管理
    @Published var dbSizeMB: Double = 142.4
    @Published var screenshotSizeMB: Double = 386.0
    @Published var captureSizeMB: Double = 64.2
    @Published var cacheSizeMB: Double = 48.6
    @Published var storageActionMessage = "已通过 AppStoragePaths 统一收口 3 层目录，卸载脚本已同步覆盖缓存与小组件容器"

    // v1.1 模块三：iCloud 备份端到端加密（E2EE）
    @Published var iCloudEncryptionEnabled = true
    @Published var iCloudTouchIDUnlock = true
    @Published var iCloudKDFAlgorithm = "PBKDF2-SHA256 (600k) + AES-256-GCM"
    @Published var showRecoveryKeySheet = false
    @Published var showMasterPasswordSheet = false
    @Published var recoveryKeyText = "OBRK-7F9A-3C2E-81B4-D609-E4A2"

    @Published var selectedTextTool: ProtoTextTool = .diff
    /// 工具箱导航形态：A 图标轨道 + 工具列表，B 手风琴侧栏，C 分类侧栏 + 标题下拉。
    @Published var toolsLayout = "A"
    @Published var idKind = "UUID v7"
    @Published var idCount = "5"
    @Published var idUppercase = false
    @Published var idNoHyphens = false
    @Published var diffLeft = "import KeyboardShortcuts\nimport AppKit\n\nstruct ShortcutPreset {\n    let key: String\n    let flags: Set<String>\n}\n\nextension ShortcutPreset {\n    static let `default` = Self(key: \"s\", flags: [.option])\n    static let minimal = Self(key: \"s\", flags: [])\n}\n\nfinal class ShortcutStore {\n    var active: ShortcutPreset = .default\n}"
    @Published var diffRight = "import KeyboardShortcuts\nimport AppKit\n\nstruct ShortcutPreset {\n    let key: String\n    let flags: Set<String>\n}\n\nextension ShortcutPreset {\n    static let `default` = Self(key: \"s\", flags: [.option, .shift])\n    static let minimal = Self(key: \"s\", flags: [.command])\n}\n\nfinal class ShortcutStore {\n    var active: ShortcutPreset = .default\n    var onChange: ((ShortcutPreset) -> Void)?\n}"
    @Published var diffUnified = true
    @Published var regexPattern = "[0-9]{4}-[0-9]{2}-[0-9]{2}"
    @Published var regexSample = "发版窗口：2026-12-03 16:30，回归截止：2026-12-08 18:00"
    @Published var cronExpression = "0 9 * * 1-5"
    @Published var generatedIDs: [String] = []
    @Published var qrContent = "oneboard://release/1.1.0"
    @Published var qrCorrection = "M"

    // v1.1 模块二：命令面板 sh 终端命令速查 & AI 风险解释
    @Published var paletteQuery = "sh 找出当前目录大于100M的文件并删除"
    @Published var shellPortParam = "3000"
    @Published var shellActionFeedback = "⌘↩ 仅粘贴到当前活跃终端窗口，绝不自动发送回车执行"

    @Published var clipboardSearch = "ECONNREFUSED"
    @Published var clipboardFilter = "全部"
    @Published var clipboardActionToast = "已通过 Vision 后台索引 18 张截图，搜索零卡顿"

    // v1.1 模块四：刘海多格式文件快压与媒体提取引擎
    @Published var compressionPreset = "社交速发"
    @Published var customTargetMB = "25 MB"
    @Published var shelfSummary = "压缩完成 · 151.4 MB → 24.6 MB（节省 84%）"
    @Published var shelfFiles: [(name: String, meta: String, isOutput: Bool)] = [
        ("录屏演示.mov", "84.2 MB → 14.1 MB (720p HEVC)", true),
        ("产品截图.png", "6.8 MB → 1.1 MB (WebP 75%)", true),
        ("报销合同.pdf", "18.4 MB → 4.2 MB (150 DPI)", true),
        ("会议录音.wav", "42.0 MB → 5.2 MB (AAC 64k)", true),
    ]

    // 1:1 补齐：截图标注与独立翻译窗口状态
    @Published var screenshotTool = "马赛克"
    @Published var translationEngine = "AI 翻译"
    @Published var translationSource = "Secure Event Input blocks global hotkeys on macOS while password fields are focused."
    @Published var translationOutput = "在 macOS 上，当密码输入框获得焦点时，安全输入模式会屏蔽第三方应用的全局快捷键。"

    // v1.1 模块五：网络抓包工作台 + 独立本地 Mock + 任意两次请求 Diff
    @Published var captureSubTab = "抓包总览"
    /// 抓包总览的样式：classic 现状（侧栏 + 工具），simple 简化版（无侧栏、一行工具条）。
    @Published var captureLayout = "simple"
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
        .init(id: "1", title: "接入 AppStoragePaths 统一收口数据目录", dueLabel: "今天", priority: 2, isDone: false),
        .init(id: "2", title: "实现 iCloud 备份 AES-256-GCM 端到端加密", dueLabel: "今天", priority: 2, isDone: false),
        .init(id: "3", title: "升级刘海暂存区 6 类多格式快压引擎", dueLabel: "明天", priority: 1, isDone: false),
        .init(id: "4", title: "完成抓包独立本地 Mock 与 JSON Diff", dueLabel: "已完成", priority: 1, isDone: true),
    ]
    @Published var trimStart: Double = 1.4
    @Published var trimEnd: Double = 6.6
    @Published var gifFPS = 15
    @Published var gifWidth = "720px"
    @Published var showKeystrokeOverlay = true

    init() {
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
                ("产品截图.png", "6.8 MB → 1.1 MB (WebP 70%)", true),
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
                // UUID v7：前 48 位是毫秒时间戳（12 位十六进制），第三组以 7 开头，第四组是 variant。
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

struct NewFeatureHighlightModifier: ViewModifier {
    let enabled: Bool
    let badge: String

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if enabled {
                    Text(badge)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(SettingsPalette.accent, in: Capsule())
                        .offset(x: -8, y: -9)
                }
            }
            .overlay {
                if enabled {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(SettingsPalette.accent.opacity(0.65), style: StrokeStyle(lineWidth: 1.25, dash: [5, 3]))
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func newFeatureHighlight(_ enabled: Bool, badge: String = "新增") -> some View {
        modifier(NewFeatureHighlightModifier(enabled: enabled, badge: badge))
    }
}
