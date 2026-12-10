import OneBoardCore
import OneBoardDesignSystem
import OneBoardTextTools
import SwiftUI
import ImageIO
import AppKit

struct CaptureBodyPreview {
    var text = ""
    var document: FoldableJSONDocument?
    var width: CGFloat = 640
    var image: CGImage?

    static func prepare(data: Data, style: String) -> Self {
        guard !Task.isCancelled else { return Self() }
        if style == "图片" {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= 8192, height <= 8192, width * height <= 16_000_000 else {
                return Self(text: "图片缺失、已截断或尺寸超过预览上限")
            }
            return Self(text: "图片缺失、已截断或尺寸超过预览上限", image: CGImageSourceCreateThumbnailAtIndex(source, 0,
                [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1024] as CFDictionary))
        }
        if style == "十六进制" {
            let array = Array(data.prefix(32768))
            let text = stride(from: 0, to: array.count, by: 16).map { offset in
                String(format: "%08X  ", offset) + array[offset..<min(offset + 16, array.count)]
                    .map { String(format: "%02X", $0) }.joined(separator: " ")
            }.joined(separator: "\n") + (data.count > 32768 ? "\n[十六进制预览前 32 KB]" : "")
            return Self(text: text)
        }
        if style == "JSON", let source = String(data: data, encoding: .utf8),
           let text = try? TextToolService.formatJSON(source), !Task.isCancelled {
            let document = FoldableJSONDocument(formattedText: text)
            let width = CGFloat(document.lines.map { $0.text.utf16.count }.max() ?? 0) * 13 + 80
            return Self(text: text, document: document, width: max(640, width))
        }
        return Self(text: CaptureFlow.text(data))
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
