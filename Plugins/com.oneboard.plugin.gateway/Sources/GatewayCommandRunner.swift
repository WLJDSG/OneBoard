import Foundation

struct GatewayCommandResult: Equatable, Sendable {
    var standardOutput: String
    var standardError: String
    var terminationStatus: Int32
}

protocol GatewayCommandRunning {
    func run(_ launchPath: String, arguments: [String]) throws -> GatewayCommandResult
}

struct ProcessGatewayCommandRunner: GatewayCommandRunning {
    func run(_ launchPath: String, arguments: [String]) throws -> GatewayCommandResult {
        let result = PluginProcessRunner.run(
            executablePath: launchPath,
            arguments: arguments,
            timeout: 15
        )
        return GatewayCommandResult(
            standardOutput: String(data: result.stdoutData, encoding: .utf8) ?? "",
            standardError: String(data: result.stderrData, encoding: .utf8) ?? "",
            terminationStatus: result.exitCode
        )
    }
}
