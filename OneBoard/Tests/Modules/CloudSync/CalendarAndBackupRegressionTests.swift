import XCTest
@testable import OneBoardKit

final class CalendarAndBackupRegressionTests: XCTestCase {
    func testPlainBackupRoundTripRetainsPreviousVersion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ICloudBackupStore(directory: directory)
        let first = ConfigurationSnapshot(schema: 1, modifiedAt: Date(timeIntervalSince1970: 1), standardDefaults: Data(), sharedDefaults: Data(), privateRecords: [], applicationState: [])
        let second = ConfigurationSnapshot(schema: 1, modifiedAt: Date(timeIntervalSince1970: 2), standardDefaults: Data("config".utf8), sharedDefaults: Data(), privateRecords: [], applicationState: [])
        try await store.save(first)
        let restored = try await store.load()
        XCTAssertEqual(restored, first)
        try await store.save(second)
        let previous = try JSONDecoder().decode(ConfigurationSnapshot.self, from: Data(contentsOf: directory.appendingPathComponent("configuration.previous.json")))
        XCTAssertEqual(previous, first)
        let latest = try await store.load()
        XCTAssertEqual(latest, second)
    }

    func testShortcutDefaultsRoundTrip() throws {
        let name = "OneBoard.BackupRegression.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = "KeyboardShortcuts_screenshot"
        defaults.set("shortcut", forKey: key)
        let data = try ConfigurationSnapshotCodec.encodeDefaults(defaults, keys: ConfigurationSnapshotCodec.standardKeys)
        defaults.removeObject(forKey: key)
        try ConfigurationSnapshotCodec.applyDefaults(data, to: defaults, keys: ConfigurationSnapshotCodec.standardKeys)
        XCTAssertEqual(defaults.string(forKey: key), "shortcut")
    }

    func testEncodeDefaultsIsDeterministicAndBackwardCompatibleWithBinaryPlist() throws {
        let name = "OneBoard.DeterministicDefaults.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        defaults.set("zh", forKey: Constants.UserDefaultsKeys.translationTargetLanguage)
        defaults.set(50, forKey: Constants.UserDefaultsKeys.maxClipboardItems)
        defaults.set(7, forKey: Constants.UserDefaultsKeys.retentionDays)
        defaults.set("shortcut-a", forKey: "KeyboardShortcuts_a")
        defaults.set("shortcut-z", forKey: "KeyboardShortcuts_z")

        let first = try ConfigurationSnapshotCodec.encodeDefaults(defaults, keys: ConfigurationSnapshotCodec.standardKeys)
        for _ in 0..<5 {
            let next = try ConfigurationSnapshotCodec.encodeDefaults(defaults, keys: ConfigurationSnapshotCodec.standardKeys)
            XCTAssertEqual(next, first)
        }

        // 兼容旧版 binary plist 格式的快照读取
        let legacyBinary = try PropertyListSerialization.data(
            fromPropertyList: [
                Constants.UserDefaultsKeys.translationTargetLanguage: "en",
                "KeyboardShortcuts_a": "legacy-shortcut"
            ],
            format: .binary,
            options: 0
        )
        try ConfigurationSnapshotCodec.applyDefaults(legacyBinary, to: defaults, keys: ConfigurationSnapshotCodec.standardKeys)
        XCTAssertEqual(defaults.string(forKey: Constants.UserDefaultsKeys.translationTargetLanguage), "en")
        XCTAssertEqual(defaults.string(forKey: "KeyboardShortcuts_a"), "legacy-shortcut")
    }

    func testMirrorAntigravityAccountsOnlySyncsCredentialsAndIsIdempotent() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("OneBoard.AgySync.\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let localRoot = tempRoot.appendingPathComponent("local-accounts", isDirectory: true)
        let backupRoot = tempRoot.appendingPathComponent("backup", isDirectory: true)
        let accountID = UUID().uuidString

        let localAccount = localRoot.appendingPathComponent(accountID, isDirectory: true)
        let localCLI = localAccount.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        let localLog = localCLI.appendingPathComponent("log", isDirectory: true)
        let localCache = localCLI.appendingPathComponent("cache", isDirectory: true)
        let localKeychains = localAccount.appendingPathComponent("Library/Keychains", isDirectory: true)
        try fm.createDirectory(at: localLog, withIntermediateDirectories: true)
        try fm.createDirectory(at: localCache, withIntermediateDirectories: true)
        try fm.createDirectory(at: localKeychains, withIntermediateDirectories: true)

        let keychainTokenData = Data("go-keyring-base64:token123".utf8)
        let oauthTokenData = Data("{\"access_token\":\"abc\"}".utf8)
        try keychainTokenData.write(to: localCLI.appendingPathComponent("keychain-token"))
        try oauthTokenData.write(to: localCLI.appendingPathComponent("antigravity-oauth-token"))
        try Data("noisy log".utf8).write(to: localLog.appendingPathComponent("cli.log"))
        try Data("cache".utf8).write(to: localCache.appendingPathComponent("tmp.dat"))

        // 预先在备份目录放置历史遗留垃圾文件，验证增量同步时会清理
        let staleBackupCLI = backupRoot
            .appendingPathComponent("antigravity-accounts/\(accountID)/.gemini/antigravity-cli", isDirectory: true)
        let staleBackupLog = staleBackupCLI.appendingPathComponent("log", isDirectory: true)
        let staleBackupKeychains = backupRoot
            .appendingPathComponent("antigravity-accounts/\(accountID)/Library/Keychains", isDirectory: true)
        try fm.createDirectory(at: staleBackupLog, withIntermediateDirectories: true)
        try fm.createDirectory(at: staleBackupKeychains, withIntermediateDirectories: true)
        try Data("old spam".utf8).write(to: staleBackupLog.appendingPathComponent("old.log"))

        ICloudBackupStore.mirrorAntigravityAccounts(from: localRoot, to: backupRoot, fileManager: fm)

        let backedUpAccount = backupRoot.appendingPathComponent("antigravity-accounts/\(accountID)", isDirectory: true)
        let backedUpKeychainToken = backedUpAccount.appendingPathComponent(".gemini/antigravity-cli/keychain-token")
        let backedUpOAuthToken = backedUpAccount.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token")

        XCTAssertTrue(fm.fileExists(atPath: backedUpKeychainToken.path))
        XCTAssertTrue(fm.fileExists(atPath: backedUpOAuthToken.path))
        XCTAssertFalse(fm.fileExists(atPath: staleBackupLog.path))
        XCTAssertFalse(fm.fileExists(atPath: staleBackupKeychains.deletingLastPathComponent().path))

        let firstAttrs = try fm.attributesOfItem(atPath: backedUpKeychainToken.path)
        let firstInode = firstAttrs[.systemFileNumber] as? NSNumber
        let firstMtime = firstAttrs[.modificationDate] as? Date

        // 再次同步相同内容，不能重写文件
        Thread.sleep(forTimeInterval: 0.05)
        ICloudBackupStore.mirrorAntigravityAccounts(from: localRoot, to: backupRoot, fileManager: fm)

        let secondAttrs = try fm.attributesOfItem(atPath: backedUpKeychainToken.path)
        XCTAssertEqual(secondAttrs[.systemFileNumber] as? NSNumber, firstInode)
        XCTAssertEqual(secondAttrs[.modificationDate] as? Date, firstMtime)

        // 恢复到全新本地目录
        let restoredRoot = tempRoot.appendingPathComponent("restored-accounts", isDirectory: true)
        ICloudBackupStore.restoreAntigravityAccounts(from: backupRoot, to: restoredRoot, fileManager: fm)
        let restoredToken = try Data(contentsOf: restoredRoot.appendingPathComponent("\(accountID)/.gemini/antigravity-cli/keychain-token"))
        let restoredOAuth = try Data(contentsOf: restoredRoot.appendingPathComponent("\(accountID)/.gemini/antigravity-cli/antigravity-oauth-token"))
        XCTAssertEqual(restoredToken, keychainTokenData)
        XCTAssertEqual(restoredOAuth, oauthTokenData)
    }
}
