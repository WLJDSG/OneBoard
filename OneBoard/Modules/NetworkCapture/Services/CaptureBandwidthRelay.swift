import OneBoardCore
import Foundation
import Network

/// A byte-preserving TCP relay. Per-connection backpressure limits both directions
/// without blocking mitmproxy's event loop or decoding TLS/application payloads.
final class CaptureBandwidthRelay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "oneboard.capture.bandwidth")
    private var listener: NWListener?
    private var pairs: [UUID: (NWConnection, NWConnection)] = [:]
    private var generation = UUID()
    func start(host: String, port: Int, enginePort: Int, deviceIP: String, uploadKB: Int, downloadKB: Int,
               state: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in
            do {
                let token = UUID(); generation = token
                let parameters = NWParameters.tcp
                parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(port))!)
                let listener = try NWListener(using: parameters)
                self.listener = listener
                listener.stateUpdateHandler = { status in
                    switch status {
                    case .ready: state(nil)
                    case .failed: state("限速代理端口无法监听，请检查端口占用")
                    default: break
                    }
                }
                listener.newConnectionHandler = { [weak self] client in
                    guard let self, self.generation == token, self.pairs.count < 64 else { client.cancel(); return }
                    if !deviceIP.isEmpty, case let .hostPort(host, _) = client.endpoint,
                       ![deviceIP, "127.0.0.1", "::1"].contains(String(describing: host)) { client.cancel(); return }
                    let upstream = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(enginePort))!, using: .tcp)
                    let id = UUID(); self.pairs[id] = (client, upstream)
                    client.stateUpdateHandler = { [weak self] status in if case .failed = status { self?.close(id) } }
                    upstream.stateUpdateHandler = { [weak self] status in
                        guard let self else { return }
                        if case .ready = status {
                            self.forward(client, to: upstream, id: id, rate: uploadKB * 1024, token: token)
                            self.forward(upstream, to: client, id: id, rate: downloadKB * 1024, token: token)
                        }
                        if case .failed = status { self.close(id) }
                    }
                    client.start(queue: self.queue); upstream.start(queue: self.queue)
                }
                listener.start(queue: queue)
            } catch { state("限速代理无法启动：" + error.localizedDescription) }
        }
    }
    private func forward(_ source: NWConnection, to destination: NWConnection, id: UUID, rate: Int, token: UUID) {
        guard generation == token, pairs[id] != nil else { return }
        source.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, complete, error in
            guard let self, self.generation == token, self.pairs[id] != nil else { return }
            if error != nil { self.close(id); return }
            let delay = rate > 0 ? Double(data?.count ?? 0) / Double(rate) : 0
            self.queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.generation == token, self.pairs[id] != nil else { return }
                destination.send(content: data, contentContext: complete ? .finalMessage : .defaultMessage, isComplete: complete, completion: .contentProcessed { [weak self] error in
                    guard let self else { return }
                    if error != nil { self.close(id) }
                    else if !complete { self.forward(source, to: destination, id: id, rate: rate, token: token) }
                    // Preserve TCP half-close so a request with EOF can still receive its response.
                    else if source === self.pairs[id]?.1 { self.close(id) }
                })
            }
        }
    }
    private func close(_ id: UUID) {
        guard let pair = pairs.removeValue(forKey: id) else { return }
        pair.0.stateUpdateHandler = nil; pair.1.stateUpdateHandler = nil
        pair.0.cancel(); pair.1.cancel()
    }
    func stop() {
        queue.async { [self] in
            generation = UUID(); listener?.stateUpdateHandler = nil; listener?.newConnectionHandler = nil; listener?.cancel(); listener = nil
            for id in Array(pairs.keys) { close(id) }
        }
    }
}

struct CaptureLocalMockRoute: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var enabled = true
    var method = "GET"
    var pathPattern = "/api/v1/example"
    var statusCode = 200
    var delayMs = 0
    var contentType = "application/json; charset=utf-8"
    var responseBody = "{\n  \"ok\": true\n}"
    var hitCount = 0

    static func fromFlow(_ flow: CaptureFlow) -> CaptureLocalMockRoute {
        let rawPath = flow.path.split(separator: "?").first.map(String.init) ?? (flow.path.isEmpty ? "/" : flow.path)
        let bodyData = flow.responseDecoded ?? flow.responseBody
        let formattedBody = CaptureComparison.body(bodyData, stripNoise: false)
        return CaptureLocalMockRoute(
            enabled: true,
            method: flow.method.uppercased(),
            pathPattern: rawPath.hasPrefix("/") ? rawPath : "/" + rawPath,
            statusCode: flow.status > 0 ? flow.status : 200,
            delayMs: 0,
            contentType: flow.contentType.isEmpty ? "application/json; charset=utf-8" : flow.contentType,
            responseBody: formattedBody.isEmpty ? "{}" : formattedBody,
            hitCount: 0
        )
    }

    func matches(method incomingMethod: String, path incomingPath: String) -> Bool {
        guard enabled else { return false }
        if method != "*" && method.uppercased() != incomingMethod.uppercased() {
            return false
        }
        let cleanIncoming = incomingPath.split(separator: "?").first.map(String.init) ?? incomingPath
        let patternSegments = pathPattern.split(separator: "/", omittingEmptySubsequences: true)
        let pathSegments = cleanIncoming.split(separator: "/", omittingEmptySubsequences: true)
        guard patternSegments.count == pathSegments.count else { return false }
        for (pat, seg) in zip(patternSegments, pathSegments) {
            if pat == "*" || pat.hasPrefix(":") { continue }
            if pat != seg { return false }
        }
        return true
    }
}

struct CaptureLocalMockHit: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let method: String
    let path: String
    let statusCode: Int
    let delayMs: Int
}

@MainActor
final class CaptureLocalMockServer: ObservableObject {
    @Published var port: Int = 9090
    @Published var isRunning = false
    @Published var routes: [CaptureLocalMockRoute] = []
    @Published var recentHits: [CaptureLocalMockHit] = []
    @Published var lastError: String = ""

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "oneboard.capture.localmock", qos: .userInitiated)

    var baseURLString: String {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "localhost"
        components.port = port
        return components.string ?? "http://localhost:\(port)"
    }

    func importFlows(_ flows: [CaptureFlow]) {
        for flow in flows {
            let route = CaptureLocalMockRoute.fromFlow(flow)
            if let existingIdx = routes.firstIndex(where: { $0.method == route.method && $0.pathPattern == route.pathPattern }) {
                routes[existingIdx].statusCode = route.statusCode
                routes[existingIdx].responseBody = route.responseBody
                routes[existingIdx].contentType = route.contentType
            } else {
                routes.append(route)
            }
        }
    }

    func start() {
        stop()
        lastError = ""
        guard (1024...65535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            lastError = L10n.tr("端口应在 1024–65535 之间")
            return
        }
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
            let listener = try NWListener(using: params)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.lastError = ""
                    case .failed(let error):
                        self.isRunning = false
                        self.lastError = error.localizedDescription
                        self.stop()
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            lastError = error.localizedDescription
            isRunning = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private nonisolated func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self, let data, !data.isEmpty, error == nil else {
                connection.cancel()
                return
            }
            let raw = String(decoding: data, as: UTF8.self)
            let lines = raw.components(separatedBy: "\r\n")
            let firstLine = lines.first ?? ""
            let parts = firstLine.split(separator: " ").map(String.init)
            guard parts.count >= 2 else {
                self.sendResponse(connection: connection, statusCode: 400, contentType: "text/plain", body: Data("Bad Request".utf8), allowedOrigin: nil)
                return
            }
            let method = parts[0].uppercased()
            let path = parts[1]
            let requestOrigin = Self.extractLoopbackOrigin(from: lines)

            if method == "OPTIONS" {
                self.sendResponse(connection: connection, statusCode: 204, contentType: "text/plain", body: Data(), allowedOrigin: requestOrigin)
                return
            }

            Task { @MainActor in
                if let idx = self.routes.firstIndex(where: { $0.matches(method: method, path: path) }) {
                    let route = self.routes[idx]
                    self.routes[idx].hitCount += 1
                    self.recordHit(method: method, path: path, statusCode: route.statusCode, delayMs: route.delayMs)
                    let delayMs = max(0, min(15_000, route.delayMs))
                    let bodyData = Data(route.responseBody.utf8)
                    let contentType = route.contentType
                    let statusCode = route.statusCode
                    if delayMs > 0 {
                        try? await Task.sleep(for: .milliseconds(delayMs))
                    }
                    self.sendResponse(connection: connection, statusCode: statusCode, contentType: contentType, body: bodyData, allowedOrigin: requestOrigin)
                } else {
                    self.recordHit(method: method, path: path, statusCode: 404, delayMs: 0)
                    let msg = "{\"error\":\"No matching OneBoard mock route\",\"method\":\"\(method)\",\"path\":\"\(path)\"}"
                    self.sendResponse(connection: connection, statusCode: 404, contentType: "application/json; charset=utf-8", body: Data(msg.utf8), allowedOrigin: requestOrigin)
                }
            }
        }
    }

    private nonisolated static func extractLoopbackOrigin(from lines: [String]) -> String? {
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            if line.lowercased().hasPrefix("origin:") {
                let value = line.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: value),
                   let host = url.host?.lowercased(),
                   ["localhost", "127.0.0.1", "::1"].contains(host) {
                    return value
                }
            }
        }
        return nil
    }

    private func recordHit(method: String, path: String, statusCode: Int, delayMs: Int) {
        recentHits.insert(CaptureLocalMockHit(timestamp: Date(), method: method, path: path, statusCode: statusCode, delayMs: delayMs), at: 0)
        if recentHits.count > 50 { recentHits.removeLast(recentHits.count - 50) }
    }

    private nonisolated func sendResponse(connection: NWConnection, statusCode: Int, contentType: String, body: Data, allowedOrigin: String?) {
        let reason = HTTPURLResponse.localizedString(forStatusCode: statusCode).capitalized
        var headerLines = [
            "HTTP/1.1 \(statusCode) \(reason)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)"
        ]
        if let allowedOrigin {
            headerLines.append("Access-Control-Allow-Origin: \(allowedOrigin)")
            headerLines.append("Access-Control-Allow-Methods: GET, POST, PUT, PATCH, DELETE, OPTIONS")
            headerLines.append("Access-Control-Allow-Headers: Content-Type, Authorization, X-Requested-With")
        }
        headerLines.append("Connection: close")
        headerLines.append("")
        headerLines.append("")
        var payload = Data(headerLines.joined(separator: "\r\n").utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
