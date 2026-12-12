import XCTest
import GRDB
@testable import OneBoardKit

final class WebArchiveServiceTests: XCTestCase {

    func testURLNormalizationAndHashDeduplication() {
        let dirty = "HTTPS://Example.COM/posts/swift-6?utm_source=x&utm_medium=social&spm=123&fbclid=abc&page=2#"
        let clean = "https://example.com/posts/swift-6?page=2"

        let normalized = WebArchiveService.normalizeURLString(dirty)
        XCTAssertEqual(normalized, clean)
        XCTAssertEqual(
            WebArchiveService.shortURLHash(normalized),
            WebArchiveService.shortURLHash(clean)
        )
        XCTAssertEqual(WebArchiveService.shortURLHash(clean).count, 6)
    }

    func testFrontmatterRoundtripUsesPureURL() {
        let original = WebArchiveFrontmatter(
            title: "Swift \"Strict\" Concurrency",
            url: "https://example.com/swift-6",
            domain: "example.com",
            archivedAt: "2026-12-12T18:00:00+08:00",
            updatedAt: "2026-12-12T18:30:00+08:00",
            images: 2
        )
        let yaml = WebArchiveService.buildFrontmatter(original)
        XCTAssertTrue(yaml.contains("url: \"https://example.com/swift-6\""))
        XCTAssertFalse(yaml.contains("[https://example.com/swift-6]("))

        let parsed = WebArchiveService.parseFrontmatter(from: yaml + "\n\n# Body\n")
        XCTAssertEqual(parsed, original)
    }

    func testArchiveHTMLNoiseRemovalAndDeduplication() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardWebArchiveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sampleHTML = """
        <html>
          <head><title>Swift Concurrency Notes</title></head>
          <body>
            <nav><a href="/home">Home Nav Noise</a></nav>
            <article>
              <h1>Swift Concurrency Notes</h1>
              <p>Actor isolation keeps mutable state safe across concurrent tasks.</p>
              <pre><code class="language-swift">actor Counter { var value = 0 }</code></pre>
              <table>
                <tr><th>Concept</th><th>Benefit</th></tr>
                <tr><td>Sendable</td><td>Data race safety</td></tr>
              </table>
              <div class="comments">Spam comment should be removed</div>
            </article>
            <footer>Copyright Footer Noise</footer>
          </body>
        </html>
        """

        let first = try await WebArchiveService.shared.archiveHTML(
            sampleHTML,
            urlString: "https://example.com/posts/concurrency?utm_source=rss",
            rootDirectory: tempRoot,
            indexToKnowledgeBase: false
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.indexFileURL.path))
        let firstContent = try String(contentsOf: first.indexFileURL, encoding: .utf8)
        XCTAssertTrue(firstContent.contains("Actor isolation keeps mutable state safe"))
        XCTAssertTrue(firstContent.contains("```swift"))
        XCTAssertTrue(firstContent.contains("| Concept | Benefit |"))
        XCTAssertFalse(firstContent.contains("Home Nav Noise"))
        XCTAssertFalse(firstContent.contains("Spam comment should be removed"))
        XCTAssertFalse(firstContent.contains("Copyright Footer Noise"))

        let firstFM = try XCTUnwrap(WebArchiveService.parseFrontmatter(from: firstContent))
        XCTAssertNil(firstFM.updatedAt)

        // 重复归档同一规范化 URL 应复用原目录并保留 archived_at
        let second = try await WebArchiveService.shared.archiveHTML(
            sampleHTML,
            urlString: "https://example.com/posts/concurrency",
            rootDirectory: tempRoot,
            indexToKnowledgeBase: false
        )
        XCTAssertTrue(second.isUpdate)
        XCTAssertEqual(second.bundleURL.standardizedFileURL, first.bundleURL.standardizedFileURL)
        let secondContent = try String(contentsOf: second.indexFileURL, encoding: .utf8)
        let secondFM = try XCTUnwrap(WebArchiveService.parseFrontmatter(from: secondContent))
        XCTAssertEqual(secondFM.archivedAt, firstFM.archivedAt)
        XCTAssertNotNil(secondFM.updatedAt)
    }

    func testPrunePreservesArchiveDirectoryAndDeleteRemovesIndex() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardWebArchiveStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let queue = try DatabaseQueue(path: tempDir.appendingPathComponent("test.sqlite").path)
        try queue.write { db in
            try ScreenMemoryStore.migrate(db)
            try ScreenMemoryStore.migrateV17(db)
            try ScreenMemoryStore.migrateV18(db)
            try ScreenMemoryStore.migrateV19(db)
            try ScreenMemoryStore.migrateV20(db)
            try ScreenMemoryStore.migrateV21(db)
            try ScreenMemoryStore.migrateV22(db)
        }
        let store = ScreenMemoryStore(dbProvider: { queue })

        let archiveFile = tempDir
            .appendingPathComponent("ArchiveRoot/2026-12/20261212-demo-a1b2c3", isDirectory: true)
            .appendingPathComponent("index.md")
        try FileManager.default.createDirectory(at: archiveFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Demo\nSwift Web Archive".write(to: archiveFile, atomically: true, encoding: .utf8)

        try store.saveFileChunks(
            path: archiveFile.path,
            fileName: "index.md",
            modifiedAt: Date().timeIntervalSince1970,
            chunks: ["Swift Web Archive"]
        )

        let archiveRoot = tempDir.appendingPathComponent("ArchiveRoot").standardizedFileURL.path
        let pruned = try store.pruneFileIndex(validPaths: [], preservingPrefixes: [archiveRoot])
        XCTAssertEqual(pruned, 0)

        try store.deleteFileIndex(path: archiveFile.standardizedFileURL.path)
        let hits = try store.search(query: "Swift Web Archive", limit: 10)
        XCTAssertTrue(hits.isEmpty)
    }

    func testDistillationSkipsAlreadyDistilledPathsAndFiltersNonPersonNoise() throws {
        XCTAssertTrue(ScreenMemoryEntityExtractor.isLikelyNonPersonName("代理"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OneBoardDistillTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let queue = try DatabaseQueue(path: tempDir.appendingPathComponent("test.sqlite").path)
        try queue.write { db in
            try ScreenMemoryStore.migrate(db)
            try ScreenMemoryStore.migrateV17(db)
            try ScreenMemoryStore.migrateV18(db)
            try ScreenMemoryStore.migrateV19(db)
            try ScreenMemoryStore.migrateV20(db)
            try ScreenMemoryStore.migrateV21(db)
            try ScreenMemoryStore.migrateV22(db)
        }
        let store = ScreenMemoryStore(dbProvider: { queue })

        let docA = tempDir.appendingPathComponent("notes-a.md").standardizedFileURL
        let docB = tempDir.appendingPathComponent("notes-b.md").standardizedFileURL
        try "# Note A\nFirst note".write(to: docA, atomically: true, encoding: .utf8)
        try "# Note B\nSecond note".write(to: docB, atomically: true, encoding: .utf8)

        let now = Date().timeIntervalSince1970
        try store.saveFileChunks(path: docA.path, fileName: "notes-a.md", modifiedAt: now, chunks: ["# Note A\nFirst note"])
        try store.saveFileChunks(path: docB.path, fileName: "notes-b.md", modifiedAt: now - 10, chunks: ["# Note B\nSecond note"])

        _ = try store.upsertFact(
            category: .docKnowledge,
            subject: "Note A",
            fact: "First note distilled fact",
            sourceType: "file",
            sourceRefs: [docA.path],
            confidence: 0.8
        )

        let distilledPaths = try store.distilledSourcePaths()
        XCTAssertTrue(distilledPaths.contains(docA.path))

        let nextFrames = try store.recentFileFramesForDistillation(limit: 10, excludingPaths: distilledPaths)
        XCTAssertEqual(nextFrames.map(\.urlOrPath), [docB.path])
    }
}
