import AppKit
import Foundation
import OneBoardMCPTransport
import Security

/// 仅探测四个客户端的标准安装入口。扫描不启动程序、不读取登录信息，也不写偏好。
struct MCPClientDiscovery: Sendable {
    struct Installed: Sendable {
        let profile: MCPProfile
        let version: String?
        let cli: Bool
        let supported: Bool
        let running: Bool
        let file: URL
    }

    let home: URL
    let environment: [String: String]
    let applications: [String: URL]
    let running: Set<String>

    static let bundleIDs: [MCPProfile: String] = [
        .codex: "com.openai.codex", .workbuddy: "com.tencent.workbuddy.mac",
        .antigravity: "com.google.antigravity", .deepseek: "com.deepseek.dsh"
    ]

    @MainActor static func local() -> Self {
        var applications: [String: URL] = [:]
        var running = Set<String>()
        for id in bundleIDs.values {
            applications[id] = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            if NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty == false { running.insert(id) }
        }
        let variables = ProcessInfo.processInfo.environment.filter { ["PATH", "CODEX_HOME", "DSH_HOME"].contains($0.key) }
        return Self(home: FileManager.default.homeDirectoryForCurrentUser, environment: variables,
                    applications: applications, running: running)
    }

    static func location(_ client: MCPProfile) -> (root: String, file: String, variable: String?) {
        switch client {
        case .codex: return (".codex", "config.toml", "CODEX_HOME")
        case .workbuddy: return (".workbuddy", "mcp.json", nil)
        case .antigravity: return (".gemini", "config/mcp_config.json", nil)
        case .deepseek: return (".dsh", "profiles/desktop/cordis.patch.yml", "DSH_HOME")
        }
    }

    private func file(for client: MCPProfile) -> URL {
        let route = Self.location(client)
        let directory = route.variable.flatMap { environment[$0] }.flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true).standardized
        } ?? home.appendingPathComponent(route.root, isDirectory: true)
        return directory.appendingPathComponent(route.file)
    }

    private func hasCLI(_ name: String) -> Bool {
        let path = (environment["PATH"] ?? "").split(separator: ":").prefix(48).map(String.init)
        let roots = [home.appendingPathComponent(".local/bin").path, "/usr/local/bin", "/opt/homebrew/bin"] + path
        return roots.contains { root in
            guard root.hasPrefix("/") else { return false }
            let file = URL(fileURLWithPath: root).appendingPathComponent(name)
            var st = stat()
            return stat(file.path, &st) == 0 && st.st_mode & S_IFMT == S_IFREG && access(file.path, X_OK) == 0
        }
    }

    func detect(_ profile: MCPProfile, managed: Bool) -> Installed? {
        guard let identifier = Self.bundleIDs[profile] else { return nil }
        let app = applications[identifier]
        let bundle = app.flatMap { Bundle(url: $0) }
        let version = bundle?.infoDictionary?["CFBundleShortVersionString"] as? String
        let cli: Bool
        switch profile {
        case .codex:
            let embedded = app?.appendingPathComponent("Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
            cli = embedded.map { access($0.path, X_OK) == 0 } == true || hasCLI("codex")
        case .antigravity: cli = hasCLI("agy")
        case .workbuddy:
            let embedded = app?.appendingPathComponent("Contents/Resources/app.asar.unpacked/cli/bin/codebuddy")
            cli = embedded.map { access($0.path, X_OK) == 0 } == true || hasCLI("workbuddy")
        case .deepseek: cli = hasCLI("dsh")
        }
        let installed = bundle?.bundleIdentifier == identifier
        guard installed || cli || managed else { return nil }
        let supported: Bool
        switch profile {
        case .codex: supported = installed || cli
        case .workbuddy: supported = installed && (version?.hasPrefix("5.") == true)
        case .antigravity: supported = cli || (installed && version?.hasPrefix("2.") == true)
        case .deepseek: supported = installed && version == "0.2.2-rc.5"
        }
        return Installed(profile: profile, version: version, cli: cli, supported: supported,
                         running: running.contains(identifier), file: file(for: profile))
    }

    static func bridgeURL() throws -> URL {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/OneBoardMCP")
        guard let team = OneBoardNativeCodeSignatureVerifier.currentHostTeamID(),
              url.resolvingSymlinksInPath().path == url.standardizedFileURL.path, access(url.path, X_OK) == 0 else {
            throw ClientConfigError.unavailable
        }
        try OneBoardNativeCodeSignatureVerifier.verifyCodeSignature(at: url, expectedTeamID: team)
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = "anchor apple generic and identifier \"com.oneboard.mac.mcp\""
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else { throw ClientConfigError.unavailable }
        return url
    }
}
