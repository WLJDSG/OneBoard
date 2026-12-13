import Foundation
import Darwin


extension AntigravityCLIService {
    // MARK: - Pure Parsing Helpers

    static func extractAuthorizationURL(from text: String, requireTerminator: Bool = false) -> URL? {
        guard let range = text.range(of: "https://accounts.google.com/o/oauth2/") else {
            return nil
        }
        let tail = text[range.lowerBound...]
        let end: String.Index
        if let terminator = tail.firstIndex(where: { $0.isWhitespace }) {
            end = terminator
        } else if requireTerminator {
            return nil
        } else {
            end = tail.endIndex
        }
        let candidate = String(tail[..<end])
        return URL(string: candidate)
    }

    static func parseUsageJSON(_ data: Data, now: Date = Date()) throws -> AntigravityQuotaSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let dataNode = command["data"] as? [String: Any],
              let groups = dataNode["groups"] as? [[String: Any]] else {
            throw AntigravityCLIError.invalidOutput
        }

        var buckets: [AntigravityQuotaBucket] = []
        for group in groups {
            let groupName = (group["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !groupName.isEmpty,
                  let rawBuckets = group["buckets"] as? [[String: Any]] else { continue }
            for raw in rawBuckets {
                let id = (raw["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let windowName = (raw["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let window = (raw["window"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !id.isEmpty else { continue }

                let isDisabled = (raw["disabled"] as? Bool) ?? false
                let fraction: Double
                if isDisabled {
                    fraction = 0
                } else if let n = raw["remaining_fraction"] as? NSNumber {
                    fraction = n.doubleValue
                } else if let s = raw["remaining_fraction"] as? String, let parsed = Double(s) {
                    fraction = parsed
                } else {
                    fraction = 0
                }
                let clamped = max(0, min(1, fraction))
                let percent = Int((clamped * 100).rounded())
                let resetAt = (raw["reset_time"] as? String).flatMap(Self.parseISO8601)
                let detail = (raw["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

                buckets.append(AntigravityQuotaBucket(
                    id: id,
                    groupName: groupName,
                    windowName: windowName.isEmpty ? window : windowName,
                    window: window,
                    remainingPercent: percent,
                    resetAt: resetAt,
                    detail: detail,
                    isDisabled: isDisabled
                ))
            }
        }

        guard !buckets.isEmpty else {
            throw AntigravityCLIError.invalidOutput
        }

        buckets.sort { lhs, rhs in
            let lp = groupPriority(lhs.groupName)
            let rp = groupPriority(rhs.groupName)
            if lp != rp { return lp < rp }
            if lhs.groupName != rhs.groupName { return lhs.groupName < rhs.groupName }
            let lw = windowPriority(lhs.window)
            let rw = windowPriority(rhs.window)
            if lw != rw { return lw < rw }
            return lhs.id < rhs.id
        }

        return AntigravityQuotaSnapshot(buckets: buckets, fetchedAt: now)
    }

    static func groupPriority(_ groupName: String) -> Int {
        switch groupName {
        case "Gemini Models": return 0
        case "Claude and GPT models": return 1
        default: return 2
        }
    }

    static func windowPriority(_ window: String) -> Int {
        switch window.lowercased() {
        case "5h": return 0
        case "weekly": return 1
        default: return 2
        }
    }

    static func parseISO8601(_ string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    static func enrichedEnvironment(homeDirectory: String? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let realHome = FileManager.default.homeDirectoryForCurrentUser.path
        let requiredPaths = [
            "\(realHome)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        var parts = (env["PATH"] ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        for path in requiredPaths where !parts.contains(path) {
            parts.append(path)
        }
        env["PATH"] = parts.joined(separator: ":")
        if let homeDirectory = homeDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
           !homeDirectory.isEmpty {
            ensureKeychainsSymlinkIfNeeded(in: URL(fileURLWithPath: homeDirectory, isDirectory: true))
            env["HOME"] = homeDirectory
            env["XDG_CONFIG_HOME"] = "\(homeDirectory)/.config"
        }
        return env
    }

    func readAuthenticatedEmail(homeDirectory: String?) -> String? {
        let resolvedHome: String
        if let home = homeDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !home.isEmpty {
            resolvedHome = home
        } else {
            resolvedHome = fileManager.homeDirectoryForCurrentUser.path
        }
        let logURL = URL(fileURLWithPath: resolvedHome, isDirectory: true)
            .appendingPathComponent(".gemini/antigravity-cli/cli.log")
        guard let data = try? Data(contentsOf: logURL),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return Self.parseAuthenticatedEmail(fromLogText: text)
    }

    static func parseAuthenticatedEmail(fromLogText text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline)
        for line in lines.reversed() {
            let textLine = String(line)
            if let range = textLine.range(of: "OAuth: authenticated successfully as ") {
                let tail = String(textLine[range.upperBound...])
                let candidate = tail.split(separator: ",", maxSplits: 1).first
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                if candidate.contains("@"), !candidate.contains(" ") {
                    return candidate
                }
            }
            if let range = textLine.range(of: "applyAuthResult: email=") {
                let tail = String(textLine[range.upperBound...])
                let candidate = tail.split(separator: ",", maxSplits: 1).first
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                if candidate.contains("@"), !candidate.contains(" ") {
                    return candidate
                }
            }
        }
        return nil
    }

    static func isTimedOutOutput(stderr: Data, stdout: Data) -> Bool {
        let combined = [stderr, stdout]
            .compactMap { String(data: $0, encoding: .utf8)?.lowercased() }
            .joined(separator: "\n")
        if combined.contains("run 'agy' to log in") {
            return false
        }
        return combined.contains("authentication timed out")
    }

    static func cleanErrorOutput(_ primary: Data, fallback: Data) -> String? {
        for data in [primary, fallback] {
            if let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                let singleLine = text
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                return String(singleLine.prefix(240))
            }
        }
        return nil
    }
}
