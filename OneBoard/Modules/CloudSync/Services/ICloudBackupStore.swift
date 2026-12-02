import Foundation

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

    static func mirrorAntigravityAccounts(from localRoot: URL, to backupDirectory: URL, fileManager: FileManager = .default) {
        let destination = backupDirectory.appendingPathComponent("antigravity-accounts", isDirectory: true)
        syncSubdirectories(from: localRoot, to: destination, fileManager: fileManager)
    }

    static func restoreAntigravityAccounts(from backupDirectory: URL, to localRoot: URL, fileManager: FileManager = .default) {
        let source = backupDirectory.appendingPathComponent("antigravity-accounts", isDirectory: true)
        syncSubdirectories(from: source, to: localRoot, fileManager: fileManager)
    }

    private static func syncSubdirectories(from sourceRoot: URL, to destinationRoot: URL, fileManager: FileManager) {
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
        do {
            try fileManager.createDirectory(at: destinationRoot, withIntermediateDirectories: true)
        } catch {
            return
        }
        for directory in subdirectories {
            let target = destinationRoot.appendingPathComponent(directory.lastPathComponent, isDirectory: true)
            do {
                if fileManager.fileExists(atPath: target.path) {
                    try fileManager.removeItem(at: target)
                }
                try fileManager.copyItem(at: directory, to: target)
            } catch {
                AppLogger.shared.error("[ICloudBackupStore] 同步账号目录失败 \(directory.lastPathComponent): \(error)")
            }
        }
    }
    let directory: URL
    private let authorization: AuthorizedFolder?
    init(directory: URL = Self.directory, authorization: AuthorizedFolder? = nil) {
        self.directory = directory; self.authorization = authorization
    }
    var file: URL { directory.appendingPathComponent("configuration.json") }

    func load() async throws -> ConfigurationSnapshot? {
        try await Task.detached { [self] in
            defer { withExtendedLifetime(authorization) {} }
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent(".configuration.json.icloud").path) {
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
                throw FolderSyncError.downloading
            }
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            if (try? directory.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) != true {
                let snapshot = try JSONDecoder().decode(ConfigurationSnapshot.self, from: Data(contentsOf: file))
                guard snapshot.schema == ConfigurationSnapshot.schemaVersion else { throw ConfigurationSyncError.invalidSnapshot }
                return snapshot
            }
            var error: NSError?
            var result: Result<ConfigurationSnapshot, Error>?
            NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &error) { url in
                result = Result { try JSONDecoder().decode(ConfigurationSnapshot.self, from: Data(contentsOf: url)) }
            }
            if let error { throw error }
            guard let snapshot = try result?.get(), snapshot.schema == ConfigurationSnapshot.schemaVersion else {
                throw ConfigurationSyncError.invalidSnapshot
            }
            return snapshot
        }.value
    }

    func save(_ snapshot: ConfigurationSnapshot) async throws {
        try await Task.detached { [self] in
            defer { withExtendedLifetime(authorization) {} }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let payload = try encoder.encode(snapshot)
            if (try? directory.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) != true {
                try Self.write(payload, to: directory)
                return
            }
            var error: NSError?
            var result: Result<Void, Error>?
            NSFileCoordinator().coordinate(writingItemAt: directory, options: .forMerging, error: &error) { coordinatedDirectory in
                result = Result {
                    let url = coordinatedDirectory.appendingPathComponent("configuration.json")
                    if FileManager.default.fileExists(atPath: url.path) {
                        let previous = try Data(contentsOf: url)
                        if previous == payload { return }
                        try previous.write(to: coordinatedDirectory.appendingPathComponent("configuration.previous.json"), options: .atomic)
                    }
                    try payload.write(to: url, options: .atomic)
                }
            }
            if let error { throw error }
            try result?.get()
        }.value
    }

    private static func write(_ payload: Data, to directory: URL) throws {
        let url = directory.appendingPathComponent("configuration.json")
        if FileManager.default.fileExists(atPath: url.path) {
            let previous = try Data(contentsOf: url)
            if previous == payload { return }
            try previous.write(to: directory.appendingPathComponent("configuration.previous.json"), options: .atomic)
        }
        try payload.write(to: url, options: .atomic)
    }
}
