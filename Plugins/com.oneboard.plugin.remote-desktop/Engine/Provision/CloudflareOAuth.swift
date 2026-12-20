import AppKit
import AuthenticationServices
import CryptoKit
import Foundation

struct CloudflareOAuthConfiguration: Sendable {
    let clientID: String
    let callback: URL
    let scopes: [String]
    let templateSHA256: String?
}

enum CloudflareSetupError: Error, Equatable {
    case notConfigured, invalidCallback, authorizationExpired, cancelled, busy
    case invalidResponse, authorizationRequired, insufficientScope, activationRequired
    case unavailable, invalidAccount, noSubdomain, approvalRequired, templateRejected
    case scriptConflict, deploymentUnconfirmed(String)
}

/// A single-use request. No authorization code, verifier or access token is persisted.
struct CloudflareAuthorization: Sendable {
    let configuration: CloudflareOAuthConfiguration
    let host: String
    let state: String
    let verifier: String
    let url: URL

    private static func random() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { encode(Data($0)) }
    }

    private static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init(_ configuration: CloudflareOAuthConfiguration) throws {
        let redirect = configuration.callback
        guard configuration.clientID.range(of: #"^[A-Za-z0-9_-]{8,128}$"#, options: .regularExpression) != nil,
              redirect.scheme == "https", let host = redirect.host, host.contains("."),
              host == host.lowercased(), redirect.user == nil, redirect.password == nil, redirect.port == nil,
              redirect.path.hasPrefix("/"), !redirect.path.contains(".."), !redirect.path.contains("%"),
              redirect.query == nil, redirect.fragment == nil,
              redirect.absoluteString == "https://" + host + redirect.path,
              (1...16).contains(configuration.scopes.count),
              configuration.scopes.allSatisfy({ scope in
                  scope.range(of: #"^[a-z0-9_.-]{1,128}$"#, options: .regularExpression) != nil &&
                      !["offline", "offline_access", "openid"].contains(scope)
              }) else { throw CloudflareSetupError.notConfigured }
        self.configuration = configuration
        self.host = host
        state = Self.random()
        verifier = Self.random()
        let challenge = Self.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "dash.cloudflare.com"
        parts.path = "/oauth2/auth"
        parts.queryItems = [
            .init(name: "client_id", value: configuration.clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: redirect.absoluteString),
            .init(name: "scope", value: configuration.scopes.joined(separator: " ")),
            .init(name: "state", value: state),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge)
        ]
        guard let request = parts.url else { throw CloudflareSetupError.notConfigured }
        url = request
    }

    func exchangeBody(for response: URL) throws -> Data {
        guard response.absoluteString.utf8.count < 8192, response.fragment == nil,
              var parts = URLComponents(url: response, resolvingAgainstBaseURL: false),
              let query = parts.queryItems else { throw CloudflareSetupError.invalidCallback }
        parts.query = nil
        let states = query.filter { $0.name == "state" }
        let codes = query.filter { $0.name == "code" }
        guard parts.url?.absoluteString == configuration.callback.absoluteString,
              states.count == 1, states[0].value == state, !query.contains(where: { $0.name == "error" }),
              codes.count == 1, let code = codes[0].value, !code.isEmpty else {
            throw CloudflareSetupError.invalidCallback
        }
        let parameters = [
            ("grant_type", "authorization_code"), ("client_id", configuration.clientID),
            ("code", code), ("code_verifier", verifier), ("redirect_uri", configuration.callback.absoluteString)
        ]
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return Data(try parameters.map { name, value -> String in
            guard let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) else {
                throw CloudflareSetupError.invalidCallback
            }
            return name + "=" + encoded
        }.joined(separator: "&").utf8)
    }
}

@MainActor
final class CloudflareBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let anchor: NSWindow
    private var browser: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<URL, Error>?
    private var timeout: Task<Void, Never>?

    init(_ anchor: NSWindow) {
        self.anchor = anchor
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor }

    func start(_ request: CloudflareAuthorization) async throws -> URL {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let callback = ASWebAuthenticationSession.Callback.https(
                    host: request.host, path: request.configuration.callback.path
                )
                let session = ASWebAuthenticationSession(url: request.url, callback: callback) { [weak self] url, error in
                    let result = error == nil ? url : nil
                    Task { @MainActor in
                        guard let result else { self?.cancel(); return }
                        self?.finish(.success(result))
                    }
                }
                browser = session
                session.presentationContextProvider = self
                guard session.start() else { cancel(); return }
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(180)) } catch { return }
                    self?.finish(.failure(CloudflareSetupError.authorizationExpired))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
    }

    func cancel() {
        finish(.failure(CloudflareSetupError.cancelled))
    }

    private func finish(_ outcome: Result<URL, Error>) {
        guard let pending = continuation else { return }
        continuation = nil
        timeout?.cancel()
        timeout = nil
        if case .failure = outcome { browser?.cancel() }
        browser = nil
        pending.resume(with: outcome)
    }
}
