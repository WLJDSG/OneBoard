import Foundation

/// Menu construction only uses Finder's snapshot. The processor checks actual file types off-main.
enum ArchiveSelection {
    static let extensions: Set<String> = [
        "zip","zipx","7z","rar","tar","tgz","tbz","tbz2","txz","tzst","gz","gzip",
        "bz2","xz","lzma","zst","z","cab","iso","cpio","ar","arj","lzh","lha","xar","001"
    ]
    static func isArchive(_ url: URL) -> Bool {
        !url.hasDirectoryPath && extensions.contains(url.pathExtension.lowercased())
    }

    enum Operation: String, Codable { case zip, pack, extract, preview }
    static func actions(for urls: [URL]) -> [Operation] {
        guard !urls.isEmpty, urls.count <= 512 else { return [] }
        // Mixed selections are packed as a whole. Never silently skip non-archives.
        guard urls.allSatisfy(isArchive) else { return [.zip, .pack] }
        return urls.count == 1 ? [.extract, .preview] : [.extract]
    }
}
