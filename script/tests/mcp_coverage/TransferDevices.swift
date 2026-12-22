import AppKit
import Foundation
import Network

// An in-process connection pair. Neither endpoint has a socket or access to a real network.
final class FixtureListener: @unchecked Sendable {
    static weak var active: FixtureListener?
    static var portBusy = false
    var port: NWEndpoint.Port? = 12000
    var stateUpdateHandler: ((NWListener.State) -> Void)?
    var newConnectionHandler: ((FixtureConnection) -> Void)?
    init(using: NWParameters, on: NWEndpoint.Port) throws {
        if Self.portBusy { throw NWError.posix(.EADDRINUSE) }
    }
    func start(queue: DispatchQueue) {
        Self.active = self
        stateUpdateHandler?(.ready)
    }
    func cancel() {
        if Self.active === self { Self.active = nil }
        stateUpdateHandler?(.cancelled)
    }
}

final class FixtureConnection: @unchecked Sendable {
    var stateUpdateHandler: ((NWConnection.State) -> Void)?
    private let lock = NSLock()
    private var chunks: [Data]
    private var sent = Data()
    private var closed = false
    private var pending: ((Data?, NWConnection.ContentContext?, Bool, NWError?) -> Void)?
    private let stall: Bool
    var finished: Bool { lock.withLock { closed } }
    var waiting: Bool { lock.withLock { pending != nil } }
    var response: Data { lock.withLock { sent } }
    var text: String { String(decoding: response, as: UTF8.self) }

    init(_ request: String, rest: [String] = [], stall: Bool = false) {
        self.chunks = ([request] + rest).map { Data($0.utf8) }
        self.stall = stall
    }

    func start(queue: DispatchQueue) {}
    func cancel() {
        let callback = lock.withLock { () -> ((Data?, NWConnection.ContentContext?, Bool, NWError?) -> Void)? in
            guard !closed else { return nil }
            closed = true
            defer { pending = nil }
            return pending
        }
        callback?(nil, nil, true, .posix(.ECANCELED))
        stateUpdateHandler?(.cancelled)
        stateUpdateHandler = nil
    }

    func send(content: Data?, contentContext: NWConnection.ContentContext = .defaultMessage,
              isComplete: Bool = true, completion: NWConnection.SendCompletion) {
        if let content { lock.withLock { sent.append(content) } }
        if case .contentProcessed(let callback) = completion { callback(nil) }
    }

    func receive(minimumIncompleteLength: Int, maximumLength: Int,
                 completion: @escaping (Data?, NWConnection.ContentContext?, Bool, NWError?) -> Void) {
        if chunks.isEmpty && stall {
            lock.withLock { pending = completion }
            return
        }
        let data = chunks.isEmpty ? nil : chunks.removeFirst()
        completion(data, .defaultMessage, data == nil, nil)
    }
}

@MainActor enum FixtureConsent {
    static var allowed = false
    static var prompts = [String]()
    static func confirm(_ name: String, completion: @escaping (Bool) -> Void) {
        prompts.append(name)
        completion(allowed)
    }
}

final class FixtureDragBoard {
    var changeCount = 0
    var types: [NSPasteboard.PasteboardType]?
}

@MainActor enum FixturePill {
    static var updates = 0
    static func updateVisibility() { updates += 1 }
}


extension FileDropTarget.Destination {
    nonisolated static func urls(_ board: FixtureDragBoard) -> [URL] { [] }
}

