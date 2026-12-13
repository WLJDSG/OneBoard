import Foundation
import GRDB
import XCTest
@testable import OneBoardKit
@testable import OneBoardPersistence

final class PrivateDataRepositoryTests: XCTestCase {
    func testPrivateRecordsPersistAndDeleteInSQLite() throws {
        let context = try makeContext()
        let recordID = UUID().uuidString

        try context.repository.save(Data("{\"token\":\"codex\"}".utf8), namespace: "test_vault", recordID: recordID)
        XCTAssertTrue(context.repository.contains(namespace: "test_vault", recordID: recordID))
        XCTAssertEqual(
            try context.repository.load(namespace: "test_vault", recordID: recordID),
            Data("{\"token\":\"codex\"}".utf8)
        )

        try context.repository.delete(namespace: "test_vault", recordID: recordID)
        XCTAssertFalse(context.repository.contains(namespace: "test_vault", recordID: recordID))
    }

    func testApplicationSecretMigratesLegacyPreferenceIntoSQLite() throws {
        let context = try makeContext()
        let suite = "ApplicationSecretStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("legacy-secret", forKey: "api-key")
        let store = ApplicationSecretStore(repository: context.repository, legacyDefaults: defaults)

        XCTAssertEqual(store.value(for: "api-key"), "legacy-secret")
        XCTAssertNil(defaults.string(forKey: "api-key"))
        XCTAssertEqual(
            try context.repository.load(namespace: "application_secret", recordID: "api-key"),
            Data("legacy-secret".utf8)
        )
    }

    private func makeContext() throws -> (directory: URL, repository: PrivateDataRepository) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrivateDataRepositoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let queue = try DatabaseQueue(path: directory.appendingPathComponent("oneboard.sqlite").path)
        try queue.write { try V5_CreatePrivateDataTables.migrate($0) }
        return (directory, PrivateDataRepository(queue: queue))
    }
}
