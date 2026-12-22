import Foundation

// Nothing in this device can start a process, read traffic, install trust or send a request.
@MainActor final class FixtureCaptureEngine {
    var event: (([String: Any]) -> Void)?
    var isRunning = false
    var processID: Int32? { isRunning ? getpid() : nil }
    var busy = false
    var starts = 0
    var sends = [String]()
    func start(_ config: CaptureConfiguration, certificateOnly: Bool = false, replayOnly: Bool = false) throws {
        starts += 1
        if busy { throw CaptureFailure(message: "busy") }
        isRunning = true
    }
    func send(_ message: [String: Any]) throws {
        guard isRunning, let action = message["action"] as? String else { throw Failure("NO_ENGINE") }
        sends.append(action)
    }
    func stop() {
        if !isRunning { return }
        isRunning = false
        event?(["event": "stopped", "code": 0])
    }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["capture": workbench, "lease": lease]

    private static func wait(_ label: String, until ready: () -> Bool) async throws {
        for _ in 0..<500 {
            if ready() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw Failure(label)
    }

    private static func model(_ repo: CaptureRepository, trusted: Bool) -> CaptureViewModel {
        let value = CaptureViewModel(repository: repo, certificateReader: { _ in
            CaptureCertificateStatus(exists: true, trusted: trusted, fingerprint: "fixture")
        })
        value.configuration.networkService = "Fixture"
        value.configuration.automaticallySelectNetworkService = false
        value.configuration.useSystemProxy = false
        return value
    }

    private static func sample() -> CaptureFlow {
        var item = CaptureFlow()
        item.url = "https://fixture.invalid/one?token=fixture-secret"
        item.status = 200
        item.requestHeaders = [.init(name: "Authorization", value: "fixture-secret")]
        item.requestBody = Data(#"{"nested":[{"password":"fixture-secret","keep":"visible"}]}"#.utf8)
        item.responseHeaders = [.init(name: "Content-Type", value: "application/json")]
        item.responseBody = Data(#"{"status":true}"#.utf8)
        item.tags = "red"
        return item
    }

    private static func workbench(_ c: Checks) async throws {
        let database = c.home.appendingPathComponent("flows.db")
        let repo = CaptureRepository(databaseURL: database)
        let denied = model(repo, trusted: false)
        denied.start()
        try await wait("CERTIFICATE") { denied.state == .certificate }
        try c.require(denied.showCertificate && denied.runtime.starts == 0 && !denied.isCertificateTrusted, "certificate_required")
        denied.stop()
        await denied.resumeAfterCertificate()
        try c.require(!denied.active && !denied.showCertificate && denied.runtime.starts == 0, "certificate_cancel")
        let unavailable = CaptureViewModel(repository: repo, certificateReader: { _ in throw CocoaError(.fileReadNoPermission) })
        unavailable.start()
        try await wait("DENIED") { unavailable.state == .failed }
        try c.require(!unavailable.active && !unavailable.error.isEmpty && unavailable.runtime.starts == 0, "certificate_denied")
        let gate = DispatchSemaphore(value: 0)
        let slow = CaptureViewModel(repository: repo, certificateReader: { _ in
            _ = gate.wait(timeout: .now() + 2)
            return CaptureCertificateStatus(exists: true, trusted: true, fingerprint: "late")
        })
        slow.configuration.useSystemProxy = false
        slow.start()
        slow.stop()
        gate.signal()
        try await Task.sleep(nanoseconds: 40_000_000)
        try c.require(!slow.active && slow.runtime.starts == 0 && !slow.showCertificate, "start_cancel")
        let failed = model(repo, trusted: true)
        failed.runtime.busy = true
        failed.start()
        try await wait("BUSY") { failed.state == .failed }
        try c.require(!failed.active && failed.error == "busy" && !failed.runtime.isRunning, "occupied")
        var bad = CaptureConfiguration()
        bad.port = 65536
        let args = try? bad.arguments(directory: c.home, addon: database)
        try c.require(args == nil, "invalid_port")
        let app = model(repo, trusted: true)
        app.start()
        app.start()
        try await wait("START") { app.runtime.isRunning }
        app.runtime.event?(["event": "ready"])
        try c.require(app.state == .running && app.runtime.starts == 1 && app.isCertificateTrusted, "ready_once")
        app.pause()
        try c.require(app.state == .paused && app.runtime.sends == ["pause"], "capture_paused")
        app.pause()
        try c.require(app.state == .running && app.runtime.sends == ["pause", "pause"], "capture_resume")
        let first = sample()
        var other = CaptureFlow()
        other.method = "POST"
        other.url = "https://second.invalid/two"
        other.status = 504
        other.duration = 1800
        var updated = first
        updated.duration = 24
        app.runtime.event?(["event": "flows", "flows": [first, other, updated]])
        try c.require(app.flows.count == 2 && app.flows.allSatisfy { $0.sessionID == app.session.id } &&
                      app.flows.first { $0.id == first.id }?.duration == 24, "flow_dedupe")
        app.filter = "异常"
        app.selectVisible()
        try c.require(app.visible.map(\.id) == [other.id] && app.selected.map(\.id) == [other.id], "failed_filter")
        app.filter = "慢请求"
        try c.require(app.visible.map(\.id) == [other.id], "slow_filter")
        app.filter = "JSON"
        app.query = "/ONE"
        app.hostFilter = "FIXTURE"
        app.tagFilter = "RE"
        app.methodFilter = "GET"
        try c.require(app.visible.map(\.id) == [first.id], "json_filter")
        app.resetFilters()
        try c.require(app.visible.count == 2, "reset_filter")
        let material = CaptureRedaction.material([first], includeBody: true)
        try c.require(material.contains("visible") && material.contains("REDACTED") &&
                      !material.contains("fixture-secret") && !CaptureRedaction.material([first], includeBody: false).contains("visible"),
                      "material_redacted")
        let archive = c.home.appendingPathComponent("package")
        let package = CaptureSessionPackage(flows: app.flows, rules: [CaptureRule()], streams: [first.id: ["hello"]])
        let encoded = try package.encoded()
        try encoded.write(to: archive)
        guard let imported = try CaptureSessionPackage.read(archive) else { throw Failure("PACKAGE") }
        try c.require(imported.flows.count == 2 && !imported.flows.contains { $0.id == first.id } &&
                      imported.rules[0].enabled == false && imported.streams.first?.value == ["hello"], "capture_package")
        var changed = try JSONDecoder().decode(CaptureSessionPackage.Envelope.self, from: encoded)
        changed.payload.append(0)
        try JSONEncoder().encode(changed).write(to: archive)
        try c.require((try? CaptureSessionPackage.read(archive)) == nil, "package_corrupt")
        let har = c.home.appendingPathComponent("sample.har")
        try CaptureTransfer.har([other]).write(to: har)
        let loaded = try CaptureTransfer.read(har)
        try c.require(loaded.count == 1 && loaded[0].status == 504 && loaded[0].url == other.url, "har")
        let inbox = CaptureEventInbox()
        inbox.append(Data(#"{"event":"ready"#.utf8))
        try c.require(inbox.drain().0.isEmpty, "event_partial")
        inbox.append(Data("\"}\n".utf8))
        let one = inbox.drain()
        try c.require(one.0.first?["event"] as? String == "ready" && one.1 == 0, "event_frame")
        inbox.append(Data(String(repeating: "{\"event\":\"ready\"}\n", count: 138).utf8))
        let full = inbox.drain()
        try c.require(full.0.count == 128 && full.1 == 10 && inbox.drain().0.isEmpty, "event_bound")
        app.runtime.event?(["event": "stream", "id": first.id, "content": Data("message".utf8).base64EncodedString()])
        try c.require(app.streams[first.id]?.first?.contains("message") == true, "stream")
        let session = app.session
        app.stop()
        await app.shutdown()
        let reopened = CaptureRepository(databaseURL: database)
        let saved = try await reopened.flows(session: session.id)
        let streams = try await reopened.streams(session: session.id)
        try c.require(saved.count == 2 && streams == app.streams && !app.active && !app.runtime.isRunning, "capture_reopen")
        app.runtime.event?(["event": "flows", "flows": [CaptureFlow()]])
        app.runtime.event?(["event": "stream", "id": first.id, "content": Data("late".utf8).base64EncodedString()])
        try c.require(app.flows.count == 2 && streams == app.streams, "stopped_events")
        await app.clear()
        let deleted = try await reopened.flows(session: session.id)
        try c.require(deleted.isEmpty && app.flows.isEmpty, "session_clear")
        let capped = model(repo, trusted: true)
        capped.start()
        try await wait("LIMIT_START") { capped.runtime.isRunning }
        capped.runtime.event?(["event": "ready"])
        let samples = (0..<1002).map { n -> CaptureFlow in
            var item = CaptureFlow()
            item.url = "https://fixture.invalid/\(n)"
            item.status = 200
            return item
        }
        capped.runtime.event?(["event": "flows", "flows": samples])
        capped.runtime.event?(["event": "stream", "id": samples[0].id, "content": "YQ=="])
        try c.require(capped.state == .paused && capped.flows.count == 1000 && capped.streams.isEmpty &&
                      capped.runtime.sends == ["pause"], "capture_bound")
        await capped.shutdown()
        let limit = try await reopened.flows(session: capped.session.id)
        try c.require(limit.count == 1000 && !Set(limit.map(\.id)).contains(samples[1000].id), "bounded_save")
        let replay = model(repo, trusted: false)
        replay.startReplayEngine()
        try await wait("REPLAY_START") { replay.runtime.isRunning }
        replay.runtime.event?(["event": "ready"])
        try c.require(replay.state == .replayReady && replay.canSendReplay && !replay.showCertificate &&
                      !FileManager.default.fileExists(atPath: CaptureRuntime.directory.appendingPathComponent("proxy-lease.json").path),
                      "replay_isolated")
        await replay.shutdown()
        try c.require(!replay.active && !replay.canSendReplay && !replay.runtime.isRunning, "replay_stop")
    }


    private struct Value: Codable, Equatable {
        let enabled: Bool
        let server: String
        let port: Int
    }

    private static func lease(_ c: Checks) async throws {
        let fm = FileManager.default
        let directory = CaptureRuntime.directory
        let leaseURL = directory.appendingPathComponent("proxy-lease.json")
        let settingsURL = c.home.appendingPathComponent("settings.json")
        try c.require(directory.resolvingSymlinksInPath().path.hasPrefix(c.home.path + "/") &&
                      CaptureRuntime.executable == nil && CaptureRuntime.rustCaptureExecutable == nil, "lease_root")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let clean = ["web": Value(enabled: false, server: "", port: 0),
                     "secure": Value(enabled: true, server: "saved.invalid", port: 8888)]
        func write(_ values: [String: Value]) throws {
            try JSONEncoder().encode(values).write(to: settingsURL, options: .atomic)
        }
        func read() throws -> [String: Value] {
            try JSONDecoder().decode([String: Value].self, from: Data(contentsOf: settingsURL))
        }
        try write(clean)
        let repo = CaptureRepository(databaseURL: c.home.appendingPathComponent("mock.db"))
        let capture = model(repo, trusted: true)
        capture.configuration.useSystemProxy = true
        capture.start()
        try await wait("ENGINE") { capture.runtime.isRunning }
        capture.runtime.event?(["event": "ready"])
        try await wait("GUARDIAN") {
            capture.notice.contains("Fixture") || capture.state == .idle || !capture.error.isEmpty
        }
        let owned = try read()
        let value = Value(enabled: true, server: "127.0.0.1", port: capture.configuration.port)
        try c.require(owned["web"] == value && owned["secure"] == value && capture.state == .running, "lease_owned")
        let permissions = try fm.attributesOfItem(atPath: leaseURL.path)[.posixPermissions] as? Int
        try c.require(permissions == 0o600 && fm.fileExists(atPath: leaseURL.path), "lease_permissions")
        await capture.shutdown()
        try c.require(try read() == clean && !fm.fileExists(atPath: leaseURL.path) && !capture.runtime.isRunning, "lease_restore")
        let second = model(repo, trusted: true)
        second.configuration.useSystemProxy = true
        second.start()
        try await wait("RESTART") { second.runtime.isRunning }
        second.runtime.event?(["event": "ready"])
        try await wait("PROXY") { second.notice.contains("Fixture") }
        // Cross the guardian's polling interval before changing one proxy independently.
        try await Task.sleep(for: .milliseconds(720))
        try c.require(try read() == owned && fm.fileExists(atPath: leaseURL.path) &&
                      second.state == .running, "lease_still_active")
        var current = owned
        current["web"] = .init(enabled: true, server: "external.invalid", port: 19000)
        try write(current)
        second.stop()
        await second.shutdown()
        let conflict = try read()
        try c.require(conflict["web"] == current["web"] && conflict["secure"] == clean["secure"] &&
                      fm.fileExists(atPath: leaseURL.path), "lease_conflict")
        let retry = await CaptureSystemProxy.recoverIfNeeded()
        try c.require(try retry != nil && read() == conflict && fm.fileExists(atPath: leaseURL.path),
                      "lease_retry_does_not_overwrite")
        try write(owned)
        let error = await CaptureSystemProxy.recoverIfNeeded()
        let restored = try read()
        try c.require(error == nil && restored == clean && !fm.fileExists(atPath: leaseURL.path), "lease_recover")
    }
}

