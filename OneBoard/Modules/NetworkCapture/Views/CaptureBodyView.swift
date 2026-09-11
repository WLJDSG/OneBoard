import SwiftUI
import ImageIO
import AppKit

struct CaptureBodyView: View, Equatable {
    let data: Data
    let style: String
    @State private var formatted = ""
    @State private var image: NSImage?
    @State private var validJSON = false
    private struct PreviewIdentity: Equatable {
        let data: Data
        let style: String
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.data == rhs.data && lhs.style == rhs.style
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if style == "图片" {
                if let image {
                    GeometryReader { geometry in
                        Image(nsImage: image).resizable().scaledToFit()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }.padding(12)
                } else {
                    Text("图片缺失、已截断或尺寸超过预览上限").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if style == "JSON" && validJSON {
                CaptureJSONView(source: formatted, onEnlarge: {
                    CaptureJSONWindowController.shared.open(source: formatted)
                })
            } else {
                CapturePreviewTextView(text: formatted)
            }
        }.task(id: PreviewIdentity(data: data, style: style)) {
            let bytes = data, mode = style
            formatted = "正在准备预览…"
            validJSON = false
            let result = await Task.detached(priority: .userInitiated) { () -> (String, Bool) in
                if mode == "十六进制" {
                    let array = Array(bytes.prefix(32768))
                    let output = stride(from: 0, to: array.count, by: 16).map { offset in
                        String(format: "%08X  ", offset) + array[offset..<min(offset+16,array.count)].map { String(format: "%02X", $0) }.joined(separator: " ")
                    }.joined(separator: "\n") + (bytes.count > 32768 ? "\n[十六进制预览前 32 KB]" : "")
                    return (output, false)
                }
                if mode == "JSON", let source = String(data: bytes, encoding: .utf8),
                   let output = try? TextToolService.formatJSON(source) {
                    return (output, true)
                }
                return (CaptureFlow.text(bytes), false)
            }.value
            guard !Task.isCancelled else { return }; formatted = result.0; validJSON = result.1
            if mode == "图片" {
                let thumbnail = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                    guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                          let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
                          width > 0, height > 0, width <= 8192, height <= 8192, width * height <= 16_000_000 else { return nil }
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1024] as CFDictionary)
                }.value
                guard !Task.isCancelled else { return }
                image = thumbnail.map { NSImage(cgImage: $0, size: .zero) }
            }
        }
    }
}

/// A bounded native viewport keeps large bodies out of SwiftUI text layout.
struct CapturePreviewTextView: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSScrollView {
        Self.makeScrollView()
    }
    static func makeScrollView() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 320))
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.textColor = .labelColor
        view.textContainerInset = NSSize(width: 16, height: 12)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = true
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = view.maxSize
        view.layoutManager?.allowsNonContiguousLayout = true
        scroll.documentView = view
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
        view.setSelectedRange(NSRange(location: 0, length: 0))
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}
