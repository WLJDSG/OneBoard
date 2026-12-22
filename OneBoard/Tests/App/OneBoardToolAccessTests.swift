import Foundation
import GRDB
import XCTest
@testable import OneBoardKit

final class OneBoardToolAccessTests: XCTestCase {
    @MainActor
    func testSettingsSearchLimitsClientManagementToSupportedApps() {
        for query in ["MCP", "codex", "WorkBuddy", "antigravity", "DeepSeek Harness"] {
            XCTAssertTrue(SettingsView.matchesToolAccess(query), query)
        }
        for query in ["", "Claude Desktop", "VS Code", "Cursor", "Finder"] {
            XCTAssertFalse(SettingsView.matchesToolAccess(query), query)
        }
    }

    func testSelectorReadsOnlyTheAuthorizedSubjectDomainAndVersionedRecords() async throws {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("oneboard.db")
        let subject = UUID(), domain = UUID()
        let missing = try await OneBoardToolAccess.items(at: file, subject: subject, domain: domain, record: nil)
        XCTAssertTrue(missing.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let db = try DatabaseQueue(path: file.path)
        let title = String(repeating: "临时", count: 120)
        try await db.write { db in
            try db.execute(sql: """
                CREATE TABLE todos(id INTEGER PRIMARY KEY, text TEXT, isCompleted INTEGER);
                CREATE TABLE todo_automation_records(publicID TEXT, revision INTEGER, todoID INTEGER, subject TEXT, domain TEXT);
                INSERT INTO todos VALUES (1,'private',0);
                """)
            for i in 2...55 {
                try db.execute(sql: "INSERT INTO todos VALUES (?,?,1)", arguments: [i, title])
                try db.execute(sql: "INSERT INTO todo_automation_records VALUES (?,?,?,?,?)", arguments: [
                    "id-\(i)", i, i, (i == 54 ? UUID() : subject).uuidString, (i == 55 ? UUID() : domain).uuidString
                ])
            }
        }
        let items = try await OneBoardToolAccess.items(at: file, subject: subject, domain: domain, record: nil)
        XCTAssertEqual(items.count, 50)
        XCTAssertEqual(items.first?.id, "id-53")
        XCTAssertEqual(items.first?.title.count, 160)
        XCTAssertEqual(items.first?.completed, true)
        XCTAssertEqual(items.first?.revision, 53)
        let selected = try await OneBoardToolAccess.items(at: file, subject: subject, domain: domain, record: "id-53")
        XCTAssertEqual(selected.count, 1)
        XCTAssertEqual(selected.first?.title, title)
        for id in ["id-1", "id-54", "id-55", "' OR 1=1 --"] {
            let denied = try await OneBoardToolAccess.items(at: file, subject: subject, domain: domain, record: id)
            XCTAssertTrue(denied.isEmpty)
        }
        let rows = try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM todos") }
        XCTAssertEqual(rows, 55)
    }
}
