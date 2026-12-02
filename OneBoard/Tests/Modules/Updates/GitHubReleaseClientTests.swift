import XCTest
@testable import OneBoardKit

final class GitHubReleaseClientTests: XCTestCase {
    override func tearDown() {
        MockUpdateURLProtocol.handler = nil
        super.tearDown()
    }

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockUpdateURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testFetchReleasesFiltersDraftAndPrereleaseAndComputesIncrementalNotes() async throws {
        let payload = """
        [
          {
            "tag_name": "v1.0.4-rc1",
            "name": "RC",
            "body": "prerelease",
            "published_at": "2026-12-03T00:00:00Z",
            "html_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v1.0.4-rc1",
            "draft": false,
            "prerelease": true,
            "assets": []
          },
          {
            "tag_name": "v1.0.3",
            "name": "OneBoard v1.0.3",
            "body": "- Feature C",
            "published_at": "2026-12-02T10:00:00Z",
            "html_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v1.0.3",
            "draft": false,
            "prerelease": false,
            "assets": [
              {
                "name": "OneBoard.dmg",
                "size": 1024,
                "browser_download_url": "https://example.com/OneBoard-1.0.3.dmg"
              },
              {
                "name": "OneBoard.dmg.sha256",
                "size": 80,
                "browser_download_url": "https://example.com/OneBoard-1.0.3.dmg.sha256"
              }
            ]
          },
          {
            "tag_name": "v1.0.2",
            "name": "OneBoard v1.0.2",
            "body": "- Fix B",
            "published_at": "2026-12-01T10:00:00Z",
            "html_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v1.0.2",
            "draft": false,
            "prerelease": false,
            "assets": []
          },
          {
            "tag_name": "v1.0.1",
            "name": "OneBoard v1.0.1",
            "body": "- Baseline",
            "published_at": "2026-11-30T10:00:00Z",
            "html_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v1.0.1",
            "draft": false,
            "prerelease": false,
            "assets": []
          }
        ]
        """.data(using: .utf8)!

        MockUpdateURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["ETag": "\"v103\""]
            )!
            return (response, payload)
        }

        let client = GitHubReleaseClient(
            session: makeMockSession(),
            endpoint: URL(string: "https://api.github.com/repos/WLJDSG/OneBoard-Releases/releases")!,
            fallbackEndpoint: nil
        )

        let releases = try await client.fetchReleases(bypassCache: true)
        XCTAssertEqual(releases.map(\.version.rawString), ["1.0.3", "1.0.2", "1.0.1"])
        XCTAssertEqual(releases.first?.dmgAsset?.name, "OneBoard.dmg")
        XCTAssertEqual(releases.first?.sha256Asset?.name, "OneBoard.dmg.sha256")

        let evaluation = GitHubReleaseClient.evaluate(
            currentVersion: AppVersion(major: 1, minor: 0, patch: 1),
            releases: releases
        )
        XCTAssertEqual(evaluation.latest?.version, AppVersion(major: 1, minor: 0, patch: 3))
        XCTAssertEqual(evaluation.incremental.map(\.version.rawString), ["1.0.3", "1.0.2"])
    }

    func testBackgroundCheckUsesETagCacheAndHandles304() async throws {
        let payload = """
        [
          {
            "tag_name": "v1.0.1",
            "name": "v1.0.1",
            "body": "Initial",
            "published_at": "2026-12-01T10:00:00Z",
            "html_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v1.0.1",
            "draft": false,
            "prerelease": false,
            "assets": []
          }
        ]
        """.data(using: .utf8)!

        var requestCount = 0
        var sawIfNoneMatch: String?
        MockUpdateURLProtocol.handler = { request in
            requestCount += 1
            if requestCount == 1 {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["ETag": "\"etag-101\""]
                )!
                return (response, payload)
            } else {
                sawIfNoneMatch = request.value(forHTTPHeaderField: "If-None-Match")
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 304,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (response, Data())
            }
        }

        let client = GitHubReleaseClient(
            session: makeMockSession(),
            endpoint: URL(string: "https://api.github.com/repos/WLJDSG/OneBoard-Releases/releases")!,
            fallbackEndpoint: nil
        )

        let first = try await client.fetchReleases(bypassCache: false)
        let second = try await client.fetchReleases(bypassCache: false)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(sawIfNoneMatch, "\"etag-101\"")
    }

    func testPrefersStaticManifestWithoutCallingFallbackWhenManifestSucceeds() async throws {
        let manifestURL = URL(string: "https://github.com/WLJDSG/OneBoard-Releases/releases/latest/download/releases.json")!
        let fallbackURL = URL(string: "https://api.github.com/repos/WLJDSG/OneBoard-Releases/releases")!
        let payload = """
        [
          {
            "tag_name": "v1.0.3",
            "name": "OneBoard v1.0.3",
            "body": "- Manifest",
            "published_at": "2026-12-03T02:00:00Z",
            "html_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v1.0.3",
            "draft": false,
            "prerelease": false,
            "assets": []
          }
        ]
        """.data(using: .utf8)!

        var requestedURLs: [URL] = []
        MockUpdateURLProtocol.handler = { request in
            requestedURLs.append(request.url!)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, payload)
        }

        let client = GitHubReleaseClient(
            session: makeMockSession(),
            endpoint: manifestURL,
            fallbackEndpoint: fallbackURL
        )

        let releases = try await client.fetchReleases(bypassCache: true)
        XCTAssertEqual(releases.map(\.version.rawString), ["1.0.3"])
        XCTAssertEqual(requestedURLs, [manifestURL])
    }

    func testFallsBackToGitHubAPIWhenStaticManifestReturns404() async throws {
        let manifestURL = URL(string: "https://github.com/WLJDSG/OneBoard-Releases/releases/latest/download/releases.json")!
        let fallbackURL = URL(string: "https://api.github.com/repos/WLJDSG/OneBoard-Releases/releases")!
        let fallbackPayload = """
        [
          {
            "tag_name": "v1.0.2",
            "name": "OneBoard v1.0.2",
            "body": "- Fallback API",
            "published_at": "2026-12-03T00:00:00Z",
            "html_url": "https://github.com/WLJDSG/OneBoard-Releases/releases/tag/v1.0.2",
            "draft": false,
            "prerelease": false,
            "assets": []
          }
        ]
        """.data(using: .utf8)!

        var requestedURLs: [URL] = []
        MockUpdateURLProtocol.handler = { request in
            requestedURLs.append(request.url!)
            if request.url == manifestURL {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 404,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (response, Data())
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, fallbackPayload)
        }

        let client = GitHubReleaseClient(
            session: makeMockSession(),
            endpoint: manifestURL,
            fallbackEndpoint: fallbackURL
        )

        let releases = try await client.fetchReleases(bypassCache: true)
        XCTAssertEqual(releases.map(\.version.rawString), ["1.0.2"])
        XCTAssertEqual(requestedURLs, [manifestURL, fallbackURL])
    }
}

private final class MockUpdateURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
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
