import Foundation

// A private URLSession uses this instead of opening sockets. There is no fallback for unknown URLs.
final class FixtureHTTP: URLProtocol {
    struct Reply {
        var status: Int
        var body: Data
        var headers = [String: String]()
    }

    private static let lock = NSLock()
    private static var requests = [URLRequest]()
    private static var responses = [String: Reply]()
    static var configuration: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureHTTP.self]
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        return config
    }
    static func serve(_ url: String, _ status: Int, _ body: Data = Data(), headers: [String: String] = [:]) {
        lock.withLock {
            precondition(responses.count < 100)
            responses[url] = Reply(status: status, body: body, headers: headers)
        }
    }
    static func calls(_ url: String) -> [URLRequest] {
        lock.withLock { requests.filter { $0.url?.absoluteString == url } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { fatalError("URL") }
        let reply = Self.lock.withLock {
            precondition(Self.requests.count < 256)
            Self.requests.append(request)
            return Self.responses[url.absoluteString]
        }
        guard let reply, reply.status > 0 else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

