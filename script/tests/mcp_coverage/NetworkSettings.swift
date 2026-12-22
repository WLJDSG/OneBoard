// This binary is reachable only from the GUARDIAN_TEST build in an isolated case.
import Foundation

@main private enum NetworkSettings {
    struct Value: Codable {
        var enabled: Bool
        var server: String
        var port: Int
    }
    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 2, args[1] == "Fixture",
              let path = ProcessInfo.processInfo.environment["ONEBOARD_TEST_STATE"] else { exit(2) }
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard url.lastPathComponent == "settings.json",
              url.deletingLastPathComponent().lastPathComponent.hasPrefix("ob-case-") else { exit(3) }
        var values = try JSONDecoder().decode([String: Value].self, from: Data(contentsOf: url))
        let mode = args[0].contains("secure") ? "secure" : "web"
        var output = ""
        if args[0] == "-getautoproxyurl" || args[0] == "-getproxyautodiscovery" {
            output = "Enabled: No\n"
        } else if args[0].hasPrefix("-get") {
            guard let value = values[mode] else { exit(4) }
            output = "Enabled: \(value.enabled ? "Yes" : "No")\nServer: \(value.server)\nPort: \(value.port)\nAuthenticated Proxy Enabled: 0\n"
        } else if args[0].hasPrefix("-set") {
            if args[0].hasSuffix("state") {
                values[mode]?.enabled = args[2] == "on"
            } else {
                values[mode] = Value(enabled: true, server: args[2], port: Int(args[3])!)
            }
            try JSONEncoder().encode(values).write(to: url)
        } else { exit(5) }
        FileHandle.standardOutput.write(Data(output.utf8))
    }
}

