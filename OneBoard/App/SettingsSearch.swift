import Foundation
import OneBoardCore

extension SettingsTab {
    var isProviderTab: Bool {
        switch self {
        case .aiAccounts, .codexAccounts, .claudeAccounts, .geminiAccounts, .deepseekAccounts: return true
        default: return false
        }
    }
}

extension SettingsView {
    static func matchesToolAccess(_ query: String) -> Bool {
        !query.isEmpty && ["MCP", "Codex", "WorkBuddy", "Antigravity", "DeepSeek Harness",
                           L10n.tr("AI 工具访问"), L10n.tr("基础访问"), L10n.tr("客户端管理"),
                           L10n.tr("撤销授权")].contains { $0.localizedCaseInsensitiveContains(query) }
    }

    static let remoteSettingsID = SettingsPageDescriptor.pluginPageID(pluginID: PanelTool.remoteID, pageID: "remoteDesktop")

    private static var providerTerms: [String] {
        [L10n.tr("供应商"), L10n.tr("API 供应商"), L10n.tr("AI 账号"), "OpenAI", "Anthropic", "Google", "DeepSeek", "WorkBuddy"]
    }

    /// A full title wins over incidental subtitle matches. Otherwise use visible sidebar order.
    static func submittedPage(query: String, matches: [SettingsPageDescriptor]) -> SettingsPageDescriptor? {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return nil }
        return matches.first { $0.title.localizedCaseInsensitiveCompare(term) == .orderedSame } ?? matches.first
    }

    // 只切换已有分段，不改写用户上次选择的供应商或模型。
    static func searchDestination(_ page: SettingsPageDescriptor, query: String) -> String {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard page.id == SettingsTab.aiModels.rawValue, !query.isEmpty,
              providerTerms.contains(where: { $0.localizedCaseInsensitiveContains(query) }),
              ![page.title, L10n.tr("Agent 客户端"), "Codex", "Claude Code", "Gemini CLI"].contains(where: {
                  $0.localizedCaseInsensitiveContains(query)
              }) else { return page.id }
        return SettingsTab.aiAccounts.rawValue
    }

    static func matches(_ page: SettingsPageDescriptor, query: String, appManagement: Bool,
                        finder: Bool = true, staging: Bool = true,
                        gateway: Bool = false, capture: Bool = false) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return true }
        var terms = [page.title, page.sidebarTitle(), page.subtitle]
        switch SettingsTab(rawValue: page.id) {
        case .gateway:
            terms += [L10n.tr("网关切换"), L10n.tr("网关配置"), "DNS", "Domain Name System"]
        case .storage where capture:
            terms.append(L10n.tr("抓包数据"))
        case .hotkeys where capture:
            terms.append(L10n.tr("网络抓包"))
        case .files:
            return page.title.localizedCaseInsensitiveContains(query)
                || FileSettingsDestination.match(query, finder: finder, staging: staging) != nil
                || (finder && staging && page.subtitle.localizedCaseInsensitiveContains(query))
        case .authorization:
            if matchesToolAccess(query) { return true }
            if gateway { terms.append(L10n.tr("网关安全 Helper")) }
            terms += [L10n.tr("快速预览"), L10n.tr("文件夹预览")]
        case .appManager where appManagement:
            terms += [
                L10n.tr("应用管理"), L10n.tr("卸载与残留清理"),
                L10n.tr("应用移入废纸篓时自动扫描关联残留"), L10n.tr("包含系统目录残留（清理需管理员授权）"),
                L10n.tr("同时扫描 /Library 系统级目录（清理需管理员授权）")
            ]
        case .aiModels:
            terms += providerTerms + [L10n.tr("Agent 客户端"), "Codex", "Claude Code", "Gemini CLI"]
        case .intelligence:
            terms.append(L10n.tr("本地模型"))
        case .translation:
            terms += ["OCR", "Optical Character Recognition", L10n.tr("OCR 文字识别"), L10n.tr("文字识别服务"), L10n.tr("翻译服务")]
        case .menuLayout: terms += PanelTool.registered.filter { $0.available(.shared) }.map { $0.info.title }
        case .schedule: terms += [L10n.tr("日程"), L10n.tr("提醒事项"), L10n.tr("天气")]
        case .screenshotHistory:
            terms += [L10n.tr("截图历史"), L10n.tr("保留时长"), L10n.tr("历史保留天数"),
                      L10n.tr("截图与录屏历史"), L10n.tr("屏幕录制")]
        case .history:
            terms += [L10n.tr("内容过滤"), L10n.tr("粘贴行为"), L10n.tr("记录图片"), L10n.tr("记录文件"),
                      L10n.tr("记录富文本格式"), L10n.tr("保留收藏项目"), L10n.tr("忽略密码管理器"), L10n.tr("保留时长")]
        case nil where page.id == remoteSettingsID:
            terms += [L10n.tr("远程桌面设置"), "Remote Desktop"]
        default: break
        }
        return terms.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
