import AppKit
import Security

/// All launch targets and visible metadata originate here. Only the opaque ID crosses back
/// from a controller. Never pass peer-provided arguments, paths, document URLs or bundle IDs.
@MainActor
enum RemoteApplications {
    private struct Entry: Sendable {
        let id: String
        let bundleID: String
        let english: String
        let chinese: String
        let symbol: String
        let system: Bool

        var url: URL {
            URL(fileURLWithPath: system ? "/System/Applications" : "/Applications", isDirectory: true)
                .appendingPathComponent(english + ".app", isDirectory: true)
        }

        var requirement: SecRequirement? {
            // Built-in apps use Apple's platform signature. iWork can also be distributed
            // under the Mac App Store signing certificate, with its exact reserved identifier.
            let anchor = system ? "anchor apple" :
                "(anchor apple or (anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists))"
            let rule = "identifier \"\(bundleID)\" and \(anchor)"
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(rule as CFString, SecCSFlags(), &requirement) == errSecSuccess
            else { return nil }
            return requirement
        }
    }

    private static let entries = [
        Entry(id: "keynote", bundleID: "com.apple.iWork.Keynote", english: "Keynote",
              chinese: "Keynote 讲演", symbol: "play.rectangle", system: false),
        Entry(id: "pages", bundleID: "com.apple.iWork.Pages", english: "Pages",
              chinese: "Pages 文稿", symbol: "doc.richtext", system: false),
        Entry(id: "numbers", bundleID: "com.apple.iWork.Numbers", english: "Numbers",
              chinese: "Numbers 表格", symbol: "tablecells", system: false),
        Entry(id: "textedit", bundleID: "com.apple.TextEdit", english: "TextEdit",
              chinese: "文本编辑", symbol: "doc.text", system: true),
        Entry(id: "preview", bundleID: "com.apple.Preview", english: "Preview",
              chinese: "预览", symbol: "photo.on.rectangle", system: true)
    ]

    /// Check the running code at grant time, not just the Info.plist bundle identifier.
    /// Subsequent events stay pinned to this process and the selected document window.
    static func supports(_ app: NSRunningApplication) -> Bool {
        guard !app.isTerminated, app.processIdentifier > 0,
              let entry = entries.first(where: { $0.bundleID == app.bundleIdentifier }),
              app.bundleURL?.standardizedFileURL.path == entry.url.path,
              let requirement = entry.requirement else { return false }
        var guest: SecCode?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: app.processIdentifier)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, SecCSFlags(), &guest) == errSecSuccess,
              let guest else { return false }
        return SecCodeCheckValidity(guest, .noNetworkAccess, requirement) == errSecSuccess
    }

    /// Validate local code off the UI actor, serially and without a permanent installation cache.
    private nonisolated static func installed(_ entry: Entry) async -> Bool {
        let url = entry.url
        guard !Task.isCancelled, url.resolvingSymlinksInPath().path == url.path,
              let requirement = entry.requirement else { return false }
        var code: SecStaticCode?
        let options = SecCSFlags(rawValue: kSecCSCheckAllArchitectures).union(.noNetworkAccess)
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, options, requirement) == errSecSuccess
        else { return false }
        return !Task.isCancelled
    }

    static func installed() async -> [RemoteApplication] {
        var available: [RemoteApplication] = []
        let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
        for entry in entries {
            guard !Task.isCancelled else { return [] }
            if await installed(entry) {
                available.append(.init(id: entry.id, name: chinese ? entry.chinese : entry.english,
                                       symbol: entry.symbol))
            }
        }
        return available
    }

    static func open(_ id: String, allowed: @escaping @MainActor () -> Bool) async -> Bool {
        guard let entry = entries.first(where: { $0.id == id }), !Task.isCancelled,
              allowed(), await installed(entry), !Task.isCancelled, allowed() else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.allowsRunningApplicationSubstitution = false
        configuration.promptsUserIfNeeded = false
        configuration.addsToRecentItems = false
        guard let app = try? await NSWorkspace.shared.openApplication(at: entry.url, configuration: configuration),
              app.bundleIdentifier == entry.bundleID, supports(app) else { return false }
        return true
    }
}
