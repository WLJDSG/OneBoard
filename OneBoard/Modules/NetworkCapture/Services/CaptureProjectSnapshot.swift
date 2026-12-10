import OneBoardCore
import Foundation

enum CaptureProjectSnapshot {
    static func create(from source: URL, to target: URL) throws {
        let source = source.standardizedFileURL.resolvingSymlinksInPath()
        guard source.path != "/", source.path != NSHomeDirectory(), !target.path.hasPrefix(source.path + "/") else { throw CaptureFailure(message: "请选择具体项目目录，不能使用用户主目录或包含任务目录的上级路径") }
        let fm = FileManager.default
        try fm.createDirectory(at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        guard let iterator = fm.enumerator(at: source, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .isRegularFileKey], options: []) else { throw CaptureFailure(message: "无法枚举项目文件") }
        let excluded: Set<String> = [".git", "node_modules", ".build", ".build-work", ".venv", "venv", "target", ".next", "__pycache__", ".DS_Store"]
        var count = 0, total = 0
        for case let file as URL in iterator {
            try Task.checkCancellation()
            if excluded.contains(file.lastPathComponent) { iterator.skipDescendants(); continue }
            let info = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .isRegularFileKey])
            guard info.isSymbolicLink != true else { iterator.skipDescendants(); continue }
            let relative = String(file.path.dropFirst(source.path.count + 1))
            let destination = target.appendingPathComponent(relative)
            if info.isDirectory == true { try fm.createDirectory(at: destination, withIntermediateDirectories: true) }
            else if info.isRegularFile == true {
                count += 1; total += info.fileSize ?? 0
                guard count <= 30000, total <= 256 * 1024 * 1024 else { throw CaptureFailure(message: "项目副本超过 30000 文件或 256 MB；请选择更小的项目，或使用干净 Git 工作区") }
                try fm.copyItem(at: file, to: destination)
            }
        }
        _ = try CaptureCodingAgent.command("/usr/bin/git", ["init", "-q"], at: target)
        _ = try CaptureCodingAgent.command("/usr/bin/git", ["add", "-f", "--", "."], at: target)
        _ = try CaptureCodingAgent.command("/usr/bin/git", ["-c", "core.hooksPath=/dev/null", "-c", "user.name=OneBoard", "-c", "user.email=local@oneboard.invalid", "-c", "commit.gpgsign=false", "commit", "--allow-empty", "-qm", "Local implementation baseline"], at: target)
    }
}
