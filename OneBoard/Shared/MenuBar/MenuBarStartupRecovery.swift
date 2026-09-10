import Foundation
import CoreFoundation
import CryptoKit
import OSLog

/// 仅处理已确认的 macOS 26 跨宿主错误关联，不以图标坐标猜测系统权限。
enum MenuBarStartupRecovery {
    static let target = "com.oneboard.mac"
    private static let key = "trackedApplications"
    private static let logger = Logger(subsystem: target, category: "MenuBarRecovery")

    enum RecoveryError: Error { case unknownFormat, notAllowed, changed, writeFailed }

    static func repairedTracking(_ data: Data) throws -> Data? {
        guard var entries = try PropertyListSerialization.propertyList(from: data, format: nil) as? [Any],
              entries.count.isMultiple(of: 2) else { throw RecoveryError.unknownFormat }
        let indices = stride(from: 0, to: entries.count, by: 2)
        let own = indices.filter { bundle(entries[$0]) == target }
        guard own.count == 1, let index = own.first,
              let record = entries[index + 1] as? [String: Any],
              let location = record["location"] as? NSDictionary,
              location.isEqual(entries[index]), let allowed = record["isAllowed"] as? NSNumber,
              CFGetTypeID(allowed) == CFBooleanGetTypeID(), allowed.boolValue else {
            throw RecoveryError.notAllowed
        }
        var changed = false
        for index in indices {
            guard let host = bundle(entries[index]), host != target,
                  var record = entries[index + 1] as? [String: Any],
                  let location = record["location"] as? NSDictionary, location.isEqual(entries[index]),
                  let allowed = record["isAllowed"] as? NSNumber,
                  CFGetTypeID(allowed) == CFBooleanGetTypeID(), !allowed.boolValue,
                  let locations = record["menuItemLocations"] as? [Any] else { continue }
            let kept = locations.filter { bundle($0) != target }
            guard kept.count != locations.count else { continue }
            record["menuItemLocations"] = kept
            entries[index + 1] = record
            changed = true
        }
        return changed ? try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0) : nil
    }

    private static func bundle(_ value: Any) -> String? {
        guard let location = value as? [String: Any], location.count == 1,
              let bundle = location["bundle"] as? [String: Any], bundle.count == 1 else { return nil }
        return bundle["_0"] as? String
    }

    /// 通过偏好服务只提交一个键；备份失败或发现并发修改均不写入。
    /// 服务没有跨进程 CAS，二次检查只能缩小竞态窗口，写后必须再次核对。
    static func repair(read: () throws -> Data, backup: (Data) throws -> Void,
                       write: (Data) throws -> Void) throws -> Bool {
        let original = try read()
        guard let repaired = try repairedTracking(original) else { return false }
        try backup(original)
        guard try read() == original else { throw RecoveryError.changed }
        try write(repaired)
        guard try read() == repaired else { throw RecoveryError.writeFailed }
        return true
    }

    static func readTracking(domain: CFString) throws -> Data {
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              let value = CFPreferencesCopyValue(key as CFString, domain,
                  kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Data else {
            throw RecoveryError.writeFailed
        }
        return value
    }

    static func writeTracking(_ value: Data, domain: CFString) throws {
        CFPreferencesSetValue(key as CFString, value as CFData, domain,
            kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw RecoveryError.writeFailed
        }
    }

    /// 后台每次启动至多检查一次；无访问权时不请求提权，不创建系统配置。
    static func run() -> Bool {
        guard Bundle.main.bundleIdentifier == target,
              ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26 else { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let file = home.appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
        let domain = file.deletingPathExtension().path as CFString
        do {
            // 先确认真实文件可读且符合已知结构，避免偏好服务空值被当作新域。
            let raw = try Data(contentsOf: file)
            guard let plist = try PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: Any],
                  let diskTracking = plist[key] as? Data else { throw RecoveryError.unknownFormat }
            guard try repairedTracking(diskTracking) != nil else { return false }
            let read: () throws -> Data = { try readTracking(domain: domain) }
            guard try read() == diskTracking else { throw RecoveryError.changed }
            let applied = try repair(read: read, backup: { original in
                let directory = home.appendingPathComponent("Library/Application Support/OneBoard/MenuBarRecovery")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                let fingerprint = SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined()
                let backup = directory.appendingPathComponent(fingerprint + ".plist")
                // 备份同时作为尝试标记：相同异常不在每次启动重复修复/刷新控制中心。
                let snapshot = try PropertyListSerialization.data(fromPropertyList: [key: original], format: .binary, options: 0)
                try snapshot.write(to: backup, options: [.withoutOverwriting])
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            }, write: { value in
                try writeTracking(value, domain: domain)
            })
            if applied { logger.notice("已定向清理错误关联，等待菜单栏重新注册；备份位于 OneBoard/MenuBarRecovery") }
            return applied
        } catch {
            // 只记录错误类别，不输出其他应用清单或配置正文。
            logger.notice("启动恢复未执行或未验证完成：\(String(describing: type(of: error)), privacy: .public) / \((error as NSError).code)")
            return false
        }
    }
}
