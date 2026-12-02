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
        let result = ProcessRunner.run(
            executablePath: launchPath,
            arguments: arguments,
            timeout: 15
        )
        return GatewayCommandResult(
            standardOutput: result.stdoutString,
            standardError: result.stderrString,
            terminationStatus: result.exitCode
        )
    }
}
