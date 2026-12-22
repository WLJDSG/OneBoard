import AppKit
import Combine
import Foundation
import OneBoardMCPTransport

public struct ToolClient: Identifiable, Sendable {
    public var id: String { installation.profile.rawValue }
    public var title: String { installation.profile.title }
    public var version: String? { installation.version }
    public var cli: Bool { installation.cli }
    public var running: Bool { installation.running }
    public var canUndo: Bool { snapshot?.canUndo == true }
    public var managed: Bool { snapshot?.managed == true }
    public var interrupted: Bool { snapshot?.interrupted == true }
    public var marker: UUID? { snapshot?.marker }
    public let state: ClientSetupState
    let installation: MCPClientDiscovery.Installed
    let snapshot: MCPClientConfiguration.Snapshot?
    let snippet: String?

    public var canCopy: Bool { snippet != nil }
    public func matches(_ client: AccessClient) -> Bool {
        marker != nil && client.entry == marker && client.profile == title
    }
}

@MainActor public final class ToolClientManager: ObservableObject {
    public static let shared = ToolClientManager()
    @Published public private(set) var clients: [ToolClient] = []
    @Published public private(set) var busy = false
    @Published public private(set) var message: String?
    private var rescan = false

    public func refresh() { perform(nil, for: nil) }

    public func refreshIfRelevant(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier, MCPClientDiscovery.bundleIDs.values.contains(id) else { return }
        perform(nil, for: nil, keepMessage: true)
    }

    public func apply(_ action: ClientSetupAction, to client: ToolClient) {
        perform(action, for: client)
    }

    public static func hasConfiguredClient(in rows: [ToolClient]) -> Bool {
        rows.contains { $0.managed && [.current, .stale, .interrupted].contains($0.state) }
    }

    public func copy(_ client: ToolClient) {
        guard let snippet = client.snippet else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(snippet, forType: .string) {
            ToolAccessController.shared.setEnabled(true)
            message = L10n.tr("已复制 OneBoard 配置。请在客户端的 MCP 设置中添加服务。")
        }
    }

    private func perform(_ action: ClientSetupAction?, for client: ToolClient?, keepMessage: Bool = false) {
        guard !busy else { if action == nil { rescan = true }; return }
        let discovery = MCPClientDiscovery.local()
        busy = true
        if !keepMessage { message = nil }
        Task {
            do {
                clients = try await Self.load(discovery, action: action, client: client)
                let anyConfigured = Self.hasConfiguredClient(in: clients)
                if let action, let client {
                    ToolAccessController.shared.revokeMatching(client.matches)
                    switch action {
                    case .configure:
                        ToolAccessController.shared.setEnabled(true)
                        message = L10n.format("已完成 %@ 一键配置，后续无需再配置；如客户端已打开，刷新 MCP 服务即可生效。", client.title)
                    case .remove:
                        if !anyConfigured { ToolAccessController.shared.setEnabled(false) }
                        message = L10n.format("已移除 %@ 中的 OneBoard 配置。", client.title)
                    case .restore:
                        if !anyConfigured { ToolAccessController.shared.setEnabled(false) }
                        message = L10n.format("已还原 %@ 上一次变更前的配置。", client.title)
                    }
                } else if anyConfigured && !ToolAccessController.shared.enabled {
                    ToolAccessController.shared.setEnabled(true)
                }
            } catch {
                switch error {
                case ClientConfigError.changed, ClientConfigError.conflict:
                    message = L10n.tr("配置已变更，请重新检测。已保留现有内容。")
                case ClientConfigError.interrupted:
                    message = L10n.tr("配置写入中断，请重新检测并核对还原选项。")
                case ClientConfigError.unavailable:
                    message = L10n.tr("无法验证本机桥接程序，请检查 OneBoard 安装。")
                default:
                    message = L10n.tr("无法安全更新配置，请检查文件格式和写入权限。")
                }
                if action != nil, let refreshed = try? await Self.load(discovery, action: nil, client: nil) {
                    clients = refreshed
                }
            }
            busy = false
            if rescan { rescan = false; perform(nil, for: nil, keepMessage: true) }
        }
    }

    @concurrent private static func load(_ discovery: MCPClientDiscovery, action: ClientSetupAction?,
                                         client: ToolClient?) async throws -> [ToolClient] {
        guard ResourceManager.shared.memory.pressureLevel != .critical else { throw AutomationFailure(.busy) }
        let bridge = try CoreRustBridge.bundledAutomation()
        let directory = MCPPrivateFiles.home
        let executable = try? MCPClientDiscovery.bridgeURL()
        let command = executable?.path ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/OneBoardMCP").path
        var rows: [ToolClient] = []
        for profile in MCPProfile.allCases {
            try Task.checkCancellation()
            let file = directory.appendingPathComponent(profile.rawValue + ".json")
            let receipt = FileManager.default.fileExists(atPath: file.path)
            guard let installation = discovery.detect(profile, managed: receipt) else {
                if profile == client?.installation.profile { throw ClientConfigError.changed }
                continue
            }
            let disk = MCPConfigDisk(home: discovery.home, file: installation.file, profile: profile)
            let config = MCPClientConfiguration(profile: profile, disk: disk, directory: directory, bridge: bridge, command: command)
            if let action, let client, profile == client.installation.profile {
                guard client.installation.file == installation.file, let snapshot = client.snapshot,
                      snapshot.file == disk.file else {
                    throw ClientConfigError.changed
                }
                if action == .configure, !installation.supported || executable == nil { throw ClientConfigError.unavailable }
                try config.apply(action, expected: snapshot.fingerprint)
            }
            var snapshot: MCPClientConfiguration.Snapshot?
            let state: ClientSetupState
            do {
                let view = try config.inspect()
                snapshot = view
                if executable == nil { state = .unavailable }
                else if !installation.supported && [.missing, .stale].contains(view.state) { state = .unsupported }
                else { state = view.state }
            } catch ClientConfigError.tooLarge { state = .tooLarge }
            catch ClientConfigError.conflict { state = .conflict }
            catch ClientConfigError.interrupted { state = .interrupted }
            catch { state = .unsafe }
            var snippet: String?
            if state == .unsupported, executable != nil {
                let blank = MCPConfigDisk.Image(data: nil, mode: 0o600)
                snippet = try? config.plan(blank, owner: nil, marker: UUID(), action: .configure).patch?.insert
            }
            rows.append(ToolClient(state: state, installation: installation, snapshot: snapshot, snippet: snippet))
        }
        return rows
    }
}
