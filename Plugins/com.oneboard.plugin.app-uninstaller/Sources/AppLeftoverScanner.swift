import Darwin
import Foundation
import SQLite3
import os

private let uninstallerLogger = Logger(subsystem: "com.oneboard.mac", category: "AppUninstaller")

public enum AppLeftoverScanner {
    /// 受保护的系统与本应用前缀，绝不纳入扫描与清理结果。
    private static let protectedPrefixes: [String] = [
        "com.oneboard.",
        "com.apple.",
    ]

    static func inspectAppBundle(at bundleURL: URL, fileManager: FileManager = .default) -> TrashedAppInfo? {
        guard bundleURL.pathExtension.lowercased() == "app" else { return nil }
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }

        let rawBundleID = (plist["CFBundleIdentifier"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallbackName = bundleURL.deletingPathExtension().lastPathComponent
        let appName = ((plist["CFBundleName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        let displayName = ((plist["CFBundleDisplayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 } ?? appName

        guard !rawBundleID.isEmpty || appName.count >= 4 else { return nil }

        // 扫描嵌套扩展与登录项的 Bundle ID（如 org.blenderfoundation.blender.thumbnailer）
        var embeddedIDs = Set<String>()
        let nestedDirs = [
            bundleURL.appendingPathComponent("Contents/PlugIns", isDirectory: true),
            bundleURL.appendingPathComponent("Contents/Library/LoginItems", isDirectory: true),
            bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true),
        ]
        for dir in nestedDirs {
            guard let children = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for child in children {
                let childPlist = child.appendingPathComponent("Contents/Info.plist")
                if let childData = try? Data(contentsOf: childPlist),
                   let dict = try? PropertyListSerialization.propertyList(from: childData, format: nil) as? [String: Any],
                   let id = dict["CFBundleIdentifier"] as? String,
                   !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    embeddedIDs.insert(id.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }

        // 读取 App Group IDs（若存在）
        let appGroupIDs = extractAppGroupIDs(from: bundleURL)

        return TrashedAppInfo(
            bundleURL: bundleURL,
            bundleID: rawBundleID,
            appName: appName,
            displayName: displayName,
            embeddedBundleIDs: embeddedIDs.sorted(),
            appGroupIDs: appGroupIDs
        )
    }

    static func scan(
        app: TrashedAppInfo,
        includeSystemLibrary: Bool = false,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        darwinCacheDir: URL? = Self.darwinUserDirectory(_CS_DARWIN_USER_CACHE_DIR),
        darwinTempDir: URL? = Self.darwinUserDirectory(_CS_DARWIN_USER_TEMP_DIR),
        fileManager: FileManager = .default
    ) -> AppUninstallScanResult {
        let userLibrary = homeDirectory.appendingPathComponent("Library", isDirectory: true)
        var searchRoots: [(url: URL, category: AppLeftoverCategory, isSystemLevel: Bool, allowSharedFileList: Bool)] = [
            (userLibrary.appendingPathComponent("Application Support", isDirectory: true), .appData, false, false),
            (
                userLibrary.appendingPathComponent(
                    "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments",
                    isDirectory: true
                ),
                .appData,
                false,
                true
            ),
            (userLibrary.appendingPathComponent("Preferences", isDirectory: true), .appData, false, false),
            (userLibrary.appendingPathComponent("Preferences/ByHost", isDirectory: true), .appData, false, false),
            (userLibrary.appendingPathComponent("Containers", isDirectory: true), .appData, false, false),
            (userLibrary.appendingPathComponent("Group Containers", isDirectory: true), .appData, false, false),
            (userLibrary.appendingPathComponent("Application Scripts", isDirectory: true), .appData, false, false),
            (userLibrary.appendingPathComponent("Saved Application State", isDirectory: true), .appData, false, false),
            (userLibrary.appendingPathComponent("Caches", isDirectory: true), .cachesAndLogs, false, false),
            (userLibrary.appendingPathComponent("Logs", isDirectory: true), .cachesAndLogs, false, false),
            (userLibrary.appendingPathComponent("HTTPStorages", isDirectory: true), .cachesAndLogs, false, false),
            (userLibrary.appendingPathComponent("WebKit", isDirectory: true), .cachesAndLogs, false, false),
            (userLibrary.appendingPathComponent("Cookies", isDirectory: true), .cachesAndLogs, false, false),
            (userLibrary.appendingPathComponent("LaunchAgents", isDirectory: true), .launchAgents, false, false),
        ]

        #if !ONEBOARD_MAC_APP_STORE
        if let darwinCacheDir {
            searchRoots.append((darwinCacheDir, .cachesAndLogs, false, false))
        }
        if let darwinTempDir {
            searchRoots.append((darwinTempDir, .cachesAndLogs, false, false))
        }

        if includeSystemLibrary {
            let sysLibrary = URL(fileURLWithPath: "/Library", isDirectory: true)
            searchRoots.append(contentsOf: [
                (sysLibrary.appendingPathComponent("Application Support", isDirectory: true), .appData, true, false),
                (sysLibrary.appendingPathComponent("Caches", isDirectory: true), .cachesAndLogs, true, false),
                (sysLibrary.appendingPathComponent("Preferences", isDirectory: true), .appData, true, false),
                (sysLibrary.appendingPathComponent("LaunchAgents", isDirectory: true), .launchAgents, true, false),
                (sysLibrary.appendingPathComponent("LaunchDaemons", isDirectory: true), .launchAgents, true, false),
            ])
        }

        #endif
        var seenPaths = Set<String>()
        var leftovers: [AppLeftoverItem] = []

        for root in searchRoots {
            #if ONEBOARD_MAC_APP_STORE
            guard !root.isSystemLevel,
                  root.url.resolvingSymlinksInPath().path.hasPrefix(homeDirectory.resolvingSymlinksInPath().path + "/Library/") else { continue }
            #endif
            if Task.isCancelled { break }
            guard fileManager.fileExists(atPath: root.url.path),
                  let children = try? fileManager.contentsOfDirectory(
                    at: root.url,
                    includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                  ) else {
                continue
            }

            for child in children {
                if Task.isCancelled { break }
                let name = child.lastPathComponent
                let stdPath = child.standardizedFileURL.path
                #if ONEBOARD_MAC_APP_STORE
                guard child.resolvingSymlinksInPath().deletingLastPathComponent().path == root.url.resolvingSymlinksInPath().path,
                      (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { continue }
                #endif
                guard !seenPaths.contains(stdPath) else { continue }
                guard matches(entryName: name, app: app, allowSharedFileList: root.allowSharedFileList) else { continue }

                seenPaths.insert(stdPath)
                let bytes = directoryOrFileSize(at: child, fileManager: fileManager)
                let displayPath = formatDisplayPath(stdPath, homePath: homeDirectory.standardizedFileURL.path)
                leftovers.append(AppLeftoverItem(
                    id: stdPath,
                    url: child,
                    title: name,
                    displayPath: displayPath,
                    category: root.category,
                    sizeBytes: bytes,
                    isSystemLevel: root.isSystemLevel,
                    isSelected: true
                ))
            }
        }

        leftovers.sort { lhs, rhs in
            if lhs.category != rhs.category {
                return AppLeftoverCategory.allCases.firstIndex(of: lhs.category)! < AppLeftoverCategory.allCases.firstIndex(of: rhs.category)!
            }
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        let permissions = app.bundleID.isEmpty
            ? []
            : scanTCCPermissions(for: app.bundleID, homeDirectory: homeDirectory)

        let isRealHome = homeDirectory.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let missingFDA = isRealHome && !PluginHostBridge.hasFullDiskAccess()

        return AppUninstallScanResult(
            app: app,
            leftovers: leftovers,
            permissions: permissions,
            missingFullDiskAccess: missingFDA
        )
    }

    /// 保守匹配策略：优先精确/前缀匹配 Bundle ID、嵌入式扩展 ID 与 App Group ID；
    /// 应用名仅在长度 >= 4 时允许精确匹配（含常见扩展名），防止短名称误伤无关文件。
    static func matches(entryName: String, app: TrashedAppInfo, allowSharedFileList: Bool = false) -> Bool {
        let lower = entryName.lowercased()
        if !allowSharedFileList {
            for protected in protectedPrefixes where lower.hasPrefix(protected) {
                return false
            }
        }

        var candidateIDs = Set<String>()
        if !app.bundleID.isEmpty {
            candidateIDs.insert(app.bundleID.lowercased())
        }
        for id in app.embeddedBundleIDs where !id.isEmpty {
            candidateIDs.insert(id.lowercased())
        }
        for groupID in app.appGroupIDs where !groupID.isEmpty {
            candidateIDs.insert(groupID.lowercased())
        }

        for id in candidateIDs {
            if lower == id || lower.hasPrefix(id + ".") || lower.hasPrefix(id + "-") {
                return true
            }
            // Group Containers 形如 TEAMID.group.xxx 或 TEAMID.com.vendor.app
            if lower.hasSuffix("." + id) {
                return true
            }
        }

        // 名称精确匹配（不匹配任意子串，避免 Opera 误伤 operations.pdf）
        let baseName = stripCommonSuffixes(from: lower)
        let candidateNames = Set([app.appName, app.displayName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { $0.count >= 4 })

        for name in candidateNames {
            if lower == name || baseName == name {
                return true
            }
        }
        return false
    }

    private static func stripCommonSuffixes(from lowerName: String) -> String {
        let suffixes = [".plist", ".savedstate", ".binarycookies", ".sfl2", ".sfl3", ".sfl4", ".log"]
        for suffix in suffixes where lowerName.hasSuffix(suffix) {
            return String(lowerName.dropLast(suffix.count))
        }
        return lowerName
    }

    static func scanTCCPermissions(
        for bundleID: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [AppPermissionItem] {
        #if ONEBOARD_MAC_APP_STORE
        return []
        #else
        var found: [String: AppPermissionItem] = [:]

        let userTCC = homeDirectory.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        for service in queryTCCServices(at: userTCC, bundleID: bundleID) {
            let meta = tccServiceMetadata(for: service, isSystemDB: false)
            found[service] = AppPermissionItem(
                id: "user:\(service)",
                serviceKey: service,
                displayName: meta.name,
                symbolName: meta.symbol,
                canAutoReset: resetService(service) != nil,
                systemSettingsURLString: meta.settingsURL,
                isSelected: false
            )
        }

        let systemTCC = URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db")
        for service in queryTCCServices(at: systemTCC, bundleID: bundleID) where found[service] == nil {
            let meta = tccServiceMetadata(for: service, isSystemDB: true)
            found[service] = AppPermissionItem(
                id: "sys:\(service)",
                serviceKey: service,
                displayName: meta.name,
                symbolName: meta.symbol,
                canAutoReset: false,
                systemSettingsURLString: meta.settingsURL,
                isSelected: false
            )
        }

        return found.values.sorted {
            if $0.canAutoReset != $1.canAutoReset { return $0.canAutoReset }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        #endif
    }

    // tccutil 不支持的项目交由系统设置处理。禁止将单项重置扩大到整个应用。
    static func resetService(_ key: String) -> String? {
        guard key.hasPrefix("kTCCService") else { return nil }
        let service = String(key.dropFirst("kTCCService".count))
        switch service {
        case "Camera", "Microphone", "AddressBook", "Calendar", "Reminders", "Photos", "AppleEvents",
             "SystemPolicyDesktopFolder", "SystemPolicyDocumentsFolder", "SystemPolicyDownloadsFolder",
             "SystemPolicyNetworkVolumes", "SystemPolicyRemovableVolumes": return service
        default: return nil
        }
    }

    private static func queryTCCServices(at dbURL: URL, bundleID: String) -> [String] {
        guard FileManager.default.isReadableFile(atPath: dbURL.path) else { return [] }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let sql = "SELECT DISTINCT service FROM access WHERE client = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, bundleID, -1, SQLITE_TRANSIENT)

        var services: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(stmt, 0) {
                services.append(String(cString: cStr))
            }
        }
        return services
    }

    private static func tccServiceMetadata(for service: String, isSystemDB: Bool) -> (name: String, symbol: String, settingsURL: String) {
        switch service {
        case "kTCCServiceCamera":
            return (PluginHostBridge.localize("摄像头"), "camera.fill", "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
        case "kTCCServiceMicrophone":
            return (PluginHostBridge.localize("麦克风"), "mic.fill", "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case "kTCCServiceAccessibility":
            return (PluginHostBridge.localize("辅助功能"), "accessibility", "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case "kTCCServiceScreenCapture":
            return (PluginHostBridge.localize("屏幕录制"), "record.circle", "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        case "kTCCServiceSystemPolicyAllFiles":
            return (PluginHostBridge.localize("完全磁盘访问"), "externaldrive.badge.checkmark", "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        case "kTCCServiceSystemPolicyDesktopFolder",
             "kTCCServiceSystemPolicyDocumentsFolder",
             "kTCCServiceSystemPolicyDownloadsFolder",
             "kTCCServiceSystemPolicyRemovableVolumes",
             "kTCCServiceSystemPolicyNetworkVolumes":
            let names = ["kTCCServiceSystemPolicyDesktopFolder": "桌面", "kTCCServiceSystemPolicyDocumentsFolder": "文稿",
                         "kTCCServiceSystemPolicyDownloadsFolder": "下载", "kTCCServiceSystemPolicyRemovableVolumes": "可移动宗卷",
                         "kTCCServiceSystemPolicyNetworkVolumes": "网络宗卷"]
            return (PluginHostBridge.localize(names[service] ?? "文件与文件夹"), "folder.badge.person.crop", "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
        case "kTCCServiceCalendar":
            return (PluginHostBridge.localize("日历"), "calendar", "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
        case "kTCCServiceReminders":
            return (PluginHostBridge.localize("提醒事项"), "checklist", "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")
        case "kTCCServiceAddressBook":
            return (PluginHostBridge.localize("通讯录"), "person.crop.circle", "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")
        case "kTCCServicePhotos":
            return (PluginHostBridge.localize("照片"), "photo.on.rectangle", "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")
        case "kTCCServiceListenEvent", "kTCCServicePostEvent":
            return (PluginHostBridge.localize("输入监控"), "keyboard", "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        case "kTCCServiceAppleEvents":
            return (PluginHostBridge.localize("自动化控制"), "gearshape.2", "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        default:
            let clean = service.replacingOccurrences(of: "kTCCService", with: "")
            let url = isSystemDB
                ? "x-apple.systempreferences:com.apple.preference.security?Privacy"
                : "x-apple.systempreferences:com.apple.preference.security?Privacy"
            return (clean.isEmpty ? service : clean, "lock.shield", url)
        }
    }

    private static func extractAppGroupIDs(from bundleURL: URL) -> [String] {
        // 仅在非单测或签名可读时用 codesign 轻量读取 entitlements；带 3 秒超时避免阻塞。
        let result = PluginProcessRunner.run(
            executablePath: "/usr/bin/codesign",
            arguments: ["-d", "--entitlements", ":-", bundleURL.path],
            timeout: 3
        )
        guard result.exitCode == 0, !result.stdoutData.isEmpty,
              let plist = try? PropertyListSerialization.propertyList(from: result.stdoutData, format: nil) as? [String: Any],
              let groups = plist["com.apple.security.application-groups"] as? [String] else {
            return []
        }
        return groups.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func darwinUserDirectory(_ name: Int32) -> URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let len = confstr(name, &buffer, buffer.count)
        guard len > 0 else { return nil }
        let path = String(cString: buffer)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func directoryOrFileSize(at url: URL, fileManager: FileManager) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .totalFileAllocatedSizeKey]) else {
            return 0
        }
        if values.isSymbolicLink == true || values.isDirectory != true {
            return Int64(values.fileSize ?? values.totalFileAllocatedSize ?? 0)
        }
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey],
            options: []
        ) else {
            return 0
        }
        var total: Int64 = 0
        var visited = 0
        for case let fileURL as URL in enumerator {
            visited += 1
            if Task.isCancelled || visited > 4000 { break }
            if let rv = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey]),
               rv.isRegularFile == true {
                total += Int64(rv.fileSize ?? rv.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }

    private static func formatDisplayPath(_ path: String, homePath: String) -> String {
        if path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }
}

public enum AppLeftoverCleaner {
    static func clean(
        result: AppUninstallScanResult,
        fileManager: FileManager = .default,
        reset: (String, String) -> Bool = { service, bundleID in
            PluginProcessRunner.run(executablePath: "/usr/bin/tccutil",
                arguments: ["reset", service, bundleID], timeout: 6).exitCode == 0
        }
    ) -> AppCleanupReport {
        let selectedFiles = result.leftovers.filter(\.isSelected)
        #if ONEBOARD_MAC_APP_STORE
        return AppCleanupReport(trashedCount: 0, freedBytes: 0, resetPermissionsCount: 0,
                                failedPaths: selectedFiles.map { $0.url.path })
        #else
        let selectedUserFiles = selectedFiles.filter { !$0.isSystemLevel }
        let selectedSystemFiles = selectedFiles.filter(\.isSystemLevel)
        let selectedPermissions = result.permissions.filter { $0.canAutoReset && $0.isSelected }

        var trashedCount = 0
        var freedBytes: Int64 = 0
        var failedPaths: [String] = []
        let uid = getuid()

        for item in selectedUserFiles {
            if item.category == .launchAgents, item.url.pathExtension.lowercased() == "plist" {
                _ = PluginProcessRunner.run(
                    executablePath: "/bin/launchctl",
                    arguments: ["bootout", "gui/\(uid)", item.url.path],
                    timeout: 4
                )
            }
            do {
                try fileManager.trashItem(at: item.url, resultingItemURL: nil)
                trashedCount += 1
                freedBytes += item.sizeBytes
            } catch {
                uninstallerLogger.error("[AppLeftoverCleaner] 移入废纸篓失败 \(item.displayPath): \(error)")
                failedPaths.append(item.displayPath)
            }
        }

        if !selectedSystemFiles.isEmpty {
            let sysOutcome = cleanSystemLevelFilesWithAdminPrompt(items: selectedSystemFiles, fileManager: fileManager)
            trashedCount += sysOutcome.trashedCount
            freedBytes += sysOutcome.freedBytes
            failedPaths.append(contentsOf: sysOutcome.failedPaths)
        }

        var resetPermissionsCount = 0
        for permission in selectedPermissions {
            guard let service = AppLeftoverScanner.resetService(permission.serviceKey),
                  !PluginApplicationPolicy.protectedID(result.app.bundleID) else {
                failedPaths.append(permission.displayName)
                continue
            }
            if reset(service, result.app.bundleID) { resetPermissionsCount += 1 }
            else { failedPaths.append(permission.displayName) }
        }

        return AppCleanupReport(
            trashedCount: trashedCount,
            freedBytes: freedBytes,
            resetPermissionsCount: resetPermissionsCount,
            failedPaths: failedPaths
        )
        #endif
    }

    /// 通过 macOS 原生管理员授权弹窗（支持触控 ID）将勾选的 `/Library` 系统级残留移入用户废纸篓。
    private static func cleanSystemLevelFilesWithAdminPrompt(
        items: [AppLeftoverItem],
        fileManager: FileManager
    ) -> (trashedCount: Int, freedBytes: Int64, failedPaths: [String]) {
        #if ONEBOARD_MAC_APP_STORE
        return (0, 0, items.map(\.displayPath))
        #else
        let validItems = items.filter { $0.url.standardizedFileURL.path.hasPrefix("/Library/") }
        guard !validItems.isEmpty else {
            return (0, 0, items.map(\.displayPath))
        }

        let trashDir = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true).path
        let uid = getuid()
        let gid = getgid()
        let stamp = Int(Date().timeIntervalSince1970)

        var shellCommands: [String] = []
        for (index, item) in validItems.enumerated() {
            let src = item.url.standardizedFileURL.path
            let quotedSrc = shellSingleQuoted(src)
            if item.category == .launchAgents, item.url.pathExtension.lowercased() == "plist" {
                shellCommands.append("/bin/launchctl bootout system \(quotedSrc) >/dev/null 2>&1 || true")
            }
            let baseName = item.url.lastPathComponent
            let dst = (trashDir as NSString).appendingPathComponent("\(baseName).\(stamp)-\(index)")
            let quotedDst = shellSingleQuoted(dst)
            shellCommands.append("if [ -e \(quotedSrc) ]; then /bin/mv -f \(quotedSrc) \(quotedDst) && /usr/sbin/chown -R \(uid):\(gid) \(quotedDst) >/dev/null 2>&1 || true; fi")
        }

        let combinedShell = shellCommands.joined(separator: "; ")
        let escapedForAppleScript = combinedShell
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

        let procResult = PluginProcessRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", appleScript],
            timeout: 45
        )

        if procResult.exitCode != 0 {
            uninstallerLogger.warning("[AppLeftoverCleaner] 管理员清理取消或失败 exit=\(procResult.exitCode)")
            return (0, 0, validItems.map(\.displayPath))
        }

        var trashedCount = 0
        var freedBytes: Int64 = 0
        var failedPaths: [String] = []
        for item in validItems {
            if !fileManager.fileExists(atPath: item.url.standardizedFileURL.path) {
                trashedCount += 1
                freedBytes += item.sizeBytes
            } else {
                failedPaths.append(item.displayPath)
            }
        }
        return (trashedCount, freedBytes, failedPaths)
        #endif
    }

    private static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
