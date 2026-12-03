import SwiftUI

enum EvolutionScreen: String, CaseIterable, Identifiable {
    case shortcuts = "shortcuts"
    case textTools = "textTools"
    case commandPalette = "commandPalette"
    case clipboardAndShelf = "clipboardAndShelf"
    case widgetAndRecording = "widgetAndRecording"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shortcuts: return "7. 快捷键增强"
        case .textTools: return "6. 开发工具箱"
        case .commandPalette: return "4. 命令面板"
        case .clipboardAndShelf: return "2+5. 剪贴板与暂存"
        case .widgetAndRecording: return "3+1. 小组件与录屏"
        }
    }

    var icon: String {
        switch self {
        case .shortcuts: return "command"
        case .textTools: return "wrench.and.screwdriver.fill"
        case .commandPalette: return "magnifyingglass"
        case .clipboardAndShelf: return "doc.on.clipboard.fill"
        case .widgetAndRecording: return "rectangle.3.group.fill"
        }
    }

    var color: Color {
        switch self {
        case .shortcuts: return .blue
        case .textTools: return .indigo
        case .commandPalette: return .teal
        case .clipboardAndShelf: return .orange
        case .widgetAndRecording: return .green
        }
    }
}

enum ModifierPresetOption: String, CaseIterable, Identifiable {
    case option = "⌥"
    case controlOption = "⌃⌥"
    case optionShift = "⌥⇧"
    case commandOption = "⌘⌥"

    var id: String { rawValue }
}

enum DemoTextTool: String, CaseIterable, Identifiable {
    case diff = "文本 Diff 对比"
    case regex = "正则实时测试"
    case cron = "Cron 表达式解析"
    case uuid = "UUID / ULID"
    case qrGen = "二维码生成"
    case qrScan = "二维码扫码"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .diff: return "arrow.left.arrow.right.square"
        case .regex: return "textformat.abc"
        case .cron: return "clock.arrow.2.circlepath"
        case .uuid: return "number.square"
        case .qrGen: return "qrcode"
        case .qrScan: return "qrcode.viewfinder"
        }
    }

    var color: Color {
        switch self {
        case .diff: return .blue
        case .regex: return .purple
        case .cron: return .orange
        case .uuid: return .teal
        case .qrGen: return .indigo
        case .qrScan: return .green
        }
    }
}

enum DemoPaletteMode: String, CaseIterable, Identifiable {
    case cb = "cb 剪贴板+OCR"
    case inline = "内联工具"
    case translate = "tr 翻译"
    case ask = "ask 快问"

    var id: String { rawValue }
}

struct DemoTodoItem: Identifiable {
    let id: String
    let title: String
    let dueLabel: String
    var isDone: Bool
}

@MainActor
final class EvolutionDesignModel: ObservableObject {
    @Published var darkMode = false
    @Published var screen: EvolutionScreen = .shortcuts

    // 模块七：快捷键增强
    @Published var secureInputLocked = true
    @Published var secureInputAppName = "Google Chrome"
    @Published var modifierPreset: ModifierPresetOption = .controlOption

    // 模块六：工具箱
    @Published var selectedTool: DemoTextTool = .diff
    @Published var diffUnified = false

    // 模块四：命令面板
    @Published var paletteMode: DemoPaletteMode = .ask

    // 模块二 + 五：剪贴板 & 暂存批处理
    @Published var clipboardFeedback = "已通过 Vision 后台索引 18 张截图，搜索不阻塞滚动"
    @Published var shelfProcessedResult: String? = "2 张 WebP (75%) · 12.4 MB → 2.1 MB (-83%)"

    // 模块三：小组件待办
    @Published var widgetTodos: [DemoTodoItem] = [
        DemoTodoItem(id: "1", title: "接入 SecureInputMonitor", dueLabel: "今天", isDone: false),
        DemoTodoItem(id: "2", title: "同步独立截图进程修饰键", dueLabel: "今天", isDone: false),
        DemoTodoItem(id: "3", title: "跑通 check_docs 与 check_l10n", dueLabel: "今天", isDone: false),
        DemoTodoItem(id: "4", title: "确认七大模块原生 UI 效果图", dueLabel: "已完成", isDone: true),
    ]

    // 模块一：录屏后处理
    @Published var gifFPS = 15
    @Published var gifWidth = "720px"
    @Published var showKeystrokePill = true
    @Published var keystrokeSample = "⌘ ⇧ K"
}
