import Foundation

/// Identity must match before and after an asynchronous capture, including same-title windows.
struct ScreenMemoryWindowPolicy: Equatable, Sendable {
    let pid: Int32
    let windowID: UInt32
    let bundleID: String
    let title: String

    init?(pid: Int32, windowID: UInt32, bundleID: String, title: String, secure: Bool, blocked: Set<String>) {
        guard pid > 0, windowID != 0, !bundleID.isEmpty,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !Self.shouldSkipCapture(bundleID: bundleID, windowTitle: title,
                                      isSecureInput: secure, customBlacklist: blocked) else { return nil }
        self.pid = pid
        self.windowID = windowID
        self.bundleID = bundleID
        self.title = title
    }

    static let defaultBlacklist: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.apple.keychainaccess",
        "com.apple.systempreferences",
        "com.bitwarden.desktop",
    ]

    /// OneBoard 自身及开发签名的 Bundle ID：自身窗口（启动器、时光机搜索框等）
    /// 不进画面库，否则搜索词会被记录并在下次搜索时优先命中这次搜索本身。
    private static let selfBundleIDs: Set<String> = [
        "com.oneboard.mac",
        "com.oneboard.mac.dev",
        "com.oneboard.mac.dev2",
    ]

    static func isOwnAppBundleID(_ bundleID: String) -> Bool {
        let lower = bundleID.lowercased()
        if let own = Bundle.main.bundleIdentifier?.lowercased(), own == lower { return true }
        return selfBundleIDs.contains(lower)
    }

    static func shouldSkipCapture(bundleID: String, windowTitle: String, isSecureInput: Bool,
                                  customBlacklist: Set<String>) -> Bool {
        if isOwnAppBundleID(bundleID) { return true }
        if isSecureInput { return true }
        let lowerBID = bundleID.lowercased()
        let combined = defaultBlacklist.union(customBlacklist).map { $0.lowercased() }
        if combined.contains(lowerBID) { return true }

        let lowerTitle = windowTitle.lowercased()
        let privateMarkers = ["incognito", "inprivate", "private browsing", "无痕", "私人浏览", "隐私浏览"]
        if privateMarkers.contains(where: { lowerTitle.contains($0) }) {
            return true
        }
        return false
    }
}
