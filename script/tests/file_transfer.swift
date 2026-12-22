import AppKit
import Network

#if ONEBOARD_LANDROP_TEST
@main
struct FileTransferCheck {
    @MainActor static func wait(_ label: String, until ready: () -> Bool) async throws {
        for _ in 0..<250 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        fatalError("Timeout: \(label)")
    }

    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let bundle = Bundle(url: URL(fileURLWithPath: CommandLine.arguments[2]))!
        try bundle.loadAndReturnError()
        let cls: AnyObject = NSClassFromString("OneBoardFinderEnhancementsEntry")!
        let finder = cls.perform(NSSelectorFromString("new"))!.takeRetainedValue() as! OneBoardNativePluginEntryPoint
        let staging = OneBoardFileStagingPluginEntry()
        let server = LanDropServer.shared
        server.receiveDirectoryURL = root
        var received = [URL]()
        server.onReceiveFile = { received.append($0) }
        server.onReceiveText = { _ in fatalError("stale text") }
        finder.activate()
        staging.activate()
        defer { finder.deactivate(); staging.deactivate() }
        server.start()
        try await wait("listener") { server.isRunning }
        let token = server.token
        let port = server.port
        func upload(_ name: String) -> NWConnection {
            let client = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            client.start(queue: .global())
            let header = "POST /api/s/\(token)/upload?name=\(name) HTTP/1.1\r\nHost: localhost\r\nContent-Length: 6\r\n\r\nabc"
            client.send(content: Data(header.utf8), completion: .contentProcessed { error in precondition(error == nil) })
            return client
        }
        let first = upload("complete.bin")
        defer { first.cancel() }
        try await wait("partial upload") { server.activeTransfers == 1 }
        finder.deactivate()
        precondition(finder.performAction?("finder.protocol", payloadJSON: nil) == nil)
        first.send(content: Data("def".utf8), completion: .contentProcessed { error in precondition(error == nil) })
        try await wait("completed without Finder") { received.count == 1 && server.activeTransfers == 0 }
        let saved = received[0]
        let bytes = try await Task.detached { try Data(contentsOf: saved) }.value
        precondition(bytes == Data("abcdef".utf8) && server.token == token)

        finder.activate()
        let second = upload("partial.bin")
        defer { second.cancel() }
        try await wait("second upload") { server.activeTransfers == 1 }
        server.inCurrentSession(token) { $0.recordReceivedText("expired") }
        staging.deactivate()
        precondition(!server.isRunning && server.token.isEmpty && server.port == 0 && server.activeTransfers == 0)
        precondition(finder.performAction?("finder.protocol", payloadJSON: nil) == "1")
        let closed = await withCheckedContinuation { continuation in
            second.receive(minimumIncompleteLength: 1, maximumLength: 32) { _, _, done, error in
                continuation.resume(returning: done || error != nil)
            }
        }
        precondition(closed)
        staging.activate()
        server.start()
        try await wait("new listener") { server.isRunning }
        server.inCurrentSession(token) { $0.beginTransfer() }
        server.inCurrentSession(token) { $0.recordReceivedText("old session") }
        await withCheckedContinuation { done in
            DispatchQueue.main.async { done.resume() }
        }
        precondition(server.token != token && server.activeTransfers == 0 && received.count == 1)
        precondition(!server.sessionState.registerTempZip(saved, session: token))
        let files = try await Task.detached { try FileManager.default.contentsOfDirectory(atPath: root.path) }.value
        precondition(files == ["complete.bin"])
        print("Loopback upload, Finder isolation, staging cancellation, partial cleanup and new session passed")
    }
}
#endif
