import AppKit
import Foundation

// MARK: - 终端命令速查库与静态高危风险分析器

enum ShellCommandRiskLevel: String, Sendable, Equatable {
    case safe
    case caution
    case danger
}

struct ShellCommandRiskReport: Sendable, Equatable {
    let level: ShellCommandRiskLevel
    let reason: String

    var badgeTitle: String {
        switch level {
        case .safe: return L10n.tr("安全")
        case .caution: return L10n.tr("需确认")
        case .danger: return L10n.tr("高危")
        }
    }

    var colorHex: UInt32 {
        switch level {
        case .safe: return 0x16A34A
        case .caution: return 0xD97706
        case .danger: return 0xDC2626
        }
    }
}

enum ShellCommandRiskAnalyzer {
    private static let dangerRules: [(pattern: String, reason: String)] = [
        (#"\brm\s+-[a-zA-Z]*[rf][a-zA-Z]*[rf]"#, "递归强制删除文件"),
        (#"\s-delete\b"#, "直接删除匹配文件"),
        (#"\bgit\s+push\b.*(--force|-f\b)"#, "强制推送覆盖远端提交"),
        (#"\bgit\s+reset\s+--hard\b"#, "丢弃未提交改动"),
        (#"\bchmod\s+-R\s+777\b"#, "递归开放全部权限"),
        (#"\b(curl|wget)\b.*\|\s*(sudo\s+)?(ba)?sh\b"#, "管道直接执行远程脚本"),
        (#"\bdd\s+if="#, "底层磁盘块写入"),
        (#"\bkill\s+-9\b"#, "强制终止进程"),
    ]

    private static let cautionRules: [(pattern: String, reason: String)] = [
        (#"\brm\s+"#, "包含删除操作"),
        (#"\bdocker\s+(rm|rmi|system\s+prune)\b"#, "清理 Docker 资源"),
        (#"\bsed\s+-i\b"#, "原地修改文件内容"),
        (#"\bsudo\s+"#, "需要管理员权限"),
    ]

    static func analyze(_ command: String) -> ShellCommandRiskReport {
        for rule in dangerRules where command.range(of: rule.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return ShellCommandRiskReport(level: .danger, reason: L10n.tr(rule.reason))
        }
        for rule in cautionRules where command.range(of: rule.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return ShellCommandRiskReport(level: .caution, reason: L10n.tr(rule.reason))
        }
        return ShellCommandRiskReport(level: .safe, reason: "")
    }

    static func isTerminalApp(_ app: NSRunningApplication) -> Bool {
        guard let bid = app.bundleIdentifier?.lowercased() else { return false }
        let known = [
            "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable",
            "com.mitchellh.ghostty", "org.alacritty", "com.github.wez.wezterm",
            "com.microsoft.vscode", "com.todesktop.230313mzl4w4u92",
        ]
        return known.contains(bid)
    }
}

struct ShellCommandEntry: Sendable {
    let id: String
    let title: String
    let command: String
    let description: String
    let keywords: String
}

enum ShellCommandCatalog {
    static let builtIn: [ShellCommandEntry] = [
        .init(id: "lsof.port", title: "查看端口占用", command: "lsof -i :3000", description: "排查本地 3000 端口监听进程", keywords: "port lsof 端口 占用"),
        .init(id: "find.large", title: "查找大文件（安全预览）", command: "find . -type f -size +100M -print", description: "列出当前目录大于 100MB 的文件", keywords: "find size 大文件 空间"),
        .init(id: "du.top", title: "统计目录体积排行", command: "du -sh * | sort -hr | head -n 20", description: "按体积倒序查看前 20 项", keywords: "du sort 体积 磁盘"),
        .init(id: "tar.gz", title: "打包压缩 tar.gz", command: "tar -czvf archive.tar.gz ./folder", description: "创建 gzip 归档包", keywords: "tar 压缩 打包 gz"),
        .init(id: "tar.xz", title: "高压缩 tar.xz", command: "tar -cJvf archive.tar.xz ./folder", description: "使用 LZMA 高压缩率打包", keywords: "tar xz lzma 高压缩"),
        .init(id: "git.log", title: "简洁 Git 提交图", command: "git log --oneline --graph --decorate -n 20", description: "查看最近 20 条分支提交历史", keywords: "git log graph 分支"),
        .init(id: "git.undo", title: "撤销最近一次提交（保留改动）", command: "git reset --soft HEAD~1", description: "回退提交但保留工作区与暂存区", keywords: "git reset soft 撤销"),
        .init(id: "git.stash", title: "暂存当前改动", command: "git stash push -u -m \"wip\"", description: "包含未跟踪文件一起暂存", keywords: "git stash 暂存"),
        .init(id: "docker.ps", title: "查看运行中容器", command: "docker ps --format \"table {{.Names}}\\t{{.Status}}\\t{{.Ports}}\"", description: "精简列出容器名、状态与端口", keywords: "docker ps 容器"),
        .init(id: "docker.prune", title: "清理无用 Docker 镜像与缓存", command: "docker system prune -af", description: "释放悬空镜像与构建缓存", keywords: "docker prune 清理"),
        .init(id: "ssh.tunnel", title: "SSH 本地端口转发", command: "ssh -N -L 8080:127.0.0.1:80 user@host", description: "将远端 80 端口映射到本地 8080", keywords: "ssh tunnel 转发 隧道"),
        .init(id: "rsync.copy", title: "断点续传同步目录", command: "rsync -avh --progress ./src/ ./dest/", description: "增量同步并显示传输进度", keywords: "rsync 同步 复制"),
    ]

    static func search(_ query: String) -> [ShellCommandEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return Array(builtIn.prefix(8)) }
        return builtIn.filter { entry in
            entry.title.lowercased().contains(trimmed)
                || entry.command.lowercased().contains(trimmed)
                || entry.description.lowercased().contains(trimmed)
                || entry.keywords.lowercased().contains(trimmed)
        }
    }
}
