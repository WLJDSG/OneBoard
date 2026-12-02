import AppKit
import Foundation

/// 导出近期 OneBoard 系统诊断日志（基于 os.Logger `subsystem == "com.oneboard.mac"`）到桌面。
public enum DiagnosticLogExporter {
    public struct ExportResult: Sendable {
        public let fileURL: URL
        public let lineCount: Int
    }

    public static func exportRecentLogs(lastDuration: String = "1h") async throws -> ExportResult {
        try await Task.detached(priority: .userInitiated) {
            let result = ProcessRunner.run(
                executablePath: "/usr/bin/log",
                arguments: [
                    "show",
                    "--info",
                    "--predicate", "subsystem == \"com.oneboard.mac\" AND process == \"OneBoard\"",
                    "--last", lastDuration,
                    "--style", "compact",
                ],
                timeout: 15
            )

            let desktopURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let fileName = "OneBoard-Diagnostics-\(formatter.string(from: Date())).log"
            let fileURL = desktopURL.appendingPathComponent(fileName)

            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
            let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
            let osVersion = ProcessInfo.processInfo.operatingSystemVersionString

            let body = result.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
            let contentLines = body.isEmpty ? ["(no matching log entries in last \(lastDuration))"] : body.components(separatedBy: .newlines)
            let header = [
                "OneBoard Diagnostic Logs",
                "Version: \(version) (\(build))",
                "macOS: \(osVersion)",
                "Window: last \(lastDuration)",
                String(repeating: "-", count: 60),
                "",
            ].joined(separator: "\n")

            let fullText = header + contentLines.joined(separator: "\n") + "\n"
            try fullText.write(to: fileURL, atomically: true, encoding: .utf8)
            AppLogger.app.info("[DiagnosticLogExporter] 已导出诊断日志(\(contentLines.count)行): \(fileURL.lastPathComponent, privacy: .public)")
            return ExportResult(fileURL: fileURL, lineCount: contentLines.count)
        }.value
    }
}
