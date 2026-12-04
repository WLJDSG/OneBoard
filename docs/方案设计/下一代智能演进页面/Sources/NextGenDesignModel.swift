import SwiftUI

enum NextGenScreen: String, CaseIterable, Identifiable {
    case portRescue = "port-rescue"
    case stepGuide = "step-guide"
    case screenMemory = "screen-memory"
    case localIntelligence = "local-intelligence"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .portRescue: return "端口急救箱 & 离线脱敏"
        case .stepGuide: return "操作步骤生成"
        case .screenMemory: return "屏幕时光机"
        case .localIntelligence: return "智能分析与空闲调度"
        }
    }

    var icon: String {
        switch self {
        case .portRescue: return "network.badge.shield.half.filled"
        case .stepGuide: return "list.number.rtl"
        case .screenMemory: return "clock.arrow.trianglehead.counterclockwise.rotate.90"
        case .localIntelligence: return "cpu"
        }
    }
}

struct MockPortProcess: Identifiable {
    let id: Int
    let port: Int
    let processName: String
    let pid: Int
    let command: String
    let cwd: String
    let isProtected: Bool
}

struct MockGuideStep: Identifiable {
    let id: Int
    let title: String
    let detail: String
    let appName: String
    let controlHint: String
    let masked: Bool
}

struct MockMemoryFrame: Identifiable {
    let id: String
    let timeLabel: String
    let appName: String
    let windowTitle: String
    let colorTag: String
    let colorDot: Color
    let snippet: String
    let matchType: String
    let scoreLabel: String
}

enum IntelligenceMode: String, CaseIterable, Identifiable {
    case localOnly = "纯本地小模型"
    case cloudAI = "已配置云端 AI"
    case hybrid = "混合模式"
    var id: String { rawValue }
}

@MainActor
final class NextGenDesignModel: ObservableObject {
    @Published var screen: NextGenScreen = .portRescue
    @Published var darkMode: Bool = false

    // MARK: - 模块一：端口急救箱 & L1 脱敏
    @Published var portQuery: String = "port 3000"
    @Published var selectedPortID: Int = 3000
    @Published var portStatusBanner: String? = nil
    @Published var ports: [MockPortProcess] = [
        MockPortProcess(id: 3000, port: 3000, processName: "node", pid: 48219, command: "node ./node_modules/.bin/next dev -p 3000", cwd: "~/workspace/web-console", isProtected: false),
        MockPortProcess(id: 5173, port: 5173, processName: "vite", pid: 49104, command: "node ./node_modules/vite/bin/vite.js --host", cwd: "~/workspace/admin-ui", isProtected: false),
        MockPortProcess(id: 8080, port: 8080, processName: "oneboard-ai-proxy", pid: 19203, command: "oneboard-ai-proxy --listen 127.0.0.1:8080", cwd: "/Applications/OneBoard.app", isProtected: true),
        MockPortProcess(id: 5432, port: 5432, processName: "postgres", pid: 11240, command: "/opt/homebrew/opt/postgresql@16/bin/postgres -D ...", cwd: "/opt/homebrew/var/postgresql@16", isProtected: false),
    ]

    @Published var maskPhone: Bool = true
    @Published var maskSecret: Bool = true
    @Published var maskIP: Bool = true

    // MARK: - 模块二：步骤指南生成
    @Published var selectedStepID: Int = 2
    @Published var exportFormat: String = "Markdown + 图片"
    @Published var steps: [MockGuideStep] = [
        MockGuideStep(id: 1, title: "打开录屏预览并定位需要裁剪的片段", detail: "在历史时间线中点击「录屏_1432.mp4」，进入预览浮窗。", appName: "OneBoard", controlHint: "点击卡片「录屏_1432.mp4」", masked: false),
        MockGuideStep(id: 2, title: "拖动底部胶片时间轴左右手柄选择区间", detail: "将起点拖至 0:02.4，终点拖至 0:11.8，画面实时同步预览边界。", appName: "OneBoard", controlHint: "拖拽「胶片时间轴」起点/终点手柄", masked: false),
        MockGuideStep(id: 3, title: "点击「无损裁剪」导出到桌面", detail: "保留原始 H.264 编码直通输出，自动在 Finder 中高亮新文件。", appName: "OneBoard", controlHint: "点击按钮「无损裁剪」", masked: true),
    ]

    // MARK: - 模块三：屏幕时光机
    @Published var memoryQuery: String = "昨天下午红色的报价单"
    @Published var selectedMemoryID: String = "m1"
    @Published var memoryDeepSearch: Bool = true
    @Published var memoryFrames: [MockMemoryFrame] = [
        MockMemoryFrame(id: "m1", timeLabel: "昨天 15:42", appName: "Safari", windowTitle: "2026 Q4 云服务器年付方案对比.pdf", colorTag: "红色高亮", colorDot: .red, snippet: "……企业版年付总价 ¥18,600（红框标注优惠 22%），含 4 核 16G 节点与对象存储 2TB……", matchType: "语义扩展命中", scoreLabel: "96%"),
        MockMemoryFrame(id: "m2", timeLabel: "昨天 15:38", appName: "微信", windowTitle: "项目对接群", colorTag: "浅灰/白", colorDot: .gray, snippet: "张工：刚把最新的预算明细 PDF 发你了，红色那行是最终折扣价，确认下走审批。", matchType: "FTS5 + 向量", scoreLabel: "91%"),
        MockMemoryFrame(id: "m3", timeLabel: "昨天 14:15", appName: "Numbers", windowTitle: "基础设施采购预算表", colorTag: "绿色/白", colorDot: .green, snippet: "基础资源预算汇总：计算节点 ¥12,400 / CDN ¥3,200 / 合计 ¥15,600。", matchType: "向量语义命中", scoreLabel: "84%"),
    ]

    // MARK: - 模块四：智能分析与空闲调度
    @Published var intelligenceMode: IntelligenceMode = .hybrid
    @Published var selectedLocalTier: String = "Qwen2.5-1.5B-4bit (16GB+ 推荐 · 1.0 GB)"
    @Published var selectedCloudModel: String = "DeepSeek · deepseek-chat"
    @Published var idleAutoAnalyze: Bool = true
    @Published var onlyWhenPluggedIn: Bool = true
    @Published var cloudPreMask: Bool = true
    @Published var dailyCloudCap: String = "50 次/天"
    @Published var idleMinutes: String = "3 分钟"
}
