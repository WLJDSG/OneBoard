import AppKit
import Foundation

final class FixtureClipboard {
    static let shared = FixtureClipboard()
    var source: String? = "dev.fixture"
    var changeCount = 0
    var pasteboardItems: [NSPasteboardItem]?
    var types: [NSPasteboard.PasteboardType]? { pasteboardItems?.flatMap(\.types) }
    func write(_ text: String, concealed: Bool = false) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if concealed { item.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
        pasteboardItems = [item]
        changeCount += 1
    }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["clipboard": exercise]
    private static func exercise(_ c: Checks) async throws {
        let monitor = PasteboardMonitor.shared
        let board = FixtureClipboard.shared
        let repo = ClipboardRepository()
        let db = PluginSQLiteDatabase().dbURL.resolvingSymlinksInPath()
        try c.require(db.path.hasPrefix(c.home.path + "/") && !FileManager.default.fileExists(atPath: db.path), "clipboard_db")
        board.source = "com.apple.Passwords"
        board.write("never-record")
        try c.require(monitor.forceRecordCurrent() == nil, "source_denied")
        board.source = "dev.fixture"
        board.write("never-record", concealed: true)
        try c.require(monitor.forceRecordCurrent() == nil, "password_denied")
        let file = c.home.appendingPathComponent("doc.txt")
        try Data([1, 2, 3]).write(to: file)
        board.pasteboardItems = [PasteboardTypeMapper.fileItem(for: file)]
        UserDefaults.standard.set(false, forKey: Constants.UserDefaultsKeys.files)
        try c.require(monitor.forceRecordCurrent() == nil, "files_off")
        UserDefaults.standard.set(true, forKey: Constants.UserDefaultsKeys.files)
        try c.require(monitor.forceRecordCurrent()?.data == Data(file.path.utf8) &&
                      !PasteboardTypeMapper.isSupportedFileURL(Bundle.main.bundleURL), "file_type")

        monitor.start()
        monitor.start()
        defer { monitor.stop() }
        guard let timer = Mirror(reflecting: monitor).descendant("timer") as? Timer else { throw Failure("NO_MONITOR") }
        try c.require(timer.isValid && timer.tolerance > 0, "monitor_active")
        board.write("OneBoard fixture")
        timer.fire()
        for _ in 0..<100 {
            if !(try await repo.fetchAll()).isEmpty { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        board.write("OneBoard fixture")
        timer.fire()
        monitor.setIgnoringChanges(true)
        board.write("ignored")
        timer.fire()
        monitor.setIgnoringChanges(false)
        timer.fire()
        monitor.stop()
        board.write("late")
        timer.fire()
        try c.require(!timer.isValid, "monitor_stopped")
        try await Task.sleep(nanoseconds: 50_000_000)
        let history = try await repo.fetchAll()
        try c.require(history.count == 1 && history[0].sourceAppBundleId == "dev.fixture" &&
                      history[0].plainText == "OneBoard fixture", "monitor_dedupe")
        guard let item = history.first, let id = item.id else { throw Failure("NO_ENTRY") }
        let data = await repo.resolveData(for: item)
        try c.require(data == Data("OneBoard fixture".utf8), "load_blob")
        let found = try await repo.search(query: "FIXTURE OneBoard")
        let absent = try await repo.search(query: "never-record")
        try c.require(found.map(\.id) == [id] && absent.isEmpty, "history_search")
        try await repo.togglePin(id: id)
        let favorites = try await repo.fetchFavorites(query: "fixture")
        try c.require(favorites.count == 1 && favorites.first?.isPinned == true, "favorite")
        let old = Date().addingTimeInterval(-4 * 86400)
        let image = try await repo.insert(.init(contentType: "image", data: Data([137, 80, 78, 71]), createdAt: old))
        try await repo.updateOCRResult(id: image, ocrText: "Fixture OCR 173", status: 1)
        let matches = try await repo.search(query: "ocr 173")
        try c.require(matches.count == 1 && matches[0].id == image && matches[0].ocrText == "Fixture OCR 173", "ocr_search")
        var operations = [String]()
        let paste = ClipboardPasteCoordinator(monitor: monitor, pasteboardWriter: { entry in
            operations.append(monitor.isPasting ? entry.plainText! : "unprotected")
            board.write(entry.plainText!)
        }, targetAppProvider: { nil }, closeClipboardWindow: { operations.append("closed") },
        localPasteActionProvider: { nil }, pasteAction: { _ in operations.append("sent") })
        paste.paste(item) { _ in nil }
        try await Task.sleep(nanoseconds: 10_000_000)
        try c.require(operations.isEmpty, "paste_denied")
        paste.paste(item)
        board.write("new")
        try await Task.sleep(nanoseconds: 10_000_000)
        try c.require(operations.isEmpty, "paste_stale")
        paste.paste(item, copyOnly: true)
        for _ in 0..<50 where operations.isEmpty { try await Task.sleep(nanoseconds: 2_000_000) }
        try c.require(operations == ["OneBoard fixture", "closed"] && !monitor.isPasting, "copy_only")
        operations.removeAll()
        paste.paste(item)
        paste.paste(item)
        for _ in 0..<50 where operations.isEmpty { try await Task.sleep(nanoseconds: 2_000_000) }
        try c.require(operations == ["OneBoard fixture", "closed", "sent"] && !monitor.isPasting, "paste_cancel")

        let aged = try await repo.deleteOlderThan(days: 2)
        try c.require(aged == 1 && repo.fetchDataSync(id: image) == nil, "retention_days")
        let date = Date()
        var inserted = [Int64]()
        for offset in [10, 30, 20, 20, 5] {
            let insertedID = try await repo.insert(.init(contentType: "text", plainText: "\(offset)", data: Data([1]),
                                                    createdAt: date.addingTimeInterval(Double(offset))))
            inserted.append(insertedID)
        }
        let invalid = try await repo.deleteExcess(keepingCount: -1)
        let oversized = try await repo.deleteExcess(keepingCount: Int.max)
        try c.require(invalid == 0 && oversized == 0, "retention_bounds")
        let count = try await repo.deleteExcess(keepingCount: 2)
        let kept = try await repo.fetchAll()
        try c.require(count == 3 && kept.compactMap(\.plainText) == ["30", "20", "OneBoard fixture"], "retention_count")
        try c.require(kept.compactMap(\.id) == [inserted[1], inserted[3], id], "retention_tie")
        let again = try await repo.deleteExcess(keepingCount: 2)
        try c.require(again == 0, "retention_repeated")
        let cleared = try await repo.clearAll()
        let pinned = try await repo.fetchAll()
        try c.require(cleared == 2 && pinned.map(\.id) == [id], "protected_clear")
        try await repo.togglePin(id: id)
        try await repo.delete(id: id)
        let empty = try await repo.fetchAll()
        try c.require(empty.isEmpty, "clipboard_cleanup")
    }
}

