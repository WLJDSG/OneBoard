import AppKit
import XCTest
@testable import OneBoardKit

final class ManualCaptureAndFolderSyncTests: XCTestCase {
    func testEncryptedFolderRoundTripAndWrongKey() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = Data(repeating: 27, count: 32)
        let snapshot = ConfigurationSnapshot(schema: 1, modifiedAt: Date(timeIntervalSince1970: 1234), standardDefaults: Data("secret-config".utf8), sharedDefaults: Data(), privateRecords: [], applicationState: [])
        let store = FolderConfigurationStore(folder: folder, key: key)
        try await store.save(snapshot)
        let restored = try await store.load()
        XCTAssertEqual(restored, snapshot)
        let data = try Data(contentsOf: folder.appendingPathComponent("OneBoard.configuration.encrypted"))
        XCTAssertNil(data.range(of: Data("secret-config".utf8)))
        XCTAssertThrowsError(try FolderConfigurationStore.decrypt(data, key: Data(repeating: 28, count: 32)))
        var modified = data
        modified[0] ^= 1
        XCTAssertThrowsError(try FolderConfigurationStore.decrypt(modified, key: key))
    }
}
