import Foundation
import OneBoardCore

/// 市场与已安装列表按相同的展示字段搜索，两个输入框各自保留查询。
protocol SearchablePlugin {
    var id: String { get }
    var name: String { get }
    var summary: String { get }
    var categoryLabel: String { get }
    var isOfficial: Bool { get }
}

extension SearchablePlugin {
    func matchesPluginQuery(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
            || summary.localizedCaseInsensitiveContains(query)
            || id.localizedCaseInsensitiveContains(query)
            || categoryLabel.localizedCaseInsensitiveContains(query)
    }
}

struct InstalledPluginSearch {
    enum Source: String, CaseIterable, Identifiable {
        case all, official, thirdParty

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return L10n.tr("全部")
            case .official: return L10n.tr("官方")
            case .thirdParty: return L10n.tr("三方")
            }
        }

        func includes(isOfficial: Bool) -> Bool {
            switch self {
            case .all: return true
            case .official: return isOfficial
            case .thirdParty: return !isOfficial
            }
        }
    }

    enum EmptyState: Equatable {
        case noPlugins
        case otherSources(matches: Int)
        case noMatches
    }

    var text = ""
    var source: Source = .all
    var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func results<Item: SearchablePlugin>(in plugins: [Item]) -> (items: [Item], empty: EmptyState?) {
        guard !plugins.isEmpty else { return ([], .noPlugins) }
        let query = self.query
        if query.isEmpty && source == .all { return (plugins, nil) }

        var otherMatches = 0
        let items = plugins.filter { item in
            guard item.matchesPluginQuery(query) else { return false }
            guard source.includes(isOfficial: item.isOfficial) else {
                otherMatches += 1
                return false
            }
            return true
        }
        guard items.isEmpty else { return (items, nil) }
        return ([], otherMatches > 0 ? .otherSources(matches: otherMatches) : .noMatches)
    }
}
