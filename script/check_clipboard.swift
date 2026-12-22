import AppKit

/// Isolated AppKit probe. Never read the user's general pasteboard or dispatch keystrokes.
@main
enum ClipboardProbe {
    @MainActor static func main() {
        typealias Mapper = PasteboardTypeMapper
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("图片 #1.jpg")
        let wechat = "com.tencent.xinWeChat"
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                                      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for (format, type) in [(NSBitmapImageRep.FileType.jpeg, Mapper.jpeg), (.png, .png), (.tiff, .tiff)] {
            let data = bitmap.representation(using: format, properties: [:])!
            let mixed = Mapper.fileItem(for: url)
            mixed.setData(data, forType: type)
            board.clearContents()
            precondition(board.writeObjects([mixed]))
            let items = board.pasteboardItems!
            precondition(Mapper.preferredImage(in: items, source: wechat) == data)
            precondition(Mapper.imageType(for: data) == type)
            precondition(Mapper.preferredImage(in: items, source: "com.apple.finder") == nil)
            precondition(Mapper.inferContentType(from: items[0]) == .fileURL)
            precondition(Mapper.preferredImage(in: items + [Mapper.fileItem(for: url)], source: wechat) == nil)
            let image = NSPasteboardItem()
            image.setData(data, forType: type)
            precondition(Mapper.preferredImage(in: [Mapper.fileItem(for: url), image], source: wechat) == data)
            precondition(Mapper.inferContentType(from: image) == .image)
            for ext in ["mp4", "mov", "m4a", "pdf", "docx", "zip"] {
                let original = url.deletingPathExtension().appendingPathExtension(ext)
                let attachment = Mapper.fileItem(for: original)
                attachment.setData(data, forType: type)
                for source in [wechat, "com.apple.finder", "org.example.app"] {
                    precondition(Mapper.preferredImage(in: [attachment], source: source) == nil)
                    precondition(Mapper.preferredImage(in: [image, attachment], source: source) == nil)
                }
                precondition(Mapper.inferContentType(from: attachment) == .fileURL)
                precondition(Mapper.readRawData(from: attachment, contentType: .fileURL) == Data(original.path.utf8))
            }
            let contents = NSPasteboardItem()
            contents.setData(Data("invalid".utf8), forType: type)
            precondition(Mapper.preferredImage(in: [contents], source: wechat) == nil)
        }
        let file = Mapper.fileItem(for: url)
        precondition(Mapper.preferredImage(in: [file], source: wechat) == nil)
        board.clearContents()
        board.setString(url.path, forType: .string)
        board.setString(url.absoluteString, forType: .fileURL)
        board.writeObjects([url as NSURL])
        let oldCount = board.pasteboardItems?.count ?? 0
        board.clearContents()
        precondition(board.writeObjects([file]))
        precondition(board.pasteboardItems?.count == 1)
        precondition(board.string(forType: .string) == url.path)
        precondition(board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] == [url])
        print("Mixed image formats OK. File items before: \(oldCount), after: 1. URL and path OK.")
    }
}
