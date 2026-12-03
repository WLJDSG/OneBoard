import SwiftUI

enum PrototypeSurface: String, CaseIterable, Identifiable {
    case settings = "settings"
    case textTools = "textTools"
    case launcherAndMenu = "launcherAndMenu"
    case clipboardAndShelf = "clipboardAndShelf"
    case scheduleWidgetsRecording = "scheduleWidgetsRecording"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .settings: return "设置窗口"
        case .textTools: return "开发工具箱"
        case .launcherAndMenu: return "菜单与搜索"
        case .clipboardAndShelf: return "剪贴板与暂存"
        case .scheduleWidgetsRecording: return "日程·组件·录屏"
        }
    }

    var icon: String {
        switch self {
        case .settings: return "gearshape.fill"
        case .textTools: return "wrench.and.screwdriver.fill"
        case .launcherAndMenu: return "magnifyingglass"
        case .clipboardAndShelf: return "doc.on.clipboard.fill"
        case .scheduleWidgetsRecording: return "rectangle.3.group.fill"
        }
    }
}

enum ProtoSettingsTab: String, CaseIterable, Identifiable {
    case history, translation, schedule, files
    case launcher, mouseScrolling, macStatus, gateway
    case aiModels, aiAccounts
    case appSettings, hotkeys, authorization, iCloud, about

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
        case .iCloud: return "iCloud 同步"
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

    @Published var clipboardRetentionDays = 30
    @Published var smoothScrollEnabled = true
    @Published var replaceSpotlightEnabled = true
    @Published var iCloudBackupEnabled = true
    @Published var autoCheckUpdates = true
    @Published var selectedGateway = "公司透明代理 (10.0.1.1)"
    @Published var selectedAIProfile = "Claude Code · Anthropic 官方"

    @Published var selectedTextTool: ProtoTextTool = .diff
    @Published var diffLeft = "KeyboardShortcuts.setShortcut(.init(key, modifiers: [.option]))\nBasicInteractionHost.shared.configureScreenshotKeys(keys)"
    @Published var diffRight = "KeyboardShortcuts.setShortcut(.init(key, modifiers: preset.flags))\nBasicInteractionHost.shared.configureScreenshotKeys(keys, flags: preset.carbonFlags)\nSecureInputMonitor.shared.refreshIfNeeded()"
    @Published var diffUnified = false
    @Published var regexPattern = "[0-9]{4}-[0-9]{2}-[0-9]{2}"
    @Published var regexSample = "发版窗口：2026-12-03 16:30，回归截止：2026-12-08 18:00"
    @Published var cronExpression = "0 9 * * 1-5"
    @Published var generatedIDs: [String] = []
    @Published var qrContent = "oneboard://release/1.1.0"
    @Published var qrCorrection = "M"

    @Published var paletteQuery = "ask Swift 如何零权限检测安全输入？"

    @Published var clipboardSearch = "ECONNREFUSED"
    @Published var clipboardFilter = "全部"
    @Published var clipboardActionToast = "已通过 Vision 后台索引 18 张截图，搜索零卡顿"
    @Published var shelfFiles: [(name: String, meta: String, isOutput: Bool)] = [
        ("首页截图.png", "4.8 MB · 含 GPS/EXIF", false),
        ("演示图2.png", "7.6 MB · 含 EXIF", false),
        ("接口文档.md", "24 KB", false),
        ("2 张 WebP (75%)", "12.4 MB → 2.1 MB (-83%)", true),
    ]

    @Published var todos: [ProtoTodoItem] = [
        .init(id: "1", title: "接入 SecureInputMonitor 安全输入检测", dueLabel: "今天", priority: 2, isDone: false),
        .init(id: "2", title: "同步独立截图进程 Carbon 修饰键掩码", dueLabel: "今天", priority: 2, isDone: false),
        .init(id: "3", title: "补齐工具箱 6 项本地开发工具单测", dueLabel: "明天", priority: 1, isDone: false),
        .init(id: "4", title: "搭建 OneBoard 全模块高保真原型样板间", dueLabel: "已完成", priority: 1, isDone: true),
    ]
    @Published var trimStart: Double = 1.4
    @Published var trimEnd: Double = 6.6
    @Published var gifFPS = 15
    @Published var gifWidth = "720px"
    @Published var showKeystrokeOverlay = true

    init() {
        regenerateIdentifiers()
    }

    func regenerateIdentifiers() {
        let u1 = UUID().uuidString.lowercased()
        let u2 = UUID().uuidString.lowercased()
        generatedIDs = [
            "ULID    01JEA9" + u1.replacingOccurrences(of: "-", with: "").prefix(20).uppercased(),
            "UUIDv7  " + u2,
            "UUIDv4  " + u1,
        ]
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
