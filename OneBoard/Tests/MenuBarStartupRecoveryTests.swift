import Foundation
import CoreFoundation
import XCTest
@testable import OneBoardKit

final class MenuBarStartupRecoveryTests: XCTestCase {
    private func location(_ id: String) -> [String: Any] { ["bundle": ["_0": id]] }
    private func fixture(allowed: Any = true, foreignAllowed: Bool = false) throws -> Data {
        let own = location(MenuBarStartupRecovery.target)
        let host = location("fixture.host")
        return try PropertyListSerialization.data(fromPropertyList: [
            own, ["location": own, "isAllowed": allowed, "menuItemLocations": [own]],
            host, ["location": host, "isAllowed": foreignAllowed,
                   "menuItemLocations": [own, location("com.oneboard.mac.dev2"), location("unrelated")], "unknown": "keep"]
        ], format: .binary, options: 0)
    }
    func testOnlyDisabledForeignAssociationIsRemovedAndRepairIsIdempotent() throws {
        let fixed = try XCTUnwrap(MenuBarStartupRecovery.repairedTracking(fixture()))
        let entries = try XCTUnwrap(PropertyListSerialization.propertyList(from: fixed, format: nil) as? [Any])
        let host = try XCTUnwrap(entries[3] as? [String: Any])
        XCTAssertEqual(host["unknown"] as? String, "keep")
        XCTAssertEqual(host["menuItemLocations"] as? NSArray, [location("com.oneboard.mac.dev2"), location("unrelated")] as NSArray)
        let own = try XCTUnwrap(entries[1] as? [String: Any])
        XCTAssertEqual(own["menuItemLocations"] as? NSArray, [location(MenuBarStartupRecovery.target)] as NSArray)
        XCTAssertNil(try MenuBarStartupRecovery.repairedTracking(fixed))
        XCTAssertNil(try MenuBarStartupRecovery.repairedTracking(fixture(foreignAllowed: true)))
    }
    func testUserDisallowAndNumericBooleanAreNotOverridden() throws {
        XCTAssertThrowsError(try MenuBarStartupRecovery.repairedTracking(fixture(allowed: false)))
        XCTAssertThrowsError(try MenuBarStartupRecovery.repairedTracking(fixture(allowed: 1)))
    }
    func testUnknownAndDuplicateRecordsStop() throws {
        XCTAssertThrowsError(try MenuBarStartupRecovery.repairedTracking(Data()))
        var entries = try XCTUnwrap(PropertyListSerialization.propertyList(from: fixture(), format: nil) as? [Any])
        entries.append(contentsOf: Array(entries.prefix(2)))
        let duplicate = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
        XCTAssertThrowsError(try MenuBarStartupRecovery.repairedTracking(duplicate))
    }
    func testBackupFailureNeverWrites() throws {
        let original = try fixture()
        XCTAssertThrowsError(try MenuBarStartupRecovery.repair(read: { original }, backup: { _ in
            throw CocoaError(.fileWriteNoPermission)
        }, write: { _ in XCTFail("备份失败后不能写配置") }))
    }
    func testConcurrentUpdateNeverOverwrites() throws {
        var current = try fixture()
        let changed = try fixture(foreignAllowed: true)
        XCTAssertThrowsError(try MenuBarStartupRecovery.repair(read: { current }, backup: { _ in
            current = changed
        }, write: { _ in XCTFail("不能覆盖并发修改") }))
    }
    func testWritesOnceAndChecksReadBack() throws {
        var current = try fixture()
        var writes = 0
        var backup: Data?
        XCTAssertTrue(try MenuBarStartupRecovery.repair(read: { current }, backup: { backup = $0 }, write: {
            current = $0; writes += 1
        }))
        XCTAssertNotNil(backup)
        XCTAssertEqual(writes, 1)
        XCTAssertFalse(try MenuBarStartupRecovery.repair(read: { current }, backup: { _ in XCTFail() }, write: { _ in XCTFail() }))
        current = try fixture()
        XCTAssertThrowsError(try MenuBarStartupRecovery.repair(read: { current }, backup: { _ in }, write: { _ in }))
    }
    func testPreferenceServiceWritesOnlyTrackingKeyInTemporaryDomain() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oneboard-recovery-test-" + UUID().uuidString + ".plist")
        let domain = file.deletingPathExtension().path as CFString
        defer {
            CFPreferencesSetValue("trackedApplications" as CFString, nil, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSetValue("unrelated" as CFString, nil, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            try? FileManager.default.removeItem(at: file)
        }
        CFPreferencesSetValue("unrelated" as CFString, "preserve" as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        try MenuBarStartupRecovery.writeTracking(fixture(), domain: domain)
        XCTAssertTrue(try MenuBarStartupRecovery.repair(read: {
            try MenuBarStartupRecovery.readTracking(domain: domain)
        }, backup: { _ in }, write: {
            try MenuBarStartupRecovery.writeTracking($0, domain: domain)
        }))
        let disk = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        XCTAssertEqual(disk["unrelated"] as? String, "preserve")
        XCTAssertNil(try MenuBarStartupRecovery.repairedTracking(XCTUnwrap(disk["trackedApplications"] as? Data)))
    }

}
