import CoreGraphics
import Foundation
import GRDB

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["knowledge": knowledge, "memory": memory, "facts": facts,
                                                "archive": archive, "leases": leases]

    private static func setup(_ c: Checks) throws {
        let dir = AppStoragePaths.appSupportDirectory().resolvingSymlinksInPath()
        try c.require(dir.path.hasPrefix(c.home.resolvingSymlinksInPath().path + "/") &&
                      !FileManager.default.fileExists(atPath: AppStoragePaths.oneBoardDatabaseURL().path), "knowledge_home")
        UserDefaults.standard.register(defaults: [
            ScreenMemoryFileIndexer.enabledDefaultsKey: false,
            ScreenMemoryFileIndexer.scopeModeDefaultsKey: ScreenMemoryFileIndexScopeMode.custom.rawValue,
            IdleIntelligenceScheduler.enabledKey: false,
            ScreenMemoryCaptureScheduler.enabledDefaultsKey: true,
            ScreenMemoryCaptureScheduler.inputIntentEnabledKey: false,
            ScreenMemoryCaptureScheduler.blacklistDefaultsKey: ["dev.fixture.vault"],
            ScreenMemoryClipboardBridge.enabledDefaultsKey: true
        ])
    }

    static func knowledge(_ c: Checks) async throws {
        try setup(c)
        let host = MemoryHost()
        let kb = OneBoardLocalIntelligencePluginEntry()
        kb.configure(host: host)
        kb.activate()
        try c.require(IntelligenceServices.knowledge && !IntelligenceServices.memory &&
                      !ScreenMemoryFileIndexer.isEnabled, "knowledge_start")
        let example = c.home.appendingPathComponent("Sample.md")
        let path = example.path
        try Data("# Copperharbor\nSample for copperharbor lighthouse research and navigation records.".utf8)
            .write(to: example)
        let store = ScreenMemoryStore.shared
        let index = ScreenMemoryFileIndexer.shared
        try c.require(try index.indexSingleFile(example) && store.fileChunkCount(path: path) == 1, "index_file")
        let first = try store.search(query: "copperharbor", sourceTypes: [1])
        try c.require(first.first?.frame.urlOrPath == path && first.first?.frame.sourceType == 1, "index_search")
        try c.require(try store.search(query: "copperharbor", sourceTypes: [0, 2]).isEmpty, "index_scope")
        let chunks = ["copperharbor archive", "lighthouse project details"]
        try c.require(try store.saveFileChunks(path: path, fileName: example.lastPathComponent, modifiedAt: 400,
                                             chunks: chunks), "update_chunks")
        let stale = try store.saveFileChunks(path: path, fileName: "sample", modifiedAt: 300,
                                             chunks: ["older"], snapshot: .init(modifiedAt: 300))
        try c.require(!stale && (try store.fetchFileChunks(path: path)).map(\.text) == chunks, "stale_chunks")
        let summary = try store.indexedFilesSummary()
        let progress = await store.indexProgressAsync()
        try c.require(summary.totalFiles == 1 && summary.totalChunks == 2 && progress.indexedFileCount == 1 &&
                      (try store.listIndexedFiles()).first?.chunkCount == 2, "index_progress")
        let blocked = c.home.appendingPathComponent("denied.md")
        try FileManager.default.createSymbolicLink(at: blocked, withDestinationURL: c.home.appendingPathComponent("external"))
        let blockedIndex = try? index.indexSingleFile(blocked)
        try c.require(blockedIndex != true && (try store.fileChunkCount(path: blocked.path)) == 0, "index_outside")
        let cancelled = Task { @MainActor in try store.search(query: "copperharbor") }
        cancelled.cancel()
        let lost = try? await cancelled.value
        try c.require(lost == nil, "index_cancelled")
        func search(_ id: UUID) -> String? {
            kb.performAction("searchPaletteAsync", payloadJSON: #"{"query":"copperharbor","id":"\#(id.uuidString)"}"#)
        }
        let old = UUID(), current = UUID()
        try c.require(search(old) == old.uuidString, "palette_begin")
        _ = kb.performAction("cancelPaletteSearch", payloadJSON: old.uuidString)
        try c.require(search(current) == current.uuidString, "palette_replace")
        for _ in 0..<200 where host.replies.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try c.require(host.replies.count == 1 && host.replies[0].contains(current.uuidString) &&
                      host.replies[0].contains("Sample.md") && !host.replies[0].contains(old.uuidString),
                      "palette_latest")
        let router = IntelligenceBackendRouter.shared
        await router.refreshLocalServiceStatus()
        let answer = try? await router.complete(prompt: "fixture")
        try c.require(answer == nil && !router.isLocalRuntimeInstalled && router.mode == .localOnly, "missing_model")
        try c.require(try store.pruneFileIndex(validPaths: [], preservingPrefixes: [c.home.path]) == 0 &&
                      store.fileChunkCount(path: path) == 2, "offline_preserved")
        try store.deleteFileIndex(path: path)
        try c.require(try store.fileChunkCount(path: path) == 0 && FileManager.default.fileExists(atPath: path),
                      "remove_index")
        kb.deactivate()
        try c.require(!IntelligenceServices.knowledge && search(UUID()) == nil, "knowledge_stop")
    }

    static func facts(_ c: Checks) async throws {
        try setup(c)
        let kb = OneBoardLocalIntelligencePluginEntry(), host = MemoryHost()
        kb.configure(host: host)
        kb.activate()
        defer { kb.deactivate() }
        let store = ScreenMemoryStore.shared
        let a = try store.upsertFact(category: .project, subject: "copperharbor",
                                     fact: "copperharbor publishes weekly", sourceType: "manual", sourceRefs: ["sample"])
        let b = try store.upsertFact(category: .decision, subject: "lighthouse",
                                     fact: "lighthouse uses green", sourceType: "manual")
        let found = kb.performAction("searchFacts", payloadJSON: #"{"query":"copperharbor","limit":1}"#)
        try c.require(found?.contains(a.id) == true && found?.contains(b.id) == false, "search_fact")
        let minimum = kb.performAction("searchFacts", payloadJSON: #"{"query":"","limit":-1}"#)
        let limited = try JSONSerialization.jsonObject(with: Data((minimum ?? "[]").utf8)) as? [[String: Any]]
        try c.require(limited?.count == 1, "bounded_facts")
        try store.togglePinFact(id: a.id)
        guard let backup = kb.performAction("exportFacts", payloadJSON: nil) else { throw Failure("FACT_EXPORT") }
        let copy = try JSONDecoder().decode([ScreenMemoryFactRecord].self, from: Data(backup.utf8))
        try c.require(copy.count == 2 && copy.first?.id == a.id && copy[0].pinned == 1 &&
                      copy[0].sourceRefs.contains("sample"), "export_facts")
        let invalid = kb.performAction("importFacts", payloadJSON: "{}")
        try c.require(invalid == nil && (try store.exportActiveFacts()).count == 2, "malformed_facts")
        try store.deleteFact(id: b.id)
        try c.require(try store.exportActiveFacts().map(\.id) == [a.id], "fact_delete")
        let db = try DatabaseManager.shared.queue
        try await db.write { db in
            try db.execute(sql: "DELETE FROM memory_facts")
            try db.execute(sql: """
                CREATE TRIGGER abort_import BEFORE INSERT ON memory_facts WHEN NEW.pinned = 0
                BEGIN SELECT RAISE(ABORT, 'fixture'); END
                """)
        }
        let failure = kb.performAction("importFacts", payloadJSON: backup)
        try c.require(try store.exportActiveFacts().isEmpty, "import_rollback")
        try c.require(failure == #"{"ok":false}"#, "import_failure")
        try await db.write { db in try db.execute(sql: "DROP TRIGGER abort_import") }
        for _ in 0..<2 {
            let success = kb.performAction("importFacts", payloadJSON: backup)
            try c.require(success?.contains(#""ok":true"#) == true && (try store.exportActiveFacts()) == copy,
                          "import_idempotent")
        }
        var newer = copy[0]
        newer.lastConfirmedAt += 10
        newer.fact = "copperharbor publishes daily"
        try store.importBackupFacts([newer])
        try store.importBackupFacts(copy)
        try c.require(try store.exportActiveFacts().first == newer && store.searchRelevantFacts(query: "daily")
                      .contains(where: { $0.id == a.id }), "import_latest")
    }

    static func archive(_ c: Checks) async throws {
        try setup(c)
        let kb = OneBoardLocalIntelligencePluginEntry(), host = MemoryHost()
        kb.configure(host: host)
        kb.activate()
        defer { kb.deactivate() }
        let dir = c.home.appendingPathComponent("Archive")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let service = WebArchiveService.shared
        let url = "https://fixture.invalid/lighthouse#anchor"
        let result = try await service.archiveHTML("<p>copperharbor original content</p>", urlString: url,
                                                   rootDirectory: dir)
        let path = result.indexFileURL.standardizedFileURL.path
        let store = ScreenMemoryStore.shared
        let raw = try String(contentsOf: result.indexFileURL, encoding: .utf8)
        try c.require(!result.isUpdate && result.snapshotFileURL != nil &&
                      WebArchiveService.parseFrontmatter(from: raw)?.title == "Fixture" && raw.contains("original"),
                      "archive_saved")
        try c.require(try store.fileChunkCount(path: path) > 0, "archive_indexed")
        let updated = try await service.archiveHTML("<p>copperharbor refreshed content</p>", urlString: url,
                                                    rootDirectory: dir)
        let text = try String(contentsOf: result.indexFileURL, encoding: .utf8)
        try c.require(updated.isUpdate && updated.bundleURL == result.bundleURL &&
                      text.contains("refreshed") && !text.contains("original content"), "archive_updated")
        let invalid = try? await service.archiveHTML("invalid", urlString: url, rootDirectory: dir)
        try c.require(invalid == nil && (try String(contentsOf: result.indexFileURL, encoding: .utf8)) == text,
                      "archive_invalid")
        try service.undoArchive(updated)
        try c.require(!FileManager.default.fileExists(atPath: updated.bundleURL.path) &&
                      (try store.fileChunkCount(path: path)) == 0, "archive_undo")
    }

    static func memory(_ c: Checks) async throws {
        try setup(c)
        let host = MemoryHost()
        let memory = OneBoardScreenMemoryPluginEntry()
        memory.configure(host: host)
        memory.activate()
        typealias Capture = ScreenMemoryCaptureScheduler
        let scheduler = Capture.shared
        let store = ScreenMemoryStore.shared
        try c.require(IntelligenceServices.memory && scheduler.isEnabled && scheduler.fixtureStopped, "memory_denied")
        host.permission = true
        scheduler.restartIfPermitted()
        try c.require(scheduler.fixtureRunning && !IntelligenceServices.knowledge, "memory_running")
        scheduler.pause(minutes: 2)
        try c.require(scheduler.isPaused, "memory_paused")
        scheduler.resume()
        try c.require(!scheduler.isPaused, "memory_resumed")
        host.permission = false
        scheduler.restartIfPermitted()
        try c.require(scheduler.fixtureStopped, "memory_revoked")
        let app = "dev.fixture.editor"
        for (id, title, secure, deny) in [(app, "notes", false, false), (app, "private browsing", false, true),
                                          (app, "notes", true, true), ("com.oneboard.mac", "settings", false, true),
                                          ("dev.fixture.vault", "notes", false, true)] {
            try c.require(Capture.shouldSkipCapture(bundleID: id, windowTitle: title, isSecureInput: secure,
                                                  customBlacklist: ["DEV.fixture.VAULT"]) == deny, "memory_filter")
        }
        func digest(_ reverse: Bool) throws -> UInt64 {
            guard let ctx = CGContext(data: nil, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { throw Failure("NO_CONTEXT") }
            for x in 0..<9 {
                ctx.setFillColor(gray: CGFloat(reverse ? 8 - x : x) / 8, alpha: 1)
                ctx.fill(CGRect(x: x, y: 0, width: 1, height: 8))
            }
            guard let image = ctx.makeImage() else { throw Failure("NO_IMAGE") }
            return PerceptualHash64.compute(from: image)
        }
        let d = try digest(false)
        try c.require(try PerceptualHash64.hammingDistance(d, digest(false)) == 0 &&
                      PerceptualHash64.hammingDistance(d, digest(true)) == 64, "frame_digest")
        let now = Date().timeIntervalSince1970
        for i in 0...1 {
            let frame = ScreenMemoryFrameRecord(id: "sample-\(i)", capturedAt: now - Double(i),
                    appBundleID: app, appName: "Sample", windowTitle: "window", urlOrPath: nil, imageRelPath: "",
                    dominantColors: "", ocrText: "copperharbor sample \(i)", ocrStatus: 1, isEncrypted: 0,
                    captureIntent: 0, displayID: 10 + i)
            try store.saveFrame(frame)
        }
        try store.attachInputText(frameID: "sample-0", text: "navigation fixture@example.invalid 1234567890123")
        let db = try DatabaseManager.shared.queue
        let frames = try await db.read { try ScreenMemoryFrameRecord.fetchAll($0) }
        try c.require(frames.count == 2 && Set(frames.map(\.displayID)) == [10, 11] &&
                      Set(frames.compactMap(\.sessionId)).count == 1, "frame_session")
        let typed = frames.first(where: { $0.id == "sample-0" })?.inputText ?? ""
        try c.require(typed.contains("navigation") && !typed.contains("example.invalid") &&
                      !typed.contains("1234567890123"), "frame_private")
        let query = #"{"query":"copperharbor","limit":1}"#
        let lookup = memory.performAction("searchMemory", payloadJSON: query)
        let hits = try JSONSerialization.jsonObject(with: Data((lookup ?? "[]").utf8)) as? [[String: Any]]
        try c.require(hits?.count == 1 && lookup?.contains("sample-") == true &&
                      lookup?.contains("example.invalid") == false, "frame_recall")
        try c.require(try store.search(query: "copperharbor", sourceTypes: [1]).isEmpty, "frame_scope")
        let clip = #"{"text":"lighthouse notes fixture@example.invalid","sourceAppBundleID":"dev.fixture.editor"}"#
        for _ in 0..<8 { memory.receiveEvent(topic: "clipboard.captured", payloadJSON: clip) }
        memory.receiveEvent(topic: "clipboard.imageOCR", payloadJSON: #"{"ocrText":"隐私清理 问一句 文件与范围"}"#)
        memory.receiveEvent(topic: "clipboard.captured",
                            payloadJSON: #"{"text":"private sample","sourceAppBundleID":"com.oneboard.mac"}"#)
        memory.receiveEvent(topic: "clipboard.captured",
                            payloadJSON: #"{"text":"private sample","sourceAppBundleID":"dev.fixture.vault"}"#)
        memory.receiveEvent(topic: "clipboard.imageOCR",
                            payloadJSON: #"{"ocrText":"restricted ocr","sourceAppBundleID":"dev.fixture.vault"}"#)
        await withCheckedContinuation { continuation in
            ScreenMemoryStore.ioQueue.async { continuation.resume() }
        }
        let texts = try store.recentClipboardMemoryTexts(limit: 10)
        try c.require(texts.count == 1 && texts[0].contains("lighthouse") && !texts[0].contains("example.invalid"),
                      "clip_dedup")
        try c.require(try store.eraseByApp(bundleID: app) >= 2 &&
                      store.search(query: "copperharbor", sourceTypes: [0]).isEmpty, "memory_erased")
        memory.deactivate()
        let count = try store.recentClipboardMemoryTexts(limit: 10).count
        memory.receiveEvent(topic: "clipboard.captured", payloadJSON: clip)
        try c.require(!IntelligenceServices.memory && scheduler.fixtureStopped &&
                      memory.performAction("searchMemory", payloadJSON: query) == nil &&
                      (try store.recentClipboardMemoryTexts(limit: 10)).count == count, "memory_stop")
    }

    static func leases(_ c: Checks) async throws {
        try setup(c)
        let host = MemoryHost()
        let kb = OneBoardLocalIntelligencePluginEntry(), memory = OneBoardScreenMemoryPluginEntry()
        kb.configure(host: host)
        memory.configure(host: host)
        let store = ScreenMemoryStore.shared
        kb.activate()
        kb.activate()
        let bindings = IntelligenceHostBindings.bridgeCancellables.count
        try c.require(bindings > 0 && !IntelligenceServices.memory, "knowledge_alone")
        memory.activate()
        memory.activate()
        try c.require(bindings == IntelligenceHostBindings.bridgeCancellables.count &&
                      IntelligenceServices.memory && IntelligenceServices.knowledge, "bridge_once")
        let file = c.home.appendingPathComponent("file.md")
        try store.saveFileFrame(path: file.path, fileName: "file.md", modifiedAt: Date().timeIntervalSince1970,
                                text: "copperharbor file sample")
        guard let lease = IntelligenceServices.memoryLease else { throw Failure("MISSING_LEASE") }
        try store.saveClipboardMemoryFrame(text: "copperharbor", title: "clip", sourceAppBundleID: nil,
                                           capturedAt: Date().timeIntervalSince1970, lease: lease, recentLimit: 3)
        try c.require(try store.search(query: "copperharbor", sourceTypes: [2]).isEmpty, "query_echo")
        try c.require(try store.search(query: "刚复制了什么", sourceTypes: [2]).first?.frame.ocrText == "copperharbor",
                      "explicit_clip")
        let note = "copperharbor lighthouse journal, offline projects and reading plans for the northern shore."
        try store.saveClipboardMemoryFrame(text: note, title: "clip", sourceAppBundleID: nil,
                                           capturedAt: Date().timeIntervalSince1970, lease: lease, recentLimit: 3)
        try c.require(try Set(store.search(query: "copperharbor").map(\.frame.sourceType)) == [1, 2], "search_both")
        kb.deactivate()
        try c.require(try Set(store.search(query: "copperharbor").map(\.frame.sourceType)) == [2], "memory_alone")
        kb.activate()
        memory.deactivate()
        try c.require(try Set(store.search(query: "copperharbor").map(\.frame.sourceType)) == [1], "knowledge_only")
        memory.activate()
        try store.saveClipboardMemoryFrame(text: "late", title: "old", sourceAppBundleID: nil,
                                           capturedAt: Date().timeIntervalSince1970, lease: lease, recentLimit: 3)
        try c.require(try !store.recentClipboardMemoryTexts(limit: 10).contains("late"), "obsolete_memory_lease")
        memory.deactivate()
        let runner = LocalMLXLLMRunner.shared, embedder = ScreenMemorySemanticEmbedder.shared
        let partial = await (runner.releases, embedder.releases)
        try c.require(partial == (0, 0), "engine_retained")
        kb.deactivate()
        kb.deactivate()
        for _ in 0..<100 {
            if await embedder.releases > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let stopped = await (runner.releases, embedder.releases)
        try c.require(stopped == (1, 1) && IntelligenceHostBindings.bridgeCancellables.isEmpty &&
                      (try store.search(query: "copperharbor")).isEmpty, "engine_released")
    }
}
