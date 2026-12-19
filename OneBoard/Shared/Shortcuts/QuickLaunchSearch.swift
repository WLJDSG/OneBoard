import Foundation

enum QuickLaunchApplicationCatalog {
    /// macOS 可能在 /Applications 只放一个隐藏的 Safari 链接。与启动器使用相同的系统应用目录。
    static func applications(
        roots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ],
        supplementalRoots: [URL] = [
            URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications", isDirectory: true)
        ]
    ) throws -> [URL] {
        func visibleApps(in root: URL) throws -> [URL] {
            try Task.checkCancellation()
            let contents = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )
            return (contents ?? []).filter { $0.pathExtension.lowercased() == "app" }
        }
        var result = try roots.flatMap(visibleApps)
        // 保持原候选及已绑定路径。两个系统挂载点可能列出同一个应用。
        var names = Set(result.map { $0.lastPathComponent.lowercased() })
        for root in supplementalRoots {
            for url in try visibleApps(in: root) where names.insert(url.lastPathComponent.lowercased()).inserted {
                result.append(url)
            }
        }
        result.sort { $0.lastPathComponent.localizedCompare($1.lastPathComponent) == .orderedAscending }
        return result
    }
}

/// 候选词随绑定面板释放。应用文件名与本地化名称分开匹配，避免首字母跨字段误命中。
struct QuickLaunchSearchEntry<Value: Sendable>: Sendable {
    let value: Value
    private let name: String
    private let alternate: String?
    private let initials: String
    private let alternateInitials: String?

    init(_ value: Value, name: String, alternate: String? = nil) {
        self.value = value
        self.name = name
        self.alternate = alternate == name || alternate?.isEmpty == true ? nil : alternate
        initials = Self.pinyinInitials(for: name)
        alternateInitials = self.alternate.map(Self.pinyinInitials)
    }

    fileprivate func matches(_ query: QuickLaunchSearchQuery) -> Bool {
        query.text.isEmpty || name.localizedCaseInsensitiveContains(query.text)
            || initials.contains(query.normalized)
            || alternate?.localizedCaseInsensitiveContains(query.text) == true
            || alternateInitials?.contains(query.normalized) == true
    }

    private static func pinyinInitials(for text: String) -> String {
        let camelSpaced = text.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
        let mutable = NSMutableString(string: camelSpaced) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()
        let words = latin.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return words.compactMap { $0.first.map(String.init) }.joined()
    }
}

struct QuickLaunchSearchQuery {
    let text: String
    fileprivate let normalized: String

    init(_ query: String) {
        text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized = text.lowercased().replacingOccurrences(of: " ", with: "")
    }

    func results<Value>(in entries: [QuickLaunchSearchEntry<Value>]) -> [Value] {
        entries.compactMap { $0.matches(self) ? $0.value : nil }
    }
}
