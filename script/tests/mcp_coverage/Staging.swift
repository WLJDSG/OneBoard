import AppKit
import Foundation

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["staging": shelf, "transfer": transfer, "island": island]

    private static func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<400 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw Failure("TRANSFER_TIMEOUT")
    }

    private static func shelf(_ c: Checks) async throws {
        let fm = FileManager.default
        let db = PluginSQLiteDatabase()
        try c.require(db.dbURL.resolvingSymlinksInPath().path.hasPrefix(c.home.path + "/"), "shelf_root")
        let repo = FileStagingRepository(database: db)
        var requested = 0
        let previews = FileThumbnailQueue { _, _ in
            requested += 1
            let index = requested
            if index == 1 { try? await Task.sleep(nanoseconds: 500_000_000) }
            return index <= 2 ? Data([UInt8(index)]) : nil
        }
        let shelf = FileStagingViewModel(repository: repo, thumbnailQueue: previews)
        let first = c.home.appendingPathComponent("one.txt")
        let second = c.home.appendingPathComponent("two.txt")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)
        let folder = c.home.appendingPathComponent("dir", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try c.require(DragDetector.canConfirmFileDrag(types: [.fileURL], urls: [first]) &&
                      !DragDetector.canConfirmFileDrag(types: [.string], urls: [first]) &&
                      !DragDetector.canConfirmFileDrag(types: [.fileURL], urls: [folder]) &&
                      DragDetector.supportedDraggedFileURLs([folder, first, Bundle.main.bundleURL]) == [first], "drop_filter")
        shelf.addFile(url: Bundle.main.bundleURL)
        try c.require(shelf.stagingError != nil && shelf.stagedFiles.isEmpty, "app_rejected")
        shelf.stagingError = nil
        for _ in 0..<8 { shelf.addFile(url: first) }
        try await wait { requested == 1 && shelf.stagedFiles.count == 1 }
        let old = shelf.stagedFiles[0]
        try c.require(old.fileSize == 3 && old.thumbnailData == nil && old.fileURL == first.path, "staging_dedupe")
        await shelf.removeFile(old)
        shelf.addFile(url: first)
        try await wait { shelf.stagedFiles.first?.thumbnailData == Data([2]) }
        try await repo.updateThumbnail(Data([8]), id: old.id!)
        await shelf.reloadFiles()
        let new = shelf.stagedFiles.first
        try c.require(new?.id != old.id && new?.thumbnailData == Data([2]), "old_thumbnail")
        shelf.addFile(url: second)
        try await wait { shelf.stagedFiles.count == 2 && previews.isIdle }
        try c.require(shelf.stagedFiles.map(\.fileName) == ["two.txt", "one.txt"] &&
                      shelf.stagedFiles.first?.thumbnailData == nil, "staging_order")
        shelf.openProcessing()
        try c.require(shelf.stagingError != nil && shelf.stagedFiles.count == 2, "no_processor")
        let id = try await repo.insert(StagedFile(fileName: "removed", fileURL: c.home.appendingPathComponent("gone").path,
                                                  fileSize: 4, bookmarkData: Data([9])))
        await shelf.reloadFiles()
        let rows = try await repo.fetchAll()
        try c.require(rows.count == 2 && !rows.contains { $0.id == id } &&
                      !FileStagingViewModel.isStaleLocalStagedFile(path: "/Volumes/Fixture-\(UUID())/sample"), "stale_reference")
        for value in rows { await shelf.removeFile(value) }
        let count = try await repo.count()
        try c.require(count == 0 && shelf.stagedFiles.isEmpty && fm.fileExists(atPath: first.path) &&
                      fm.fileExists(atPath: second.path), "staging_remove")
        let fixed = Date(timeIntervalSince1970: 1720000000)
        _ = try await repo.insert(StagedFile(fileName: "first", fileURL: first.absoluteString, fileSize: 3, stagedAt: fixed))
        _ = try await repo.insert(StagedFile(fileName: "second", fileURL: second.path, fileSize: 3, stagedAt: fixed))
        await shelf.reloadFiles()
        let stable = shelf.stagedFiles.map(\.fileName) == ["second", "first"]
        shelf.addFile(url: first)
        try await Task.sleep(nanoseconds: 80_000_000)
        let distinct = try await repo.count()
        let protected = c.home.appendingPathComponent("access-lost.txt")
        let keep = try await repo.insert(StagedFile(fileName: "locked", fileURL: protected.path, fileSize: 3,
                                                   bookmarkData: Data([1])))
        await shelf.reloadFiles()
        let retained = try await repo.fetchAll().contains { $0.id == keep && $0.bookmarkData == Data([1]) }
        try c.require(retained, "bookmark_retained")
        try c.require(distinct == 2, "legacy_dedupe")
        try c.require(stable, "stable_order")
        var hover = NotchShelfHoverState()
        try c.require(hover.update(now: 0, inHotspot: true, inShelf: false, visible: false, sharing: false) == .none &&
                      hover.update(now: 0.49, inHotspot: true, inShelf: false, visible: false, sharing: false) == .none &&
                      hover.update(now: 0.50, inHotspot: true, inShelf: false, visible: false, sharing: false) == .show,
                      "hover_threshold")
        try c.require(hover.update(now: 2, inHotspot: false, inShelf: false, visible: true, sharing: false, draggingFile: true) == .none &&
                      hover.update(now: 3, inHotspot: false, inShelf: false, visible: true, sharing: false) == .none &&
                      hover.update(now: 3.2, inHotspot: false, inShelf: false, visible: true, sharing: false) == .hide,
                      "drop_collapse")
    }

    private static func island(_ c: Checks) async throws {
        let plugin = OneBoardFileStagingPluginEntry()
        plugin.activate()
        plugin.activate()
        defer { plugin.deactivate() }
        let island = DynamicIslandStateStore.shared
        let shelf = FileStagingViewModel.shared
        func timer(_ source: Any, _ label: String) -> Timer? {
            Mirror(reflecting: source).descendant(label) as? Timer
        }
        guard let drag = timer(DragDetector.shared, "pollTimer"), let hover = timer(shelf, "notchTimer"),
              let clock = timer(island, "clockTimer") else { throw Failure("MONITOR_START") }
        try c.require([drag, hover, clock].allSatisfy { $0.isValid && $0.tolerance > 0 }, "monitors")
        island.media = .init(title: "track")
        try c.require(island.contextMode == .media, "media")
        plugin.receiveEvent(topic: "screenRecording.stateChanged", payloadJSON: #"{"isRecording":true,"elapsed":"00:20"}"#)
        try c.require(island.contextMode == .recording && island.recordingElapsed == "00:20", "recording_event")
        island.selectPreset(1)
        island.togglePomodoro()
        island.tickOneSecond()
        try c.require(island.formattedPomodoro == "00:59" && island.isPomodoroRunning, "pomodoro")
        plugin.deactivate()
        try c.require(!drag.isValid && !hover.isValid && !clock.isValid && !island.isRecording && !shelf.isShelfVisible,
                      "monitors_off")
        try c.require(!island.isPomodoroRunning && island.media.title.isEmpty, "island_off")
        plugin.activate()
        try c.require(timer(island, "clockTimer")?.isValid == true && timer(island, "clockTimer") !== clock &&
                      island.remainingSeconds == 59, "island_resume")
    }


    private static func transfer(_ c: Checks) async throws {
        let fm = FileManager.default
        let preferences = UserDefaults.standard
        let server = LanDropServer.shared
        let plugin = OneBoardFileStagingPluginEntry()
        preferences.set(false, forKey: "lanDrop.enabled")
        try c.require(plugin.performAction("openLanDrop", payloadJSON: nil) == nil &&
                      !server.isRunning && FixtureListener.active == nil, "transfer_disabled")
        preferences.set(true, forKey: "lanDrop.enabled")
        for (location, directory) in [("downloads", "Downloads"), ("desktop", "Desktop"), ("staging", "Library")] {
            preferences.set(location, forKey: "lanDrop.location")
            server.updateDestination()
            try c.require(server.receiveDirectoryURL.path.hasPrefix(c.home.appendingPathComponent(directory).path + "/"),
                          "receive_location")
        }
        let inbox = server.receiveDirectoryURL
        try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        let source = c.home.appendingPathComponent("sample.bin")
        let existing = inbox.appendingPathComponent("sample.bin")
        try Data("0123456789".utf8).write(to: source)
        try Data("before".utf8).write(to: existing)
        var received = [URL](), texts = [String]()
        server.onReceiveText = { texts.append($0) }
        server.onReceiveFile = { received.append($0) }
        defer { server.stop() }
        server.start(files: [source], text: "hello")
        try await wait { server.isRunning }
        let token = server.token
        guard let file = server.sharedFiles.first, let listener = FixtureListener.active else { throw Failure("SHARE") }
        func send(_ target: String, method: String = "GET", headers: String = "", body: String = "",
                  rest: [String] = [], stall: Bool = false, stale: Bool = false) async throws -> FixtureConnection {
            let path = "/api/s/" + (stale ? "old" : token) + "/" + target
            let pipe = FixtureConnection("\(method) \(path) HTTP/1.1\r\nHost: localhost\r\n\(headers)\r\n\(body)",
                                         rest: rest, stall: stall)
            listener.newConnectionHandler?(pipe)
            try await wait { stall ? pipe.waiting : pipe.finished }
            return pipe
        }
        let manifest = try await send("manifest")
        try c.require(manifest.text.contains("sample.bin") && manifest.text.contains("hello") &&
                      !manifest.text.contains(c.home.path), "transfer_manifest")
        let range = try await send("file/" + file.id, headers: "Range: bytes=2-4\r\n")
        try c.require(range.text.contains("206 Partial Content") && range.text.hasSuffix("234"), "file_range")
        let old = try await send("manifest", stale: true)
        try c.require(old.text.hasPrefix("HTTP/1.1 404") && !old.text.contains("sample.bin"), "session_denied")
        preferences.set(true, forKey: "lanDrop.ask")
        let upload = "upload?name=sample.bin"
        let length = "Content-Length: 6\r\n"
        let reject = try await send(upload, method: "POST", headers: length, body: "abcxyz")
        try c.require(reject.text.hasPrefix("HTTP/1.1 403") && received.isEmpty &&
                      FixtureConsent.prompts == ["sample.bin"], "receive_denied")
        FixtureConsent.allowed = true
        let accept = try await send(upload, method: "POST", headers: length, body: "abc", rest: ["xyz"])
        try await wait { received.count == 1 && server.activeTransfers == 0 }
        let oldData = try Data(contentsOf: existing)
        let newData = try Data(contentsOf: received[0])
        try c.require(accept.text.hasPrefix("HTTP/1.1 200") && received[0].lastPathComponent == "sample-1.bin" &&
                      newData == Data("abcxyz".utf8) && oldData == Data("before".utf8), "receive_collision")
        preferences.set(false, forKey: "lanDrop.ask")
        let text = try await send("text", method: "POST", headers: length, body: "abcxyz")
        try await wait { texts == ["abcxyz"] }
        try c.require(text.text.hasPrefix("HTTP/1.1 200") && FixtureConsent.prompts.count == 2, "text_receive")
        let limit = try await send(upload, method: "POST", headers: "Content-Length: 2147483649\r\n")
        try c.require(limit.text.hasPrefix("HTTP/1.1 413") && received.count == 1, "upload_limit")
        let half = try await send(upload, method: "POST", headers: length, body: "abc", stall: true)
        try await wait { server.activeTransfers == 1 }
        let partial = try fm.contentsOfDirectory(atPath: inbox.path)
        try c.require(partial.count == 3 && !half.finished, "in_progress")
        plugin.deactivate()
        let retained = try fm.contentsOfDirectory(atPath: inbox.path)
        try c.require(half.finished && !server.isRunning && server.token.isEmpty && server.activeTransfers == 0 &&
                      received.count == 1 && retained.sorted() == ["sample-1.bin", "sample.bin"], "transfer_stop")
        server.start()
        try await wait { server.isRunning }
        server.inCurrentSession(token) { $0.recordReceivedText("stale") }
        try await Task.sleep(nanoseconds: 20_000_000)
        try c.require(server.token != token && texts.count == 1 && server.receivedItems.isEmpty &&
                      !server.sessionState.registerTempZip(source, session: token), "transfer_reconnect")
        server.stop()
        FixtureListener.portBusy = true
        server.start(files: [source])
        try c.require(!server.isRunning && server.errorMessage != nil && server.token.isEmpty &&
                      server.sessionState.snapshot().filesByID.isEmpty && server.sharedFiles.isEmpty, "listener_failure")
    }
}

