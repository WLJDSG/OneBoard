import AppKit
import GRDB
import XCTest
@testable import OneBoardKit
@testable import OneBoardPersistence

final class CloudSyncAndCalendarTests: XCTestCase {
    func testConfigurationDefaultsRoundTripOnlyWhitelistedKeys() throws {
        let suite = "OneBoard.CloudSyncTests.\(UUID().uuidString)"
        let source = try XCTUnwrap(UserDefaults(suiteName: suite))
        let target = try XCTUnwrap(UserDefaults(suiteName: suite + ".target"))
        defer { source.removePersistentDomain(forName: suite); target.removePersistentDomain(forName: suite + ".target") }
        source.set(500, forKey: Constants.UserDefaultsKeys.maxClipboardItems)
        source.set("do-not-sync", forKey: Constants.UserDefaultsKeys.selectedSettingsTab)

        let data = try ConfigurationSnapshotCodec.encodeDefaults(source, keys: ConfigurationSnapshotCodec.standardKeys)
        try ConfigurationSnapshotCodec.applyDefaults(data, to: target, keys: ConfigurationSnapshotCodec.standardKeys)

        XCTAssertEqual(target.integer(forKey: Constants.UserDefaultsKeys.maxClipboardItems), 500)
        XCTAssertNil(target.string(forKey: Constants.UserDefaultsKeys.selectedSettingsTab))
    }

    func testConfigurationDefaultsIgnoresTransientScreenshotRuntimeShortcutKeys() throws {
        let suite = "OneBoard.CloudSyncTests.\(UUID().uuidString)"
        let source = try XCTUnwrap(UserDefaults(suiteName: suite))
        let target = try XCTUnwrap(UserDefaults(suiteName: suite + ".target"))
        let cleanSource = try XCTUnwrap(UserDefaults(suiteName: suite + ".clean"))
        defer {
            source.removePersistentDomain(forName: suite)
            target.removePersistentDomain(forName: suite + ".target")
            cleanSource.removePersistentDomain(forName: suite + ".clean")
        }

        source.set("{\"carbonKeyCode\":0,\"carbonModifiers\":2048}", forKey: "KeyboardShortcuts_quickLaunch.A")
        source.set("{\"carbonKeyCode\":0,\"carbonModifiers\":2048}", forKey: "KeyboardShortcuts_basicScreenshot.A")
        target.set("local-runtime-value", forKey: "KeyboardShortcuts_basicScreenshot.A")

        let data = try ConfigurationSnapshotCodec.encodeDefaults(source, keys: ConfigurationSnapshotCodec.standardKeys)
        try ConfigurationSnapshotCodec.applyDefaults(data, to: target, keys: ConfigurationSnapshotCodec.standardKeys)

        XCTAssertEqual(target.string(forKey: "KeyboardShortcuts_quickLaunch.A"), "{\"carbonKeyCode\":0,\"carbonModifiers\":2048}")
        XCTAssertEqual(target.string(forKey: "KeyboardShortcuts_basicScreenshot.A"), "local-runtime-value")

        let cleanData = try ConfigurationSnapshotCodec.encodeDefaults(cleanSource, keys: ConfigurationSnapshotCodec.standardKeys)
        try ConfigurationSnapshotCodec.applyDefaults(cleanData, to: target, keys: ConfigurationSnapshotCodec.standardKeys)

        XCTAssertNil(target.string(forKey: "KeyboardShortcuts_quickLaunch.A"))
        XCTAssertEqual(target.string(forKey: "KeyboardShortcuts_basicScreenshot.A"), "local-runtime-value")
    }

    func testApplyingCloudConfigurationPropagatesDeletesButKeepsQuotaCache() throws {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.create(table: "private_records") { table in
                table.column("namespace", .text).notNull(); table.column("record_id", .text).notNull()
                table.column("payload", .blob).notNull(); table.column("updated_at", .datetime).notNull()
                table.primaryKey(["namespace", "record_id"])
            }
            try db.create(table: "application_state") { table in
                table.column("key", .text).primaryKey(); table.column("value", .blob).notNull(); table.column("updated_at", .datetime).notNull()
            }
        }
        let repository = PrivateDataRepository(queue: queue)
        try repository.save(Data("old".utf8), namespace: "application_secret", recordID: "deleted")
        try repository.save(Data("quota".utf8), namespace: "ai_quota", recordID: "cached")
        try repository.saveState(Data("old".utf8), key: "deleted_state")
        let remote = PrivateConfigurationRecord(namespace: "application_secret", recordID: "new", payload: Data("new".utf8), updatedAt: Date())

        try repository.importConfiguration(privateRecords: [remote], applicationState: [])

        XCTAssertNil(try repository.load(namespace: "application_secret", recordID: "deleted"))
        XCTAssertEqual(try repository.load(namespace: "application_secret", recordID: "new"), Data("new".utf8))
        XCTAssertEqual(try repository.load(namespace: "ai_quota", recordID: "cached"), Data("quota".utf8))
        XCTAssertNil(try repository.loadState(key: "deleted_state"))
    }
}

private actor ExperienceBackupStore: CloudConfigurationStoring {
    var snapshot: ConfigurationSnapshot?
    var writes = 0
    func load() async throws -> ConfigurationSnapshot? { snapshot }
    func save(_ snapshot: ConfigurationSnapshot) async throws { self.snapshot = snapshot; writes += 1 }
}

extension CloudSyncAndCalendarTests {
    func testRestoreRejectsMissingBackupAndMalformedSharedPreferencesBeforeWriting() async throws {
        let suite = "dev.fixture.backup.\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let cloud = ExperienceBackupStore()
        let queue = try DatabaseQueue()
        let service = ConfigurationSyncService(cloud: cloud, repository: PrivateDataRepository(queue: queue),
            defaults: prefs, sharedDefaults: prefs)
        do {
            _ = try await service.backup(restore: true)
            XCTFail("A restore cannot create a backup")
        } catch let error as ConfigurationSyncError {
            XCTAssertEqual(error, .missingBackup)
        }
        let attempted = await cloud.writes
        XCTAssertEqual(attempted, 0)
        let key = Constants.UserDefaultsKeys.maxClipboardItems
        prefs.set(111, forKey: key)
        let valid = try ConfigurationSnapshotCodec.encodeDefaults(prefs, keys: [key])
        prefs.set(222, forKey: key)
        for group in [Data([0]), valid] {
            let snapshot = ConfigurationSnapshot(schema: 1, modifiedAt: Date(), standardDefaults: valid,
                sharedDefaults: group, privateRecords: [], applicationState: [])
            do {
                try await service.apply(snapshot)
                XCTFail("Expected invalid plist or a failed transaction on the empty database")
            } catch {
                XCTAssertEqual(prefs.integer(forKey: key), 222)
            }
        }
    }

    func testUnchangedBackupDoesNotWriteAgainOrChangeDisplayedDate() async throws {
        let queue = try DatabaseQueue()
        try await queue.write { db in
            try db.create(table: "private_records") { table in
                table.column("namespace", .text); table.column("record_id", .text)
                table.column("payload", .blob); table.column("updated_at", .datetime)
            }
            try db.create(table: "application_state") { table in
                table.column("key", .text); table.column("value", .blob); table.column("updated_at", .datetime)
            }
        }
        let suite = "OneBoard.BackupExperience.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ExperienceBackupStore()
        let service = ConfigurationSyncService(cloud: store, repository: PrivateDataRepository(queue: queue), defaults: defaults, sharedDefaults: defaults)
        let date = try await service.backup()
        defaults.set(date, forKey: Constants.UserDefaultsKeys.iCloudLastSync)
        let secondDate = try await service.backup()
        let writes = await store.writes
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(secondDate, date)
        XCTAssertFalse(FolderAccessStore(defaults: defaults).hasRecord(.iCloud))
        XCTAssertThrowsError(try FolderAccessStore(defaults: defaults).resolve(.iCloud))
    }

    func testResolvedBackupDirectorySupportsDefaultDriveRootAndCustomFolder() {
        let driveRoot = ICloudBackupStore.driveRoot
        XCTAssertEqual(
            ICloudBackupStore.resolvedBackupDirectory(from: driveRoot),
            driveRoot.appendingPathComponent("app/oneboard", isDirectory: true)
        )
        let custom = driveRoot.appendingPathComponent("Backups/MyOneBoard", isDirectory: true)
        XCTAssertEqual(ICloudBackupStore.resolvedBackupDirectory(from: custom), custom)
        XCTAssertEqual(ICloudBackupStore.displayPath(for: custom), "iCloud Drive / Backups / MyOneBoard")
    }

    func testSmartMergeUnionsCollectionsAndKeepsNewerValues() throws {
        let now = Date()
        let older = now.addingTimeInterval(-300)
        let newer = now.addingTimeInterval(-30)

        let localSuite = "OneBoard.MergeLocal.\(UUID())"
        let remoteSuite = "OneBoard.MergeRemote.\(UUID())"
        let localDefaults = try XCTUnwrap(UserDefaults(suiteName: localSuite))
        let remoteDefaults = try XCTUnwrap(UserDefaults(suiteName: remoteSuite))
        defer {
            localDefaults.removePersistentDomain(forName: localSuite)
            remoteDefaults.removePersistentDomain(forName: remoteSuite)
        }

        localDefaults.set(500, forKey: Constants.UserDefaultsKeys.maxClipboardItems)
        remoteDefaults.set(200, forKey: Constants.UserDefaultsKeys.maxClipboardItems)
        let localGateways = try JSONSerialization.data(withJSONObject: [["id": "g1", "title": "LocalGW"]])
        let remoteGateways = try JSONSerialization.data(withJSONObject: [["id": "g2", "title": "RemoteGW"]])
        localDefaults.set(localGateways, forKey: "gateway_profiles")
        remoteDefaults.set(remoteGateways, forKey: "gateway_profiles")

        let localSnapshot = ConfigurationSnapshot(
            schema: ConfigurationSnapshot.schemaVersion,
            modifiedAt: newer,
            standardDefaults: try ConfigurationSnapshotCodec.encodeDefaults(localDefaults, keys: ConfigurationSnapshotCodec.standardKeys),
            sharedDefaults: Data(),
            privateRecords: [
                PrivateConfigurationRecord(namespace: "acc", recordID: "only-local", payload: Data("L".utf8), updatedAt: older),
                PrivateConfigurationRecord(namespace: "acc", recordID: "shared", payload: Data("old-local".utf8), updatedAt: older),
            ],
            applicationState: [
                ApplicationConfigurationRecord(key: "k1", value: Data("new-local".utf8), updatedAt: newer),
            ]
        )

        let remoteSnapshot = ConfigurationSnapshot(
            schema: ConfigurationSnapshot.schemaVersion,
            modifiedAt: older,
            standardDefaults: try ConfigurationSnapshotCodec.encodeDefaults(remoteDefaults, keys: ConfigurationSnapshotCodec.standardKeys),
            sharedDefaults: Data(),
            privateRecords: [
                PrivateConfigurationRecord(namespace: "acc", recordID: "only-remote", payload: Data("R".utf8), updatedAt: older),
                PrivateConfigurationRecord(namespace: "acc", recordID: "shared", payload: Data("new-remote".utf8), updatedAt: newer),
            ],
            applicationState: [
                ApplicationConfigurationRecord(key: "k1", value: Data("old-remote".utf8), updatedAt: older),
            ]
        )

        let merged = ConfigurationSyncService.merge(local: localSnapshot, remote: remoteSnapshot)

        XCTAssertEqual(merged.privateRecords.count, 3)
        XCTAssertEqual(merged.privateRecords.first(where: { $0.recordID == "shared" })?.payload, Data("new-remote".utf8))
        XCTAssertEqual(merged.applicationState.first(where: { $0.key == "k1" })?.value, Data("new-local".utf8))

        let mergedDefaultsSuite = "OneBoard.MergeOut.\(UUID())"
        let mergedDefaults = try XCTUnwrap(UserDefaults(suiteName: mergedDefaultsSuite))
        defer { mergedDefaults.removePersistentDomain(forName: mergedDefaultsSuite) }
        try ConfigurationSnapshotCodec.applyDefaults(merged.standardDefaults, to: mergedDefaults, keys: ConfigurationSnapshotCodec.standardKeys)

        XCTAssertEqual(mergedDefaults.integer(forKey: Constants.UserDefaultsKeys.maxClipboardItems), 500)
        let gwData = try XCTUnwrap(mergedDefaults.data(forKey: "gateway_profiles"))
        let gwArray = try XCTUnwrap(try JSONSerialization.jsonObject(with: gwData) as? [[String: Any]])
        XCTAssertEqual(Set(gwArray.compactMap { $0["id"] as? String }), Set(["g1", "g2"]))
    }

    func testMakeLocalSnapshotWithKnowledgeBaseOnBackgroundThreadDoesNotCrash() async throws {
        let queue = try DatabaseQueue()
        try await queue.write { db in
            try db.create(table: "private_records") { table in
                table.column("namespace", .text); table.column("record_id", .text)
                table.column("payload", .blob); table.column("updated_at", .datetime)
            }
            try db.create(table: "application_state") { table in
                table.column("key", .text); table.column("value", .blob); table.column("updated_at", .datetime)
            }
        }
        let suite = "OneBoard.CloudSyncBg.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: Constants.UserDefaultsKeys.iCloudIncludeKnowledgeBase)
        let fact = ScreenMemoryFactRecord(
            id: "background-export", category: "project", subject: "Sample", fact: "临时样本",
            confidence: 1, evidenceCount: 1, sourceType: "manual", sourceRefs: "[]",
            pinned: 0, status: "active", createdAt: 1, lastConfirmedAt: 2
        )
        let reply = String(decoding: try JSONEncoder().encode([fact]), as: UTF8.self)
        let store = ExperienceBackupStore()
        let service = ConfigurationSyncService(
            cloud: store,
            repository: PrivateDataRepository(queue: queue),
            defaults: defaults,
            sharedDefaults: defaults,
            knowledgeAction: { action in
                MainActor.preconditionIsolated()
                guard case .exportFacts = action else {
                    XCTFail("A background snapshot may only read facts")
                    return nil
                }
                return reply
            }
        )

        let snapshot = try await Task.detached(priority: .utility) {
            try await service.makeLocalSnapshot()
        }.value

        XCTAssertEqual(snapshot.schema, ConfigurationSnapshot.schemaVersion)
        XCTAssertEqual(snapshot.knowledgeFacts, [fact])
        XCTAssertEqual(snapshot.modifiedAt, Date(timeIntervalSince1970: fact.lastConfirmedAt))

        try await store.save(snapshot)
        let unavailable = ConfigurationSyncService(
            cloud: store, repository: PrivateDataRepository(queue: queue),
            defaults: defaults, sharedDefaults: defaults, knowledgeAction: { _ in nil }
        )
        do {
            _ = try await unavailable.backup()
            XCTFail("Unavailable knowledge must not overwrite a complete backup")
        } catch let error as ConfigurationSyncError {
            XCTAssertEqual(error, .knowledgeUnavailable)
        }
        let original = await store.snapshot
        let writes = await store.writes
        XCTAssertEqual(original, snapshot)
        XCTAssertEqual(writes, 1)
    }
}
