import AppKit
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

    // 偏好和脚本目录常以共享组命名，不能据此推断存在同名应用。
    struct SharedContainers {
        let identifiers: Set<String>

        init(library: URL, files: FileManager = .default) {
            let root = library.appendingPathComponent("Group Containers")
            identifiers = Set(((try? files.contentsOfDirectory(atPath: root.path)) ?? []).map { $0.lowercased() })
        }

        static func isProtected(_ name: String) -> Bool {
            let key = name.lowercased()
            return protectedPrefixes.contains { key.hasPrefix($0) || key.contains("." + $0) }
        }

        static func hasGroupPrefix(_ name: String) -> Bool {
            if name.lowercased().hasPrefix("group.") { return true }
            guard let dot = name.firstIndex(of: ".") else { return false }
            let prefix = name[..<dot].utf8
            return prefix.count == 10 && prefix.allSatisfy { (65...90).contains($0) || (48...57).contains($0) }
        }

        func isGroup(_ id: String) -> Bool {
            Self.hasGroupPrefix(id) || identifiers.contains(id.lowercased())
        }

        func isShared(_ url: URL) -> Bool {
            url.deletingLastPathComponent().lastPathComponent == "Group Containers"
                || isGroup(url.lastPathComponent)
                || isGroup(stripCommonSuffixes(from: url.lastPathComponent))
        }

        func permits(_ url: URL, app: TrashedAppInfo) -> Bool {
            let name = url.lastPathComponent
            guard !Self.isProtected(name), !Self.isProtected(app.bundleID) else { return false }
            guard isShared(url) else { return true }
            let key = name.lowercased()
            return app.appGroupIDs.contains {
                $0.lowercased() == key || $0.lowercased() == stripCommonSuffixes(from: key)
            }
        }
    }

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

        let embeddedIDs = InstalledComponents.embeddedIDs(in: bundleURL, id: rawBundleID, info: plist, files: fileManager)

        // 读取 App Group IDs（若存在）
        let appGroupIDs = extractAppGroupIDs(from: bundleURL)

        return TrashedAppInfo(
            bundleURL: bundleURL,
            bundleID: rawBundleID,
            appName: appName,
            displayName: displayName,
            embeddedBundleIDs: embeddedIDs,
            appGroupIDs: appGroupIDs
        )
    }

    // 独立安装的访达服务与插件可能使用本地化文件名，只按包元数据归属。
    private static let integrations: [String: Set<String>] = [
        "Services": ["workflow", "service"],
        "QuickLook": ["qlgenerator"],
        "Spotlight": ["mdimporter"],
        "PreferencePanes": ["prefpane"],
        "Contextual Menu Items": ["plugin"]
    ]

    static func integrationOwner(_ url: URL, requireOwnerSuffix: Bool = false) -> String? {
        let folder = url.deletingLastPathComponent().lastPathComponent
        guard integrations[folder]?.contains(url.pathExtension.lowercased()) == true else { return nil }
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard plist.resolvingSymlinksInPath().path == url.deletingLastPathComponent().deletingLastPathComponent()
                .resolvingSymlinksInPath().appendingPathComponent(folder).appendingPathComponent(url.lastPathComponent)
                .appendingPathComponent("Contents/Info.plist").path,
              let flags = try? plist.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              flags.isRegularFile == true, let bytes = flags.fileSize, bytes <= 1_048_576,
              let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              var id = info["CFBundleIdentifier"] as? String else { return nil }
        if folder == "Services" {
            guard let services = info["NSServices"] as? [[String: Any]], !services.isEmpty else { return nil }
        }
        let suffixes = ["workflow": [".finder-open-workflow", ".finder-workflow", ".workflow"],
                        "service": [".service"], "qlgenerator": [".quicklook", ".qlgenerator"],
                        "mdimporter": [".spotlight", ".mdimporter"], "prefpane": [".prefpane"],
                        "plugin": [".contextmenu"]]
        if let suffix = suffixes[url.pathExtension.lowercased()]?.first(where: { id.lowercased().hasSuffix($0) }) {
            id.removeLast(suffix.count)
        } else if requireOwnerSuffix { return nil }
        guard !id.lowercased().hasPrefix("com.automator."), !PluginApplicationPolicy.protectedID(id), id.utf8.count < 256,
              id.range(of: #"^[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+){2,}$"#, options: .regularExpression) != nil else { return nil }
        return id
    }

    static func integrationCandidates(in library: URL) -> Set<String> {
        var ids = Set<String>()
        for folder in integrations.keys {
            let root = library.appendingPathComponent(folder)
            for url in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                if Task.isCancelled { return [] }
                if let id = integrationOwner(url, requireOwnerSuffix: true) { ids.insert(id) }
            }
        }
        return ids
    }

    static func validIntegration(_ url: URL, app: TrashedAppInfo) -> Bool {
        guard let owner = integrationOwner(url) else { return false }
        return owner.caseInsensitiveCompare(app.bundleID) == .orderedSame || app.embeddedBundleIDs.contains { $0.caseInsensitiveCompare(owner) == .orderedSame }
    }

    static func isIntegration(_ url: URL) -> Bool {
        integrations[url.deletingLastPathComponent().lastPathComponent] != nil
    }

    static func exactResidue(_ url: URL, id: String) -> Bool {
        let name = url.lastPathComponent.lowercased()
        let key = id.lowercased()
        if isIntegration(url) {
            return integrationOwner(url)?.lowercased() == key
        }
        if ["", ".plist", ".savedstate", ".binarycookies", ".sfl2", ".sfl3", ".sfl4", ".log"].contains(where: { name == key + $0 }) { return true }
        return url.deletingLastPathComponent().lastPathComponent == "ByHost"
            && name.hasPrefix(key + ".") && name.hasSuffix(".plist") && name.count == key.count + 43
            && UUID(uuidString: String(name.dropFirst(key.count + 1).dropLast(6))) != nil
    }

    // tccutil 按应用重置前会通过 Launch Services 解析标识，历史授权本身不能证明可重置。
    static func registeredClient(_ id: String) -> Bool {
        guard !PluginApplicationPolicy.protectedID(id),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func scan(
        app: TrashedAppInfo,
        includeSystemLibrary: Bool = false,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        darwinCacheDir: URL? = Self.darwinUserDirectory(_CS_DARWIN_USER_CACHE_DIR),
        darwinTempDir: URL? = Self.darwinUserDirectory(_CS_DARWIN_USER_TEMP_DIR),
        fileManager: FileManager = .default,
        isRegistered: (String) -> Bool = registeredClient
    ) -> AppUninstallScanResult {
        let userLibrary = homeDirectory.appendingPathComponent("Library", isDirectory: true)
        let shared = SharedContainers(library: userLibrary, files: fileManager)
        var searchRoots: [(url: URL, category: AppLeftoverCategory, isSystemLevel: Bool)] = [
            (userLibrary.appendingPathComponent("Application Support", isDirectory: true), .appData, false),
            (
                userLibrary.appendingPathComponent(
                    "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments",
                    isDirectory: true
                ),
                .appData,
                false
            ),
            (userLibrary.appendingPathComponent("Preferences", isDirectory: true), .appData, false),
            (userLibrary.appendingPathComponent("Preferences/ByHost", isDirectory: true), .appData, false),
            (userLibrary.appendingPathComponent("Containers", isDirectory: true), .appData, false),
            (userLibrary.appendingPathComponent("Group Containers", isDirectory: true), .appData, false),
            (userLibrary.appendingPathComponent("Application Scripts", isDirectory: true), .appData, false),
            (userLibrary.appendingPathComponent("Saved Application State", isDirectory: true), .appData, false),
            (userLibrary.appendingPathComponent("Caches", isDirectory: true), .cachesAndLogs, false),
            (userLibrary.appendingPathComponent("Logs", isDirectory: true), .cachesAndLogs, false),
            (userLibrary.appendingPathComponent("HTTPStorages", isDirectory: true), .cachesAndLogs, false),
            (userLibrary.appendingPathComponent("WebKit", isDirectory: true), .cachesAndLogs, false),
            (userLibrary.appendingPathComponent("Cookies", isDirectory: true), .cachesAndLogs, false),
            (userLibrary.appendingPathComponent("LaunchAgents", isDirectory: true), .launchAgents, false),
        ]

        if let darwinCacheDir {
            searchRoots.append((darwinCacheDir, .cachesAndLogs, false))
        }
        if let darwinTempDir {
            searchRoots.append((darwinTempDir, .cachesAndLogs, false))
        }

        if includeSystemLibrary {
            let sysLibrary = URL(fileURLWithPath: "/Library", isDirectory: true)
            searchRoots.append(contentsOf: [
                (sysLibrary.appendingPathComponent("Application Support", isDirectory: true), .appData, true),
                (sysLibrary.appendingPathComponent("Caches", isDirectory: true), .cachesAndLogs, true),
                (sysLibrary.appendingPathComponent("Preferences", isDirectory: true), .appData, true),
                (sysLibrary.appendingPathComponent("LaunchAgents", isDirectory: true), .launchAgents, true),
                (sysLibrary.appendingPathComponent("LaunchDaemons", isDirectory: true), .launchAgents, true),
            ])
        }

        for folder in integrations.keys {
            searchRoots.append((userLibrary.appendingPathComponent(folder), .appData, false))
            if includeSystemLibrary {
                searchRoots.append((URL(fileURLWithPath: "/Library").appendingPathComponent(folder), .appData, true))
            }
        }

        let components = Set(app.embeddedBundleIDs.map { $0.lowercased() })
        var seenPaths = Set<String>()
        var leftovers: [AppLeftoverItem] = []

        for root in searchRoots {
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
                guard !seenPaths.contains(stdPath) else { continue }
                let integration = integrations[root.url.lastPathComponent] != nil
                let component = componentID(for: child, in: components)
                if integration {
                    guard validIntegration(child, app: app) else { continue }
                } else if component == nil {
                    guard matches(entryName: name, app: app, components: components) else { continue }
                }
                guard (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { continue }

                guard shared.permits(child, app: app) else { continue }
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
                    isSelected: component == nil && !integration && !shared.isShared(child)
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

        let review = permissionReview(for: app.bundleID, homeDirectory: homeDirectory, isRegistered: isRegistered)

        let isRealHome = homeDirectory.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let missingFDA = isRealHome && !PluginHostBridge.hasFullDiskAccess()

        return AppUninstallScanResult(
            app: app,
            leftovers: leftovers,
            permissions: review.items,
            missingFullDiskAccess: missingFDA,
            unreadablePermissionSources: review.unreadable
        )
    }

    /// 保守匹配策略：优先精确/前缀匹配 Bundle ID、嵌入式扩展 ID 与 App Group ID；
    /// 应用名仅在长度 >= 4 时允许精确匹配（含常见扩展名），防止短名称误伤无关文件。
    private static func componentID(for url: URL, in components: Set<String>) -> String? {
        guard !components.isEmpty else { return nil }
        let name = url.lastPathComponent.lowercased()
        if components.contains(name) { return name }
        let base = stripCommonSuffixes(from: name)
        if components.contains(base) { return base }
        if url.deletingLastPathComponent().lastPathComponent == "ByHost",
           let dot = base.lastIndex(of: "."), UUID(uuidString: String(base[base.index(after: dot)...])) != nil {
            let key = String(base[..<dot])
            if components.contains(key), exactResidue(url, id: key) { return key }
        }
        return nil
    }

    static func matches(entryName: String, app: TrashedAppInfo, components: Set<String>? = nil) -> Bool {
        let lower = entryName.lowercased()
        guard !SharedContainers.isProtected(lower) else { return false }
        if SharedContainers.hasGroupPrefix(entryName) {
            return app.appGroupIDs.contains { $0.lowercased() == lower || $0.lowercased() == stripCommonSuffixes(from: lower) }
        }

        var candidateIDs = Set<String>()
        if !app.bundleID.isEmpty {
            candidateIDs.insert(app.bundleID.lowercased())
        }
        // 组件可能使用与宿主无关的命名空间，只接受完整标识及已知文件后缀。
        let ids = components ?? Set(app.embeddedBundleIDs.map { $0.lowercased() })
        if ids.contains(lower) || ids.contains(stripCommonSuffixes(from: lower)) { return true }
        for groupID in app.appGroupIDs where !groupID.isEmpty {
            candidateIDs.insert(groupID.lowercased())
        }

        for id in candidateIDs {
            if lower == id || lower.hasPrefix(id + ".") || lower.hasPrefix(id + "-") {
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
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemTCC: URL = URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db"),
        isRegistered: (String) -> Bool = registeredClient
    ) -> [AppPermissionItem] {
        permissionReview(for: bundleID, homeDirectory: homeDirectory, systemTCC: systemTCC, isRegistered: isRegistered).items
    }

    struct PermissionReview {
        var items: [AppPermissionItem]
        var unreadable: Set<URL> = []
    }

    static func permissionReview(
        for bundleID: String, homeDirectory: URL,
        systemTCC: URL = URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db"),
        isRegistered: (String) -> Bool = registeredClient
    ) -> PermissionReview {
        guard !bundleID.isEmpty, isRegistered(bundleID) else { return PermissionReview(items: []) }
        var unreadable = Set<URL>()
        var found: [String: AppPermissionItem] = [:]
        let userTCC = homeDirectory.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        for (url, system) in [(userTCC, false), (systemTCC, true)] {
            guard let grants = readGrants(at: url, bundleID: bundleID, system: system) else {
                unreadable.insert(url)
                continue
            }
            for (_, service) in grants where found[service] == nil {
                let meta = tccServiceMetadata(for: service)
                let admin = requiresAdminReset(service)
                let resettable = resetService(service) != nil && (!system || admin)
                found[service] = AppPermissionItem(
                    id: (system ? "sys:" : "user:") + service, serviceKey: service,
                    displayName: meta.name, symbolName: meta.symbol, canAutoReset: resettable,
                    requiresAdmin: admin, systemSettingsURLString: meta.settingsURL, isSelected: false
                )
            }
        }
        let items = found.values.sorted {
            if $0.canAutoReset != $1.canAutoReset { return $0.canAutoReset }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        return PermissionReview(items: items, unreadable: unreadable)
    }

    // tccutil 不支持的项目交由系统设置处理。禁止将单项重置扩大到整个应用。
    static func resetService(_ key: String) -> String? {
        guard key.hasPrefix("kTCCService") else { return nil }
        let service = String(key.dropFirst("kTCCService".count))
        switch service {
        case "Camera", "Microphone", "AddressBook", "Calendar", "Reminders", "Photos", "AppleEvents",
             "SystemPolicyDesktopFolder", "SystemPolicyDocumentsFolder", "SystemPolicyDownloadsFolder",
             "SystemPolicyNetworkVolumes", "SystemPolicyRemovableVolumes",
             "Accessibility", "ScreenCapture", "ListenEvent", "PostEvent", "SystemPolicyAllFiles",
             "AudioCapture", "BluetoothAlways", "DeveloperTool", "FocusStatus", "HomeKit", "MediaLibrary",
             "Motion", "PhotosAdd", "RemoteDesktop", "Siri", "SpeechRecognition", "SystemPolicyAppBundles",
             "SystemPolicyAppData", "SystemPolicySysAdminFiles":
            return service
        default:
            return nil
        }
    }

    static func requiresAdminReset(_ key: String) -> Bool {
        switch key {
        case "kTCCServiceAccessibility", "kTCCServiceScreenCapture",
             "kTCCServiceListenEvent", "kTCCServicePostEvent", "kTCCServiceSystemPolicyAllFiles":
            return true
        default:
            return false
        }
    }

    // 候选和详情共用相同的授权与处理能力判断。仅保留允许、有限允许的应用标识记录。
    static func activeGrants(at dbURL: URL, bundleID: String? = nil, system: Bool) -> [(String, String)] {
        readGrants(at: dbURL, bundleID: bundleID, system: system) ?? []
    }

    // 卸载复核不能把数据库读取失败当成权限已清空。
    private static func readGrants(at dbURL: URL, bundleID: String?, system: Bool) -> [(String, String)]? {
        guard FileManager.default.isReadableFile(atPath: dbURL.path) else { return nil }
        var db: OpaquePointer?
        defer { if let db { sqlite3_close(db) } }
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { return nil }
        let sql = """
            SELECT DISTINCT client, service FROM access
            WHERE client_type = 0 AND auth_value IN (2, 3)
            """ + (bundleID == nil ? " LIMIT 8192" : " AND client = ?")
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        if let bundleID {
            sqlite3_bind_text(stmt, 1, bundleID, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        var grants: [(String, String)] = []
        while !Task.isCancelled {
            let status = sqlite3_step(stmt)
            if status == SQLITE_DONE { return grants }
            guard status == SQLITE_ROW else { return nil }
            guard let client = sqlite3_column_text(stmt, 0), let key = sqlite3_column_text(stmt, 1) else { continue }
            let service = String(cString: key)
            guard resetService(service) != nil else { continue }
            // 系统库只允许受限 Helper 支持的操作，其余必须有具体设置页。
            if system && !requiresAdminReset(service) && tccServiceMetadata(for: service).settingsURL.isEmpty { continue }
            grants.append((String(cString: client), service))
        }
        return nil
    }

    private static func tccServiceMetadata(for service: String) -> (name: String, symbol: String, settingsURL: String) {
        switch service {
        case "kTCCServiceCamera":
            return (PluginHostBridge.localize("摄像头"), "camera.fill", "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
        case "kTCCServiceMicrophone":
            return (PluginHostBridge.localize("麦克风"), "mic.fill", "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case "kTCCServiceAccessibility":
            return (PluginHostBridge.localize("辅助功能"), "accessibility", "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case "kTCCServiceAudioCapture":
            return (UninstallText.localized("系统音频录制", english: "System Audio Recording"), "waveform",
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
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
        case "kTCCServicePhotosAdd":
            return (UninstallText.localized("添加照片", english: "Add Photos"), "photo.badge.plus",
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")
        case "kTCCServicePhotos":
            return (PluginHostBridge.localize("照片"), "photo.on.rectangle", "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")
        case "kTCCServicePostEvent":
            return (UninstallText.localized("发送输入事件", english: "Post Input Events"), "keyboard",
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case "kTCCServiceListenEvent":
            return (PluginHostBridge.localize("输入监控"), "keyboard", "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        case "kTCCServiceAppleEvents":
            return (PluginHostBridge.localize("自动化控制"), "gearshape.2", "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        default:
            let clean = service.replacingOccurrences(of: "kTCCService", with: "")
            return (clean.isEmpty ? service : clean, "lock.shield", "")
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
        removedHome: URL? = nil,
        isRegistered: (String) -> Bool = AppLeftoverScanner.registeredClient,
        reset: (String, String) -> Bool = { service, bundleID in
            PluginProcessRunner.run(executablePath: "/usr/bin/tccutil",
                arguments: ["reset", service, bundleID], timeout: 6).exitCode == 0
        },
        resetAdmin: (([String], String) -> Set<String>)? = nil,
        remainingGrants: (String) -> [AppPermissionItem] = { AppLeftoverScanner.scanTCCPermissions(for: $0) }
    ) -> AppCleanupReport {
        let installed = removedHome.map { InstalledComponents(home: $0, files: fileManager) }
            ?? (result.leftovers.contains(where: \.isSelected)
                ? InstalledComponents(home: fileManager.homeDirectoryForCurrentUser, files: fileManager) : nil)
        let host = removedHome == nil ? result.app.bundleURL : nil
        guard !Task.isCancelled, removedHome == nil || installed?.contains(result.app.bundleID) != true else {
            uninstallerLogger.warning("installed-component-protection: 已安装的组件不可作为残留清理")
            return AppCleanupReport(trashedCount: 0, freedBytes: 0, resetPermissionsCount: 0, failedPaths: [result.app.bundleID])
        }
        var failedPaths: [String] = []
        let shared = AppLeftoverScanner.SharedContainers(library: fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library"), files: fileManager)
        let selectedFiles = result.leftovers.filter { item in
            guard item.isSelected else { return false }
            guard installed?.protects(item.url, excluding: host) != true else {
                uninstallerLogger.warning("component-owner-recheck: 保留其他宿主仍在使用的组件")
                failedPaths.append(item.displayPath)
                return false
            }
            guard shared.permits(item.url, app: result.app) else {
                uninstallerLogger.warning("protected-shared-container: 跳过无法确认归属的共享数据")
                failedPaths.append(item.displayPath)
                return false
            }
            if AppLeftoverScanner.isIntegration(item.url),
               !AppLeftoverScanner.validIntegration(item.url, app: result.app) {
                failedPaths.append(item.displayPath)
                return false
            }
            return true
        }
        let selectedUserFiles = selectedFiles.filter { !$0.isSystemLevel }
        let selectedSystemFiles = selectedFiles.filter(\.isSystemLevel)
        var selectedPermissions = result.permissions.filter { $0.canAutoReset && $0.isSelected }
        // 选择后本体可能已被移走。跳过无效请求和管理员弹窗，独立处理所选文件。
        if !selectedPermissions.isEmpty && !isRegistered(result.app.bundleID) {
            uninstallerLogger.info("unregistered-permission-client: 跳过失效的授权请求")
            failedPaths.append(contentsOf: selectedPermissions.map(\.displayName))
            selectedPermissions = []
        }
        let userPermissions = selectedPermissions.filter { !$0.requiresAdmin }
        let adminPermissions = selectedPermissions.filter(\.requiresAdmin)

        var trashedCount = 0
        var freedBytes: Int64 = 0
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

        let needsRealPrivilegedAccess = !selectedSystemFiles.isEmpty || (!adminPermissions.isEmpty && resetAdmin == nil)
        let privilegedReady = needsRealPrivilegedAccess
            ? ensurePrivilegedAccess(reason: PluginHostBridge.localize("使用触控 ID 验证以清理系统级残留与权限"))
            : false

        if needsRealPrivilegedAccess && !privilegedReady && selectedFiles.isEmpty {
            uninstallerLogger.info("uninstall-permission-review: 管理员验证未完成，停止重置")
            return AppCleanupReport(trashedCount: 0, freedBytes: 0, resetPermissionsCount: 0,
                                    failedPaths: selectedPermissions.map(\.displayName))
        }
        if !selectedSystemFiles.isEmpty {
            if privilegedReady {
                let sysOutcome = cleanSystemLevelFilesViaHelper(items: selectedSystemFiles, fileManager: fileManager)
                trashedCount += sysOutcome.trashedCount
                freedBytes += sysOutcome.freedBytes
                failedPaths.append(contentsOf: sysOutcome.failedPaths)
            } else {
                failedPaths.append(contentsOf: selectedSystemFiles.map(\.displayPath))
            }
        }

        var resetItems: [AppPermissionItem] = []
        for permission in userPermissions {
            guard let service = AppLeftoverScanner.resetService(permission.serviceKey),
                  !PluginApplicationPolicy.protectedID(result.app.bundleID) else {
                failedPaths.append(permission.displayName)
                continue
            }
            if reset(service, result.app.bundleID) { resetItems.append(permission) }
            else { failedPaths.append(permission.displayName) }
        }
        if !adminPermissions.isEmpty {
            if PluginApplicationPolicy.protectedID(result.app.bundleID) {
                failedPaths.append(contentsOf: adminPermissions.map(\.displayName))
            } else {
                var validPairs: [(permission: AppPermissionItem, service: String)] = []
                for permission in adminPermissions {
                    guard let service = AppLeftoverScanner.resetService(permission.serviceKey) else {
                        failedPaths.append(permission.displayName)
                        continue
                    }
                    validPairs.append((permission, service))
                }
                if !validPairs.isEmpty {
                    let succeeded: Set<String>
                    if let resetAdmin {
                        succeeded = resetAdmin(validPairs.map(\.service), result.app.bundleID)
                    } else if privilegedReady {
                        succeeded = OneBoardUninstallerHelper.resetTCC(services: validPairs.map(\.service), bundleID: result.app.bundleID)
                    } else {
                        succeeded = []
                    }
                    for pair in validPairs {
                        if succeeded.contains(pair.service) { resetItems.append(pair.permission) }
                        else { failedPaths.append(pair.permission.displayName) }
                    }
                }
            }
        }

        // 命令可能成功退出但授权仍然存在，例如同一服务在两处均有记录。
        if !resetItems.isEmpty {
            let remaining = isRegistered(result.app.bundleID)
                ? Set(remainingGrants(result.app.bundleID).map(\.serviceKey))
                : Set(resetItems.map(\.serviceKey))
            resetItems.removeAll { item in
                guard remaining.contains(item.serviceKey) else { return false }
                failedPaths.append(item.displayName)
                return true
            }
        }
        return AppCleanupReport(
            trashedCount: trashedCount,
            freedBytes: freedBytes,
            resetPermissionsCount: resetItems.count,
            failedPaths: failedPaths
        )
    }

    private static func ensurePrivilegedAccess(reason: String) -> Bool {
        if OneBoardUninstallerHelper.isInstalled() {
            return OneBoardUninstallerHelper.authenticateUser(reason: reason)
        }
        return OneBoardUninstallerHelper.install()
    }

    /// 通过受限特权 Helper 将勾选的 `/Library` 系统级残留移入用户废纸篓。
    private static func cleanSystemLevelFilesViaHelper(
        items: [AppLeftoverItem],
        fileManager: FileManager
    ) -> (trashedCount: Int, freedBytes: Int64, failedPaths: [String]) {
        let validItems = items.filter { $0.url.standardizedFileURL.path.hasPrefix("/Library/") }
        guard !validItems.isEmpty else {
            return (0, 0, items.map(\.displayPath))
        }

        let trashDir = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true).path
        let uid = getuid()
        let gid = getgid()
        let stamp = Int(Date().timeIntervalSince1970)

        var trashedCount = 0
        var freedBytes: Int64 = 0
        var failedPaths: [String] = []
        for (index, item) in validItems.enumerated() {
            let src = item.url.standardizedFileURL.path
            let suffix = "\(stamp)-\(index)"
            if OneBoardUninstallerHelper.trashSystemFile(path: src, trashDir: trashDir, uid: uid, gid: gid, suffix: suffix),
               !fileManager.fileExists(atPath: src) {
                trashedCount += 1
                freedBytes += item.sizeBytes
            } else {
                failedPaths.append(item.displayPath)
            }
        }
        return (trashedCount, freedBytes, failedPaths)
    }
}
