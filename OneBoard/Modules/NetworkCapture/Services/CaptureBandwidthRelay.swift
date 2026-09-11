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
