import AppKit
import AVFoundation
import PDFKit
import ImageIO
import UniformTypeIdentifiers

/// Run with the plugin sources and a short audio + video fixture.
@main
struct FileProcessingRegression {
    static func main() async throws {
        _ = NSApplication.shared
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        try await Task.detached(priority: .utility) {
            let dir = try FileEngine.makeJob()
            defer { try? FileManager.default.removeItem(at: dir) }
            let image = dir.appendingPathComponent("样本.jpg")
            let ctx = CGContext(data: nil, width: 128, height: 80, bitsPerComponent: 8, bytesPerRow: 512,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.setFillColor(CGColor(red: 1, green: 0.3, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 128, height: 80))
            let writer = CGImageDestinationCreateWithURL(image as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
            let attrs: [CFString:Any] = [
                kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.0, kCGImagePropertyGPSLatitudeRef: "N"],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "fixture"]
            ]
            CGImageDestinationAddImage(writer, ctx.makeImage()!, attrs as CFDictionary)
            precondition(CGImageDestinationFinalize(writer))
            func hasGPS(_ url: URL) -> Bool {
                let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
                let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as! [CFString:Any]
                return props[kCGImagePropertyGPSDictionary] != nil
            }
            precondition(hasGPS(image))
            for format in StagedImageFormat.allCases {
                let (files,_) = try await FileJob.convert(format).execute([image], in: dir)
                let src = CGImageSourceCreateWithURL(files[0] as CFURL, nil)!
                precondition(CGImageSourceGetType(src) as String? == format.utType.identifier)
            }
            let (clean,_) = try await FileJob.privacy.execute([image], in: dir)
            precondition(hasGPS(image) && !hasGPS(clean[0]))
            let (merged,_) = try await FileJob.merge.execute([image,clean[0]], in: dir)
            let doc = PDFDocument(url: merged[0])!
            precondition(doc.pageCount == 2)
            doc.documentAttributes = [PDFDocumentAttribute.authorAttribute: "fixture"]
            let tagged = dir.appendingPathComponent("tagged.pdf")
            precondition(doc.write(to: tagged))
            let (cleanPDF,_) = try await FileJob.privacy.execute([tagged], in: dir)
            let cleaned = PDFDocument(url: cleanPDF[0])!
            precondition(cleaned.pageCount == 2 && cleaned.documentAttributes?[PDFDocumentAttribute.authorAttribute] == nil)
            for action in [MediaTools.PDFAction.split,.png] {
                let (parts,_) = try await FileJob.pdf(action).execute(merged, in: FileEngine.makeJob(in: dir))
                let pages = try FileManager.default.contentsOfDirectory(atPath: parts[0].path)
                precondition(pages.count == 2)
            }
            let (compressed,_) = try await FileJob.compress(.balanced).execute([image,tagged],in: dir)
            precondition(compressed.count == 2)
            for action in [FileJob.audio,.video(.mp4),.video(.trim(.init(startSeconds: 0.1,endSeconds: 1))),
                           .video(.gif), .privacy,.compress(.balanced)] {
                let (files,_) = try await action.execute([source], in: dir)
                let output = files[0]
                let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize!
                precondition(size > 0)
                if case .privacy = action {
                    let metadata = try await AVURLAsset(url: output).load(.metadata)
                    for item in metadata {
                        let value = try? await item.load(.stringValue)
                        precondition(value != "fixture-owner")
                    }
                }
            }
            let setDir = try FileEngine.makeJob(in: dir)
            let parts = ["data.zip.001", "data.zip.002"].map { setDir.appendingPathComponent($0) }
            for part in parts { try Data([1]).write(to: part) }
            let occupied = dir.appendingPathComponent("data.zip.002")
            try Data([2]).write(to: occupied)
            let savedParts = try FileEngine.save(parts, in: dir)
            precondition(savedParts.map(\.lastPathComponent) == ["data 2.zip.001", "data 2.zip.002"])
            let original = try Data(contentsOf: occupied)
            precondition(original == Data([2]))
            if CommandLine.arguments.contains("--with-worker") {
                let other = setDir.appendingPathComponent("样本.jpg")
                try Data([3]).write(to: other)
                let packed = try FileEngine.archive([image, other], options: .init(), in: dir)
                let unpacked = try FileEngine.extract(packed, options: .init(), in: dir)
                let duplicate = try Data(contentsOf: unpacked[0].appendingPathComponent("样本 2.jpg"))
                precondition(hasGPS(unpacked[0].appendingPathComponent("样本.jpg")) && duplicate == Data([3]))
            }
            let saved = try FileEngine.save([image,image], in: dir)
            precondition(saved[0] != saved[1] && saved[0] != image && hasGPS(image))
            let (renamed,_) = try await FileJob.rename(["新文件.jpg"]).execute([image], in: dir)
            precondition(hasGPS(renamed[0]) && hasGPS(image))
        }.value
    }
}
