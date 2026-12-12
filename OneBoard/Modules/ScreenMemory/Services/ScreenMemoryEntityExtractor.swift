import AppKit
import Foundation

/// 实体抽取与存储模型：把窗口标题、URL/路径里的强信号抽成结构化实体行，
/// 供问答「和谁聊过天 / 哪个文件」先查实体表再组织语言，命中率远高于靠模型通读 OCR。
enum ScreenMemoryEntityType: String, CaseIterable, Sendable {
    /// 联系人（聊天/邮件窗口标题、邮箱地址）。
    case person = "person"
    /// 文件名（路径末段、带扩展名的标题）。
    case file = "file"
    /// 网址 host（浏览器 urlOrPath）。
    case url = "url"

    var displayName: String {
        switch self {
        case .person: return "联系人"
        case .file: return "文件"
        case .url: return "网页"
        }
    }
}

struct ScreenMemoryEntity: Equatable, Sendable {
    let type: ScreenMemoryEntityType
    let value: String
}

/// 规则式实体抽取（零模型、毫秒级、可单测）。只从确定性强的信号抽取：
/// 窗口标题的聊天/邮件人名、路径末段文件名、URL host——宁缺毋滥，抽不出就为空。
enum ScreenMemoryEntityExtractor {
    /// 聊天/邮件类应用名与 bundleID 关键词：这些 App 的窗口标题通常就是联系人。
    private static let chatAppMarkers = ["微信", "wechat", "qq", "钉钉", "dingtalk", "飞书", "feishu", "lark",
                                         "telegram", "messages", "信息", "imessage", "mail", "邮件", "邮件", "slack",
                                         "discord", "企业微信", "wecom", "zoom", "腾讯会议", "whatsapp", " Teams"]

    /// 明显不是实体的窗口标题词（系统 UI、浏览器空页等）。
    private static let genericTitleWords: Set<String> = [
        "主页", "首页", "新标签页", "untitled", "new tab", "快速搜索", "起始页", "搜索", "无标题",
        "desktop", "finder", "launchpad", "通知中心", "控制中心", "桌面",
    ]

    /// 抽取结果里的 value 上限，超长标题片段（多为页面标题不是人名）不配当实体。
    private static let maxValueLength = 48

    /// 从一帧的原始信号抽取实体列表（可能为空）。
    static func extract(
        appName: String,
        windowTitle: String,
        urlOrPath: String?,
        appBundleID: String = ""
    ) -> [ScreenMemoryEntity] {
        var result: [ScreenMemoryEntity] = []
        var seen = Set<String>()

        func append(_ type: ScreenMemoryEntityType, _ raw: String) {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidValue(value) else { return }
            let key = "\(type.rawValue)|\(value.lowercased())"
            guard !seen.contains(key) else { return }
            seen.insert(key)
            result.append(ScreenMemoryEntity(type: type, value: value))
        }

        // 1. URL / 路径信号（最强、误报最低）。
        if let raw = urlOrPath, !raw.isEmpty {
            let decoded = raw.removingPercentEncoding ?? raw
            if let url = URL(string: decoded), let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty {
                append(.url, host)
            } else if decoded.contains("/") {
                // 本地路径：取末段文件名（含扩展名）。
                let last = decoded.split(separator: "/").last.map(String.init) ?? ""
                if last.contains(".") {
                    append(.file, last)
                }
            }
        }

        // 2. 窗口标题信号。
        let title = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, !isGenericTitle(title) {
            let isChatApp = isChatApp(appName: appName, bundleID: appBundleID, title: title)
            if isChatApp {
                // 聊天/邮件窗口标题 = 联系人（可能带邮箱、群名后缀），过滤掉软件名本身与通用界面词。
                for candidate in personCandidates(fromChatTitle: title) where !isLikelyNonPersonName(candidate, appName: appName) {
                    append(.person, candidate)
                }
            } else if let name = personNameFromSeparatedTitle(title), !isLikelyNonPersonName(name, appName: appName) {
                // 「朋友 - 吴林鑫」「吴林鑫 · 项目群」式分隔标题，分隔符左侧短人名。
                append(.person, name)
            }
        }

        return result
    }

    // MARK: - 规则

    private static func isValidValue(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= maxValueLength else { return false }
        guard value.range(of: #"^[0-9\s\.\-_/\\]+$"#, options: .regularExpression) == nil else { return false }
        return true
    }

    private static func isGenericTitle(_ title: String) -> Bool {
        let lower = title.lowercased()
        return genericTitleWords.contains(lower)
    }

    private static func isChatApp(appName: String, bundleID: String, title: String) -> Bool {
        let haystack = (appName + " " + bundleID).lowercased()
        if chatAppMarkers.contains(where: { haystack.contains($0.lowercased()) }) { return true }
        // 邮箱地址标题（邮件 App 不在白名单时也按联系人处理）。
        return title.range(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+"#, options: .regularExpression) != nil
    }

    /// 聊天/邮件标题里的联系人候选：
    /// - 纯邮箱地址直接作为 person（保留完整地址便于展示）；
    /// - 「吴林鑫 / 关于报价」斜杠式、「吴林鑫（备注）」括号式、整段标题（无分隔且不太长）。
    static func personCandidates(fromChatTitle title: String) -> [String] {
        var candidates: [String] = []
        // 邮箱优先：邮箱是明确联系人信号。
        if let range = title.range(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, options: .regularExpression) {
            candidates.append(String(title[range]))
        }
        // 斜杠式「张三 / 项目讨论」：取分隔符前的部分。
        for separator in [" / ", " /", "/ "] where title.contains(separator.trimmingCharacters(in: .whitespaces)) {
            let parts = title.components(separatedBy: separator.trimmingCharacters(in: .whitespaces))
            if let first = parts.first?.trimmingCharacters(in: .whitespaces), !first.isEmpty {
                candidates.append(first)
            }
            break
        }
        // 括号备注式「张三（老板）」取括号外名称。
        if let range = title.range(of: #"^[^（(（]+"#, options: .regularExpression) {
            let head = String(title[range]).trimmingCharacters(in: .whitespaces)
            if !head.isEmpty { candidates.append(head) }
        }
        // 整段标题兜底（短标题通常就是联系人名或群名）。
        candidates.append(title)
        return candidates.filter { !$0.isEmpty }
    }

    /// 分隔符标题「朋友 - 吴林鑫」「吴林鑫 · 项目群」：取像人名的一侧（≤12 字、无空格）。
    static func personNameFromSeparatedTitle(_ title: String) -> String? {
        let separators = [" - ", " – ", " — ", " · ", " | "]
        // 关系描述词：出现在分隔标题一侧时，人名在另一侧。
        let relationWords: Set<String> = [
            "朋友", "同事", "同学", "家人", "客户", "老板", "领导", "老师", "团队", "项目",
            "群", "群聊", "群组", "讨论组", "爸爸", "妈妈", "家人群", "通讯录", "聊天", "会话",
        ]
        for separator in separators {
            guard title.contains(separator) else { continue }
            let parts = title.components(separatedBy: separator)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for part in parts where part.count >= 2 && part.count <= 12 && !part.contains(" ") {
                // 跳过关系描述词一侧，优先取另一侧。
                if relationWords.contains(part) { continue }
                if looksLikePersonName(part) { return part }
            }
        }
        return nil
    }

    /// 粗略判断是否像人名：CJK 短词、或英文首字母大写短语（不含明显动词/网站后缀）。
    private static func looksLikePersonName(_ part: String) -> Bool {
        let lower = part.lowercased()
        let stopWords: Set<String> = [
            "wechat", "微信", "企业微信", "qq", "飞书", "feishu", "lark", "钉钉", "dingtalk",
            "slack", "discord", "telegram", "messages", "信息", "outlook", "safari", "chrome",
            "files", "finder", "notes", "mail", "邮件", "preview", "terminal", "word", "excel",
            "powerpoint", "keynote", "pdf", "gemini", "chatgpt", "claude", "copilot",
            "antigravity", "workbuddy", "cursor", "oneboard", "ollama", "deepseek", "qwen",
            "perplexity", "grok", "poe", "kimi", "doubao", "豆包", "google", "github",
            "文件传输助手", "订阅号", "服务号", "公众号", "聊天", "群聊", "朋友圈", "通讯录", "搜索", "设置", "工作台",
        ]
        if stopWords.contains(lower) { return false }
        if part.range(of: #"\.(com|cn|net|org|io|pdf|xlsx|docx|md|txt)$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return false
        }
        if part.range(of: #"[\u4e00-\u9fa5]{2,}"#, options: .regularExpression) != nil { return true }
        return part.range(of: #"^[A-Z][A-Za-z0-9\s]{1,11}$"#, options: .regularExpression) != nil
    }

    private static let cachedSystemAndInstalledAppNames: Set<String> = {
        var names: Set<String> = []
        let fm = FileManager.default
        let appDirs = [
            "/Applications",
            "/System/Applications",
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
        ]
        for dir in appDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let raw = String(item.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !raw.isEmpty { names.insert(raw) }
                let url = URL(fileURLWithPath: dir).appendingPathComponent(item)
                if let bundle = Bundle(url: url) {
                    if let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String {
                        let clean = displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if !clean.isEmpty { names.insert(clean) }
                    }
                    if let bundleName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String {
                        let clean = bundleName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if !clean.isEmpty { names.insert(clean) }
                    }
                }
            }
        }
        return names
    }()

    /// 动态过滤本机已安装/运行中的应用名与通用聊天界面词，避免把「微信」「Gemini」等软件名当作真人联系人。
    static func isLikelyNonPersonName(_ raw: String, appName: String = "") -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lower = trimmed.lowercased()
        let appLower = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !appLower.isEmpty && lower == appLower { return true }
        if cachedSystemAndInstalledAppNames.contains(lower) { return true }
        for running in NSWorkspace.shared.runningApplications {
            if let rName = running.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !rName.isEmpty, rName == lower {
                return true
            }
        }
        let nonPersons: Set<String> = [
            "微信", "wechat", "企业微信", "wecom", "qq", "tim", "飞书", "feishu", "lark",
            "钉钉", "dingtalk", "slack", "discord", "telegram", "whatsapp", "line",
            "邮件", "mail", "outlook", "messages", "信息", "facetime",
            "gemini", "chatgpt", "claude", "copilot", "antigravity", "workbuddy",
            "cursor", "oneboard", "ollama", "deepseek", "qwen", "perplexity",
            "grok", "poe", "kimi", "doubao", "豆包", "google", "github", "finder", "safari", "chrome",
            "文件传输助手", "订阅号", "服务号", "公众号", "聊天", "群聊", "朋友圈", "通讯录",
            "搜索", "设置", "主页", "工作台", "新建标签页", "无标题", "untitled",
            "代理", "网关", "本地知识库", "个人知识库", "回想", "剪贴板", "快捷搜索", "启动台",
            "终端", "terminal", "xcode", "vscode",
        ]
        return nonPersons.contains(lower)
    }
}
