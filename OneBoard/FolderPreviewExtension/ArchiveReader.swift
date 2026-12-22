import Foundation

/// Quick Look cannot launch the application’s processing helper. Stream only the requested subtree.
enum SpaceArchiveReader {
    static let extensions = Set(["zip", "7z", "rar", "tar", "tgz", "tbz", "tbz2", "txz", "gz", "bz2", "xz"])
    static func read(_ url: URL, password: String, member: String? = nil, into root: URL? = nil,
                     recordSize: (String, Int64) -> Void = { _, _ in },
                     cancelled: () -> Bool = { Task.isCancelled }) throws -> [String] {
        let invalid = CocoaError(.fileReadCorruptFile)
        guard let reader = archive_read_new() else { throw invalid }
        defer { archive_read_free(reader) }
        archive_read_support_format_all(reader)
        archive_read_support_filter_gzip(reader)
        archive_read_support_filter_bzip2(reader)
        archive_read_support_filter_xz(reader)
        if !password.isEmpty { archive_read_add_passphrase(reader, password) }
        guard archive_read_open_filename(reader, url.path, 65536) == 0 else { throw invalid }
        var names = [String]()
        var header: OpaquePointer?
        var bytesLeft = 512 * 1024 * 1024
        var buffer = [UInt8](repeating: 0, count: 65536)
        var pathBudget = 2_000_000
        var found = false
        let requested = member?.split(separator: "/").joined(separator: "/")
        guard requested != "", (member == nil) == (root == nil) else { throw invalid }
        for _ in 0...10000 {
            if cancelled() { throw CancellationError() }
            let status = archive_read_next_header(reader, &header)
            if status == 1 {
                guard requested == nil || found else { throw invalid }
                return names
            }
            guard status == 0, let header,
                  let ptr = archive_entry_pathname_utf8(header), let path = String(validatingUTF8: ptr),
                  !path.hasPrefix("/"), !path.contains("\\"), path.utf8.count <= 4096 else { throw invalid }
            let parts = path.split(separator: "/").filter { $0 != "." }
            guard !parts.contains(".."), parts.count <= 64 else { throw invalid }
            let kind = archive_entry_filetype(header)
            let folder = kind == S_IFDIR
            guard !parts.isEmpty, folder || kind == S_IFREG, archive_entry_hardlink(header) == nil,
                  archive_entry_symlink(header) == nil, parts.first != "__MACOSX" else { continue }
            let name = parts.joined(separator: "/")
            pathBudget -= name.utf8.count
            guard pathBudget >= 0 else { throw invalid }
            if !folder { recordSize(name, archive_entry_size(header)) }
            names.append(name + (folder ? "/" : ""))
            guard let requested, let root, name == requested || name.hasPrefix(requested + "/") else { continue }
            let relative = parts.dropFirst(requested.split(separator: "/").count - 1).joined(separator: "/")
            let out = root.appendingPathComponent(relative, isDirectory: folder)
            guard out.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else { throw invalid }
            try FileManager.default.createDirectory(at: folder ? out : out.deletingLastPathComponent(), withIntermediateDirectories: true)
            found = true
            if folder { continue }
            guard archive_entry_size(header) <= bytesLeft else { throw invalid }
            try Data().write(to: out, options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: out)
            defer { try? handle.close() }
            while true {
                if cancelled() { throw CancellationError() }
                let n = buffer.withUnsafeMutableBytes { archive_read_data(reader, $0.baseAddress, $0.count) }
                if n == 0 { break }
                guard n > 0, n <= bytesLeft else { throw invalid }
                bytesLeft -= n
                try handle.write(contentsOf: Data(buffer.prefix(n)))
            }
        }
        throw invalid
    }
}

import SwiftUI

struct SpaceArchivePreview: View {
    let url: URL
    @State private var paths = [String]()
    @State private var sizes: [String: Int64] = [:]
    @State private var selection = ""
    @State private var query = ""
    @State private var password = ""
    @State private var attempt = 0
    @State private var error = false
    @State private var loading = true
    private let english = Locale.preferredLanguages.first?.hasPrefix("en") == true

    var body: some View {
        VStack(spacing: 0) {
            if loading { ProgressView().frame(maxHeight: .infinity) }
            else if error {
                VStack(spacing: 12) {
                    Text(english ? "Cannot read archive. If encrypted, enter the password." : "无法读取压缩包。如果已加密，请输入密码。")
                    SecureField(english ? "Password" : "压缩包密码", text: $password)
                        .frame(width: 240).onSubmit { attempt += 1 }
                    Button(english ? "Retry" : "重试") { attempt += 1 }
                }.frame(maxHeight: .infinity)
            } else {
                let file = url, pass = password
                ArchiveBrowser(paths: paths, query: query, selection: $selection, search: $query, sizes: sizes) { path, dir, progress in
                    let scoped = file.startAccessingSecurityScopedResource()
                    defer { if scoped { file.stopAccessingSecurityScopedResource() } }
                    _ = try SpaceArchiveReader.read(file, password: pass, member: path, into: dir, cancelled: { progress.isCancelled })
                }
                Divider()
                Text(paths.isEmpty ? (english ? "Empty archive" : "压缩包为空") :
                     (english ? "Drag to the desktop or Finder to extract" : "拖到桌面或访达即可解压"))
                    .font(.callout).foregroundStyle(.secondary).frame(height: 32)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
        .task(id: attempt) {
            loading = true
            let file = url, pass = password
            let task = Task.detached(priority: .userInitiated) {
                var bytes: [String: Int64] = [:]
                let names = try SpaceArchiveReader.read(file, password: pass, recordSize: { bytes[$0] = $1 })
                return (names, bytes)
            }
            let result = await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let result): paths = result.0; sizes = result.1; error = false
            case .failure: error = true
            }
            loading = false
        }
    }
}
