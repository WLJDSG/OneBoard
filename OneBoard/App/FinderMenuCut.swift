import AppKit

/// A cut belongs to one pasteboard revision and never survives a new copy or a restart.
struct FinderMenuCut: Sendable {
    struct Item: Sendable, Equatable {
        let url: URL
        private let device: dev_t
        private let inode: ino_t
        private let birth: Int

        init(_ url: URL) throws {
            var info = stat()
            guard url.isFileURL, url.path != "/", lstat(url.path, &info) == 0 else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            self.url = url
            device = info.st_dev
            inode = info.st_ino
            birth = info.st_birthtimespec.tv_nsec
        }
    }

    let items: [Item]
    let revision: Int

    @MainActor static func write(_ items: [Item], to board: NSPasteboard) -> Self? {
        guard !items.isEmpty, items.count <= 512 else { return nil }
        board.clearContents()
        guard board.writeObjects(items.map { $0.url as NSURL }) else { return nil }
        return Self(items: items, revision: board.changeCount)
    }

    @MainActor func matches(_ board: NSPasteboard) -> Bool {
        board.changeCount == revision
    }

    // Called on the file worker. Never replace a destination or move a replacement
    // file that appeared at the old path since Cut.
    func move(to directory: URL) -> [Item] {
        guard directory.isFileURL else { return items }
        let folder = directory.resolvingSymlinksInPath().standardizedFileURL
        return items.filter { item in
            do {
                guard try Item(item.url) == item else { return true }
                let source = item.url.standardizedFileURL
                let target = folder.appendingPathComponent(source.lastPathComponent, isDirectory: source.hasDirectoryPath)
                if source.path == target.path { return false }
                guard !folder.pathComponents.starts(with: source.pathComponents) else { return true }
                try FileManager.default.moveItem(at: source, to: target)
                return false
            } catch { return true }
        }
    }
}
