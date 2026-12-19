import AppKit
import PDFKit

/// 与截图插件及 SDK 一同编译。使用合成图片，不请求录屏权限。
@main
struct StepGuideExportRegression {
    @MainActor
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let plugin = OneBoardScreenshotPluginEntry()
        let screen = CGRect(x: -1512, y: 40, width: 1512, height: 982)
        let right = CGRect(x: -650, y: 984, width: 650, height: 38)
        let pill = StepGuideStatusPanel.statusFrame(screen: screen, rightArea: right, topInset: 38)
        precondition(right.contains(pill) && pill.minX > right.minX)
        let plain = StepGuideStatusPanel.statusFrame(screen: screen, rightArea: nil, topInset: 0)
        precondition(screen.contains(plain) && plain.midX == screen.midX)
        precondition(plugin.performAction("stepGuideCount", payloadJSON: nil) == nil)
        precondition(plugin.performAction("isStepGuideRecording", payloadJSON: nil) == "false")
        precondition(plugin.performAction("stopStepGuideAndOpenEditor", payloadJSON: nil) != nil)
        precondition(!app.windows.contains { $0.isVisible })
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = NSImage(size: NSSize(width: 320, height: 180))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        image.unlockFocus()
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        let steps = (1...2).map { n in
            CapturedGuideStep(id: UUID(), index: n, title: "操作 \(n)", detail: "点击按钮",
                              appName: "Demo", controlHint: "Test", capturedAt: Date(),
                              normalizedPoint: CGPoint(x: Double(n) / 3, y: 0.5), originalPNGData: png)
        }
        let md = try StepGuideExporter.exportMarkdownBundle(title: "示例", steps: steps, destinationDirectory: folder)
        let text = try String(contentsOf: md, encoding: .utf8)
        for step in steps {
            let path = "assets/step_0\(step.index).png"
            let asset = try Data(contentsOf: folder.appendingPathComponent(path))
            precondition(text.contains(step.title) && text.contains("](\(path))"))
            precondition(NSImage(data: asset) != nil && asset != png)
        }
        let pdf = try StepGuideExporter.exportPDF(title: "示例", steps: steps, outputURL: folder.appendingPathComponent("guide.pdf"))
        precondition(PDFDocument(url: pdf)?.pageCount == steps.count)
        print("PASS: step guide actions, Markdown assets and PDF pages")
    }
}
