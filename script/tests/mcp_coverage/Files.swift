import AppKit
import AVFoundation
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["files": media, "archives": archives]

    private static func media(_ c: Checks) async throws {
        let fm = FileManager.default
        let root = FileEngine.root.standardizedFileURL
        try c.require(root.path.hasPrefix(c.home.path + "/"), "jobs_private")
        let dir = try FileEngine.makeJob()
        let image = dir.appendingPathComponent("输入.jpg")
        let context = CGContext(data: nil, width: 128, height: 80, bitsPerComponent: 8, bytesPerRow: 512,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0.3, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 80))
        let dest = CGImageDestinationCreateWithURL(image as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let attributes: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.0, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "fixture"]
        ]
        CGImageDestinationAddImage(dest, context.makeImage()!, attributes as CFDictionary)
        try c.require(CGImageDestinationFinalize(dest), "sample_image")
        func gps(_ url: URL) -> Bool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
            return properties[kCGImagePropertyGPSDictionary] != nil
        }
        let model = FileProcessingModel.shared
        for format in StagedImageFormat.allCases {
            model.process(.convert(format), [image])
            try c.require(model.isBatchProcessing, "processing")
            await model.finishPendingPreview()
            guard let result = model.processingOutputs.first, let source = CGImageSourceCreateWithURL(result.url as CFURL, nil),
                  let pixels = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure("IMAGE") }
            try c.require(!model.isBatchProcessing && model.stagingError == nil && result.byteCount > 0 &&
                          result.url.path.hasPrefix(root.path + "/") && model.batchStatusText != nil, "image_result")
            try c.require(CGImageSourceGetType(source) as String? == format.utType.identifier &&
                          pixels.width == 128 && pixels.height == 80, "image_formats")
        }
        let rendered = model.processingOutputs.map(\.url)
        model.clearProcessingOutputs()
        await model.finishPendingPreview()
        try c.require(rendered.count == 4 && model.processingOutputs.isEmpty &&
                      rendered.allSatisfy { !fm.fileExists(atPath: $0.path) } && gps(image), "clear_jobs")
        let (clean, _) = try await FileJob.privacy.execute([image], in: dir)
        try c.require(gps(image) && !gps(clean[0]) && NSImage(contentsOf: clean[0]) != nil, "clean_image")
        let (merged, _) = try await FileJob.merge.execute([image, clean[0]], in: dir)
        guard let pdf = PDFDocument(url: merged[0]) else { throw Failure("PDF") }
        pdf.documentAttributes = [PDFDocumentAttribute.authorAttribute: "fixture"]
        let tagged = dir.appendingPathComponent("tag.pdf")
        try c.require(pdf.pageCount == 2 && pdf.write(to: tagged), "pdf_merge")
        let (redacted, _) = try await FileJob.privacy.execute([tagged], in: dir)
        let stripped = PDFDocument(url: redacted[0])
        try c.require(stripped?.pageCount == 2 &&
                      stripped?.documentAttributes?[PDFDocumentAttribute.authorAttribute] == nil, "clean_pdf")
        for operation in [MediaTools.PDFAction.split, .png] {
            let (parts, _) = try await FileJob.pdf(operation).execute(merged, in: FileEngine.makeJob(in: dir))
            let files = try fm.contentsOfDirectory(at: parts[0], includingPropertiesForKeys: nil)
            try c.require(files.count == 2 && files.allSatisfy {
                $0.pathExtension == "png" ? NSImage(contentsOf: $0) != nil : PDFDocument(url: $0)?.pageCount == 1
            }, "pdf_pages")
        }
        let (smaller, _) = try await FileJob.compress(.balanced).execute([image, tagged], in: dir)
        try c.require(smaller.count == 2 && smaller.allSatisfy {
            $0.path.hasPrefix(dir.path + "/") && fm.fileExists(atPath: $0.path)
        }, "mixed_compress")
        let source = c.home.appendingPathComponent("source.mp4")
        let original = try Data(contentsOf: source)
        for action in [FileJob.audio, .video(.mp4), .video(.trim(.init(startSeconds: 0.1, endSeconds: 1))),
                       .video(.gif), .privacy, .compress(.balanced)] {
            let (files, _) = try await action.execute([source], in: FileEngine.makeJob(in: dir))
            let file = files[0]
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            try c.require(size > 0 && file.path.hasPrefix(dir.path + "/"), "media_export")
            if case .video(.gif) = action {
                guard let gif = CGImageSourceCreateWithURL(file as CFURL, nil) else { throw Failure("GIF") }
                try c.require(CGImageSourceGetCount(gif) > 1, "gif_frames")
                continue
            }
            let asset = AVURLAsset(url: file)
            let duration = try await asset.load(.duration).seconds
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let video = try await asset.loadTracks(withMediaType: .video)
            if case .audio = action {
                try c.require(video.isEmpty && audio.count == 1 && duration > 1.9, "audio_track")
            } else {
                try c.require(video.count == 1 && duration > 0, "video_track")
                if case .video(.trim) = action { try c.require((0.8...1.1).contains(duration), "trim_duration") }
            }
            if case .privacy = action {
                func tagged(_ url: URL) async throws -> Bool {
                    let entries = try await AVURLAsset(url: url).load(.metadata)
                    for tag in entries where (try? await tag.load(.stringValue)) == "fixture-owner" { return true }
                    return false
                }
                let before = try await tagged(source), after = try await tagged(file)
                try c.require(before && !after, "clean_media")
            }
        }
        let jobs = try fm.contentsOfDirectory(atPath: root.path)
        model.process(.video(.gif), [source])
        try c.require(model.isBatchProcessing, "video_started")
        model.process(.video(.mp4), [source])
        try c.require(model.stagingError != nil, "busy")
        model.cancel()
        await model.finishPendingPreview()
        let remaining = try fm.contentsOfDirectory(atPath: root.path)
        try c.require(!model.isBatchProcessing && model.processingOutputs.isEmpty && Set(jobs) == Set(remaining),
                      "media_cancel")
        try c.require(try Data(contentsOf: source) == original, "source_unchanged")
    }

    private static func archives(_ c: Checks) async throws {
        let fm = FileManager.default
        let home = c.home
        let src = home.appendingPathComponent("plain.txt")
        let dest = try FileEngine.makeJob()
        try c.require(dest.path.hasPrefix(home.path + "/"), "archive_root")
        let second = dest.appendingPathComponent("plain.txt")
        try Data("other".utf8).write(to: second)
        let result = try await Task.detached(priority: .utility) {
            var formats = 0
            func operation<T>(_ stage: String, _ action: () throws -> T) throws -> T {
                do { return try action() }
                catch let error as FileToolError {
                    let code = ["超时", "退出", "不安全", "上限", "密码", "空间", "文件名"].firstIndex(where: error.message.contains)
                    throw Failure("ARCHIVE_" + stage, ["step": formats, "line": code ?? -1])
                } catch { throw Failure("IO_" + stage, ["step": formats, "line": (error as NSError).code]) }
            }
            for format in ["zip", "7z", "tar", "tar.xz", "tar.gz", "tar.bz2", "tar.zst"] {
                let files = try operation("PACK") { try FileEngine.archive([src, second], options: .init(format: format), in: dest) }
                let names = try operation("LIST") { try FileEngine.contents(files[0], password: "") }
                let unpacked = try operation("UNPACK") { try FileEngine.extract(files, options: .init(), in: dest)[0] }
                guard unpacked.path.hasPrefix(dest.path + "/"),
                      names.contains("plain 2.txt"), names.contains("plain.txt"),
                      try Data(contentsOf: unpacked.appendingPathComponent("plain.txt")) == Data("same".utf8),
                      try Data(contentsOf: unpacked.appendingPathComponent("plain 2.txt")) == Data("other".utf8)
                else { throw Failure("ARCHIVE_CONTENT") }
                formats += 1
            }
            let names = try operation("NAMES") { try FileEngine.names([src, second], RenameOptions(pattern: "{name}-{n}", start: 3)) }
            let copies = try operation("RENAME") { try FileEngine.renameCopies([src, second], names, in: dest) }
            let invalid = try? FileEngine.names([src, second], RenameOptions(pattern: "same"))
            return (formats, copies, invalid == nil)
        }.value
        try c.require(result.0 == 7, "archive_formats")
        try c.require(result.1.map(\.lastPathComponent) == ["plain-003.txt", "plain-004.txt"] && result.2, "rename")
        for (name, key) in [("broken", "broken_archive"), ("many", "archive_limit"), ("outside", "unsafe_member")] {
            let url = home.appendingPathComponent(name + ".zip")
            let refused = await Task.detached(priority: .utility) {
                do { _ = try FileEngine.extract([url], options: .init(), in: dest) }
                catch let e as FileToolError { return e.message }
                catch {}
                return ""
            }.value
            let reason = name == "many" ? "上限" : (name == "outside" ? "不安全" : "压缩包")
            try c.require(refused.contains(reason), key)
        }
        let descendants = fm.enumerator(atPath: dest.path)?.allObjects as? [String] ?? []
        try c.require(!descendants.contains { $0.hasSuffix("/outside.txt") || $0.hasSuffix("reply.json") }, "no_outside")
        let split = ["set.zip.001", "set.zip.002"].map { home.appendingPathComponent($0) }
        for part in split { try Data([1]).write(to: part) }
        let used = dest.appendingPathComponent("set.zip.002")
        try Data([2]).write(to: used)
        let saved = try FileEngine.save(split, in: dest)
        let actual = try Data(contentsOf: used)
        try c.require(actual == Data([2]) && saved.map(\.lastPathComponent) == ["set 2.zip.001", "set 2.zip.002"], "split_set")
        let symlink = dest.appendingPathComponent("link")
        try fm.createSymbolicLink(at: symlink, withDestinationURL: src)
        try c.require((try? ProcessingInput(symlink)) == nil, "link_denied")
        let target = try FileEngine.makeJob()
        let attempt = try? FileEngine.save([src, home.appendingPathComponent("missing")], in: target)
        let after = try fm.contentsOfDirectory(atPath: target.path)
        try c.require(attempt == nil && after.isEmpty && fm.fileExists(atPath: src.path), "no_partial_save")
        let invalid = try? FileEngine.renameCopies([src], ["../outside.txt"], in: target)
        let invalidSave = try? FileEngine.save([src], in: target, singleName: "../also-outside.txt")
        try c.require(invalid == nil && invalidSave == nil, "invalid_name")
    }
}

