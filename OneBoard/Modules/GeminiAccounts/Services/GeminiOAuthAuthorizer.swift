import AppKit
import CryptoKit
import Foundation
import Network
import Security

struct GeminiOAuthSession: Equatable, Sendable {
    let id: UUID
    let authorizationURL: URL
    let callbackURL: URL
}

struct GeminiOAuthAuthorizationResult: Equatable, Sendable {
    let email: String
    let credential: GeminiOAuthCredential
}

@MainActor
protocol GeminiOAuthAuthorizing: AnyObject {
    func beginAuthorization(loginHint: String?) async throws -> GeminiOAuthSession
    func waitForAuthorization(session: GeminiOAuthSession) async throws -> GeminiOAuthAuthorizationResult
    func cancel()
}

@MainActor
protocol GeminiOAuthBrowserOpening {
    func open(_ url: URL) -> Bool
}

struct SystemGeminiOAuthBrowserOpener: GeminiOAuthBrowserOpening {
    func open(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }
}

/// Google OAuth 2.0 桌面端授权（PKCE + localhost 回调），沿用开源 Gemini CLI 的官方公开客户端配置。
@MainActor
final class SystemGeminiOAuthAuthorizer: GeminiOAuthAuthorizing {
    nonisolated static let clientID = "681255809395-oo8ft2oprdrnp9e3aqf6av3hmdib135j.apps.googleusercontent.com"
    nonisolated static let clientSecret = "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"
    nonisolated static let authorizationEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    nonisolated static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!
    nonisolated static let userInfoEndpoint = URL(string: "https://www.googleapis.com/oauth2/v2/userinfo")!
    nonisolated static let scopes = [
        "https://www.googleapis.com/auth/cloud-platform",
        "https://www.googleapis.com/auth/userinfo.email",
        "https://www.googleapis.com/auth/userinfo.profile",
    ].joined(separator: " ")

    private struct PendingAuthorization {
        let session: GeminiOAuthSession
        let verifier: String
        let state: String
        var receivedCode: String?
        var continuation: CheckedContinuation<String, Error>?
    }

    private let session: URLSession
    private let callbackQueue = DispatchQueue(label: "com.oneboard.mac.gemini-oauth-callback")
    private var listener: NWListener?
    private var pending: PendingAuthorization?
    private var readinessContinuation: CheckedContinuation<UInt16, Error>?
    private var timeoutTask: Task<Void, Never>?

    init(session: URLSession = .shared) {
        self.session = session
    }

    func beginAuthorization(loginHint: String? = nil) async throws -> GeminiOAuthSession {
        cancel()

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: self?.callbackQueue ?? .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                Task { @MainActor [weak self] in
                    self?.handleCallback(data: data, connection: connection)
                }
            }
        }

        let port = try await waitUntilReady(listener)
        let verifier = try Self.randomToken()
        let state = try Self.randomToken()
        let callbackURL = URL(string: "http://127.0.0.1:\(port)/oauth2callback")!
        let authorizationURL = try buildAuthorizationURL(
            callbackURL: callbackURL,
            challenge: Self.codeChallenge(for: verifier),
            state: state,
            loginHint: loginHint
        )
        let oauthSession = GeminiOAuthSession(
            id: UUID(),
            authorizationURL: authorizationURL,
            callbackURL: callbackURL
        )
        pending = PendingAuthorization(
            session: oauthSession,
            verifier: verifier,
            state: state,
            receivedCode: nil,
            continuation: nil
        )
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(600))
            guard !Task.isCancelled else { return }
            self?.expire(sessionID: oauthSession.id)
        }
        return oauthSession
    }

    func waitForAuthorization(session oauthSession: GeminiOAuthSession) async throws -> GeminiOAuthAuthorizationResult {
        guard var current = pending, current.session.id == oauthSession.id else {
            throw GeminiAccountError.oauthSessionExpired
        }

        let code: String
        if let receivedCode = current.receivedCode {
            code = receivedCode
        } else {
            code = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    current.continuation = continuation
                    pending = current
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.cancel() }
            }
        }

        guard let latest = pending, latest.session.id == oauthSession.id else {
            throw GeminiAccountError.oauthSessionExpired
        }
        defer { finish() }
        return try await exchangeCode(code, pending: latest)
    }

    func cancel() {
        let continuation = pending?.continuation
        let readinessContinuation = readinessContinuation
        pending = nil
        self.readinessContinuation = nil
        listener?.cancel()
        listener = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        continuation?.resume(throwing: GeminiAccountError.oauthCancelled)
        readinessContinuation?.resume(throwing: GeminiAccountError.oauthCancelled)
    }

    private func finish() {
        pending = nil
        listener?.cancel()
        listener = nil
        timeoutTask?.cancel()
        timeoutTask = nil
    }

    private func expire(sessionID: UUID) {
        guard pending?.session.id == sessionID else { return }
        let continuation = pending?.continuation
        finish()
        continuation?.resume(throwing: GeminiAccountError.oauthSessionExpired)
    }

    private func waitUntilReady(_ listener: NWListener) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            readinessContinuation = continuation
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener else { return }
                    self.handleListenerState(state, listener: listener)
                }
            }
            listener.start(queue: callbackQueue)
        }
    }

    private func handleListenerState(_ state: NWListener.State, listener: NWListener) {
        guard let continuation = readinessContinuation else { return }
        switch state {
        case .ready:
            readinessContinuation = nil
            guard let port = listener.port?.rawValue else {
                continuation.resume(throwing: GeminiAccountError.oauthCallbackUnavailable)
                return
            }
            continuation.resume(returning: port)
        case .failed:
            readinessContinuation = nil
            continuation.resume(throwing: GeminiAccountError.oauthCallbackUnavailable)
        case .cancelled:
            readinessContinuation = nil
            continuation.resume(throwing: GeminiAccountError.oauthCancelled)
        default:
            break
        }
    }

    private func handleCallback(data: Data?, connection: NWConnection) {
        guard let data,
              let request = String(data: data, encoding: .utf8),
              let requestLine = request.components(separatedBy: "\r\n").first else {
            respond(connection, status: "400 Bad Request", body: "Invalid request")
            return
        }
        let components = requestLine.split(separator: " ")
        guard components.count >= 2,
              let url = URL(string: "http://127.0.0.1\(components[1])"),
              url.path == "/oauth2callback",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            respond(connection, status: "404 Not Found", body: "Not Found")
            return
        }

        var values: [String: String] = [:]
        for item in query where values[item.name] == nil {
            values[item.name] = item.value ?? ""
        }
        guard var current = pending, values["state"] == current.state else {
            respond(connection, status: "400 Bad Request", body: "State mismatch")
            return
        }
        if let error = values["error"], !error.isEmpty {
            respond(connection, status: "400 Bad Request", body: "Authorization failed")
            current.continuation?.resume(throwing: GeminiAccountError.oauthAuthorizationFailed(error))
            finish()
            return
        }
        guard let code = values["code"], !code.isEmpty else {
            respond(connection, status: "400 Bad Request", body: "Missing code")
            return
        }

        respond(
            connection,
            status: "200 OK",
            body: """
            <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>授权成功</title></head>
            <body style="font-family:-apple-system;padding:48px;text-align:center"><h1>Gemini 授权成功</h1><p>可以关闭此页面并返回 OneBoard。</p></body></html>
            """,
            contentType: "text/html; charset=utf-8"
        )
        if let continuation = current.continuation {
            current.continuation = nil
            pending = current
            continuation.resume(returning: code)
        } else {
            current.receivedCode = code
            pending = current
        }
    }

    private func respond(
        _ connection: NWConnection,
        status: String,
        body: String,
        contentType: String = "text/plain; charset=utf-8"
    ) {
        let bodyData = Data(body.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(bodyData)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func buildAuthorizationURL(
        callbackURL: URL,
        challenge: String,
        state: String,
        loginHint: String?
    ) throws -> URL {
        var components = URLComponents(url: Self.authorizationEndpoint, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "redirect_uri", value: callbackURL.absoluteString),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
        ]
        if let hint = GeminiAccountProfile.clean(loginHint) {
            items.append(URLQueryItem(name: "login_hint", value: hint))
        }
        components.queryItems = items
        guard let result = components.url else { throw GeminiAccountError.oauthInvalidResponse }
        return result
    }

    private func exchangeCode(_ code: String, pending: PendingAuthorization) async throws -> GeminiOAuthAuthorizationResult {
        var request = URLRequest(url: Self.tokenEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "redirect_uri", value: pending.session.callbackURL.absoluteString),
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "client_secret", value: Self.clientSecret),
            URLQueryItem(name: "code_verifier", value: pending.verifier),
        ]
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw GeminiAccountError.oauthTokenExchangeFailed("未收到有效 HTTP 响应")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let reason = Self.extractErrorDetail(from: data) ?? "HTTP \(httpResponse.statusCode)"
            throw GeminiAccountError.oauthTokenExchangeFailed(reason)
        }
        let tokenResponse = try JSONDecoder().decode(GoogleTokenResponse.self, from: data)
        guard !tokenResponse.accessToken.isEmpty else {
            throw GeminiAccountError.oauthInvalidResponse
        }
        let expiresIn = tokenResponse.expiresIn ?? 3600
        let credential = GeminiOAuthCredential(
            accessToken: tokenResponse.accessToken,
            refreshToken: tokenResponse.refreshToken,
            idToken: tokenResponse.idToken,
            tokenType: tokenResponse.tokenType ?? "Bearer",
            scope: tokenResponse.scope,
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
        let resolvedEmail: String?
        if let tokenEmail = credential.emailFromIDToken {
            resolvedEmail = tokenEmail
        } else {
            resolvedEmail = try? await GeminiAccountStatusService(session: session).fetchUserEmail(accessToken: credential.accessToken)
        }
        guard let email = GeminiAccountProfile.clean(resolvedEmail) else {
            throw GeminiAccountError.oauthInvalidResponse
        }
        return GeminiOAuthAuthorizationResult(email: email, credential: credential)
    }

    private static func extractErrorDetail(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let desc = root["error_description"] as? String, !desc.isEmpty { return String(desc.prefix(200)) }
        if let err = root["error"] as? String, !err.isEmpty { return String(err.prefix(200)) }
        return nil
    }

    private static func randomToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw GeminiAccountError.oauthCallbackUnavailable
        }
        return Data(bytes).geminiBase64URLEncodedString()
    }

    private static func codeChallenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).geminiBase64URLEncodedString()
    }
}

private struct GoogleTokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let idToken: String?
    let tokenType: String?
    let scope: String?
    let expiresIn: Double?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case idToken = "id_token"
        case tokenType = "token_type"
        case scope
        case expiresIn = "expires_in"
    }
}

private extension Data {
    func geminiBase64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
