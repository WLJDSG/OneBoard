import Foundation
import GRDB
@testable import OneBoardCore
@testable import OneBoardKit
@testable import OneBoardPersistence

private actor OfflineStore: CloudConfigurationStoring {
    var snapshot: ConfigurationSnapshot?
    var writes = 0
    var failure: URLError.Code?
    func fail(_ value: URLError.Code?) { failure = value }
    func load() async throws -> ConfigurationSnapshot? {
        if let failure { throw URLError(failure) }
        return snapshot
    }
    func save(_ snapshot: ConfigurationSnapshot) async throws {
        if let failure { throw URLError(failure) }
        self.snapshot = snapshot
        writes += 1
    }
}

private struct LocalData {
    let database: DatabaseManager
    let repo: PrivateDataRepository
    let prefs: UserDefaults
    let shared: UserDefaults
    let cloud: OfflineStore
    let service: ConfigurationSyncService

    @concurrent static func make(home: URL) async throws -> Self {
        let db = AppStoragePaths.databaseFile.resolvingSymlinksInPath()
        guard db.path.hasPrefix(home.path + "/"), !FileManager.default.fileExists(atPath: db.path)
        else { throw Failure("INVALID_DB_ROOT") }
        let manager = try DatabaseManager(queue: DatabaseQueue())
        try manager.initialize()
        let repo = try PrivateDataRepository(queue: manager.queue)
        let name = "dev.fixture." + UUID().uuidString
        guard let prefs = UserDefaults(suiteName: name), let group = UserDefaults(suiteName: name + ".shared")
        else { throw Failure("INVALID_PREFS") }
        let cloud = OfflineStore()
        return Self(database: manager, repo: repo, prefs: prefs, shared: group, cloud: cloud,
                    service: ConfigurationSyncService(cloud: cloud, repository: repo, defaults: prefs, sharedDefaults: group))
    }
}

private let itemLimit = Constants.UserDefaultsKeys.maxClipboardItems
private let fileTypes = Constants.UserDefaultsKeys.enabledFileTypes

@MainActor func exerciseStorage(_ c: Checks) async throws {
    let home = c.home
    let data = try await LocalData.make(home: home)
    let db = try data.database.queue
    let rows = try await db.read { db in
        try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY rowid")
    }
    try c.require(rows.count >= 10 && Set(rows).count == rows.count && rows.contains("v16_clipboard_semantic_meta"), "migrations")
    let measures = try await Task.detached {
        let vault = data.repo
        try vault.save(Data(repeating: 5, count: 262144), namespace: "sample", recordID: "a")
        try vault.save(Data("kept".utf8), namespace: "sample", recordID: "b")
        try vault.save(Data("fixture-secret".utf8), namespace: "local_sync", recordID: "token")
        try vault.save(Data("quota".utf8), namespace: "ai_quota", recordID: "a")
        try vault.saveState(Data([3, 4]), key: "flag")
        let full = DatabaseManager.databaseTotalBytes()
        try vault.delete(namespace: "sample", recordID: "a")
        let sizes = try data.database.vacuumAndCheckpoint()
        let mode = try FileManager.default.attributesOfItem(atPath: AppStoragePaths.databaseFile.path)[.posixPermissions] as? Int
        return (full, sizes, mode)
    }.value
    try c.require(measures.0 >= 262144 && measures.1.afterBytes > 0 && measures.1.afterBytes < measures.1.beforeBytes, "compaction")
    try c.require(measures.2 == 0o600, "database_permissions")
    data.prefs.set(125, forKey: itemLimit)
    data.prefs.set("fixture-secret", forKey: "com.oneboard.mac.ToolAccess")
    data.prefs.set("fixture-secret", forKey: "KeyboardShortcuts_basicScreenshot.live")
    data.prefs.set("custom", forKey: "KeyboardShortcuts_named")
    data.shared.set(["text"], forKey: fileTypes)
    let access = FolderAccessStore(defaults: data.prefs)
    let privateDirectory = home.appendingPathComponent("Desktop", isDirectory: true)
    try FileManager.default.createDirectory(at: privateDirectory, withIntermediateDirectories: true)
    try c.require(access.savedURL(.desktop) == nil && !access.hasRecord(.desktop), "bookmark_missing")
    // An ordinary bookmark cannot be treated as a security-scoped grant.
    let bookmark = try privateDirectory.bookmarkData(options: [.minimalBookmark])
    data.prefs.set(bookmark, forKey: OneBoardFolderAccess.desktop.bookmarkKey)
    try c.require(access.hasRecord(.desktop) && access.savedURL(.desktop) == nil &&
                  !FolderAccessStore.matchesDirectory(privateDirectory, expected: home), "bookmark_unscoped")
    let original = try await data.service.makeLocalSnapshot()
    try c.require(original.privateRecords.map(\.recordID) == ["b"] && original.applicationState.map(\.key) == ["flag"], "backup_scope")
    let defaultsText = String(decoding: original.standardDefaults, as: UTF8.self)
    try c.require(!defaultsText.contains("fixture-secret") && defaultsText.contains("KeyboardShortcuts_named") &&
                  !defaultsText.contains(OneBoardFolderAccess.desktop.bookmarkKey), "no_grant_backup")
    data.prefs.set(Data([1, 2]), forKey: OneBoardFolderAccess.desktop.bookmarkKey)
    try c.require(access.savedURL(.desktop) == nil, "bookmark_invalid")
    access.remove(.desktop)
    try c.require(!access.hasRecord(.desktop), "bookmark_remove")
    let folder = home.appendingPathComponent("backup")
    let store = ICloudBackupStore(directory: folder)
    try await store.save(original)
    data.prefs.set(250, forKey: itemLimit)
    let second = try await data.service.makeLocalSnapshot()
    try await store.save(second)
    let previous = try await Task.detached {
        try JSONDecoder().decode(ConfigurationSnapshot.self,
            from: Data(contentsOf: folder.appendingPathComponent("configuration.previous.json")))
    }.value
    let latest = try await store.load()
    try c.require(original == previous && latest == second, "backup_generation")
    let safe = try await Task.detached {
        let key = Data(repeating: 34, count: 32)
        let sealed = try FolderConfigurationStore.encrypt(original, key: key)
        let recovered = try FolderConfigurationStore.decrypt(sealed, key: key)
        let wrong = try? FolderConfigurationStore.decrypt(sealed, key: Data(repeating: 12, count: 32))
        let broken = try? FolderConfigurationStore.decrypt(sealed.dropLast(), key: key)
        let payload = try JSONEncoder().encode(original)
        let wrapped = try CloudBackupEnvelopeCodec.seal(plaintext: payload, passphrase: "fixture",
            recoveryKey: "sample-recovery", iterations: 10_000)
        let restored = try CloudBackupEnvelopeCodec.open(envelopeData: wrapped, secret: "sample-recovery")
        let denied = try? CloudBackupEnvelopeCodec.open(envelopeData: wrapped, secret: "wrong")
        return (recovered == original, wrong == nil && broken == nil, restored == payload && denied == nil)
    }.value
    try c.require(safe.0 && safe.2, "encrypted_recovery")
    try c.require(safe.1, "bad_key")
    // Malformed shared settings must not change ordinary preferences.
    let bad = ConfigurationSnapshot(schema: 1, modifiedAt: .now, standardDefaults: original.standardDefaults,
        sharedDefaults: Data([0]), privateRecords: [], applicationState: [])
    do { try await data.service.apply(bad); throw Failure("ACCEPTED_BAD_DATA") }
    catch is Failure { throw Failure("ACCEPTED_BAD_DATA") } catch {}
    try c.require(data.prefs.integer(forKey: itemLimit) == 250, "bad_group_rollback")
    // Fault injection stays inside this process and affects only this new SQLite database.
    try await db.write { db in
        try db.execute(sql: """
        CREATE TRIGGER fixture_full BEFORE INSERT ON private_records
          BEGIN SELECT RAISE(ABORT, 'fixture disk full'); END
        """)
    }
    data.shared.set(["changed"], forKey: fileTypes)
    do { try await data.service.apply(original); throw Failure("ACCEPTED_FAILED_TRANSACTION") }
    catch is DatabaseErrorType {}
    try c.require(data.prefs.integer(forKey: itemLimit) == 250 && data.shared.stringArray(forKey: fileTypes) == ["changed"], "failed_transaction")
    let rollback = try await data.service.makeLocalSnapshot()
    try c.require(rollback.privateRecords == second.privateRecords && rollback.applicationState == second.applicationState, "db_rollback")
    try await db.write { try $0.execute(sql: "DROP TRIGGER fixture_full") }
    try await data.service.apply(original)
    try c.require(data.prefs.integer(forKey: itemLimit) == 125 && data.shared.stringArray(forKey: fileTypes) == ["text"], "restore")
    let persisted = try await Task.detached {
        let reopened = try DatabaseManager(queue: DatabaseQueue())
        try reopened.initialize()
        let vault = try PrivateDataRepository(queue: reopened.queue)
        return try [vault.load(namespace: "sample", recordID: "b"),
                    vault.load(namespace: "local_sync", recordID: "token"),
                    vault.load(namespace: "ai_quota", recordID: "a"), vault.loadState(key: "flag")]
    }.value
    try c.require(persisted == [Data("kept".utf8), Data("fixture-secret".utf8), Data("quota".utf8), Data([3, 4])], "db_restart")
}

private typealias DatabaseErrorType = GRDB.DatabaseError

@MainActor func exerciseSync(_ c: Checks) async throws {
    let data = try await LocalData.make(home: c.home)
    data.prefs.set(64, forKey: itemLimit)
    let origin = Date(timeIntervalSince1970: 1_700_000_000)
    data.prefs.set(origin, forKey: Constants.UserDefaultsKeys.iCloudLastLocalChange)
    for failure in [URLError.Code.notConnectedToInternet, .userAuthenticationRequired, .noPermissionsToReadFile] {
        await data.cloud.fail(failure)
        do { _ = try await data.service.synchronize(); throw Failure("SYNC_ACCEPTED") }
        catch let error as URLError { try c.require(error.code == failure, "offline") }
        let attempts = await data.cloud.writes
        try c.require(attempts == 0 && data.prefs.integer(forKey: itemLimit) == 64, "not_uploaded")
    }
    await data.cloud.fail(nil)
    var emptyRestoreFailed = false
    do { _ = try await data.service.backup(restore: true) } catch { emptyRestoreFailed = true }
    let uploads = await data.cloud.writes
    try c.require(emptyRestoreFailed && uploads == 0, "empty_restore")
    let vm = CloudSyncViewModel(service: data.service)
    try c.require(!vm.isEnabled, "sync_default_off")
    vm.restoreBackup()
    for _ in 0..<100 where vm.errorMessage == nil { try await Task.sleep(for: .milliseconds(10)) }
    let afterExplicit = await data.cloud.writes
    try c.require(!vm.isEnabled && vm.errorMessage == ConfigurationSyncError.missingBackup.localizedDescription &&
                  afterExplicit == 0, "restore_not_opt_in")
    let first = try await data.service.backup(mode: .initial)
    try c.require(!first.restored, "first_backup")
    _ = try await data.service.synchronize()
    _ = try await data.service.synchronize()
    _ = try await data.service.backup()
    let count = await data.cloud.writes
    try c.require(count == 1, "sync_dedupe")
    data.prefs.set(88, forKey: itemLimit)
    data.prefs.set(origin.addingTimeInterval(180), forKey: Constants.UserDefaultsKeys.iCloudLastLocalChange)
    let conflict = try await data.service.inspectConflict(lastSyncedRemoteModifiedAt: origin.addingTimeInterval(-30),
        lastLocalChangeAt: origin.addingTimeInterval(180), preferRemote: false)
    guard let conflict else { throw Failure("MISSING_CONFLICT") }
    let merged = ConfigurationSyncService.merge(local: conflict.local, remote: conflict.remote)
    let output = UserDefaults(suiteName: UUID().uuidString)!
    try ConfigurationSnapshotCodec.applyDefaults(merged.standardDefaults, to: output, keys: ConfigurationSnapshotCodec.standardKeys)
    try c.require(output.integer(forKey: itemLimit) == 88, "newer_wins")
    let restored = try await data.service.synchronize(preferRemote: true)
    try c.require(data.prefs.integer(forKey: itemLimit) == 64 && restored == origin, "sync_restore")
    try await data.service.saveMerged(merged)
    let remote = await data.cloud.snapshot
    try c.require(remote == merged, "sync_retry")

    // Requested knowledge must never silently vanish from an existing backup.
    func service(export: String?, receipt: String?) -> ConfigurationSyncService {
        ConfigurationSyncService(cloud: data.cloud, repository: data.repo, defaults: data.prefs, sharedDefaults: data.shared) {
            switch $0 {
            case .exportFacts: return export
            case .importFacts(let payload):
                return payload.contains("fixture-knowledge") ? receipt : nil
            }
        }
    }
    data.prefs.set(true, forKey: Constants.UserDefaultsKeys.iCloudIncludeKnowledgeBase)
    let previousWrites = await data.cloud.writes
    for response: String? in [nil, "{}", "broken"] {
        let rejected = try? await service(export: response, receipt: nil).backup()
        let saved = await data.cloud.snapshot
        let writes = await data.cloud.writes
        try c.require(rejected == nil && writes == previousWrites && saved == merged, "invalid_fact_backup")
    }
    let fixture = ScreenMemoryFactRecord(id: "fixture-knowledge", category: "project", subject: "Sample",
        fact: "lighthouse", confidence: 1, evidenceCount: 1, sourceType: "manual", sourceRefs: "[]",
        pinned: 0, status: "active", createdAt: 1, lastConfirmedAt: 2)
    let json = String(decoding: try JSONEncoder().encode([fixture]), as: UTF8.self)
    let valid = service(export: json, receipt: #"{"ok":true}"#)
    let saved = try await valid.makeLocalSnapshot()
    try c.require(saved.knowledgeFacts == [fixture], "backup_facts")
    try data.repo.save(Data("kept".utf8), namespace: "fixture", recordID: "one")
    data.prefs.set(123, forKey: itemLimit)
    data.prefs.set(origin, forKey: Constants.UserDefaultsKeys.iCloudLastLocalChange)
    for receipt: String? in [nil, #"{"ok":false}"#, #"{"ok":"true"}"#, ""] {
        var rejected = false
        do { try await service(export: nil, receipt: receipt).apply(saved) }
        catch ConfigurationSyncError.knowledgeUnavailable { rejected = true }
        try c.require(rejected && data.prefs.integer(forKey: itemLimit) == 123 &&
                      data.prefs.object(forKey: Constants.UserDefaultsKeys.iCloudLastLocalChange) as? Date == origin &&
                      (try data.repo.load(namespace: "fixture", recordID: "one")) == Data("kept".utf8), "fact_receipt")
    }
    try await valid.apply(saved)
    try c.require(data.prefs.integer(forKey: itemLimit) == 64 &&
                  (try data.repo.load(namespace: "fixture", recordID: "one")) == nil, "knowledge_restore")
}
