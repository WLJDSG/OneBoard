import Foundation

/// 文件路径安全校验工具，避免凭证或配置写入跟随符号链接。
public enum FilePathSafety {
    public static func isSymbolicLink(atPath path: String, fileManager: FileManager = .default) -> Bool {
        guard let attributes = try? fileManager.attributesOfItem(atPath: path) else { return false }
        return (attributes[.type] as? FileAttributeType) == .typeSymbolicLink
    }
}
