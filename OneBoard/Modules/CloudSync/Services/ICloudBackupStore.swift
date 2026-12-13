import CommonCrypto
import CryptoKit
import Foundation

// MARK: - iCloud 备份端到端加密（E2EE：PBKDF2-HMAC-SHA256 + AES-256-GCM + 双槽位恢复密钥）

enum CloudBackupEncryptionError: LocalizedError, Equatable {
    case passphraseRequired
    case invalidPassphrase
    case invalidEnvelope
    case keyDerivationFailed

    var errorDescription: String? {
        switch self {
        case .passphraseRequired:
            return L10n.tr("备份已开启端到端加密，请输入主密码或恢复密钥解锁。")
        case .invalidPassphrase:
            return L10n.tr("主密码或恢复密钥不正确，无法解密备份。")
        case .invalidEnvelope:
            return L10n.tr("加密备份文件格式损坏或不受支持。")
        case .keyDerivationFailed:
            return L10n.tr("派生加密密钥失败，请重试。")
        }
    }
}

struct CloudBackupKeySlot: Codable, Equatable, Sendable {
    let saltBase64: String
    let iterations: Int
    let nonceBase64: String
    let wrappedDEKBase64: String
}

struct CloudBackupEnvelope: Codable, Equatable, Sendable {
    static let currentVersion = 1
    let formatVersion: Int
    let kdf: String
    let cipher: String
    let passphraseSlot: CloudBackupKeySlot
    let recoverySlot: CloudBackupKeySlot
    let payloadNonceBase64: String
    let ciphertextBase64: String
}

enum CloudBackupEnvelopeCodec {
    static let pbkdf2Iterations = 600_000
    private static let aadString = "OneBoard.CloudBackup.E2EE.v1"

    static func generateRecoveryKey() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var groups: [String] = []
        for _ in 0..<5 {
            var part = ""
            for _ in 0..<4 {
                let idx = Int.random(in: 0..<alphabet.count)
                part.append(alphabet[idx])
            }
            groups.append(part)
        }
        return "OBRK-" + groups.joined(separator: "-")
    }

    static func seal(
        plaintext: Data,
        passphrase: String,
        recoveryKey: String,
        iterations: Int = pbkdf2Iterations
    ) throws -> Data {
        let trimmedPass = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRec = recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPass.isEmpty, !trimmedRec.isEmpty else {
            throw CloudBackupEncryptionError.passphraseRequired
        }

        let dek = SymmetricKey(size: .bits256)
        let dekData = dek.withUnsafeBytes { Data($0) }

        let passSlot = try wrapDEK(dekData, secret: trimmedPass, iterations: iterations)
        let recSlot = try wrapDEK(dekData, secret: trimmedRec, iterations: iterations)

        let payloadNonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(plaintext, using: dek, nonce: payloadNonce, authenticating: Data(aadString.utf8))
        let combinedCipher = sealed.ciphertext + sealed.tag

        let envelope = CloudBackupEnvelope(
            formatVersion: CloudBackupEnvelope.currentVersion,
            kdf: "PBKDF2-HMAC-SHA256",
            cipher: "AES-256-GCM",
            passphraseSlot: passSlot,
            recoverySlot: recSlot,
            payloadNonceBase64: Data(payloadNonce).base64EncodedString(),
            ciphertextBase64: combinedCipher.base64EncodedString()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    static func open(envelopeData: Data, secret: String) throws -> Data {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CloudBackupEncryptionError.passphraseRequired }
        guard let envelope = try? JSONDecoder().decode(CloudBackupEnvelope.self, from: envelopeData),
              envelope.formatVersion == CloudBackupEnvelope.currentVersion else {
            throw CloudBackupEncryptionError.invalidEnvelope
        }

        let dekData: Data
        if let unwrapped = try? unwrapDEK(slot: envelope.passphraseSlot, secret: trimmed) {
            dekData = unwrapped
        } else if let unwrapped = try? unwrapDEK(slot: envelope.recoverySlot, secret: trimmed) {
            dekData = unwrapped
        } else {
            throw CloudBackupEncryptionError.invalidPassphrase
        }

        guard let nonceData = Data(base64Encoded: envelope.payloadNonceBase64),
              let nonce = try? AES.GCM.Nonce(data: nonceData),
              let combined = Data(base64Encoded: envelope.ciphertextBase64),
              combined.count >= 16 else {
            throw CloudBackupEncryptionError.invalidEnvelope
        }
        let ciphertext = combined.dropLast(16)
        let tag = combined.suffix(16)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        do {
            return try AES.GCM.open(box, using: SymmetricKey(data: dekData), authenticating: Data(aadString.utf8))
        } catch {
            throw CloudBackupEncryptionError.invalidPassphrase
        }
    }

    private static func wrapDEK(_ dekData: Data, secret: String, iterations: Int) throws -> CloudBackupKeySlot {
        let salt = randomBytes(count: 32)
        let kek = try deriveKey(secret: secret, salt: salt, iterations: iterations)
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(dekData, using: kek, nonce: nonce)
        let combined = sealed.ciphertext + sealed.tag
        return CloudBackupKeySlot(
            saltBase64: salt.base64EncodedString(),
            iterations: iterations,
            nonceBase64: Data(nonce).base64EncodedString(),
            wrappedDEKBase64: combined.base64EncodedString()
        )
    }

    private static func unwrapDEK(slot: CloudBackupKeySlot, secret: String) throws -> Data {
        guard let salt = Data(base64Encoded: slot.saltBase64),
              let nonceData = Data(base64Encoded: slot.nonceBase64),
              let nonce = try? AES.GCM.Nonce(data: nonceData),
              let combined = Data(base64Encoded: slot.wrappedDEKBase64),
              combined.count >= 16 else {
            throw CloudBackupEncryptionError.invalidEnvelope
        }
        let kek = try deriveKey(secret: secret, salt: salt, iterations: max(10_000, slot.iterations))
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: combined.dropLast(16), tag: combined.suffix(16))
        return try AES.GCM.open(box, using: kek)
    }

    private static func deriveKey(secret: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let secretData = Data(secret.utf8)
        var derived = Data(count: 32)
        let status: Int32 = derived.withUnsafeMutableBytes { derivedPtr in
            salt.withUnsafeBytes { saltPtr in
                secretData.withUnsafeBytes { passPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                        secretData.count,
                        saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        32
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw CloudBackupEncryptionError.keyDerivationFailed }
        return SymmetricKey(data: derived)
    }

    private static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }
}

/// 本机端到端加密状态与主密码管理（主密码仅保存在本机 0600 私有文件中，永不随配置快照上传 iCloud）。
final class CloudBackupEncryptionStore: @unchecked Sendable {
    static let shared = CloudBackupEncryptionStore()

    private struct LocalMaterial: Codable {
        var enabled: Bool
        var passphrase: String
        var recoveryKey: String
    }

    private let lock = NSLock()

    private var fileURL: URL {
        AppStoragePaths.applicationSupportRoot.appendingPathComponent(".cloud_e2ee_local.json", isDirectory: false)
    }

    var isEnabled: Bool {
        lock.lock(); defer { lock.unlock() }
        return loadMaterial()?.enabled ?? false
    }

    var currentPassphrase: String? {
        lock.lock(); defer { lock.unlock() }
        guard let m = loadMaterial(), m.enabled, !m.passphrase.isEmpty else { return nil }
        return m.passphrase
    }

    var currentRecoveryKey: String? {
        lock.lock(); defer { lock.unlock() }
        guard let m = loadMaterial(), m.enabled, !m.recoveryKey.isEmpty else { return nil }
        return m.recoveryKey
    }

    @discardableResult
    func enable(passphrase: String) throws -> String {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { throw CloudBackupEncryptionError.passphraseRequired }
        let recovery = CloudBackupEnvelopeCodec.generateRecoveryKey()
        lock.lock(); defer { lock.unlock() }
        try saveMaterial(LocalMaterial(enabled: true, passphrase: trimmed, recoveryKey: recovery))
        return recovery
    }

    func updatePassphrase(_ newPassphrase: String) throws {
        let trimmed = newPassphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { throw CloudBackupEncryptionError.passphraseRequired }
        lock.lock(); defer { lock.unlock() }
        let existingRecovery = loadMaterial()?.recoveryKey ?? CloudBackupEnvelopeCodec.generateRecoveryKey()
        try saveMaterial(LocalMaterial(enabled: true, passphrase: trimmed, recoveryKey: existingRecovery))
    }

    func disable() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadMaterial() -> LocalMaterial? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(LocalMaterial.self, from: data)
    }

    private func saveMaterial(_ material: LocalMaterial) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(material)
        try data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

/// 重装恢复用途：本机配置是日常备份源，首次启用或显式恢复才读取云端。
struct ICloudBackupStore: CloudConfigurationStoring, @unchecked Sendable {
    static var driveRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }
    static var directory: URL { driveRoot.appendingPathComponent("app/oneboard", isDirectory: true) }

    /// 兼容早期直接授权 iCloud Drive 根目录的书签，其余用户自选目录直接使用该目录保存备份。
    static func resolvedBackupDirectory(from selectedURL: URL) -> URL {
        if FolderAccessStore.matchesDirectory(selectedURL, expected: driveRoot) {
            return selectedURL.appendingPathComponent("app/oneboard", isDirectory: true)
        }
        return selectedURL
    }

    static func displayPath(for selectedURL: URL) -> String {
        let resolved = resolvedBackupDirectory(from: selectedURL)
        let rootPath = driveRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let targetPath = resolved.resolvingSymlinksInPath().standardizedFileURL.path
        if targetPath == rootPath {
            return "iCloud Drive"
        }
        if targetPath.hasPrefix(rootPath + "/") {
            let relative = String(targetPath.dropFirst(rootPath.count + 1))
            let parts = relative.split(separator: "/").map(String.init)
            return (["iCloud Drive"] + parts).joined(separator: " / ")
        }
        return (targetPath as NSString).abbreviatingWithTildeInPath
    }

    private static let antigravityCredentialRelativePaths = [
        ".gemini/antigravity-cli/keychain-token",
        ".gemini/antigravity-cli/antigravity-oauth-token",
    ]

    static func mirrorAntigravityAccounts(from localRoot: URL, to backupDirectory: URL, fileManager: FileManager = .default) {
        let destination = backupDirectory.appendingPathComponent("antigravity-accounts", isDirectory: true)
        syncAntigravityCredentials(
            from: localRoot,
            to: destination,
            cleanupLegacyArtifacts: true,
            ensureKeychainsSymlink: false,
            fileManager: fileManager
        )
    }

    static func restoreAntigravityAccounts(from backupDirectory: URL, to localRoot: URL, fileManager: FileManager = .default) {
        let source = backupDirectory.appendingPathComponent("antigravity-accounts", isDirectory: true)
        syncAntigravityCredentials(
            from: source,
            to: localRoot,
            cleanupLegacyArtifacts: false,
            ensureKeychainsSymlink: true,
            fileManager: fileManager
        )
    }

    private static func syncAntigravityCredentials(
        from sourceRoot: URL,
        to destinationRoot: URL,
        cleanupLegacyArtifacts: Bool,
        ensureKeychainsSymlink: Bool,
        fileManager: FileManager
    ) {
        guard fileManager.fileExists(atPath: sourceRoot.path) else { return }
        guard let entries = try? fileManager.contentsOfDirectory(
            at: sourceRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let subdirectories = entries.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        guard !subdirectories.isEmpty else { return }

        var destinationRootCreated = fileManager.fileExists(atPath: destinationRoot.path)
        for directory in subdirectories {
            let targetAccountDir = destinationRoot.appendingPathComponent(directory.lastPathComponent, isDirectory: true)
            do {
                let credentials = antigravityCredentialRelativePaths.compactMap { relativePath -> (String, Data)? in
                    let sourceFile = directory.appendingPathComponent(relativePath, isDirectory: false)
                    guard fileManager.fileExists(atPath: sourceFile.path),
                          let data = try? Data(contentsOf: sourceFile) else { return nil }
                    return (relativePath, data)
                }

                if cleanupLegacyArtifacts {
                    cleanupLegacyAntigravityBackupArtifacts(in: targetAccountDir, fileManager: fileManager)
                }
                guard !credentials.isEmpty else { continue }

                if !destinationRootCreated {
                    try fileManager.createDirectory(at: destinationRoot, withIntermediateDirectories: true)
                    destinationRootCreated = true
                }

                for (relativePath, data) in credentials {
                    let targetFile = targetAccountDir.appendingPathComponent(relativePath, isDirectory: false)
                    if fileManager.fileExists(atPath: targetFile.path),
                       let existing = try? Data(contentsOf: targetFile),
                       existing == data {
                        continue
                    }
                    let parentDir = targetFile.deletingLastPathComponent()
                    if !fileManager.fileExists(atPath: parentDir.path) {
                        try fileManager.createDirectory(
                            at: parentDir,
                            withIntermediateDirectories: true,
                            attributes: [.posixPermissions: 0o700]
                        )
                    }
                    try data.write(to: targetFile, options: .atomic)
                    try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetFile.path)
                }

                if ensureKeychainsSymlink {
                    Self.ensureAntigravityKeychainsSymlinkIfNeeded(in: targetAccountDir, fileManager: fileManager)
                }
            } catch {
                AppLogger.shared.error("[ICloudBackupStore] 增量同步 Antigravity 账号凭据失败 \(directory.lastPathComponent): \(error)")
            }
        }
    }

    private static func ensureAntigravityKeychainsSymlinkIfNeeded(in homeDirectory: URL, fileManager: FileManager = .default) {
        let realHome = fileManager.homeDirectoryForCurrentUser.standardizedFileURL
        guard homeDirectory.standardizedFileURL != realHome else { return }
        let libraryDir = homeDirectory.appendingPathComponent("Library", isDirectory: true)
        let isolatedKeychains = libraryDir.appendingPathComponent("Keychains", isDirectory: true)
        let realKeychains = realHome.appendingPathComponent("Library/Keychains", isDirectory: true)
        guard fileManager.fileExists(atPath: realKeychains.path) else { return }
        if (try? fileManager.attributesOfItem(atPath: isolatedKeychains.path)) != nil { return }
        try? fileManager.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        try? fileManager.createSymbolicLink(at: isolatedKeychains, withDestinationURL: realKeychains)
    }

    /// 清理早期整包同步遗留在备份目录中的日志、缓存与 Keychains 符号链接，避免继续占用 iCloud 同步队列。
    private static func cleanupLegacyAntigravityBackupArtifacts(in accountDir: URL, fileManager: FileManager) {
        removeUnexpectedItems(in: accountDir, keeping: [".gemini"], fileManager: fileManager)
        let geminiDir = accountDir.appendingPathComponent(".gemini", isDirectory: true)
        removeUnexpectedItems(in: geminiDir, keeping: ["antigravity-cli"], fileManager: fileManager)
        let cliDir = geminiDir.appendingPathComponent("antigravity-cli", isDirectory: true)
        removeUnexpectedItems(in: cliDir, keeping: ["keychain-token", "antigravity-oauth-token"], fileManager: fileManager)
    }

    private static func removeUnexpectedItems(in directory: URL, keeping allowedNames: Set<String>, fileManager: FileManager) {
        guard fileManager.fileExists(atPath: directory.path),
              let items = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items where !allowedNames.contains(item.lastPathComponent) {
            try? fileManager.removeItem(at: item)
        }
    }
    let directory: URL
    private let authorization: AuthorizedFolder?
    private let overrideSecret: String?
    init(directory: URL = Self.directory, authorization: AuthorizedFolder? = nil, overrideSecret: String? = nil) {
        self.directory = directory; self.authorization = authorization; self.overrideSecret = overrideSecret
    }
    var file: URL { directory.appendingPathComponent("configuration.json") }
    var encryptedFile: URL { directory.appendingPathComponent("oneboard_backup.enc.json") }

    func load() async throws -> ConfigurationSnapshot? {
        try await Task.detached { [self] in
            defer { withExtendedLifetime(authorization) {} }
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent(".oneboard_backup.enc.json.icloud").path) {
                try FileManager.default.startDownloadingUbiquitousItem(at: encryptedFile)
                throw FolderSyncError.downloading
            }
            if FileManager.default.fileExists(atPath: encryptedFile.path) {
                let raw = try readCoordinatedData(at: encryptedFile)
                guard let secret = overrideSecret ?? CloudBackupEncryptionStore.shared.currentPassphrase else {
                    throw CloudBackupEncryptionError.passphraseRequired
                }
                let decrypted = try CloudBackupEnvelopeCodec.open(envelopeData: raw, secret: secret)
                let snapshot = try JSONDecoder().decode(ConfigurationSnapshot.self, from: decrypted)
                guard snapshot.schema == ConfigurationSnapshot.schemaVersion else { throw ConfigurationSyncError.invalidSnapshot }
                return snapshot
            }
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent(".configuration.json.icloud").path) {
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
                throw FolderSyncError.downloading
            }
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            let raw = try readCoordinatedData(at: file)
            let snapshot = try JSONDecoder().decode(ConfigurationSnapshot.self, from: raw)
            guard snapshot.schema == ConfigurationSnapshot.schemaVersion else { throw ConfigurationSyncError.invalidSnapshot }
            return snapshot
        }.value
    }

    func save(_ snapshot: ConfigurationSnapshot) async throws {
        try await Task.detached { [self] in
            defer { withExtendedLifetime(authorization) {} }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let plainPayload = try encoder.encode(snapshot)

            let encryptionEnabled = CloudBackupEncryptionStore.shared.isEnabled
            if encryptionEnabled,
               let pass = CloudBackupEncryptionStore.shared.currentPassphrase,
               let recovery = CloudBackupEncryptionStore.shared.currentRecoveryKey {
                let sealedPayload = try CloudBackupEnvelopeCodec.seal(plaintext: plainPayload, passphrase: pass, recoveryKey: recovery)
                _ = try CloudBackupEnvelopeCodec.open(envelopeData: sealedPayload, secret: pass)
                try writeCoordinated(sealedPayload, fileName: "oneboard_backup.enc.json", backupName: "oneboard_backup.previous.enc.json")
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("configuration.previous.json"))
                return
            }

            try writeCoordinated(plainPayload, fileName: "configuration.json", backupName: "configuration.previous.json")
            // 关闭 E2EE 后清掉云端遗留密文，避免下次读取时仍要求已废弃的主密码
            try? FileManager.default.removeItem(at: encryptedFile)
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("oneboard_backup.previous.enc.json"))
        }.value
    }

    private func readCoordinatedData(at targetURL: URL) throws -> Data {
        if (try? directory.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) != true {
            return try Data(contentsOf: targetURL)
        }
        var error: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: targetURL, options: [], error: &error) { url in
            result = Result { try Data(contentsOf: url) }
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private func writeCoordinated(_ payload: Data, fileName: String, backupName: String) throws {
        if (try? directory.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) != true {
            try Self.write(payload, to: directory, fileName: fileName, backupName: backupName)
            return
        }
        var error: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: directory, options: .forMerging, error: &error) { coordinatedDirectory in
            result = Result {
                try Self.write(payload, to: coordinatedDirectory, fileName: fileName, backupName: backupName)
            }
        }
        if let error { throw error }
        try result?.get()
    }

    private static func write(_ payload: Data, to directory: URL, fileName: String, backupName: String) throws {
        let url = directory.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: url.path) {
            let previous = try Data(contentsOf: url)
            if previous == payload { return }
            try previous.write(to: directory.appendingPathComponent(backupName), options: .atomic)
        }
        try payload.write(to: url, options: .atomic)
    }
}
