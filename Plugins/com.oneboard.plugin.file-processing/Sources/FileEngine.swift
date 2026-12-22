import Foundation
import Darwin

struct FileToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct ArchiveOptions: Sendable {
    var format = "zip"
    var password = ""
    var volume = 0
    var member = ""
    var encryptedFormat: Bool { format == "zip" || format == "7z" }
}

struct RenameOptions: Sendable, Equatable {
    var pattern = "{name}-{n}"
    var find = ""
    var replacement = ""
    var regex = false
    var start = 1
    let date = Date.now.formatted(.iso8601.year().month().day())
}

enum FileEngine {
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("OneBoard-FileProcessing", isDirectory: true)

    static func makeJob(in parent: URL = root) throws -> URL {
        let url = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        return url
    }

    static func expireJobs(except active: Set<String>) {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for url in entries where UUID(uuidString: url.lastPathComponent) != nil && !active.contains(url.lastPathComponent) {
            if let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate,
               created.timeIntervalSinceNow < -86400 {
                try? fm.removeItem(at: url)
            }
        }
    }

    static func archive(_ urls: [URL], options: ArchiveOptions, in dir: URL) throws -> [URL] {
        let work = try makeJob(in: dir)
        // Only stage duplicate basenames. 7-Zip uses the last component for each input.
        let staging = try makeJob(in: work)
        defer { try? FileManager.default.removeItem(at: staging) }
        var reserved = Set(urls.map { $0.lastPathComponent.lowercased() })
        var seen = Set<String>()
        let inputs = try urls.map { url in
            try Task.checkCancellation()
            let name = url.lastPathComponent
            guard !seen.insert(name.lowercased()).inserted else { return url }
            let stem = url.hasDirectoryPath ? name : (name as NSString).deletingPathExtension
            let suffix = name.dropFirst(stem.count)
            var number = 2
            while !reserved.insert("\(stem) \(number)\(suffix)".lowercased()).inserted { number += 1 }
            let copy = staging.appendingPathComponent("\(stem) \(number)\(suffix)", isDirectory: url.hasDirectoryPath)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        }
        let items = try invoke("pack", inputs, options, in: work)
        return items.map { work.appendingPathComponent($0) }
    }

    static func contents(_ url: URL, password: String) throws -> [String] {
        let work = try makeJob()
        defer { try? FileManager.default.removeItem(at: work) }
        return try invoke("list", [url], .init(password: password), in: work)
    }

    static func extract(_ urls: [URL], options: ArchiveOptions, in dir: URL) throws -> [URL] {
        try urls.flatMap { url -> [URL] in
            let work = try makeJob(in: dir)
            let items = try invoke("extract", [url], options, in: work)
            return items.map { work.appendingPathComponent($0, isDirectory: true) }
        }
    }

    static func exportMember(_ path: String, from source: URL, password: String, into root: URL) throws {
        let parts = path.split(separator: "/")
        guard let name = parts.last, !path.hasPrefix("/"), !parts.contains(".."), !parts.contains(".") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let work = try makeJob()
        defer { try? FileManager.default.removeItem(at: work) }
        guard let base = try extract([source], options: .init(password: password, member: path), in: work).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let normal = base.appendingPathComponent(parts.joined(separator: "/"))
        // The engine flattens a single enclosing folder matching the archive basename.
        let candidate = FileManager.default.fileExists(atPath: normal.path) ? normal :
            base.appendingPathComponent(parts.dropFirst().joined(separator: "/"))
        try FileManager.default.moveItem(at: candidate, to: root.appendingPathComponent(String(name)))
    }

    static func names(_ urls: [URL], _ rename: RenameOptions) throws -> [String] {
        let work = try makeJob()
        defer { try? FileManager.default.removeItem(at: work) }
        return try invoke("rename", urls, .init(), rename, in: work)
    }

    static func renameCopies(_ urls: [URL], _ names: [String], in dir: URL) throws -> [URL] {
        guard urls.count == names.count else { throw StagedBatchError.noSupportedFiles }
        return try zip(urls, names).map { url, name in
            try Task.checkCancellation()
            try validateComponent(name)
            let target = dir.appendingPathComponent(name, isDirectory: url.hasDirectoryPath)
            try validateOutput(dir, for: url)
            try FileManager.default.copyItem(at: url, to: target)
            return target
        }
    }

    private static func validateComponent(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw FileToolError(L10n.tr("文件名重复或无效，请调整名称"))
        }
    }

    private static func validateOutput(_ directory: URL, for source: URL) throws {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL.path
        let input = source.resolvingSymlinksInPath().standardizedFileURL.path
        guard input != "/", root != input, !root.hasPrefix(input + "/") else {
            throw FileToolError(L10n.tr("请选择其他输出位置"))
        }
    }

    static func save(_ urls: [URL], in dir: URL, singleName: String? = nil) throws -> [URL] {
        let fm = FileManager.default
        guard !urls.isEmpty else { return [] }
        if let singleName { try validateComponent(singleName) }
        for url in urls { try validateOutput(dir, for: url) }
        // A split set must keep a common prefix, even if only a later volume already exists.
        var names = [URL: String]()
        if singleName == nil, urls.count > 1 {
            let parts = urls.filter { url in
                let ext = url.pathExtension
                return !url.hasDirectoryPath && ext.count >= 3 && ext.allSatisfy(\.isNumber)
                    && ["zip", "7z"].contains(url.deletingPathExtension().pathExtension.lowercased())
            }
            let groups = Dictionary(grouping: parts) { $0.deletingPathExtension() }
            var reserved = Set<String>()
            for prefix in groups.keys.sorted(by: { $0.path < $1.path }) {
                guard let group = groups[prefix], group.count > 1 else { continue }
                let stem = prefix.deletingPathExtension().lastPathComponent
                var number = 1
                while true {
                    try Task.checkCancellation()
                    let label = number == 1 ? stem : "\(stem) \(number)"
                    let candidates = group.map { "\(label).\(prefix.pathExtension).\($0.pathExtension)" }
                    if !candidates.contains(where: {
                        reserved.contains($0.lowercased()) || fm.fileExists(atPath: dir.appendingPathComponent($0).path)
                    }) {
                        for (url, name) in zip(group, candidates) {
                            names[url] = name
                            reserved.insert(name.lowercased())
                        }
                        break
                    }
                    number += 1
                }
            }
        }
        // Copy into a private sibling first. A bad or cancelled input must not
        // leave earlier results (especially part of a split archive) on display.
        let staging = dir.appendingPathComponent(".oneboard-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let copies = try urls.map { url in
            try Task.checkCancellation()
            let name = singleName ?? names[url] ?? url.lastPathComponent
            try validateComponent(name)
            let base = url.hasDirectoryPath ? name : (name as NSString).deletingPathExtension
            let ext = String(name.dropFirst(base.count))
            var destination = dir.appendingPathComponent(name, isDirectory: url.hasDirectoryPath)
            var number = 2
            while names[url] == nil && (fm.fileExists(atPath: destination.path) ||
                    fm.fileExists(atPath: staging.appendingPathComponent(destination.lastPathComponent).path)) {
                destination = dir.appendingPathComponent("\(base) \(number)\(ext)", isDirectory: url.hasDirectoryPath)
                number += 1
            }
            let temporary = staging.appendingPathComponent(destination.lastPathComponent, isDirectory: url.hasDirectoryPath)
            try fm.copyItem(at: url, to: temporary)
            return (temporary, destination)
        }
        try Task.checkCancellation()
        // Commit only complete files. A concurrent user-created destination wins.
        for (_, destination) in copies where fm.fileExists(atPath: destination.path) {
            throw CocoaError(.fileWriteFileExists)
        }
        for (temporary, destination) in copies {
            try fm.moveItem(at: temporary, to: destination)
        }
        return copies.map(\.1)
    }

    private struct Reply: Decodable {
        let items: [String]?
        let error: String?
    }

    // Worker writes only bounded JSON to the private job directory. Passwords stay off disk and argv.
    private static func invoke(_ action: String, _ urls: [URL], _ options: ArchiveOptions,
                               _ rename: RenameOptions = .init(), in dir: URL) throws -> [String] {
        try Task.checkCancellation()
        let input: [String: Any] = [
            "action": action, "paths": urls.map(\.path), "format": options.format,
            "password": options.encryptedFormat ? options.password : "",
            "volume": options.encryptedFormat ? options.volume : 0, "member": options.member,
            "pattern": rename.pattern, "find": rename.find, "replacement": rename.replacement,
            "regex": rename.regex, "start": rename.start, "date": rename.date
        ]
        let data = try JSONSerialization.data(withJSONObject: input)
        guard data.count < 2 << 20 else { throw FileToolError(L10n.tr("所选内容过多，请分批处理")) }
        let process = Process()
        process.executableURL = Bundle(for: OneBoardFileProcessingPluginEntry.self)
            .executableURL?.deletingLastPathComponent().appendingPathComponent("oneboard-files")
        let pipe = Pipe()
        process.currentDirectoryURL = dir
        process.standardInput = pipe
        let report = dir.appendingPathComponent("reply.json")
        try Data().write(to: report, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: report)
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: report)
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("inner.tar"))
        }
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        let writer = pipe.fileHandleForWriting
        defer { try? writer.close() }
        try writer.write(contentsOf: data)
        try writer.close()
        let deadline = DispatchTime.now() + 1800
        while done.wait(timeout: .now() + 0.1) == .timedOut {
            if Task.isCancelled || DispatchTime.now() > deadline {
                let pid = process.processIdentifier
                if pid > 1 && process.isRunning {
                    if getpgid(pid) == pid { killpg(pid, SIGKILL) } else { process.terminate() }
                }
                _ = done.wait(timeout: .now() + 2)
                try Task.checkCancellation()
                throw FileToolError(L10n.tr("处理超时，请分批重试"))
            }
        }
        guard process.terminationStatus == 0, try handle.offset() < 16 << 20 else {
            throw FileToolError(L10n.tr("文件处理引擎异常退出"))
        }
        let reply = try JSONDecoder().decode(Reply.self, from: Data(contentsOf: report))
        if let items = reply.items { return items }
        switch reply.error {
        case "name": throw FileToolError(L10n.tr("文件名重复或无效，请调整名称"))
        case "pattern": throw FileToolError(L10n.tr("正则表达式无效"))
        case "unsafe": throw FileToolError(L10n.tr("压缩包内有不安全的路径、链接或重复文件名"))
        case "limit": throw FileToolError(L10n.tr("压缩包超出处理上限（1 万项或 32 GB）"))
        case "io": throw FileToolError(L10n.tr("无法写入文件，请检查磁盘空间和权限"))
        case "options": throw FileToolError(L10n.tr("请检查格式、密码和分卷设置"))
        default: throw FileToolError(L10n.tr("无法处理压缩包，请检查密码、文件格式和分卷是否齐全"))
        }
    }
}
