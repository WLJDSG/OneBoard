import AppKit

/// 由 ApplicationCatalog 串行访问。只保存展示信息，不保存应用路径或清理规则。
struct ApplicationIdentityCache {
    struct Record: Codable {
        let id: String
        let title: String
        let version: String
        let icon: Data?
    }

    private let directory: URL
    private let files = FileManager.default
    private let lifetime: TimeInterval = 90 * 86400
    static let limit = 512
    private let maxBytes = 96 * 1024

    init(home: URL) {
        directory = home.appendingPathComponent("Library/Caches/com.oneboard.mac/AppUninstallerIdentities")
    }

    private var safeDirectory: Bool {
        // 不跟随插件目录或宿主缓存目录的符号链接执行淘汰。
        for url in [directory, directory.deletingLastPathComponent()] {
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { return false }
        }
        return true
    }

    private func location(_ id: String) -> URL? {
        guard safeDirectory, !PluginApplicationPolicy.protectedID(id), id.utf8.count < 240,
              !id.hasPrefix("."), !id.utf8.contains(0) else { return nil }
        return directory.appendingPathComponent(id.lowercased() + ".identity")
    }

    private func attributes(_ url: URL) -> URLResourceValues? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true, values.isSymbolicLink == false else { return nil }
        return values
    }

    /// 按最近一次确认安装或卸载的时间淘汰，读取残留不续期。
    @discardableResult
    func prune() -> Set<String> {
        guard safeDirectory else { return [] }
        let entries = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var valid: [(URL, Date)] = []
        for url in entries where url.pathExtension == "identity" {
            guard let values = attributes(url), let date = values.contentModificationDate else { continue }
            if date.timeIntervalSinceNow < -lifetime || (values.fileSize ?? 0) > maxBytes {
                try? files.removeItem(at: url)
            } else {
                valid.append((url, date))
            }
        }
        valid.sort { $0.1 > $1.1 }
        for (url, _) in valid.dropFirst(Self.limit) { try? files.removeItem(at: url) }
        return Set(valid.prefix(Self.limit).map { $0.0.deletingPathExtension().lastPathComponent })
    }

    func read(_ id: String) -> Record? {
        guard let url = location(id), let values = attributes(url),
              let size = values.fileSize, size <= maxBytes,
              let date = values.contentModificationDate, date.timeIntervalSinceNow >= -lifetime,
              let data = try? Data(contentsOf: url),
              let record = try? PropertyListDecoder().decode(Record.self, from: data),
              record.id.lowercased() == id.lowercased() else { return nil }
        return record
    }

    func save(_ row: ManagedApplication, force: Bool = false) {
        guard !row.system, !row.removed, let url = location(row.bundleID) else { return }
        let old = read(row.bundleID)
        if !force, old?.title == row.title, old?.version == row.version, old?.icon != nil,
           let date = attributes(url)?.contentModificationDate,
           date.timeIntervalSinceNow > -86400 { return }
        let icon = Self.thumbnail(at: row.url) ?? old?.icon
        let record = Record(id: row.bundleID, title: row.title, version: row.version, icon: icon)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(record), data.count <= maxBytes else { return }
        try? files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
    }

    func remove(_ id: String) {
        guard let url = location(id), attributes(url) != nil else { return }
        try? files.removeItem(at: url)
    }

    private static func thumbnail(at url: URL) -> Data? {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        var rect = CGRect(x: 0, y: 0, width: 128, height: 128)
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let context = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: 128, height: 128))
        guard let thumbnail = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: thumbnail).representation(using: .png, properties: [:])
    }
}
