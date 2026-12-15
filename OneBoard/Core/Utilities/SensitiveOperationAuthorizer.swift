import Foundation
import LocalAuthentication

public protocol SensitiveOperationAuthorizing: Sendable {
    func authorize(reason: String) async throws
}

public struct SensitiveOperationAuthorizer: SensitiveOperationAuthorizing {
    public init() {}
    public func authorize(reason: String) async throws {
        let context = LAContext()
        context.localizedCancelTitle = "取消"

        var evaluationError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &evaluationError) else {
            throw SensitiveOperationAuthorizationError.unavailable(
                evaluationError?.localizedDescription ?? "此 Mac 无法验证当前用户身份"
            )
        }

        do {
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let laError as LAError where [.userCancel, .appCancel, .systemCancel].contains(laError.code) {
            throw SensitiveOperationAuthorizationError.cancelled
        } catch {
            throw SensitiveOperationAuthorizationError.failed(error.localizedDescription)
        }
    }
}

public enum SensitiveOperationAuthorizationError: LocalizedError, Equatable, Sendable {
    case unavailable(String)
    case cancelled
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let message):
            return "无法使用 Touch ID 或登录密码验证身份：\(message)"
        case .cancelled:
            return "已取消身份验证"
        case .failed(let message):
            return "身份验证未通过：\(message)"
        }
    }
}
