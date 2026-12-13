@testable import OneBoardTextTools
import AppKit
import XCTest
@testable import OneBoardKit

final class TextToolImageTests: XCTestCase {
    func testFourProtocolsContainRealImagePayload() throws {
        let image = AIImageAttachment(id: UUID(), name: "test.png", data: Data([1, 2, 3]), mimeType: "image/png")
        for format in [AIUpstreamAPIFormat.openAIChat, .openAIResponses, .anthropic, .geminiNative] {
            let profile = AIProviderProfile(client: .codex, title: "Test", baseURL: "https://example.com", model: "vision", apiFormat: format)
            let request = try ConfiguredAITranslationService.request(profile: profile, key: "test", prompt: "解释图片", images: [image])
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            let text = String(decoding: request.httpBody!, as: UTF8.self)
            XCTAssertTrue(text.contains("AQID"))
            switch format {
            case .openAIChat:
                let content = ((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
                XCTAssertEqual(content?.last?["type"] as? String, "image_url")
            case .openAIResponses:
                let content = ((body["input"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
                XCTAssertEqual(content?.last?["type"] as? String, "input_image")
            case .anthropic:
                let content = ((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
                XCTAssertEqual((content?.first?["source"] as? [String: Any])?["media_type"] as? String, "image/png")
            case .geminiNative:
                let parts = ((body["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])
                XCTAssertEqual((parts?.last?["inlineData"] as? [String: Any])?["mimeType"] as? String, "image/png")
            }
        }
    }
    func testRejectsInvalidAndOversizeImages() {
        XCTAssertThrowsError(try AIImageAttachment.prepare(data: Data("not an image".utf8), name: "test.png"))
        XCTAssertThrowsError(try AIImageAttachment.prepare(data: Data(count: AIImageAttachment.maxSourceBytes + 1), name: "test.png"))
    }
    @MainActor
    func testImageOnlyRequestAndSwitchInvalidation() async {
        var received = false
        let image = AIImageAttachment(id: UUID(), name: "test.png", data: Data([1]), mimeType: "image/png")
        let model = TextToolsViewModel(tool: .explainError, completeImages: { _, images, _ in
            received = images == [image]; return "解释结果"
        }, complete: { _, _ in XCTFail("图片不能被丢弃走纯文本请求"); return "" })
        model.images = [image]
        model.run()
        for _ in 0..<100 where model.busy { await Task.yield() }
        XCTAssertTrue(received)
        XCTAssertEqual(model.output, "解释结果")
        model.tool = .json
        XCTAssertTrue(model.images.isEmpty)
        XCTAssertTrue(model.output.isEmpty)
    }
}

extension TextToolImageTests {
    @MainActor
    func testNativeImageDropAndNormalization() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 12, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = try AIImageAttachment.prepare(data: data, name: "sample.png")
        XCTAssertEqual(attachment.mimeType, "image/png")
        XCTAssertNotNil(NSImage(data: attachment.data))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setData(data, forType: .png)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = ToolTextEditor.Editor(frame: window.contentView!.bounds)
        editor.allowsImages = true
        var count = 0
        editor.importImages = { count = $0.count }
        window.contentView = editor
        let session = ToolDraggingInfo(board: board, window: window)
        XCTAssertEqual(editor.draggingEntered(session), .copy)
        XCTAssertTrue(editor.prepareForDragOperation(session))
        XCTAssertTrue(editor.performDragOperation(session))
        XCTAssertEqual(count, 1)
    }
}

@MainActor
private final class ToolDraggingInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation = CGPoint(x: 20, y: 20)
    var draggedImageLocation: NSPoint { draggingLocation }
    nonisolated var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    init(board: NSPasteboard, window: NSWindow) { draggingPasteboard = board; draggingDestinationWindow = window }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
