import Foundation

/// 只保留调用方可以看到的错误。插件自定义消息、原始输入和系统路径不跨过边界。
public struct AutomationFailure: Error, Equatable, Sendable {
    public enum Code: String, Sendable {
        case invalidInput = "INVALID_INPUT", denied = "DENIED", permissionRequired = "PERMISSION_REQUIRED"
        case pluginDisabled = "PLUGIN_DISABLED", conflict = "CONFLICT", busy = "BUSY"
        case cancelled = "CANCELLED", timeout = "TIMEOUT", outcomeUnknown = "OUTCOME_UNKNOWN"
    }

    public let code: Code
    public let line: Int?
    public let column: Int?

    public init(_ code: Code, line: Int? = nil, column: Int? = nil) {
        self.code = code
        self.line = line
        self.column = column
    }
}

struct AutomationTool: Sendable {
    struct Descriptor: Decodable, Sendable {
        let name, actionId, providerId, scope, risk, minHostVersion, minProviderVersion, execution: String
        let requiredPlugin: String?
        let write: Bool
        let contractVersion, timeoutMs: Int
    }

    let descriptor: Descriptor
    /// 目录只向传输层交付公开字段，不包含插件路径和宿主权限。
    let card: Data

    func accepts(_ manifest: OneBoardPluginManifest, known: Set<String>) -> Bool {
        guard manifest.id == descriptor.providerId, manifest.kind == .nativeBundle,
              manifest.pluginApiVersion == OneBoardPluginAPIVersion,
              let declared = manifest.automation, declared.contractVersion == descriptor.contractVersion,
              declared.actions.count <= known.count, declared.actions.contains(descriptor.actionId),
              Set(declared.actions).count == declared.actions.count, Set(declared.actions).isSubset(of: known),
              !InstalledPluginStore.isVersion(descriptor.minProviderVersion, newerThan: manifest.version)
        else { return false }
        return true
    }
}

struct AutomationContract: Sendable {
    typealias Object = [String: Any]
    struct Prepared: Sendable {
        let request: String
        let digest: String
    }

    let tools: [AutomationTool]
    let frameLimit: Int
    let bridge: CoreRustBridge

    @concurrent
    static func load() async throws -> Self {
        let bridge = try CoreRustBridge.bundledAutomation()
        let catalog = try bridge.automation(Data(#"{"op":"catalog"}"#.utf8))
        guard let object = try JSONSerialization.jsonObject(with: catalog) as? Object,
              let items = object["tools"] as? [Object], let limit = object["frameLimit"] as? Int,
              limit == 256 * 1024,
              let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else {
            throw AutomationFailure(.denied)
        }
        var names = Set<String>(), actions = Set<String>()
        var tools: [AutomationTool] = []
        for item in items {
            let data = try JSONSerialization.data(withJSONObject: item)
            let d = try JSONDecoder().decode(AutomationTool.Descriptor.self, from: data)
            guard names.insert(d.name).inserted, actions.insert(d.actionId).inserted,
                  d.contractVersion == 1, (1...10_000).contains(d.timeoutMs),
                  ["safe", "confirm", "high"].contains(d.risk),
                  d.execution == (d.providerId == "host" ? "host" : "signedNative") else {
                throw AutomationFailure(.denied)
            }
            guard !InstalledPluginStore.isVersion(d.minHostVersion, newerThan: version) else { continue }
            let card = item.filter { ["name", "description", "inputSchema", "outputSchema"].contains($0.key) }
            tools.append(AutomationTool(descriptor: d, card: try JSONSerialization.data(withJSONObject: card)))
        }
        return Self(tools: tools.sorted { $0.descriptor.name < $1.descriptor.name }, frameLimit: limit, bridge: bridge)
    }

    private func call(_ operation: String, _ name: String, _ value: Object) throws -> Object {
        let data = try JSONSerialization.data(withJSONObject: ["op": operation, "name": name, "value": value],
                                              options: .withoutEscapingSlashes)
        guard let result = try JSONSerialization.jsonObject(with: bridge.automation(data)) as? Object else {
            throw AutomationFailure(.denied)
        }
        return result
    }

    @concurrent
    func prepare(_ tool: AutomationTool, arguments: Data, subject: UUID, domain: UUID) async throws -> Prepared {
        guard arguments.count <= frameLimit,
              let raw = try? JSONSerialization.jsonObject(with: arguments) as? Object else {
            throw AutomationFailure(.invalidInput)
        }
        let d = tool.descriptor
        let normalized = try call("normalize", d.name, raw)
        guard let args = normalized["args"] as? Object, let digest = normalized["digest"] as? String else {
            throw AutomationFailure(.invalidInput)
        }
        let envelope: Object = ["actionID": d.actionId, "contractVersion": d.contractVersion,
                                "subject": subject.uuidString, "domain": domain.uuidString,
                                "digest": digest, "arguments": args]
        let data = try JSONSerialization.data(withJSONObject: envelope, options: .withoutEscapingSlashes)
        guard data.count <= frameLimit else { throw AutomationFailure(.invalidInput) }
        return Prepared(request: String(decoding: data, as: UTF8.self), digest: digest)
    }

    @concurrent
    func validate(_ response: String, for tool: AutomationTool) async throws -> Data {
        guard response.utf8.count <= frameLimit,
              let reply = try? JSONSerialization.jsonObject(with: Data(response.utf8)) as? Object else {
            throw AutomationFailure(.denied)
        }
        if let error = reply["error"] as? String {
            guard let code = AutomationFailure.Code(rawValue: error) else { throw AutomationFailure(.denied) }
            if tool.descriptor.actionId == "text.format_json", code == .invalidInput,
               let line = reply["line"] as? Int, let column = reply["column"] as? Int,
               (1...65_536).contains(line), (0...65_536).contains(column) {
                throw AutomationFailure(code, line: line, column: column)
            }
            throw AutomationFailure(code)
        }
        guard reply.count == 1, let result = reply["result"] as? Object,
              try call("check", tool.descriptor.name, result)["valid"] as? Bool == true else {
            throw AutomationFailure(.denied)
        }
        return try JSONSerialization.data(withJSONObject: result, options: .withoutEscapingSlashes)
    }
}
