import Foundation

/// 原型样板间使用的轻量 `OneBoardCore` 兼容层，使仓库真实的 `OneBoard/Core/Theme/` 源码
/// 无需改动即可直接编译，脱离 SwiftPM 依赖锁与沙盒缓存限制。
public enum L10n {
    public static var language: String = "zh-Hans"

    public static func tr(_ value: String) -> String {
        value
    }

    public static func format(_ format: String, _ args: CVarArg...) -> String {
        String(format: format, arguments: args)
    }
}
