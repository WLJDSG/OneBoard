import Foundation

/// 语义化应用版本号，用于比较当前安装版本与 GitHub Release 版本。
public struct AppVersion: Comparable, Hashable, Codable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
    }

    /// 解析 `1.0.1`、`v1.0.2` 等版本字符串；忽略预发布/构建后缀并按三段数字解析。
    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }
        let core = trimmed.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? trimmed
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }

        var numbers: [Int] = []
        numbers.reserveCapacity(3)
        for part in parts {
            guard !part.isEmpty, let value = Int(part), value >= 0 else {
                return nil
            }
            numbers.append(value)
        }
        while numbers.count < 3 {
            numbers.append(0)
        }
        self.major = numbers[0]
        self.minor = numbers[1]
        self.patch = numbers[2]
    }

    public var rawString: String {
        "\(major).\(minor).\(patch)"
    }

    public var displayString: String {
        "v\(rawString)"
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }

    /// 读取当前运行中主包的语义化版本号，回退默认 `1.0.0`。
    public static var current: AppVersion {
        let raw = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        return AppVersion(parsing: raw) ?? AppVersion(major: 1, minor: 0, patch: 0)
    }

    /// 读取当前运行中主包的构建号。
    public static var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }
}
