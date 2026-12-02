import Foundation

/// 只本地化应用文案；不会翻译用户文本、密钥、模型 ID 或持久化标识。
public enum L10n {
    public static let language = UserDefaults.standard.string(forKey: "appLanguage") ?? "zh-Hans"
    public static func tr(_ text: String) -> String { translate(text, language: language) }
    public static func format(_ key: String, _ arguments: String...) -> String {
        // 按占位符拼接，不将用户内容当格式字符串，也不转换用户数据的文字。
        let pieces = tr(key).components(separatedBy: "%@")
        guard pieces.count == arguments.count + 1 else { return key }
        return zip(pieces.dropLast(), arguments).map { $0 + $1 }.joined() + (pieces.last ?? "")
    }
    public static func translate(_ text: String, language: String) -> String {
        switch language {
        case "en": return english[text] ?? text
        case "zh-Hant": return text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text
        default: return text
        }
    }
}
