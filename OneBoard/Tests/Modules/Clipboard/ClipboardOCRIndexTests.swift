import Foundation
import GRDB
import XCTest
@testable import OneBoardKit
@testable import OneBoardPersistence

final class ClipboardOCRIndexTests: XCTestCase {
    func testSearchPlanMatchesBothPlainTextAndOCRText() {
        let plan = ClipboardSearchQuery.plan(for: "ECONNREFUSED 5432")
        XCTAssertTrue(plan.sqlPredicate.contains("plainText LIKE"))
        XCTAssertTrue(plan.sqlPredicate.contains("ocrText LIKE"))
        XCTAssertEqual(plan.arguments, ["%ECONNREFUSED%", "%ECONNREFUSED%", "%5432%", "%5432%"])
    }

    func testRepositoryUpdatesAndSearchesOCRText() async throws {
        let queue = try DatabaseQueue()
        try await queue.write { db in
            try V1_CreateClipboardTable.migrate(db)
            try db.alter(table: "clipboard_history") { table in
                table.add(column: "ocrText", .text)
                table.add(column: "ocrStatus", .integer).notNull().defaults(to: 0)
            }
        }
        let repo = ClipboardRepository(dbManager: DatabaseManager(queue: queue))
        let entry = ClipboardEntry(contentType: "image", plainText: nil, data: Data([0x89, 0x50, 0x4E, 0x47]))
        let id = try await repo.insert(entry)
        try await repo.updateOCRResult(id: id, ocrText: "Error: connect ECONNREFUSED 127.0.0.1:5432", status: 1)

        let hits = try await repo.search(query: "ECONNREFUSED")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.id, id)
        XCTAssertEqual(hits.first?.ocrStatus, 1)
        XCTAssertEqual(hits.first?.searchableText, "Error: connect ECONNREFUSED 127.0.0.1:5432")
    }

    func testShouldIndexImageRejectsEmptyOrOversizedData() {
        XCTAssertFalse(ClipboardOCRIndexer.shouldIndexImage(data: Data()))
        XCTAssertFalse(ClipboardOCRIndexer.shouldIndexImage(data: Data(repeating: 0, count: ClipboardOCRIndexer.maxImageBytes + 1)))
    }
}
