import SwiftUI
import UniformTypeIdentifiers

enum ArchiveDrag {
    typealias Writer = @Sendable (String, URL, Progress) throws -> Void
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func prepare(_ path: String, progress: Progress, write: @escaping Writer,
                        ready: @escaping @MainActor @Sendable (URL?) -> Void) {
        guard queue.operationCount < 4 else { DispatchQueue.main.async { ready(nil) }; return }
        queue.addOperation {
            let fm = FileManager.default
            let name = (path as NSString).lastPathComponent
            let dir = fm.temporaryDirectory.appendingPathComponent("OneBoardDrag-" + UUID().uuidString, isDirectory: true)
            do {
                guard !progress.isCancelled, !["", ".", "..", "/"].contains(name) else { throw CancellationError() }
                try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                try write(path, dir, progress)
                let output = dir.appendingPathComponent(name, isDirectory: path.hasSuffix("/"))
                guard !progress.isCancelled, fm.fileExists(atPath: output.path) else { throw CancellationError() }
                DispatchQueue.main.async { ready(output) }
            } catch {
                try? fm.removeItem(at: dir)
                DispatchQueue.main.async { ready(nil) }
            }
        }
    }

    static func discard(_ url: URL, after delay: TimeInterval = 0) {
        let dir = url.deletingLastPathComponent()
        guard dir.lastPathComponent.hasPrefix("OneBoardDrag-") else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            try? FileManager.default.removeItem(at: dir)
        }
    }
}

private struct ArchiveDragSurface: NSViewRepresentable {
    let path: String
    let write: @Sendable (String, URL, Progress) throws -> Void
    let click: (Int) -> Void

    func makeNSView(context: Context) -> Source { Source() }
    func updateNSView(_ view: Source, context: Context) { view.row = self }

    final class Source: NSView, NSDraggingSource {
        var row: ArchiveDragSurface?
        private var down: NSEvent?
        private var pending: Progress?
        private var output: URL?
        private var latestDrag: NSEvent?
        private var preview: NSImage?

        // Use the type, never read or thumbnail the extracted file on the UI thread.
        private func dragImage(_ path: String) -> NSImage {
            let name = (path as NSString).lastPathComponent
            let type: UTType = path.hasSuffix("/") ? .folder : UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
            let icon = NSWorkspace.shared.icon(for: type)
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingMiddle
            let label = NSAttributedString(string: name, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white,
                .paragraphStyle: style
            ])
            let size = NSSize(width: min(228, ceil(label.size().width) + 48), height: 34)
            let image = NSImage(size: size)
            image.lockFocus()
            NSColor(white: 0.12, alpha: 0.84).setFill()
            NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 9, yRadius: 9).fill()
            icon.draw(in: NSRect(x: 4, y: 4, width: 26, height: 26))
            label.draw(with: NSRect(x: 34, y: 9, width: size.width - 43, height: 16),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            image.unlockFocus()
            return image
        }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            pending?.cancel()
            pending = nil
            latestDrag = nil
            preview = row.map { dragImage($0.path) }
            down = event
        }

        override func mouseUp(with event: NSEvent) {
            defer { down = nil; latestDrag = nil; preview = nil; pending?.cancel(); pending = nil }
            if let down, pending == nil { row?.click(down.clickCount) }
        }

        override func mouseDragged(with event: NSEvent) {
            latestDrag = event
            guard let down, let row, pending == nil, output == nil else { return }
            let a = down.locationInWindow, b = event.locationInWindow
            guard hypot(a.x - b.x, a.y - b.y) >= 3 else { return }
            let progress = Progress(totalUnitCount: 1)
            pending = progress
            let writer: ArchiveDrag.Writer = row.write
            ArchiveDrag.prepare(row.path, progress: progress, write: writer) { [weak self] url in
                guard let url else {
                    if !progress.isCancelled { NSSound.beep() }
                    return
                }
                guard let self, self.pending === progress, self.row?.path == row.path,
                      let drag = self.latestDrag, let image = self.preview, self.window != nil, NSEvent.pressedMouseButtons & 1 != 0 else {
                    ArchiveDrag.discard(url)
                    return
                }
                self.output = url
                self.down = nil
                self.pending = nil
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                // The session uses the start event as its anchor. Mixing it with a
                // newer screen coordinate creates a permanent offset on fast drags.
                let point = self.convert(drag.locationInWindow, from: nil)
                let frame = NSRect(x: point.x - 10, y: point.y - 24, width: image.size.width, height: image.size.height)
                item.setDraggingFrame(frame, contents: image)
                self.latestDrag = nil
                self.preview = nil
                self.beginDraggingSession(with: [item], event: drag, source: self)
            }
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            // Finder may still be copying the source after accepting the drop.
            if let output { ArchiveDrag.discard(output, after: operation.isEmpty ? 0 : 600) }
            output = nil
        }
    }
}

struct ArchiveBrowser: View {
    let paths: [String]
    let query: String
    @Binding var selection: String
    var search: Binding<String>? = nil
    var sizes: [String: Int64] = [:]
    private var english: Bool { Locale.preferredLanguages.first?.hasPrefix("en") == true }
    let write: @Sendable (String, URL, Progress) throws -> Void
    @State private var prefix = ""

    static func rows(_ paths: [String], prefix: String, query: String) -> [String] {
        let rows = paths.compactMap { path -> String? in
            if !query.isEmpty { return path.localizedCaseInsensitiveContains(query) ? path : nil }
            guard path.hasPrefix(prefix), path != prefix else { return nil }
            let tail = path.dropFirst(prefix.count)
            guard let first = tail.firstIndex(of: "/") else { return path }
            return String(path[...first])
        }
        return Set(rows).sorted { a,b in
            if a.hasSuffix("/") != b.hasSuffix("/") { return a.hasSuffix("/") }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    var body: some View {
        let writer: ArchiveDrag.Writer = self.write
        let rows = Self.rows(paths, prefix: prefix, query: query)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if prefix.isEmpty || !query.isEmpty {
                    Image(systemName: "doc.zipper").font(.system(size: 17)).foregroundStyle(.orange)
                    Text(english ? "Archive contents" : "压缩包内容").font(.headline)
                } else {
                    Button {
                        prefix = prefix.split(separator: "/").dropLast().map { String($0) + "/" }.joined()
                        selection = ""
                    } label: { Image(systemName: "chevron.left") }
                    Text(String(prefix.dropLast())).font(.headline).lineLimit(1).truncationMode(.head)
                }
                Text(english ? "\(rows.count) items" : "\(rows.count) 项").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if let search {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(english ? "Search archive" : "搜索压缩包内容", text: search)
                            .textFieldStyle(.plain).onChange(of: query) { selection = "" }
                        if !query.isEmpty {
                            Button { search.wrappedValue = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }.padding(.horizontal, 9).frame(width: 195, height: 28)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
            }.padding(.horizontal, search == nil ? 12 : 20).frame(height: search == nil ? 34 : 54)
            Divider()
            if search != nil {
                HStack {
                    Text(english ? "Name" : "名称")
                    Spacer()
                    Text(english ? "Size" : "大小")
                }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20).frame(height: 32)
                Divider()
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows, id: \.self) { path in
                        let folder = path.hasSuffix("/")
                        HStack(spacing: 9) {
                            let type: UTType = folder ? .folder : UTType(filenameExtension: (path as NSString).pathExtension) ?? .data
                            Image(nsImage: NSWorkspace.shared.icon(for: type)).resizable().scaledToFit().frame(width: 22, height: 22)
                            Text(query.isEmpty ? (path as NSString).lastPathComponent : path)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if search != nil, !folder {
                                let bytes = sizes[path] ?? -1
                                Text(bytes < 0 ? "—" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            } else if search == nil && selection == path { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                            if folder {
                                Button { prefix = path; selection = "" } label: {
                                    Image(systemName: "chevron.right").frame(width: 24, height: 28).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(!query.isEmpty)
                            }
                        }
                        .padding(.horizontal, 12).frame(height: 39)
                        .background(selection == path ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                        .overlay {
                            ArchiveDragSurface(path: path, write: writer) { count in
                                if count == 2 && folder && query.isEmpty { prefix = path; selection = "" }
                                else { selection = selection == path ? "" : path }
                            }.padding(.trailing, folder ? 36 : 0)
                        }
                        .help(path)
                    }
                }.padding(.horizontal, 8)
            }.id(prefix + query)
                .background(Color(nsColor: .textBackgroundColor))
                .overlay {
                    if rows.isEmpty && !query.isEmpty {
                        Text(english ? "No matches" : "未找到匹配项").foregroundStyle(.secondary)
                    }
                }
        }.background(Color(nsColor: .windowBackgroundColor))
    }
}
