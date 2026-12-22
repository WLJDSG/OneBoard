import AppKit
import SwiftUI

@main
struct SpaceArchiveTests {
    @MainActor static func main() async throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        let archive = dir.appendingPathComponent("sample.zip")
        var sizes: [String: Int64] = [:]
        let names = try SpaceArchiveReader.read(archive, password: "", recordSize: { sizes[$0] = $1 })
        precondition(sizes["资料/表格(2).xlsx"] == 6)
        precondition(ArchiveBrowser.rows(names, prefix: "", query: "") == ["资料/", "readme.txt"])
        let children = ArchiveBrowser.rows(names, prefix: "资料/", query: "")
        precondition(children.first == "资料/sub/" && children.count == 3)
        precondition(Set(children.dropFirst()) == ["资料/a.txt", "资料/表格(2).xlsx"])
        precondition(ArchiveBrowser.rows(names, prefix: "", query: "B.TXT") == ["资料/sub/b.txt"])
        // Exercise the actual SwiftUI overlay in an unshown host, without sending desktop events.
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        var selected = ""
        let host = NSHostingView(rootView: ArchiveBrowser(paths: names, query: "",
            selection: Binding(get: { selected }, set: { selected = $0 }),
            search: .constant(""), sizes: sizes, write: { _, _, _ in fatalError("click must not extract") }))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        var hits = Set<String>()
        for y in stride(from: 0, to: 300, by: 4) {
            let point = NSPoint(x: 120, y: y)
            guard let view = host.hitTest(point), view is NSDraggingSource else { continue }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: host.convert(point, to: nil), modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
            }
            if !selected.isEmpty { hits.insert(selected) }
        }
        precondition(hits == ["资料/", "readme.txt"], "archive rows must receive drag gestures: \(hits)")
        for path in ["资料/sub/b.txt", "资料/表格(2).xlsx", "资料/"] {
            let output: URL? = await withCheckedContinuation { continuation in
                ArchiveDrag.prepare(path, progress: Progress(totalUnitCount: 1), write: { path, root, _ in
                    _ = try SpaceArchiveReader.read(archive, password: "", member: path, into: root)
                }) { continuation.resume(returning: $0) }
            }
            guard let output else { fatalError("missing file") }
            defer { ArchiveDrag.discard(output) }
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            precondition(board.writeObjects([output as NSURL]))
            guard let value = board.string(forType: .fileURL), let url = URL(string: value), url.isFileURL
            else { fatalError("missing Finder URL") }
            let destination = dir.appendingPathComponent(url.lastPathComponent, isDirectory: path.hasSuffix("/"))
            try FileManager.default.copyItem(at: url, to: destination)
            let file = path.hasSuffix("/") ? destination.appendingPathComponent("sub/b.txt") : destination
            let data = try Data(contentsOf: file)
            precondition(data == Data("nested".utf8))
        }
        for file in ["unsafe.zip", "bad.zip"] {
            do {
                _ = try SpaceArchiveReader.read(dir.appendingPathComponent(file), password: "")
                fatalError("unexpected success")
            } catch is CocoaError {}
        }
        print("Space archive navigation, search, Finder file URLs and folders, malformed and unsafe archives OK")
    }
}
