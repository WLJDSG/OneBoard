import Foundation
import XCTest
@testable import OneBoardKit

@MainActor
final class GeminiAccountTests: XCTestCase {
    override func tearDown() {
        GeminiMockURLProtocol.handler = nil
        super.tearDown()
    }

    func testCLICredentialsEncodeDecodeAndJWTExtraction() throws {
        let idToken = makeJWT(["email": "user@example.com"])
        let expiry = Date(timeIntervalSince1970: 1_800_000_000)
        let original = GeminiOAuthCredential(
            accessToken: "ya29.test-access",
            refreshToken: "1//test-refresh",
            idToken: idToken,
            tokenType: "Bearer",
            scope: "openid email",
            expiresAt: expiry
        )

        let data = try original.encodedCLICredentialsData()
        let decoded = try GeminiOAuthCredential.decodeCLICredentials(from: data)

        XCTAssertEqual(decoded.accessToken, original.accessToken)
        XCTAssertEqual(decoded.refreshToken, original.refreshToken)
        XCTAssertEqual(decoded.idToken, original.idToken)
        XCTAssertEqual(decoded.emailFromIDToken, "user@example.com")
        XCTAssertEqual(decoded.expiresAt.timeIntervalSince1970, expiry.timeIntervalSince1970, accuracy: 1)
    }

    func testParseCodeAssistMetadataHandlesStringAndObjectProjectAndPrefersPaidTier() throws {
        let stringProjectPayload = try JSONSerialization.data(withJSONObject: [
            "cloudaicompanionProject": "proj-alpha-123",
            "currentTier": ["id": "free-tier", "name": "Gemini Code Assist Free"],
            "paidTier": ["id": "g1-pro-tier", "name": "Google AI Pro"],
        ])
        let meta1 = GeminiAccountStatusService.parseCodeAssistMetadata(stringProjectPayload)
        XCTAssertEqual(meta1.projectID, "proj-alpha-123")
        XCTAssertEqual(meta1.tierID, "g1-pro-tier")
        XCTAssertEqual(meta1.tierName, "Google AI Pro")

        let objectProjectPayload = try JSONSerialization.data(withJSONObject: [
            "cloudaicompanionProject": ["id": "proj-beta-456"],
            "currentTier": ["id": "standard-tier", "name": "Standard"],
        ])
        let meta2 = GeminiAccountStatusService.parseCodeAssistMetadata(objectProjectPayload)
        XCTAssertEqual(meta2.projectID, "proj-beta-456")
        XCTAssertEqual(meta2.tierID, "standard-tier")
        XCTAssertEqual(meta2.tierName, "Standard")
    }

    func testParseQuotaBucketsDeduplicatesConservativelyAndSortsProBeforeFlash() throws {
        let payload = try JSONSerialization.data(withJSONObject: [
            "buckets": [
                [
                    "modelId": "gemini-2.5-flash",
                    "tokenType": "REQUESTS",
                    "remainingFraction": 0.92,
                    "resetTime": "2026-11-28T06:00:00Z",
                ],
                [
                    "modelId": "gemini-2.5-pro",
                    "tokenType": "REQUESTS",
                    "remainingFraction": 0.80,
                    "resetTime": "2026-11-28T05:00:00.500Z",
                ],
                [
                    "modelId": "gemini-2.5-pro",
                    "tokenType": "TOKENS",
                    "remainingFraction": 0.45,
                    "resetTime": "2026-11-28T04:00:00Z",
                ],
                [
                    "modelId": "gemini-2.5-flash-lite",
                    "remainingFraction": 1.2,
                ],
            ],
        ])

        let buckets = try GeminiAccountStatusService.parseQuotaBuckets(payload)
        XCTAssertEqual(buckets.map(\.modelID), ["gemini-2.5-pro", "gemini-2.5-flash", "gemini-2.5-flash-lite"])
        XCTAssertEqual(buckets[0].remainingPercent, 45)
        XCTAssertEqual(buckets[0].displayModelName, "Gemini 2.5 Pro")
        XCTAssertNotNil(buckets[0].resetAt)
        XCTAssertEqual(buckets[1].remainingPercent, 92)
        XCTAssertEqual(buckets[2].remainingPercent, 100)
    }

    func testStatusServiceRefreshesExpiredTokenAndFetchesQuota() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var requestedURLs: [String] = []

        GeminiMockURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            requestedURLs.append(url.absoluteString)
            switch url.absoluteString {
            case "https://oauth2.googleapis.com/token":
                let data = try JSONSerialization.data(withJSONObject: [
                    "access_token": "ya29.fresh-token",
                    "expires_in": 3600,
                ])
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
            case "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist":
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ya29.fresh-token")
                let data = try JSONSerialization.data(withJSONObject: [
                    "cloudaicompanionProject": "demo-project",
                    "paidTier": ["id": "g1-ultra-tier", "name": "Google AI Ultra"],
                ])
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
            case "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota":
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ya29.fresh-token")
                let data = try JSONSerialization.data(withJSONObject: [
                    "buckets": [
                        [
                            "modelId": "gemini-2.5-pro",
                            "remainingFraction": 0.76,
                            "resetTime": "2026-11-28T05:00:00Z",
                        ],
                    ],
                ])
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
            default:
                throw URLError(.badURL)
            }
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GeminiMockURLProtocol.self]
        let service = GeminiAccountStatusService(session: URLSession(configuration: config), now: { now })
        let expired = GeminiOAuthCredential(
            accessToken: "ya29.expired",
            refreshToken: "1//keep-this-refresh",
            idToken: makeJWT(["email": "pro@example.com"]),
            tokenType: "Bearer",
            scope: nil,
            expiresAt: now.addingTimeInterval(-60)
        )

        let result = try await service.refreshStatus(credential: expired, cachedProjectID: nil)
        XCTAssertEqual(requestedURLs, [
            "https://oauth2.googleapis.com/token",
            "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist",
            "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota",
        ])
        XCTAssertEqual(result.projectID, "demo-project")
        XCTAssertEqual(result.tierName, "Google AI Ultra")
        XCTAssertEqual(result.refreshedCredential?.accessToken, "ya29.fresh-token")
        XCTAssertEqual(result.refreshedCredential?.refreshToken, "1//keep-this-refresh")
        XCTAssertEqual(result.status.buckets.count, 1)
        XCTAssertEqual(result.status.buckets.first?.remainingPercent, 76)
    }

    func testOAuthFlowUsesPKCELoopbackCallbackAndFallsBackToUserInfoForEmail() async throws {
        GeminiMockURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            switch url.absoluteString {
            case "https://oauth2.googleapis.com/token":
                let data = try JSONSerialization.data(withJSONObject: [
                    "access_token": "ya29.oauth-token",
                    "refresh_token": "1//oauth-refresh",
                    "expires_in": 3600,
                    "token_type": "Bearer",
                ])
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
            case "https://www.googleapis.com/oauth2/v2/userinfo":
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ya29.oauth-token")
                let data = try JSONSerialization.data(withJSONObject: [
                    "email": "gemini.user@example.com",
                ])
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
            default:
                throw URLError(.badURL)
            }
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GeminiMockURLProtocol.self]
        let authorizer = SystemGeminiOAuthAuthorizer(session: URLSession(configuration: config))
        defer { authorizer.cancel() }

        let session = try await authorizer.beginAuthorization(loginHint: "gemini.user@example.com")
        let authComponents = try XCTUnwrap(URLComponents(url: session.authorizationURL, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (authComponents.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(authComponents.host, "accounts.google.com")
        XCTAssertEqual(items["client_id"], SystemGeminiOAuthAuthorizer.clientID)
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["access_type"], "offline")
        XCTAssertEqual(items["login_hint"], "gemini.user@example.com")

        var callbackComponents = try XCTUnwrap(URLComponents(url: session.callbackURL, resolvingAgainstBaseURL: false))
        callbackComponents.queryItems = [
            URLQueryItem(name: "code", value: "google-auth-code"),
            URLQueryItem(name: "state", value: try XCTUnwrap(items["state"])),
        ]
        let (_, callbackResponse) = try await URLSession.shared.data(from: try XCTUnwrap(callbackComponents.url))
        XCTAssertEqual((callbackResponse as? HTTPURLResponse)?.statusCode, 200)

        let result = try await authorizer.waitForAuthorization(session: session)
        XCTAssertEqual(result.email, "gemini.user@example.com")
        XCTAssertEqual(result.credential.accessToken, "ya29.oauth-token")
        XCTAssertEqual(result.credential.refreshToken, "1//oauth-refresh")
    }

    func testServicePreservesSnapshotOnErrorIgnoresCancellationAndRejectsSymlinkCLIFile() async throws {
        let suiteName = "oneboard-gemini-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = GeminiAccountStore(defaults: defaults)
        let vault = InMemoryGeminiVault()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("gemini-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cliFile = GeminiCLICredentialFile(geminiHome: tempDir)
        let mockStatus = StubGeminiStatusProvider()
        let service = GeminiAccountService(store: store, vault: vault, cliFile: cliFile, statusProvider: mockStatus)

        let cred = GeminiOAuthCredential(
            accessToken: "ya29.initial",
            refreshToken: "1//initial",
            idToken: makeJWT(["email": "alice@example.com"]),
            tokenType: "Bearer",
            scope: nil,
            expiresAt: Date().addingTimeInterval(3600)
        )
        let saved = try service.saveAuthorizedAccount(
            requestedEmail: "alice@example.com",
            result: GeminiOAuthAuthorizationResult(email: "alice@example.com", credential: cred)
        )

        // Mismatch rejection
        XCTAssertThrowsError(try service.saveAuthorizedAccount(
            requestedEmail: "bob@example.com",
            result: GeminiOAuthAuthorizationResult(email: "alice@example.com", credential: cred)
        )) { error in
            XCTAssertEqual(error as? GeminiAccountError, .oauthAccountMismatch(expected: "bob@example.com", actual: "alice@example.com"))
        }

        // First refresh succeeds
        let okSnapshot = GeminiAccountStatusSnapshot(
            buckets: [GeminiQuotaBucketSnapshot(modelID: "gemini-2.5-pro", tokenType: nil, remainingPercent: 88, resetAt: nil)],
            tierID: "g1-pro-tier",
            tierName: "Google AI Pro",
            projectID: "proj-1",
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        mockStatus.nextResult = .success(GeminiAccountStatusRefreshResult(
            status: okSnapshot,
            tierName: "Google AI Pro",
            projectID: "proj-1",
            refreshedCredential: nil
        ))
        let refreshed = try await service.refreshAccountStatus(id: saved.id)
        XCTAssertEqual(refreshed.status, okSnapshot)
        XCTAssertNil(refreshed.statusError)
        XCTAssertEqual(refreshed.tierBadgeText, "PRO")

        // Cancellation does not overwrite statusError
        mockStatus.nextResult = .failure(CancellationError())
        do {
            _ = try await service.refreshAccountStatus(id: saved.id)
            XCTFail("Expected CancellationError")
        } catch is CancellationError {}
        XCTAssertNil(service.profiles.first?.statusError)
        XCTAssertEqual(service.profiles.first?.status, okSnapshot)

        // Real error preserves previous snapshot and records statusError
        mockStatus.nextResult = .failure(GeminiAccountError.accountStatusUnavailable("HTTP 503：upstream"))
        do {
            _ = try await service.refreshAccountStatus(id: saved.id)
            XCTFail("Expected error")
        } catch {}
        XCTAssertEqual(service.profiles.first?.status, okSnapshot)
        XCTAssertTrue(service.profiles.first?.statusError?.contains("HTTP 503") == true)

        // Switch writes ~/.gemini/oauth_creds.json
        try await service.switchAccount(id: saved.id)
        XCTAssertTrue(cliFile.exists)
        XCTAssertEqual(service.activeAccountID, saved.id)

        // Reject symlink path
        let target = tempDir.appendingPathComponent("other.json")
        try Data("{}".utf8).write(to: target)
        try FileManager.default.removeItem(at: cliFile.url)
        try FileManager.default.createSymbolicLink(at: cliFile.url, withDestinationURL: target)
        do {
            try await service.switchAccount(id: saved.id)
            XCTFail("Expected unsafeAuthCachePath")
        } catch let error as GeminiAccountError {
            XCTAssertEqual(error, .unsafeAuthCachePath)
        }
    }

    func testParseAvailableModelsQuotaHandlesProto3ZeroFractionAndSorts() throws {
        let payload = try JSONSerialization.data(withJSONObject: [
            "models": [
                "gemini-2.5-flash": [
                    "quotaInfo": [
                        "remainingFraction": 0.9,
                        "resetTime": "2026-11-28T06:00:00Z",
                    ],
                ],
                "gemini-2.5-pro": [
                    "quotaInfo": [
                        "resetTime": "2026-11-28T05:00:00Z",
                    ],
                ],
                "untracked-model": [
                    "displayName": "No Quota Info",
                ],
            ],
        ])

        let buckets = try GeminiAccountStatusService.parseAvailableModelsQuota(payload)
        XCTAssertEqual(buckets.map(\.modelID), ["gemini-2.5-pro", "gemini-2.5-flash"])
        XCTAssertEqual(buckets[0].remainingPercent, 0)
        XCTAssertNotNil(buckets[0].resetAt)
        XCTAssertEqual(buckets[1].remainingPercent, 90)
    }

    func testStatusServicePreservesDetectedTierWithClearWarningOnConsumer403() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        GeminiMockURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            switch url.absoluteString {
            case "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist":
                let data = try JSONSerialization.data(withJSONObject: [
                    "cloudaicompanionProject": "aicode-consumers",
                    "currentTier": ["id": "free-tier", "name": "Antigravity"],
                    "paidTier": ["id": "g1-pro-tier", "name": "Google AI Pro"],
                ])
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
            case "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota",
                 "https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels":
                let data = try JSONSerialization.data(withJSONObject: [
                    "error": ["code": 403, "message": "The caller does not have permission", "status": "PERMISSION_DENIED"],
                ])
                return (HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!, data)
            default:
                throw URLError(.badURL)
            }
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GeminiMockURLProtocol.self]
        let service = GeminiAccountStatusService(session: URLSession(configuration: config), now: { now })
        let cred = GeminiOAuthCredential(
            accessToken: "ya29.valid",
            refreshToken: "1//refresh",
            idToken: makeJWT(["email": "pro@example.com"]),
            tokenType: "Bearer",
            scope: nil,
            expiresAt: now.addingTimeInterval(3600)
        )

        let result = try await service.refreshStatus(credential: cred, cachedProjectID: nil)
        XCTAssertEqual(result.tierName, "Google AI Pro")
        XCTAssertEqual(result.projectID, "aicode-consumers")
        XCTAssertTrue(result.status.buckets.isEmpty)
        XCTAssertTrue(result.quotaWarning?.contains("Google AI Pro") == true)
        XCTAssertTrue(result.quotaWarning?.contains("HTTP 403") == true)
    }

    func testServiceUpdatesProjectIDAndPreservesTierOnQuotaWarning() async throws {
        let suiteName = "oneboard-gemini-proj-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = GeminiAccountStore(defaults: defaults)
        let vault = InMemoryGeminiVault()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("gemini-proj-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockStatus = StubGeminiStatusProvider()
        let service = GeminiAccountService(
            store: store,
            vault: vault,
            cliFile: GeminiCLICredentialFile(geminiHome: tempDir),
            statusProvider: mockStatus
        )
        let cred = GeminiOAuthCredential(
            accessToken: "ya29.token",
            refreshToken: "1//refresh",
            idToken: makeJWT(["email": "pro@example.com"]),
            tokenType: "Bearer",
            scope: nil,
            expiresAt: Date().addingTimeInterval(3600)
        )
        let saved = try service.saveAuthorizedAccount(
            requestedEmail: nil,
            result: GeminiOAuthAuthorizationResult(email: "pro@example.com", credential: cred)
        )

        try service.updateProfile(id: saved.id, title: "Work Gemini", projectID: "  my-gcp-project  ")
        XCTAssertEqual(service.profiles.first?.title, "Work Gemini")
        XCTAssertEqual(service.profiles.first?.projectID, "my-gcp-project")

        let snapshot = GeminiAccountStatusSnapshot(
            buckets: [],
            tierID: "g1-pro-tier",
            tierName: "Google AI Pro",
            projectID: "my-gcp-project",
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        mockStatus.nextResult = .success(GeminiAccountStatusRefreshResult(
            status: snapshot,
            tierName: "Google AI Pro",
            projectID: "my-gcp-project",
            refreshedCredential: nil,
            quotaWarning: "已识别订阅方案（Google AI Pro）；HTTP 403"
        ))
        let updated = try await service.refreshAccountStatus(id: saved.id)
        XCTAssertEqual(updated.tierName, "Google AI Pro")
        XCTAssertEqual(updated.tierBadgeText, "PRO")
        XCTAssertEqual(updated.statusError, "已识别订阅方案（Google AI Pro）；HTTP 403")
    }

    func testStatusServiceReportsClearNoticeWhenConsumerAccountReturnsUnsupportedClient() async throws {
        let cred = GeminiOAuthCredential(
            accessToken: "ya29.valid-token",
            refreshToken: "1//refresh",
            idToken: makeJWT(["email": "user@gmail.com"]),
            tokenType: "Bearer",
            scope: nil,
            expiresAt: Date().addingTimeInterval(3600)
        )
        GeminiMockURLProtocol.handler = { request in
            let url = try XCTUnwrap(request.url)
            if url.absoluteString.contains("loadCodeAssist") {
                let payload: [String: Any] = [
                    "allowedTiers": [
                        ["id": "standard-tier", "name": "Gemini Code Assist Standard"],
                    ],
                    "ineligibleTiers": [
                        [
                            "reasonCode": "UNSUPPORTED_CLIENT",
                            "reasonMessage": "This client is no longer supported for Gemini Code Assist for individuals.",
                            "tierId": "free-tier",
                        ],
                    ],
                ]
                let data = try JSONSerialization.data(withJSONObject: payload)
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
            }
            let errorBody = #"{"error":{"code":403,"message":"The caller does not have permission"}}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!, errorBody)
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GeminiMockURLProtocol.self]
        let service = GeminiAccountStatusService(session: URLSession(configuration: config))
        let result = try await service.refreshStatus(credential: cred, cachedProjectID: nil)
        XCTAssertTrue(result.status.buckets.isEmpty)
        XCTAssertNil(result.tierName)
        XCTAssertNotNil(result.quotaWarning)
        XCTAssertTrue(result.quotaWarning?.contains("UNSUPPORTED_CLIENT") == true)
        XCTAssertTrue(result.quotaWarning?.contains("HTTP 403") == true)
    }

    func testAntigravityCLIParseUsageJSONAndSorting() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let payload = try JSONSerialization.data(withJSONObject: [
            "status": "SUCCESS",
            "command": [
                "name": "usage",
                "data": [
                    "groups": [
                        [
                            "name": "Claude and GPT models",
                            "buckets": [
                                [
                                    "id": "3p-weekly",
                                    "name": "Weekly Limit Remaining",
                                    "window": "weekly",
                                    "remaining_fraction": 0.5,
                                    "reset_time": "2026-12-04T17:48:04Z",
                                    "description": "Weekly pool",
                                ],
                                [
                                    "id": "3p-5h",
                                    "name": "Five Hour Limit Remaining",
                                    "window": "5h",
                                    "remaining_fraction": 0,
                                    "reset_time": "2026-11-27T22:48:04Z",
                                ],
                            ],
                        ],
                        [
                            "name": "Gemini Models",
                            "buckets": [
                                [
                                    "id": "gemini-weekly",
                                    "name": "Weekly Limit Remaining",
                                    "window": "weekly",
                                    "remaining_fraction": 0.7407238483428955,
                                    "reset_time": "2026-12-04T15:08:39Z",
                                ],
                                [
                                    "id": "gemini-5h",
                                    "name": "Five Hour Limit Remaining",
                                    "window": "5h",
                                    "remaining_fraction": 0.0209111999720335,
                                    "reset_time": "2026-11-27T20:08:39Z",
                                ],
                            ],
                        ],
                    ],
                ],
            ],
        ])

        let snapshot = try AntigravityCLIService.parseUsageJSON(payload, now: now)
        XCTAssertEqual(snapshot.fetchedAt, now)
        XCTAssertEqual(snapshot.buckets.map(\.id), ["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"])
        XCTAssertEqual(snapshot.buckets.map(\.remainingPercent), [2, 74, 0, 50])
        XCTAssertNotNil(snapshot.buckets[0].resetAt)
        XCTAssertEqual(snapshot.buckets[0].displayTitle, "\(L10n.tr("Gemini 模型")) · \(L10n.tr("5 小时"))")
        XCTAssertEqual(snapshot.buckets[3].displayTitle, "Claude & GPT · \(L10n.tr("每周"))")
    }

    func testAntigravityCLIExtractAuthorizationURL() {
        let stderrText = """
        Authentication required. Please visit the URL to log in:
          https://accounts.google.com/o/oauth2/auth?access_type=offline&client_id=test-client&state=abc123

        Waiting for authentication (timeout 60s)...
        Or, paste the authorization code here and press Enter:
        """
        let extracted = AntigravityCLIService.extractAuthorizationURL(from: stderrText)
        XCTAssertEqual(
            extracted?.absoluteString,
            "https://accounts.google.com/o/oauth2/auth?access_type=offline&client_id=test-client&state=abc123"
        )
        XCTAssertNil(AntigravityCLIService.extractAuthorizationURL(from: "nothing here"))

        let partialChunk = "Authentication required. Please visit the URL to log in:\n  https://accounts.google.com/o/oauth2/auth?access_type=offli"
        XCTAssertNil(AntigravityCLIService.extractAuthorizationURL(from: partialChunk, requireTerminator: true))
        XCTAssertEqual(
            AntigravityCLIService.extractAuthorizationURL(from: stderrText, requireTerminator: true)?.absoluteString,
            "https://accounts.google.com/o/oauth2/auth?access_type=offline&client_id=test-client&state=abc123"
        )
    }

    @MainActor
    func testViewModelAntigravityCLIInstallLoginAndRefreshFlow() async throws {
        let suiteName = "oneboard-agy-vm-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = GeminiAccountStore(defaults: defaults)
        store.add(GeminiAccountProfile(title: "Test", email: "test@gmail.com"))
        let cliFile = GeminiCLICredentialFile(geminiHome: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let service = GeminiAccountService(store: store, vault: InMemoryGeminiVault(), cliFile: cliFile, statusProvider: StubGeminiStatusProvider())
        let cli = StubAntigravityCLIProvider()
        let browser = StubGeminiBrowserOpener()

        let vm = GeminiAccountViewModel(
            service: service,
            browserOpener: browser,
            antigravityCLI: cli,
            store: store
        )

        XCTAssertFalse(vm.isAntigravityCLIInstalled)
        await vm.installAntigravityCLI()
        XCTAssertTrue(vm.isAntigravityCLIInstalled)
        XCTAssertTrue(vm.antigravityAuthRequired)
        XCTAssertNil(vm.antigravityQuota)

        let expectedSnapshot = AntigravityQuotaSnapshot(
            buckets: [
                AntigravityQuotaBucket(
                    id: "gemini-5h",
                    groupName: "Gemini Models",
                    windowName: "Five Hour Limit Remaining",
                    window: "5h",
                    remainingPercent: 68,
                    resetAt: Date(timeIntervalSince1970: 1_800_003_600),
                    detail: nil
                ),
            ],
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        cli.loginSnapshot = expectedSnapshot
        cli.fetchResult = .success(expectedSnapshot)

        let loggedIn = await vm.loginAntigravityCLI()
        XCTAssertTrue(loggedIn)
        XCTAssertTrue(browser.openedURLs.isEmpty)
        XCTAssertFalse(vm.antigravityAuthRequired)
        XCTAssertEqual(vm.antigravityQuota, expectedSnapshot)
        XCTAssertEqual(store.antigravityQuota, expectedSnapshot)
    }

    @MainActor
    func testAddAndDeleteIsolatedAntigravityAccountStoresUnderRootAndCleansDirectory() async throws {
        let suiteName = "oneboard-agy-isolated-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-agy-root-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = GeminiAccountStore(defaults: defaults)
        let cliFile = GeminiCLICredentialFile(geminiHome: tempRoot.appendingPathComponent("unused-cli"))
        let service = GeminiAccountService(store: store, vault: InMemoryGeminiVault(), cliFile: cliFile, statusProvider: StubGeminiStatusProvider())
        let cli = StubAntigravityCLIProvider()
        cli.binaryPath = "/tmp/agy"
        let snapshot = AntigravityQuotaSnapshot(
            buckets: [
                AntigravityQuotaBucket(
                    id: "gemini-5h",
                    groupName: "Gemini Models",
                    windowName: "Five Hour Limit Remaining",
                    window: "5h",
                    remainingPercent: 85,
                    resetAt: Date(timeIntervalSince1970: 1_800_003_600),
                    detail: nil
                ),
            ],
            fetchedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        cli.loginSnapshot = snapshot
        let browser = StubGeminiBrowserOpener()

        let vm = GeminiAccountViewModel(
            service: service,
            browserOpener: browser,
            antigravityCLI: cli,
            store: store,
            antigravityAccountsRoot: { tempRoot }
        )

        let added = await vm.addAccountWithAntigravityCLI()
        XCTAssertTrue(added)
        XCTAssertEqual(vm.profiles.count, 1)
        XCTAssertTrue(browser.openedURLs.isEmpty)

        let saved = try XCTUnwrap(vm.profiles.first)
        let homePath = try XCTUnwrap(saved.agyHomePath)
        XCTAssertTrue(homePath.hasPrefix(tempRoot.path))
        XCTAssertEqual(cli.loginHomeDirectories, [homePath])
        XCTAssertTrue(FileManager.default.fileExists(atPath: homePath))
        XCTAssertEqual(saved.status?.antigravityBuckets, snapshot.buckets)

        vm.deleteAccount(id: saved.id)
        XCTAssertTrue(vm.profiles.isEmpty)
        XCTAssertNil(vm.antigravityQuota)
        XCTAssertFalse(FileManager.default.fileExists(atPath: homePath))
    }

    private func makeJWT(_ payload: [String: Any]) -> String {
        let header = try! JSONSerialization.data(withJSONObject: ["alg": "none"])
        let body = try! JSONSerialization.data(withJSONObject: payload)
        func b64(_ data: Data) -> String {
            data.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return "\(b64(header)).\(b64(body)).sig"
    }

    func testAntigravityTimeoutDetectionAndPTYURLParsing() {
        let nonTTYError = Data("Error: authentication required. Run 'agy' to log in, then retry.\nerror: authentication failed or timed out\n".utf8)
        XCTAssertFalse(AntigravityCLIService.isTimedOutOutput(stderr: nonTTYError, stdout: Data()))

        let realTimeout = Data("Error: authentication timed out.\r\nerror: authentication failed or timed out\r\n".utf8)
        XCTAssertTrue(AntigravityCLIService.isTimedOutOutput(stderr: realTimeout, stdout: Data()))

        let ptyOutput = "Authentication required. Please visit the URL to log in:\r\n  https://accounts.google.com/o/oauth2/auth?client_id=123&state=abc\r\n\r\nWaiting for authentication (timeout 60s)...\r\n"
        let url = AntigravityCLIService.extractAuthorizationURL(from: ptyOutput, requireTerminator: true)
        XCTAssertEqual(url?.absoluteString, "https://accounts.google.com/o/oauth2/auth?client_id=123&state=abc")
    }

    func testParseAuthenticatedEmailPrefersLatestLogLine() {
        let log = """
        2026-11-28 10:00:00 INFO  OAuth: authenticated successfully as first@gmail.com
        2026-11-28 10:05:00 DEBUG applyAuthResult: email=second@gmail.com, scopes=openid email
        2026-11-28 10:10:00 INFO  requesting /usage
        """
        XCTAssertEqual(
            AntigravityCLIService.parseAuthenticatedEmail(fromLogText: log),
            "second@gmail.com"
        )

        let onlyOAuth = "INFO OAuth: authenticated successfully as alex.chen@gmail.com, ok"
        XCTAssertEqual(
            AntigravityCLIService.parseAuthenticatedEmail(fromLogText: onlyOAuth),
            "alex.chen@gmail.com"
        )
        XCTAssertNil(AntigravityCLIService.parseAuthenticatedEmail(fromLogText: "no auth lines here"))
    }

    func testPrepareIsolatedAccountDirectoryLinksKeychainsSymlink() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-isolation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let accountID = UUID()
        let dir = try AntigravityCLIService.prepareAccountDirectory(accountID: accountID, customRoot: root)
        let keychains = dir.appendingPathComponent("Library").appendingPathComponent("Keychains")
        let realKeychains = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keychains")

        XCTAssertTrue(dir.path.hasPrefix(root.path))
        if FileManager.default.fileExists(atPath: realKeychains.path) {
            var isDir: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: keychains.path, isDirectory: &isDir))
        }
    }

    func testSwitchAntigravityAccountDoesNotRequireLegacyGeminiCredentials() async throws {
        let suiteName = "oneboard-agy-switch-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = GeminiAccountStore(defaults: defaults)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-switch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cliFile = GeminiCLICredentialFile(geminiHome: tempDir)
        let isolatedHome = tempDir.appendingPathComponent("isolated-home", isDirectory: true)
        try FileManager.default.createDirectory(at: isolatedHome, withIntermediateDirectories: true)
        try AntigravityCLIService.writeKeychainToken("stub-agy-token", homeDirectory: isolatedHome.path)
        let cli = StubAntigravityCLIProvider()
        cli.activateResult = true
        let service = GeminiAccountService(
            store: store,
            vault: InMemoryGeminiVault(),
            cliFile: cliFile,
            statusProvider: StubGeminiStatusProvider(),
            modelConfigWriter: NoopAntigravityConfigWriter(),
            antigravityCLI: cli
        )
        let agyProfile = GeminiAccountProfile(
            title: "w1317548922@gmail.com",
            email: "w1317548922@gmail.com",
            agyHomePath: isolatedHome.path
        )
        store.add(agyProfile)

        // 没有 ~/.gemini/oauth_creds.json、vault 中也没有凭据，仍应能切换成功。
        XCTAssertFalse(cliFile.exists)
        try await service.switchAccount(id: agyProfile.id)
        XCTAssertEqual(service.activeAccountID, agyProfile.id)
        XCTAssertEqual(cli.activatedHomeDirectories, [isolatedHome.path])
        XCTAssertFalse(cliFile.exists)
    }

    func testSwitchAntigravityAccountWithoutCredentialKeepsPreviousActiveAccount() async throws {
        let suiteName = "oneboard-agy-switch-missing-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-switch-missing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = GeminiAccountStore(defaults: defaults)
        let current = GeminiAccountProfile(
            title: "current@example.com",
            email: "current@example.com",
            agyHomePath: tempDir.appendingPathComponent("current-home").path
        )
        let target = GeminiAccountProfile(
            title: "target@example.com",
            email: "target@example.com",
            agyHomePath: tempDir.appendingPathComponent("target-home").path
        )
        store.add(current)
        store.add(target)
        store.activeAccountID = current.id

        let cli = StubAntigravityCLIProvider()
        cli.restoreResult = false
        cli.activateResult = false
        let service = GeminiAccountService(
            store: store,
            vault: InMemoryGeminiVault(),
            cliFile: GeminiCLICredentialFile(geminiHome: tempDir),
            statusProvider: StubGeminiStatusProvider(),
            modelConfigWriter: NoopAntigravityConfigWriter(),
            antigravityCLI: cli
        )

        do {
            try await service.switchAccount(id: target.id)
            XCTFail("缺少独立凭据时不能静默切换")
        } catch {
            XCTAssertEqual(error as? AntigravityCLIError, .authenticationRequired)
        }
        XCTAssertEqual(service.activeAccountID, current.id)
        XCTAssertEqual(cli.restoreRequests.count, 1)
        XCTAssertEqual(cli.restoreRequests.first?.email, target.email)
        XCTAssertTrue(cli.activatedHomeDirectories.isEmpty)
    }

    func testSwitchAntigravityAccountRejectsMismatchedKeychainToken() async throws {
        let suiteName = "oneboard-agy-switch-mismatch-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-switch-mismatch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = GeminiAccountStore(defaults: defaults)
        let currentHome = tempDir.appendingPathComponent("current-home", isDirectory: true)
        let targetHome = tempDir.appendingPathComponent("target-home", isDirectory: true)
        try FileManager.default.createDirectory(at: currentHome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: targetHome, withIntermediateDirectories: true)

        let mismatchedPayload = try JSONSerialization.data(withJSONObject: ["id_token_email": "s@example.com"])
        let mismatchedToken = "go-keyring-base64:" + mismatchedPayload.base64EncodedString()
        try AntigravityCLIService.writeKeychainToken(mismatchedToken, homeDirectory: targetHome.path)

        let current = GeminiAccountProfile(
            title: "s@example.com",
            email: "s@example.com",
            agyHomePath: currentHome.path
        )
        let target = GeminiAccountProfile(
            title: "w@example.com",
            email: "w@example.com",
            agyHomePath: targetHome.path
        )
        store.add(current)
        store.add(target)
        store.activeAccountID = current.id

        let cli = StubAntigravityCLIProvider()
        cli.activateResult = true
        let service = GeminiAccountService(
            store: store,
            vault: InMemoryGeminiVault(),
            cliFile: GeminiCLICredentialFile(geminiHome: tempDir),
            statusProvider: StubGeminiStatusProvider(),
            modelConfigWriter: NoopAntigravityConfigWriter(),
            antigravityCLI: cli
        )

        do {
            try await service.switchAccount(id: target.id)
            XCTFail("隔离凭据邮箱与目标账号不一致时必须拒绝切换")
        } catch let error as AntigravityCLIError {
            XCTAssertEqual(error, .sessionAccountMismatch(expected: "w@example.com", actual: "s@example.com"))
        }
        XCTAssertEqual(service.activeAccountID, current.id)
        XCTAssertTrue(cli.activatedHomeDirectories.isEmpty)
    }

    func testAntigravityParseUsageMarksDisabledBuckets() throws {
        let payload = try JSONSerialization.data(withJSONObject: [
            "command": [
                "name": "usage",
                "data": [
                    "groups": [
                        [
                            "name": "Claude and GPT models",
                            "buckets": [
                                [
                                    "id": "3p-weekly",
                                    "name": "Weekly Limit Remaining",
                                    "window": "weekly",
                                    "remaining_fraction": 0,
                                    "reset_time": "2026-12-04T17:48:04Z",
                                ],
                                [
                                    "id": "3p-5h",
                                    "name": "Five Hour Limit Remaining",
                                    "window": "5h",
                                    "disabled": true,
                                    "remaining_fraction": 1,
                                    "description": "You have hit your weekly limit",
                                ],
                            ],
                        ],
                    ],
                ],
            ],
        ])

        let snapshot = try AntigravityCLIService.parseUsageJSON(payload)
        XCTAssertEqual(snapshot.buckets.count, 2)
        XCTAssertTrue(snapshot.buckets[0].isDisabled)
        XCTAssertEqual(snapshot.buckets[0].remainingPercent, 0)
        XCTAssertFalse(snapshot.buckets[1].isDisabled)
        XCTAssertEqual(snapshot.buckets[1].remainingPercent, 0)
    }

    @MainActor
    func testSyncExternalAntigravitySessionActivatesExistingAccountAndUpdatesToken() async throws {
        let suiteName = "oneboard-agy-sync-existing-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-agy-sync-existing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let homeA = tempRoot.appendingPathComponent("home-a", isDirectory: true)
        let homeB = tempRoot.appendingPathComponent("home-b", isDirectory: true)
        try FileManager.default.createDirectory(at: homeA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: homeB, withIntermediateDirectories: true)
        try AntigravityCLIService.writeKeychainToken("token-a-1", homeDirectory: homeA.path)
        try AntigravityCLIService.writeKeychainToken("token-b-old", homeDirectory: homeB.path)

        let store = GeminiAccountStore(defaults: defaults)
        let accountA = GeminiAccountProfile(
            title: "a@example.com",
            email: "a@example.com",
            agyHomePath: homeA.path
        )
        let accountB = GeminiAccountProfile(
            title: "b@example.com",
            email: "b@example.com",
            agyHomePath: homeB.path
        )
        store.add(accountA)
        store.add(accountB)
        store.activeAccountID = accountA.id

        let cli = StubAntigravityCLIProvider()
        cli.keychainSession = AntigravityKeychainSession(email: "B@example.com", token: "token-b-new")
        let service = GeminiAccountService(
            store: store,
            vault: InMemoryGeminiVault(),
            cliFile: GeminiCLICredentialFile(geminiHome: tempRoot.appendingPathComponent("unused-cli")),
            statusProvider: StubGeminiStatusProvider(),
            modelConfigWriter: NoopAntigravityConfigWriter(),
            antigravityCLI: cli
        )
        let vm = GeminiAccountViewModel(
            service: service,
            browserOpener: StubGeminiBrowserOpener(),
            antigravityCLI: cli,
            store: store,
            antigravityAccountsRoot: { tempRoot }
        )

        let result = await vm.syncExternalAntigravityAccount(force: true)
        XCTAssertEqual(result, .activatedExisting(accountB.id, tokenUpdated: true))
        XCTAssertEqual(vm.activeAccountID, accountB.id)
        XCTAssertEqual(AntigravityCLIService.readKeychainToken(homeDirectory: homeB.path), "token-b-new")
    }

    @MainActor
    func testSyncExternalAntigravitySessionImportsNewAccountAndActivatesIt() async throws {
        let suiteName = "oneboard-agy-sync-new-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-agy-sync-new-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let homeA = tempRoot.appendingPathComponent("home-a", isDirectory: true)
        try FileManager.default.createDirectory(at: homeA, withIntermediateDirectories: true)
        try AntigravityCLIService.writeKeychainToken("token-a", homeDirectory: homeA.path)

        let store = GeminiAccountStore(defaults: defaults)
        let accountA = GeminiAccountProfile(
            title: "a@example.com",
            email: "a@example.com",
            agyHomePath: homeA.path
        )
        store.add(accountA)
        store.activeAccountID = accountA.id

        let cli = StubAntigravityCLIProvider()
        cli.keychainSession = AntigravityKeychainSession(email: "newuser@example.com", token: "token-new-user")
        let service = GeminiAccountService(
            store: store,
            vault: InMemoryGeminiVault(),
            cliFile: GeminiCLICredentialFile(geminiHome: tempRoot.appendingPathComponent("unused-cli")),
            statusProvider: StubGeminiStatusProvider(),
            modelConfigWriter: NoopAntigravityConfigWriter(),
            antigravityCLI: cli
        )
        let vm = GeminiAccountViewModel(
            service: service,
            browserOpener: StubGeminiBrowserOpener(),
            antigravityCLI: cli,
            store: store,
            antigravityAccountsRoot: { tempRoot }
        )

        let result = await vm.syncExternalAntigravityAccount(force: true)
        guard case .importedNew(let newID) = result else {
            return XCTFail("Expected importedNew, got \(result)")
        }
        XCTAssertEqual(vm.profiles.count, 2)
        XCTAssertEqual(vm.activeAccountID, newID)
        let imported = try XCTUnwrap(vm.profiles.first(where: { $0.id == newID }))
        XCTAssertEqual(imported.email, "newuser@example.com")
        let importedHome = try XCTUnwrap(imported.agyHomePath)
        XCTAssertTrue(importedHome.hasPrefix(tempRoot.path))
        XCTAssertEqual(AntigravityCLIService.readKeychainToken(homeDirectory: importedHome), "token-new-user")
    }

    @MainActor
    func testSyncExternalAntigravitySessionSuppressesReimportOfJustDeletedAccountUntilTokenChanges() async throws {
        let suiteName = "oneboard-agy-sync-delete-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-agy-sync-delete-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = GeminiAccountStore(defaults: defaults)
        let cli = StubAntigravityCLIProvider()
        cli.keychainSession = AntigravityKeychainSession(email: "user@example.com", token: "token-1")
        let service = GeminiAccountService(
            store: store,
            vault: InMemoryGeminiVault(),
            cliFile: GeminiCLICredentialFile(geminiHome: tempRoot.appendingPathComponent("unused-cli")),
            statusProvider: StubGeminiStatusProvider(),
            modelConfigWriter: NoopAntigravityConfigWriter(),
            antigravityCLI: cli
        )
        let vm = GeminiAccountViewModel(
            service: service,
            browserOpener: StubGeminiBrowserOpener(),
            antigravityCLI: cli,
            store: store,
            antigravityAccountsRoot: { tempRoot }
        )

        let firstImport = await vm.syncExternalAntigravityAccount(force: true)
        guard case .importedNew(let firstID) = firstImport else {
            return XCTFail("Expected importedNew")
        }

        vm.deleteAccount(id: firstID)
        XCTAssertTrue(vm.profiles.isEmpty)

        // 同 token 不应立即回弹导入
        let suppressed = await vm.syncExternalAntigravityAccount(force: true)
        XCTAssertEqual(suppressed, .unchanged)
        XCTAssertTrue(vm.profiles.isEmpty)

        // 重新登录产生新 token 后应正常导入
        cli.keychainSession = AntigravityKeychainSession(email: "user@example.com", token: "token-2")
        let reimported = await vm.syncExternalAntigravityAccount(force: true)
        guard case .importedNew = reimported else {
            return XCTFail("Expected importedNew after token change, got \(reimported)")
        }
        XCTAssertEqual(vm.profiles.count, 1)
    }
}

private final class NoopAntigravityConfigWriter: AIModelConfigurationWriting {
    func apply(_ profile: AIProviderProfile, apiKey: String?, routing: AIProxyRouting?) throws {}
    func restoreBackup(for client: AIClient) throws {}
}

private final class InMemoryGeminiVault: GeminiCredentialVaulting {
    private var storage: [UUID: GeminiOAuthCredential] = [:]
    func save(_ credential: GeminiOAuthCredential, for accountID: UUID) throws { storage[accountID] = credential }
    func load(for accountID: UUID) throws -> GeminiOAuthCredential {
        guard let value = storage[accountID] else { throw GeminiAccountError.authCacheMissing }
        return value
    }
    func delete(for accountID: UUID) throws { storage.removeValue(forKey: accountID) }
}

private final class StubGeminiStatusProvider: GeminiAccountStatusProviding {
    var nextResult: Result<GeminiAccountStatusRefreshResult, Error> = .failure(GeminiAccountError.accountStatusUnavailable("unconfigured"))
    func prepareCredential(_ credential: GeminiOAuthCredential) async throws -> GeminiOAuthCredential { credential }
    func fetchUserEmail(accessToken: String) async throws -> String? { nil }
    func refreshStatus(credential: GeminiOAuthCredential, cachedProjectID: String?) async throws -> GeminiAccountStatusRefreshResult {
        try nextResult.get()
    }
}

private final class GeminiMockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badURL) }
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

private final class StubAntigravityCLIProvider: AntigravityCLIProviding, @unchecked Sendable {
    var binaryPath: String?
    var installedPath = "/tmp/agy"
    var fetchResult: Result<AntigravityQuotaSnapshot, Error> = .failure(AntigravityCLIError.authenticationRequired)
    var loginSnapshot: AntigravityQuotaSnapshot?
    var submittedCodes: [String] = []
    var loginHomeDirectories: [String?] = []
    var didCancel = false
    var activateResult = false
    var restoreResult = false
    var activatedHomeDirectories: [String] = []
    var restoreRequests: [(homeDirectory: String, email: String)] = []
    var keychainSession: AntigravityKeychainSession?
    var desktopAccountEmail: String?
    var fetchedHomeDirectories: [String?] = []

    func locateBinary() -> String? {
        binaryPath
    }

    func installCLI() async throws -> String {
        binaryPath = installedPath
        return installedPath
    }

    func fetchUsage(homeDirectory: String?) async throws -> AntigravityQuotaSnapshot {
        fetchedHomeDirectories.append(homeDirectory)
        return try fetchResult.get()
    }

    func loginWithBrowser(
        homeDirectory: String?,
        onAuthorizationURL: @escaping @Sendable (URL) -> Void
    ) async throws -> AntigravityQuotaSnapshot {
        loginHomeDirectories.append(homeDirectory)
        onAuthorizationURL(URL(string: "https://accounts.google.com/o/oauth2/auth?state=stub")!)
        try? await Task.sleep(for: .milliseconds(50))
        if let loginSnapshot {
            return loginSnapshot
        }
        throw AntigravityCLIError.loginCancelled
    }

    func submitAuthorizationCode(_ code: String) {
        submittedCodes.append(code)
    }

    func cancelBrowserLogin() {
        didCancel = true
    }

    func activateAccountToken(homeDirectory: String) -> Bool {
        activatedHomeDirectories.append(homeDirectory)
        return activateResult
    }

    func restoreCredentialFromCurrentKeychain(homeDirectory: String, matchingEmail: String) -> Bool {
        restoreRequests.append((homeDirectory, matchingEmail))
        return restoreResult
    }

    func currentKeychainSession() async -> AntigravityKeychainSession? {
        keychainSession
    }

    func currentDesktopAccountEmail() -> String? {
        desktopAccountEmail
    }
}

@MainActor
private final class StubGeminiBrowserOpener: GeminiOAuthBrowserOpening {
    var openedURLs: [URL] = []

    func open(_ url: URL) -> Bool {
        openedURLs.append(url)
        return true
    }
}

// MARK: - AGY 钥匙串 token 覆写（按账号隔离额度）

final class AntigravityKeychainTokenTests: XCTestCase {
    /// 构造 AGY CLI 使用的 `go-keyring-base64:<base64(JSON)>` token。
    private func makeToken(email: String, accessToken: String = "stub-access") -> String {
        let json: [String: Any] = [
            "token": [
                "access_token": accessToken,
                "token_type": "Bearer",
                "refresh_token": "stub-refresh",
                "expiry": "2026-12-01T00:00:00Z"
            ],
            "auth_method": "consumer",
            "id_token_email": email,
            "writer_id": "stub-writer"
        ]
        return AntigravityKeychainTokenStore.encodeToken(json)!
    }

    func testDecodeTokenExtractsEmail() {
        let token = makeToken(email: "user-a@example.com")
        XCTAssertEqual(AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String, "user-a@example.com")
    }

    func testStoreEmailParsing() {
        let store = AntigravityKeychainTokenStore(keychainPath: "/tmp/nonexistent.keychain-db") { _ in Data() }
        XCTAssertEqual(store.email(from: makeToken(email: "user-b@example.com")), "user-b@example.com")
        XCTAssertNil(store.email(from: "not-a-token"))
    }

    func testApplyTokenWritesAndDeletesViaSecurity() throws {
        final class Recorder: @unchecked Sendable {
            var calls: [[String]] = []
        }
        let recorder = Recorder()
        let store = AntigravityKeychainTokenStore(keychainPath: "/tmp/test.keychain-db") { args in
            recorder.calls.append(args)
            return Data()
        }
        let token = makeToken(email: "user-c@example.com")
        try store.applyToken(token)
        XCTAssertEqual(recorder.calls.count, 1)
        XCTAssertEqual(recorder.calls[0].prefix(2), ["add-generic-password", "-U"])
        XCTAssertTrue(recorder.calls[0].contains(token))
        XCTAssertTrue(recorder.calls[0].contains("/tmp/test.keychain-db"))

        try store.applyToken(nil)
        XCTAssertEqual(recorder.calls[1].prefix(1), ["delete-generic-password"])
    }

    func testCurrentTokenTrimsNewline() throws {
        let token = makeToken(email: "user-d@example.com")
        let store = AntigravityKeychainTokenStore(keychainPath: "/tmp/test.keychain-db") { _ in
            Data((token + "\n").utf8)
        }
        XCTAssertEqual(try store.currentToken(), token)
    }

    func testRestoreCredentialOnlyWhenSharedKeychainEmailMatches() throws {
        final class StubTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
            var token: String?
            func currentToken() throws -> String? { token }
            func applyToken(_ token: String?) throws {}
            func email(from token: String) -> String? {
                AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
            }
            func performSerialized<T>(_ body: () throws -> T) throws -> T { try body() }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("recovered", isDirectory: true)
        let otherHome = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherHome, withIntermediateDirectories: true)

        let token = makeToken(email: "user-e@example.com")
        let tokenStore = StubTokenStore()
        tokenStore.token = token
        let service = AntigravityCLIService(keychainTokens: tokenStore)

        XCTAssertFalse(service.restoreCredentialFromCurrentKeychain(homeDirectory: otherHome.path, matchingEmail: "other@example.com"))
        XCTAssertNil(AntigravityCLIService.readKeychainToken(homeDirectory: otherHome.path))

        XCTAssertTrue(service.restoreCredentialFromCurrentKeychain(homeDirectory: home.path, matchingEmail: "USER-E@example.com"))
        XCTAssertEqual(AntigravityCLIService.readKeychainToken(homeDirectory: home.path), token)
    }

    func testCredentialPreflightRequiresAccountTokenOrOAuthFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let accountHome = root.appendingPathComponent("account", isDirectory: true)
        let oauthHome = root.appendingPathComponent("oauth", isDirectory: true)
        try FileManager.default.createDirectory(at: accountHome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: oauthHome, withIntermediateDirectories: true)

        XCTAssertFalse(AntigravityCLIService.hasStoredCredential(homeDirectory: accountHome.path))
        try AntigravityCLIService.writeKeychainToken("stub-token", homeDirectory: accountHome.path)
        XCTAssertTrue(AntigravityCLIService.hasStoredCredential(homeDirectory: accountHome.path))

        XCTAssertFalse(AntigravityCLIService.hasStoredCredential(homeDirectory: oauthHome.path))
        try AntigravityCLIService.writeOAuthTokenData(Data("{}".utf8), homeDirectory: oauthHome.path)
        XCTAssertTrue(AntigravityCLIService.hasStoredCredential(homeDirectory: oauthHome.path))
        XCTAssertFalse(AntigravityCLIService.hasStoredCredential(homeDirectory: ""))
    }

    func testFetchUsageWithoutCredentialDoesNotLaunchCLI() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let accountHome = root.appendingPathComponent("account", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: accountHome, withIntermediateDirectories: true)
        let marker = root.appendingPathComponent("agy-invoked")
        let script = "#!/bin/sh\ntouch '\(marker.path)'\nexit 1\n"
        let binary = bin.appendingPathComponent("agy")
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let service = AntigravityCLIService(extraSearchPaths: [bin.path])
        do {
            _ = try await service.fetchUsage(homeDirectory: accountHome.path)
            XCTFail("missing credential must fail before launching agy")
        } catch {
            XCTAssertEqual(error as? AntigravityCLIError, .authenticationRequired)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "无凭据时不能启动 agy")
    }

    func testAuthenticationPromptDetectionCoversStdoutAndStderr() {
        XCTAssertTrue(AntigravityCLIService.containsAuthenticationPrompt("Authentication required. Please visit the URL to log in:"))
        XCTAssertTrue(AntigravityCLIService.containsAuthenticationPrompt("https://accounts.google.com/o/oauth2/auth?client_id=test"))
        XCTAssertFalse(AntigravityCLIService.containsAuthenticationPrompt("{\"buckets\":[]}"))
    }

    func testPerAccountTokenFileRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.path
        let token = makeToken(email: "user-e@example.com")
        XCTAssertNil(AntigravityCLIService.readKeychainToken(homeDirectory: home))
        try AntigravityCLIService.writeKeychainToken(token, homeDirectory: home)
        XCTAssertEqual(AntigravityCLIService.readKeychainToken(homeDirectory: home), token)
        let attrs = try FileManager.default.attributesOfItem(atPath: AntigravityCLIService.keychainTokenFileURL(homeDirectory: home).path)
        XCTAssertEqual(attrs[.posixPermissions] as? NSNumber, NSNumber(value: 0o600))
    }

    func testFetchUsageDoesNotOverwriteAccountTokenWhenSharedKeychainChangesMidFlight() async throws {
        final class ShiftingTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
            var token: String?
            var appliedTokens: [String?] = []
            var onCurrentTokenAfterApply: (() -> String?)?
            private var applyCount = 0

            func currentToken() throws -> String? {
                if applyCount > 0, let override = onCurrentTokenAfterApply?() {
                    return override
                }
                return token
            }

            func applyToken(_ token: String?) throws {
                appliedTokens.append(token)
                self.token = token
                applyCount += 1
            }

            func email(from token: String) -> String? {
                AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
            }

            func performSerialized<T>(_ body: () throws -> T) throws -> T { try body() }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let accountHome = root.appendingPathComponent("account-b", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: accountHome, withIntermediateDirectories: true)

        let script = "#!/bin/sh\necho '{\"buckets\":[]}'\n"
        let binary = bin.appendingPathComponent("agy")
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let tokenA = makeToken(email: "account-a@example.com")
        let tokenB = makeToken(email: "account-b@example.com")
        try AntigravityCLIService.writeKeychainToken(tokenB, homeDirectory: accountHome.path)

        let tokenStore = ShiftingTokenStore()
        tokenStore.token = tokenA
        tokenStore.onCurrentTokenAfterApply = { tokenA }

        let validUsageJSON = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.9}]}]}}}
        """.utf8)
        let service = AntigravityCLIService(
            extraSearchPaths: [bin.path],
            keychainTokens: tokenStore,
            executionGate: AntigravityCLIExecutionGate(),
            usageRunner: { _, _, _ in
                AntigravityCLIService.UsageCommandResult(
                    exitCode: 0,
                    stdoutData: validUsageJSON,
                    stderrData: Data(),
                    authRequired: false,
                    timedOut: false,
                    cancelled: false
                )
            }
        )
        _ = try await service.fetchUsage(homeDirectory: accountHome.path, expectedEmail: "account-b@example.com")

        XCTAssertEqual(
            AntigravityCLIService.readKeychainToken(homeDirectory: accountHome.path),
            tokenB,
            "共享钥匙串在查询期间变成其他账号时，绝不能覆盖目标账号自己的 keychain-token"
        )
    }

    func testFetchUsageRejectsPoisonedAccountTokenBeforeTouchingKeychain() async throws {
        final class RecordingTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
            var token: String?
            var applyCount = 0
            func currentToken() throws -> String? { token }
            func applyToken(_ token: String?) throws { applyCount += 1; self.token = token }
            func email(from token: String) -> String? {
                AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
            }
            func performSerialized<T>(_ body: () throws -> T) throws -> T { try body() }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let accountHome = root.appendingPathComponent("account-b", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: accountHome, withIntermediateDirectories: true)

        let binary = bin.appendingPathComponent("agy")
        try "#!/bin/sh\nexit 0\n".write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let poisonedToken = makeToken(email: "account-a@example.com")
        try AntigravityCLIService.writeKeychainToken(poisonedToken, homeDirectory: accountHome.path)

        let tokenStore = RecordingTokenStore()
        tokenStore.token = poisonedToken
        let validUsageJSON = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.9}]}]}}}
        """.utf8)
        let service = AntigravityCLIService(
            extraSearchPaths: [bin.path],
            keychainTokens: tokenStore,
            executionGate: AntigravityCLIExecutionGate(),
            usageRunner: { _, _, _ in
                AntigravityCLIService.UsageCommandResult(
                    exitCode: 0,
                    stdoutData: validUsageJSON,
                    stderrData: Data(),
                    authRequired: false,
                    timedOut: false,
                    cancelled: false
                )
            }
        )

        do {
            _ = try await service.fetchUsage(homeDirectory: accountHome.path, expectedEmail: "account-b@example.com")
            XCTFail("expected sessionAccountMismatch")
        } catch let error as AntigravityCLIError {
            XCTAssertEqual(error, .sessionAccountMismatch(expected: "account-b@example.com", actual: "account-a@example.com"))
        }
        XCTAssertEqual(tokenStore.applyCount, 0, "发现本地 token 已串号时，不能覆写系统钥匙串")
    }

    func testReloginNonActiveAccountRestoresOriginalKeychainAfterSuccess() async throws {
        final class ReloginTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
            var token: String?
            let newToken: String
            init(initial: String, newToken: String) {
                self.token = initial
                self.newToken = newToken
            }
            func currentToken() throws -> String? { token }
            func applyToken(_ token: String?) throws {
                self.token = token
            }
            func email(from token: String) -> String? {
                AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
            }
            func performSerialized<T>(_ body: () throws -> T) throws -> T { try body() }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let accountHome = root.appendingPathComponent("account-b", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: accountHome, withIntermediateDirectories: true)

        let binary = bin.appendingPathComponent("agy")
        try "#!/bin/sh\necho '{\"buckets\":[]}'\n".write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let activeToken = makeToken(email: "active@example.com")
        let reloginToken = makeToken(email: "relogin@example.com")

        // Wrap tokenStore so when agy finishes (currentToken after clear), it simulates agy writing reloginToken
        final class SimulatingStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
            var token: String?
            let postLoginToken: String
            private var wasCleared = false
            init(initial: String, postLoginToken: String) {
                self.token = initial
                self.postLoginToken = postLoginToken
            }
            func currentToken() throws -> String? {
                if wasCleared && token == nil {
                    return postLoginToken
                }
                return token
            }
            func applyToken(_ token: String?) throws {
                if token == nil { wasCleared = true }
                self.token = token
            }
            func email(from token: String) -> String? {
                AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
            }
            func performSerialized<T>(_ body: () throws -> T) throws -> T { try body() }
        }

        let validUsageJSON = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.9}]}]}}}
        """.utf8)
        let simStore = SimulatingStore(initial: activeToken, postLoginToken: reloginToken)
        let service = AntigravityCLIService(
            extraSearchPaths: [bin.path],
            keychainTokens: simStore,
            executionGate: AntigravityCLIExecutionGate(),
            usageRunner: { _, _, _ in
                AntigravityCLIService.UsageCommandResult(
                    exitCode: 0,
                    stdoutData: validUsageJSON,
                    stderrData: Data(),
                    authRequired: false,
                    timedOut: false,
                    cancelled: false
                )
            }
        )
        _ = try await service.loginWithBrowser(
            homeDirectory: accountHome.path,
            clearKeychainBeforeLogin: true,
            expectedEmail: "relogin@example.com",
            restoreOriginalKeychainAfterSuccess: true,
            onAuthorizationURL: { _ in }
        )

        XCTAssertEqual(AntigravityCLIService.readKeychainToken(homeDirectory: accountHome.path), reloginToken)
        XCTAssertEqual(simStore.token, activeToken, "重新登录非当前激活账号后，应还原原激活账号的系统钥匙串")
    }

    func testActivateAccountTokenSerializesWithInFlightFetchUsageAndNeverRevertsToOldToken() async throws {
        final class InMemoryTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
            private let lock = NSLock()
            var token: String?
            init(initial: String?) { self.token = initial }
            func currentToken() throws -> String? { lock.withLock { token } }
            func applyToken(_ token: String?) throws { lock.withLock { self.token = token } }
            func email(from token: String) -> String? {
                AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
            }
            func performSerialized<T>(_ body: () throws -> T) throws -> T { try body() }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let wHome = root.appendingPathComponent("w-home", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wHome, withIntermediateDirectories: true)

        let binary = bin.appendingPathComponent("agy")
        try "#!/bin/sh\nexit 0\n".write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let tokenS = makeToken(email: "s@example.com")
        let tokenW = makeToken(email: "w@example.com")
        try AntigravityCLIService.writeKeychainToken(tokenW, homeDirectory: wHome.path)

        let tokenStore = InMemoryTokenStore(initial: tokenS)
        let validUsageJSON = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.9}]}]}}}
        """.utf8)

        let runnerEntered = AsyncStream<Void>.makeStream()
        let runnerRelease = AsyncStream<Void>.makeStream()

        let service = AntigravityCLIService(
            extraSearchPaths: [bin.path],
            keychainTokens: tokenStore,
            executionGate: AntigravityCLIExecutionGate(),
            usageRunner: { _, _, _ in
                runnerEntered.continuation.yield()
                for await _ in runnerRelease.stream { break }
                return AntigravityCLIService.UsageCommandResult(
                    exitCode: 0,
                    stdoutData: validUsageJSON,
                    stderrData: Data(),
                    authRequired: false,
                    timedOut: false,
                    cancelled: false
                )
            }
        )

        let fetchTask = Task {
            try await service.fetchUsage(homeDirectory: wHome.path, expectedEmail: "w@example.com")
        }
        for await _ in runnerEntered.stream { break }

        let activateTask = Task {
            await service.activateAccountToken(homeDirectory: wHome.path, holdSeconds: 0)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        runnerRelease.continuation.yield()
        runnerRelease.continuation.finish()

        _ = try await fetchTask.value
        let activated = await activateTask.value
        XCTAssertTrue(activated)
        let finalToken = try tokenStore.currentToken()
        XCTAssertEqual(finalToken.flatMap { tokenStore.email(from: $0) }, "w@example.com")
    }

    func testFetchUsageWaitsForKeychainProtectionWindowWhenSwitchingToDifferentAccount() async throws {
        final class InMemoryTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
            private let lock = NSLock()
            var token: String?
            init(initial: String?) { self.token = initial }
            func currentToken() throws -> String? { lock.withLock { token } }
            func applyToken(_ token: String?) throws { lock.withLock { self.token = token } }
            func email(from token: String) -> String? {
                AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
            }
            func performSerialized<T>(_ body: () throws -> T) throws -> T { try body() }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let wHome = root.appendingPathComponent("w-home", isDirectory: true)
        let sHome = root.appendingPathComponent("s-home", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wHome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sHome, withIntermediateDirectories: true)

        let binary = bin.appendingPathComponent("agy")
        try "#!/bin/sh\nexit 0\n".write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let tokenW = makeToken(email: "w@example.com")
        let tokenS = makeToken(email: "s@example.com")
        try AntigravityCLIService.writeKeychainToken(tokenW, homeDirectory: wHome.path)
        try AntigravityCLIService.writeKeychainToken(tokenS, homeDirectory: sHome.path)

        let tokenStore = InMemoryTokenStore(initial: tokenS)
        let validUsageJSON = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.9}]}]}}}
        """.utf8)
        let service = AntigravityCLIService(
            extraSearchPaths: [bin.path],
            keychainTokens: tokenStore,
            executionGate: AntigravityCLIExecutionGate(),
            usageRunner: { _, _, _ in
                AntigravityCLIService.UsageCommandResult(
                    exitCode: 0,
                    stdoutData: validUsageJSON,
                    stderrData: Data(),
                    authRequired: false,
                    timedOut: false,
                    cancelled: false
                )
            }
        )

        let activated = await service.activateAccountToken(homeDirectory: wHome.path, holdSeconds: 0.25)
        XCTAssertTrue(activated)

        let start = Date()
        _ = try await service.fetchUsage(homeDirectory: sHome.path, expectedEmail: "s@example.com")
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(elapsed, 0.20, "切换账号后的保护窗口内，不得立即覆写全局钥匙串去查询另一个账号")
        let finalToken = try tokenStore.currentToken()
        XCTAssertEqual(finalToken.flatMap { tokenStore.email(from: $0) }, "w@example.com")
    }

    func testCurrentKeychainSessionSerializesWithInFlightFetchUsage() async throws {
        final class InMemoryTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
            private let lock = NSLock()
            var token: String?
            init(initial: String?) { self.token = initial }
            func currentToken() throws -> String? { lock.withLock { token } }
            func applyToken(_ token: String?) throws { lock.withLock { self.token = token } }
            func email(from token: String) -> String? {
                AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
            }
            func performSerialized<T>(_ body: () throws -> T) throws -> T { try body() }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let otherHome = root.appendingPathComponent("other-home", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherHome, withIntermediateDirectories: true)

        let binary = bin.appendingPathComponent("agy")
        try "#!/bin/sh\nexit 0\n".write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let activeToken = makeToken(email: "active@example.com")
        let otherToken = makeToken(email: "other@example.com")
        try AntigravityCLIService.writeKeychainToken(otherToken, homeDirectory: otherHome.path)

        let tokenStore = InMemoryTokenStore(initial: activeToken)
        let validUsageJSON = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.9}]}]}}}
        """.utf8)

        let runnerEntered = AsyncStream<Void>.makeStream()
        let runnerRelease = AsyncStream<Void>.makeStream()

        let service = AntigravityCLIService(
            extraSearchPaths: [bin.path],
            keychainTokens: tokenStore,
            executionGate: AntigravityCLIExecutionGate(),
            usageRunner: { _, _, _ in
                runnerEntered.continuation.yield()
                for await _ in runnerRelease.stream { break }
                return AntigravityCLIService.UsageCommandResult(
                    exitCode: 0,
                    stdoutData: validUsageJSON,
                    stderrData: Data(),
                    authRequired: false,
                    timedOut: false,
                    cancelled: false
                )
            }
        )

        let fetchTask = Task {
            try await service.fetchUsage(homeDirectory: otherHome.path, expectedEmail: "other@example.com")
        }
        for await _ in runnerEntered.stream { break }

        let sessionTask = Task {
            await service.currentKeychainSession()
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        runnerRelease.continuation.yield()
        runnerRelease.continuation.finish()

        _ = try await fetchTask.value
        let session = await sessionTask.value
        XCTAssertEqual(session?.email, "active@example.com")
        XCTAssertEqual(session?.token, activeToken)
    }

    func testFetchUsageDeferDoesNotOverwriteExternalKeychainSwitch() async throws {
        final class InMemoryTokenStore: AntigravityKeychainTokenStoring, @unchecked Sendable {
            private let lock = NSLock()
            var token: String?
            init(initial: String?) { self.token = initial }
            func currentToken() throws -> String? { lock.withLock { token } }
            func applyToken(_ token: String?) throws { lock.withLock { self.token = token } }
            func email(from token: String) -> String? {
                AntigravityKeychainTokenStore.decodeToken(token)?["id_token_email"] as? String
            }
            func performSerialized<T>(_ body: () throws -> T) throws -> T { try body() }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        let wHome = root.appendingPathComponent("w-home", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wHome, withIntermediateDirectories: true)

        let binary = bin.appendingPathComponent("agy")
        try "#!/bin/sh\nexit 0\n".write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let sToken = makeToken(email: "s@example.com")
        let wToken = makeToken(email: "w@example.com")
        let externalToken = makeToken(email: "other@example.com")
        try AntigravityCLIService.writeKeychainToken(wToken, homeDirectory: wHome.path)

        let tokenStore = InMemoryTokenStore(initial: sToken)
        let validUsageJSON = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","name":"Five Hour","window":"5h","remaining_fraction":0.9}]}]}}}
        """.utf8)

        let service = AntigravityCLIService(
            extraSearchPaths: [bin.path],
            keychainTokens: tokenStore,
            executionGate: AntigravityCLIExecutionGate(),
            usageRunner: { _, _, _ in
                try tokenStore.applyToken(externalToken)
                return AntigravityCLIService.UsageCommandResult(
                    exitCode: 0,
                    stdoutData: validUsageJSON,
                    stderrData: Data(),
                    authRequired: false,
                    timedOut: false,
                    cancelled: false
                )
            }
        )

        _ = try await service.fetchUsage(homeDirectory: wHome.path, expectedEmail: "w@example.com")
        let finalToken = try tokenStore.currentToken()
        XCTAssertEqual(finalToken.flatMap { tokenStore.email(from: $0) }, "other@example.com")
    }

    @MainActor
    func testRefreshAllAccountStatusesSkipsNonActiveAntigravityAccounts() async throws {
        let suiteName = "oneboard-agy-refresh-active-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-agy-refresh-active-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let homeW = tempRoot.appendingPathComponent("home-w", isDirectory: true)
        let homeS = tempRoot.appendingPathComponent("home-s", isDirectory: true)
        try FileManager.default.createDirectory(at: homeW, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: homeS, withIntermediateDirectories: true)

        let store = GeminiAccountStore(defaults: defaults)
        let accountW = GeminiAccountProfile(title: "w@example.com", email: "w@example.com", agyHomePath: homeW.path)
        let accountS = GeminiAccountProfile(title: "s@example.com", email: "s@example.com", agyHomePath: homeS.path)
        store.add(accountW)
        store.add(accountS)
        store.activeAccountID = accountW.id

        let cli = StubAntigravityCLIProvider()
        cli.binaryPath = "/tmp/agy"
        cli.fetchResult = .success(AntigravityQuotaSnapshot(buckets: [], fetchedAt: Date(), accountEmail: "w@example.com"))

        let service = GeminiAccountService(
            store: store,
            vault: InMemoryGeminiVault(),
            cliFile: GeminiCLICredentialFile(geminiHome: tempRoot.appendingPathComponent("unused-cli")),
            statusProvider: StubGeminiStatusProvider(),
            modelConfigWriter: NoopAntigravityConfigWriter(),
            antigravityCLI: cli
        )
        let vm = GeminiAccountViewModel(
            service: service,
            browserOpener: StubGeminiBrowserOpener(),
            antigravityCLI: cli,
            store: store,
            antigravityAccountsRoot: { tempRoot }
        )

        await vm.refreshAllAccountStatuses()
        XCTAssertEqual(cli.fetchedHomeDirectories, [homeW.path])
    }

    @MainActor
    func testSyncExternalAntigravityAccountPrefersDesktopEmailAndRealignsKeychain() async throws {
        let suiteName = "oneboard-agy-desktop-align-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-agy-desktop-align-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let homeW = tempRoot.appendingPathComponent("home-w", isDirectory: true)
        let homeS = tempRoot.appendingPathComponent("home-s", isDirectory: true)
        try FileManager.default.createDirectory(at: homeW, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: homeS, withIntermediateDirectories: true)

        let tokenW = makeToken(email: "w1317548922@gmail.com")
        let tokenS = makeToken(email: "s1317548922@gmail.com")
        try AntigravityCLIService.writeKeychainToken(tokenW, homeDirectory: homeW.path)
        try AntigravityCLIService.writeKeychainToken(tokenS, homeDirectory: homeS.path)

        let store = GeminiAccountStore(defaults: defaults)
        let accountW = GeminiAccountProfile(title: "w1317548922@gmail.com", email: "w1317548922@gmail.com", agyHomePath: homeW.path)
        let accountS = GeminiAccountProfile(title: "s1317548922@gmail.com", email: "s1317548922@gmail.com", agyHomePath: homeS.path)
        store.add(accountW)
        store.add(accountS)
        store.activeAccountID = accountS.id

        let cli = StubAntigravityCLIProvider()
        cli.activateResult = true
        cli.desktopAccountEmail = "w1317548922@gmail.com"
        cli.keychainSession = AntigravityKeychainSession(email: "s1317548922@gmail.com", token: tokenS)

        let service = GeminiAccountService(
            store: store,
            vault: InMemoryGeminiVault(),
            cliFile: GeminiCLICredentialFile(geminiHome: tempRoot.appendingPathComponent("unused-cli")),
            statusProvider: StubGeminiStatusProvider(),
            modelConfigWriter: NoopAntigravityConfigWriter(),
            antigravityCLI: cli
        )
        let vm = GeminiAccountViewModel(
            service: service,
            browserOpener: StubGeminiBrowserOpener(),
            antigravityCLI: cli,
            store: store,
            antigravityAccountsRoot: { tempRoot }
        )

        let result = await vm.syncExternalAntigravityAccount(force: true)
        XCTAssertEqual(result, .activatedExisting(accountW.id, tokenUpdated: false))
        XCTAssertEqual(vm.activeAccountID, accountW.id)
        XCTAssertEqual(cli.activatedHomeDirectories, [homeW.path])
    }
}
