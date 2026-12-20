import Foundation

struct CloudflareAccount: Codable, Hashable, Sendable {
    let id: String
    let name: String
}

struct CloudflareReadiness: Sendable {
    enum RelayStatus: Sendable {
        case activationRequired, subscriptionSeen, unverified
    }
    let workerSubdomain: String?
    let relayStatus: RelayStatus
}

private struct APIResponse<Payload: Decodable>: Decodable {
    let success: Bool
    let result: Payload?
}

private struct AccessResponse: Decodable {
    let access_token: String
    let token_type: String
    let expires_in: Int
}

/// Confined to one browser authorization generation. No general purpose URLs, cached
/// authentication, automatic redirects or billing write endpoints.
actor CloudflareTransport {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let session: URLSession
    private var bearer: String?
    private var expiresAt = ContinuousClock.now
    private var permitted = Set<CloudflareAccount>()
    private var cancelled = false

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    func invalidate() {
        cancelled = true
        bearer = nil
        permitted.removeAll()
        session.invalidateAndCancel()
    }

    private func exchange(_ request: URLRequest, limit: Int = 512 * 1024) async throws -> Data {
        guard !cancelled else { throw CloudflareSetupError.cancelled }
        try Task.checkCancellation()
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode else {
                bytes.task.cancel()
                throw CloudflareSetupError.invalidResponse
            }
            guard (200...299).contains(status), response.expectedContentLength <= limit else {
                bytes.task.cancel()
                switch status {
                case 401: throw CloudflareSetupError.authorizationRequired
                case 402: throw CloudflareSetupError.activationRequired
                case 403: throw CloudflareSetupError.insufficientScope
                case 409, 412: throw CloudflareSetupError.scriptConflict
                default: throw CloudflareSetupError.unavailable
                }
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else {
                    bytes.task.cancel()
                    throw CloudflareSetupError.invalidResponse
                }
                data.append(byte)
            }
            guard !cancelled && !Task.isCancelled else { throw CloudflareSetupError.cancelled }
            return data
        } catch let error as CloudflareSetupError {
            throw error
        } catch {
            throw CloudflareSetupError.unavailable
        }
    }

    func authorize(_ body: Data) async throws -> [CloudflareAccount] {
        guard let url = URL(string: "https://dash.cloudflare.com/oauth2/token") else {
            throw CloudflareSetupError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let data = try await exchange(request, limit: 16_384)
        guard let access = try? JSONDecoder().decode(AccessResponse.self, from: data),
              access.token_type.lowercased() == "bearer", access.expires_in > 10,
              !access.access_token.isEmpty, access.access_token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw CloudflareSetupError.invalidResponse
        }
        // Never request offline_access or retain a refresh token. Limit the setup grant locally to ten minutes.
        bearer = access.access_token
        expiresAt = ContinuousClock.now.advanced(by: .seconds(min(access.expires_in - 10, 600)))
        let accounts: [CloudflareAccount] = try await api("/accounts?per_page=50")
        permitted = Set(accounts.filter { $0.id.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil })
        guard !permitted.isEmpty else { throw CloudflareSetupError.invalidAccount }
        return accounts.filter(permitted.contains)
    }

    private func api<Payload: Decodable>(
        _ path: String, method: String = "GET", body: Data? = nil, type: String = "application/json"
    ) async throws -> Payload {
        guard let bearer, ContinuousClock.now < expiresAt else {
            invalidate()
            throw CloudflareSetupError.authorizationExpired
        }
        guard let url = URL(string: "https://api.cloudflare.com/client/v4" + path) else {
            throw CloudflareSetupError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let data = try await exchange(request)
        guard let response = try? JSONDecoder().decode(APIResponse<Payload>.self, from: data),
              response.success, let result = response.result else {
            throw CloudflareSetupError.invalidResponse
        }
        return result
    }

    private struct Subdomain: Decodable { let subdomain: String? }
    private struct Subscription: Decodable {
        struct Plan: Decodable { let public_name: String?; let id: String? }
        let state: String?
        let rate_plan: Plan?
    }

    private func workerDomain(_ account: CloudflareAccount) async throws -> String? {
        guard permitted.contains(account) else { throw CloudflareSetupError.invalidAccount }
        let result: Subdomain = try await api("/accounts/" + account.id + "/workers/subdomain")
        guard let label = result.subdomain, !label.isEmpty else { return nil }
        guard label.range(of: #"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$"#, options: .regularExpression) != nil else {
            throw CloudflareSetupError.invalidResponse
        }
        return label
    }

    func inspect(account: CloudflareAccount) async throws -> CloudflareReadiness {
        guard permitted.contains(account) else { throw CloudflareSetupError.invalidAccount }
        let subdomain = try? await workerDomain(account)
        let status: CloudflareReadiness.RelayStatus
        do {
            let subscriptions: [Subscription] = try await api("/accounts/" + account.id + "/subscriptions")
            let matching = subscriptions.filter { item in
                let labels = [item.rate_plan?.id, item.rate_plan?.public_name].compactMap { $0?.lowercased() }
                return labels.contains { ["cloudflare realtime", "cloudflare calls", "realtime", "calls"].contains($0) }
            }
            if matching.contains(where: { $0.state == "active" }) {
                status = .subscriptionSeen
            } else if subscriptions.isEmpty || (!matching.isEmpty && matching.allSatisfy({ $0.state == "inactive" })) {
                status = .activationRequired
            } else {
                status = .unverified
            }
        } catch CloudflareSetupError.activationRequired {
            status = .activationRequired
        } catch CloudflareSetupError.insufficientScope {
            status = .unverified
        } catch CloudflareSetupError.unavailable {
            status = .unverified
        }
        return CloudflareReadiness(workerSubdomain: subdomain, relayStatus: status)
    }

    private struct Created: Decodable { let name: String; let id: String }
    private struct Uploaded: Decodable { let id: String }
    private struct Enabled: Decodable { let enabled: Bool }
    private struct Health: Decodable { let version: Int }

    /// Create with POST first so a preexisting script is never adopted by blind PUT or a retry.
    func deploy(_ package: InvitationPackage, account: CloudflareAccount) async throws -> URL {
        guard let domain = try await workerDomain(account), account.id == package.accountID else {
            throw CloudflareSetupError.noSubdomain
        }
        let workers = "/accounts/" + account.id + "/workers"
        let name = package.scriptName
        let record = try JSONEncoder().encode(["name": name])
        let endpoint = workers + "/scripts/" + name
        do {
            let created: Created = try await api(workers + "/workers", method: "POST", body: record)
            guard created.name == name, (16...64).contains(created.id.utf8.count),
                  created.id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) || $0 == 45 }) else {
                throw CloudflareSetupError.scriptConflict
            }
            // Re-read the stable ID before the legacy multipart upload required for DO migrations.
            let inspected: Created = try await api(workers + "/workers/" + created.id)
            guard inspected.id == created.id && inspected.name == name else {
                throw CloudflareSetupError.scriptConflict
            }
            let _: Uploaded = try await api(endpoint, method: "PUT", body: package.body, type: package.contentType)
            let enabled: Enabled = try await api(endpoint + "/subdomain", method: "POST",
                                                body: Data(#"{"enabled":true,"previews_enabled":false}"#.utf8))
            guard enabled.enabled, let base = URL(string: "https://" + name + "." + domain + ".workers.dev") else {
                throw CloudflareSetupError.invalidResponse
            }
            // Never forward the Cloudflare management header to the new Worker.
            let data = try await exchange(URLRequest(url: base.appendingPathComponent("v1/health")), limit: 1024)
            guard try JSONDecoder().decode(Health.self, from: data).version == 1 else {
                throw CloudflareSetupError.invalidResponse
            }
            return base
        } catch CloudflareSetupError.scriptConflict {
            throw CloudflareSetupError.scriptConflict
        } catch {
            // A POST may have succeeded even after a transport failure. No implicit retry or resource deletion.
            throw CloudflareSetupError.deploymentUnconfirmed(name)
        }
    }
}
