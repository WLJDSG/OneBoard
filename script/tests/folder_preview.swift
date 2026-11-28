import Foundation

@main
struct FolderPreviewChecks {
    @MainActor static func main() async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("oneboard-folder-checks-" + UUID().uuidString)
        let suite = "oneboard-folder-checks-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            try? FileManager.default.removeItem(at: base)
            defaults.removePersistentDomain(forName: suite)
        }
        let sub = base.appendingPathComponent("子文件夹")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let first = base.appendingPathComponent("文件2.txt")
        try Data("abc".utf8).write(to: first)
        try Data("more data".utf8).write(to: base.appendingPathComponent("文件10.txt"))
        try Data().write(to: base.appendingPathComponent(".隐藏"))
        try Data("inside".utf8).write(to: sub.appendingPathComponent("内部文件.txt"))
        try FileManager.default.createSymbolicLink(at: base.appendingPathComponent("链接"), withDestinationURL: sub)
        let app = base.appendingPathComponent("Test.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let preferences = FolderPreviewPreferences(defaults: defaults)
        assert(preferences.mode == .list && !preferences.showHidden && preferences.ascending)
        preferences.mode = .icons
        preferences.showHidden = true
        preferences.sort = .size
        assert(FolderPreviewPreferences(defaults: defaults).mode == .icons)
        assert(FolderPreviewPreferences(defaults: defaults).showHidden)
        assert(FolderContentsLoader.isLocallyAvailable(ubiquitous: false, status: nil))
        assert(FolderContentsLoader.isLocallyAvailable(ubiquitous: true, status: .current))
        assert(FolderContentsLoader.isLocallyAvailable(ubiquitous: true, status: .downloaded))
        assert(!FolderContentsLoader.isLocallyAvailable(ubiquitous: true, status: .notDownloaded))
        assert(!FolderContentsLoader.isLocallyAvailable(ubiquitous: true, status: nil))
        assert(!FolderContentsLoader.isLocallyAvailable(ubiquitous: true, status: URLUbiquitousItemDownloadingStatus(rawValue: "future-state")))
        let entries = try FolderContentsLoader.load(base, showHidden: false)
        assert(!entries.contains { $0.name == ".隐藏" })
        let withHidden = try FolderContentsLoader.load(base, showHidden: true)
        assert(withHidden.count == entries.count + 1)
        assert(entries.first { $0.name == "链接" }?.canEnter == false)
        assert(entries.first { $0.name == "Test.app" }?.canEnter == false)
        assert(entries.first { $0.url == first }?.size == 3)
        let sorted = FolderContentsLoader.sorted(entries, by: .name, ascending: true)
        assert(sorted.first?.url == sub)
        assert(sorted.firstIndex { $0.name == "文件2.txt" }! < sorted.firstIndex { $0.name == "文件10.txt" }!)
        assert(FolderContentsLoader.sorted(entries, by: .size, ascending: false).first?.url == sub)
        let empty = sub.appendingPathComponent("空目录 # % 😀")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let emptyEntries = try FolderContentsLoader.load(empty, showHidden: false)
        assert(emptyEntries.isEmpty)
        try FileManager.default.removeItem(at: empty)
        do {
            _ = try FolderContentsLoader.load(base.deletingLastPathComponent(), showHidden: false, within: base)
            assertionFailure("boundary escape accepted")
        } catch {}
        do {
            _ = try FolderContentsLoader.load(base.appendingPathComponent("链接"), showHidden: false, within: base)
            assertionFailure("symbolic-link root accepted")
        } catch {}
        do { _ = try FolderContentsLoader.load(app, showHidden: false); assertionFailure("package root accepted") } catch {}
        do { _ = try FolderContentsLoader.load(base.appendingPathComponent("missing"), showHidden: false); assertionFailure("missing accepted") } catch {}
        let unreadable = base.appendingPathComponent("无访问权限")
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
        do {
            _ = try FolderContentsLoader.load(unreadable, showHidden: false)
            assertionFailure("unreadable directory accepted")
        } catch {
            assert((error as NSError).domain == NSCocoaErrorDomain && (error as NSError).code == NSFileReadNoPermissionError)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: unreadable.path)
        try FileManager.default.removeItem(at: unreadable)
        preferences.showHidden = false
        let session = FolderPreviewSession(preferences: preferences)
        func settle() async throws {
            for _ in 0..<100 {
                if !session.loading { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw NSError(domain: "checks", code: 1)
        }
        var changes = 0
        session.onChange = { changes += 1 }
        session.prepare(base)
        assert(changes == 0) // No synchronous blank/loading rebuild on navigation.
        try await settle()
        assert(changes > 0)
        assert(session.error == nil && session.entries.count == entries.count && session.current?.selected == nil)
        assert(!session.contains(base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + "-outside")))
        session.remember(selected: first, scrollY: 42)
        assert(session.enter(session.entries.first { $0.url == sub }!))
        try await settle()
        assert(session.current?.url == sub && session.entries.count == 1)
        assert(session.current?.selected == session.entries.first?.url)
        session.remember(selected: nil, scrollY: 0)
        session.reload()
        try await settle()
        assert(session.current?.selected == nil) // Refresh must not force the first item again.
        session.back()
        try await settle()
        assert(session.current?.selected == first && session.current?.scrollY == 42)
        session.back()
        assert(session.history.count == 1)
        let mode = preferences.mode
        preferences.mode = .list
        assert(session.entries.count == entries.count && session.current?.selected == first)
        preferences.mode = mode
        // A single CmdDown during the returning directory load must execute once.
        session.remember(selected: sub, scrollY: 42)
        assert(session.enterCurrentSelection())
        try await settle()
        session.back()
        assert(session.loading)
        assert(session.enterCurrentSelection())
        assert(session.enterCurrentSelection()) // Repeated delivery coalesces, no extra level.
        try await settle()
        assert(session.current?.url == sub && session.history.count == 2)
        session.back()
        assert(session.enterCurrentSelection())
        session.reload() // Explicit refresh cancels pending navigation.
        try await settle()
        assert(session.current?.url == base && session.history.count == 1)
        let emptyNavigation = sub.appendingPathComponent("空目录")
        try FileManager.default.createDirectory(at: emptyNavigation, withIntermediateDirectories: true)
        session.prepare(base)
        try await settle()
        session.remember(selected: sub, scrollY: 42)
        assert(session.enterCurrentSelection())
        try await settle()
        assert(session.current?.selected == emptyNavigation) // Sorted folders precede files.
        assert(session.enterCurrentSelection())
        try await settle()
        assert(session.current?.url == emptyNavigation && session.entries.isEmpty && session.current?.selected == nil)
        session.back()
        try await settle()
        assert(session.current?.selected == emptyNavigation)
        session.back()
        try await settle()
        assert(session.current?.selected == sub && session.current?.scrollY == 42)
        session.prepare(sub)
        session.prepare(base)
        try await settle()
        assert(session.current?.url == base && session.entries.count == entries.count)
        session.remember(selected: first, scrollY: 42)
        session.reload()
        session.remember(selected: nil, scrollY: 0)
        assert(session.current?.selected == first && session.current?.scrollY == 42)
        session.close()
        let changesAtClose = changes
        try await Task.sleep(for: .milliseconds(200))
        assert(changes == changesAtClose) // Cancelled loading UI must not return after close.
        assert(session.entries.isEmpty && session.root == nil && !session.loading)
        session.prepare(base)
        try await settle()
        session.remember(selected: first, scrollY: 1)
        try FileManager.default.removeItem(at: first)
        session.reload()
        try await settle()
        assert(session.current?.selected == nil)
        session.prepare(sub)
        try await settle()
        try FileManager.default.removeItem(at: sub)
        session.reload()
        try await settle()
        assert(session.error != nil && session.entries.isEmpty && !session.loading)
        session.close()
        print("PASS: folder enumeration, sorting, hidden items, packages/links, permission refusal, directory deletion, preferences, navigation, restoration, stale requests and close cancellation")
    }
}
