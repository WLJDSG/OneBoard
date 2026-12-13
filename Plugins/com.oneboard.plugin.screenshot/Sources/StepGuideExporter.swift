import AppKit
import Foundation
import PDFKit

/// 操作步骤多格式导出器：支持 Markdown + 图片目录包，以及纯原生 PDFKit 图文分页 PDF。
enum StepGuideExporter {
    /// 生成 Markdown 正文（纯函数，便于单测）。
    static func buildMarkdown(title: String, steps: [CapturedGuideStep], assetFolderName: String = "assets") -> String {
        var lines: [String] = ["# \(title)", ""]
        for (offset, step) in steps.enumerated() {
            let num = offset + 1
            let fileName = String(format: "step_%02d.png", num)
            lines.append("## \(num). \(step.title)")
            lines.append("")
            if !step.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append(step.detail)
                lines.append("")
            }
            lines.append("![步骤 \(num)](\(assetFolderName)/\(fileName))")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// 导出 Markdown + assets 图片目录到目标文件夹。
    static func exportMarkdownBundle(
        title: String,
        steps: [CapturedGuideStep],
        destinationDirectory: URL
    ) throws -> URL {
        let fm = FileManager.default
        let assetsDir = destinationDirectory.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        for (offset, rawStep) in steps.enumerated() {
            var step = rawStep
            step.index = offset + 1
            let fileName = String(format: "step_%02d.png", step.index)
            let imageURL = assetsDir.appendingPathComponent(fileName)
            let rendered = StepGuideRecorder.renderAnnotatedImage(for: step)
            if let tiff = rendered?.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: imageURL, options: .atomic)
            } else {
                try step.originalPNGData.write(to: imageURL, options: .atomic)
            }
        }

        let markdown = buildMarkdown(title: title, steps: steps)
        let mdURL = destinationDirectory.appendingPathComponent("guide.md")
        try markdown.write(to: mdURL, atomically: true, encoding: .utf8)
        return mdURL
    }

    /// 使用原生 PDFKit 将步骤标题、说明与标注截图排版为 A4 图文 PDF。
    static func exportPDF(
        title: String,
        steps: [CapturedGuideStep],
        outputURL: URL
    ) throws -> URL {
        let document = PDFDocument()
        let pageSize = NSSize(width: 595, height: 842) // A4 pt

        for (offset, rawStep) in steps.enumerated() {
            var step = rawStep
            step.index = offset + 1
            let image = NSImage(size: pageSize)
            image.lockFocus()
            NSColor.white.setFill()
            NSRect(origin: .zero, size: pageSize).fill()

            let margin: CGFloat = 42
            var cursorY = pageSize.height - margin

            if offset == 0 {
                let docTitle = NSAttributedString(
                    string: title,
                    attributes: [
                        .font: NSFont.boldSystemFont(ofSize: 20),
                        .foregroundColor: NSColor.black,
                    ]
                )
                docTitle.draw(at: NSPoint(x: margin, y: cursorY - 24))
                cursorY -= 44
            }

            let stepHeading = NSAttributedString(
                string: "\(step.index). \(step.title)",
                attributes: [
                    .font: NSFont.boldSystemFont(ofSize: 15),
                    .foregroundColor: NSColor.black,
                ]
            )
            stepHeading.draw(at: NSPoint(x: margin, y: cursorY - 20))
            cursorY -= 30

            let detailText = NSAttributedString(
                string: step.detail,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12),
                    .foregroundColor: NSColor.darkGray,
                ]
            )
            let detailRect = NSRect(x: margin, y: cursorY - 46, width: pageSize.width - margin * 2, height: 42)
            detailText.draw(in: detailRect)
            cursorY -= 56

            if let annotated = StepGuideRecorder.renderAnnotatedImage(for: step) {
                let availWidth = pageSize.width - margin * 2
                let availHeight = max(120, cursorY - margin)
                let scale = min(availWidth / max(1, annotated.size.width), availHeight / max(1, annotated.size.height), 1.0)
                let drawSize = NSSize(width: annotated.size.width * scale, height: annotated.size.height * scale)
                let drawRect = NSRect(
                    x: margin + (availWidth - drawSize.width) / 2,
                    y: cursorY - drawSize.height,
                    width: drawSize.width,
                    height: drawSize.height
                )
                annotated.draw(in: drawRect)
                NSColor.lightGray.withAlphaComponent(0.5).setStroke()
                NSBezierPath(rect: drawRect).stroke()
            }

            image.unlockFocus()
            if let page = PDFPage(image: image) {
                document.insert(page, at: document.pageCount)
            }
        }

        guard document.write(to: outputURL) else {
            throw NSError(domain: "StepGuideExporter", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("导出 PDF 失败")])
        }
        return outputURL
    }
}
