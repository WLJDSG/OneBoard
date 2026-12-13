import Foundation

/// 独立可折叠 JSON 文档与格式化工具（供抓包插件零外部依赖使用）。
public struct FoldableJSONDocument: Sendable {
    public struct Line: Identifiable, Sendable {
        public let id: Int
        public let text: String
        public var closingLine: Int?
    }
    public let lines: [Line]

    public init(formattedText: String) {
        var result = formattedText.components(separatedBy: "\n").enumerated().map {
            Line(id: $0.offset, text: $0.element)
        }
        var stack: [(Character, Int)] = []
        var quoted = false, escaped = false
        for index in result.indices {
            for char in result[index].text {
                if quoted {
                    if escaped { escaped = false }
                    else if char == "\\" { escaped = true }
                    else if char == "\"" { quoted = false }
                } else if char == "\"" {
                    quoted = true
                } else if char == "{" || char == "[" {
                    stack.append((char, index))
                } else if char == "}" || char == "]", let start = stack.popLast() {
                    if start.1 < index && ((start.0 == "{" && char == "}") || (start.0 == "[" && char == "]")) {
                        result[start.1].closingLine = index
                    }
                }
            }
        }
        lines = result
    }

    public var foldableIDs: Set<Int> { Set(lines.filter { $0.closingLine != nil }.map(\.id)) }

    public func visibleLines(collapsed: Set<Int>) -> [Line] {
        var visible: [Line] = [], index = 0
        while index < lines.count {
            let line = lines[index]
            visible.append(line)
            index = collapsed.contains(index) ? (line.closingLine ?? index) + 1 : index + 1
        }
        return visible
    }

    public func displayText(for line: Line, collapsed: Set<Int>) -> String {
        guard collapsed.contains(line.id), let end = line.closingLine else { return line.text }
        return line.text + " … " + lines[end].text.trimmingCharacters(in: .whitespaces)
    }
}

enum CaptureJSONFormatter {
    static func formatJSON(_ source: String) throws -> String {
        let data = Data(source.utf8)
        let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        let pretty = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
        return String(decoding: pretty, as: UTF8.self)
    }
}
