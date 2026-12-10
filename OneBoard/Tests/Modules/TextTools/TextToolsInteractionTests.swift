@testable import OneBoardTextTools
import AppKit
import XCTest
@testable import OneBoardKit

final class TextToolsInteractionTests: XCTestCase {
    @MainActor
    func testSwitchingToolsPreservesIndependentDraftsAndResults() {
        let model = TextToolsViewModel(tool: .json, input: "previous input")
        model.key = "secret"
        model.iv = "iv"
        model.output = "previous result"
        model.tool = .jwt
        XCTAssertEqual(model.input, "")
        XCTAssertEqual(model.output, "")
        XCTAssertEqual(model.key, "")
        XCTAssertEqual(model.iv, "")
        model.input = "jwt draft"
        model.tool = .jwt
        XCTAssertEqual(model.input, "jwt draft", "重复点击当前工具不丢失输入")
        model.tool = .json
        XCTAssertEqual(model.input, "previous input")
        XCTAssertEqual(model.output, "previous result")
        XCTAssertEqual(model.key, "secret")
        model.tool = .jwt
        XCTAssertEqual(model.input, "jwt draft")
        XCTAssertEqual(model.key, "")
        model.close()
        model.tool = .json
        XCTAssertEqual(model.input, "")

    }
}

extension TextToolsInteractionTests {
    @MainActor
    func testClosingAndReopeningToolboxRemembersSelectedColumn() throws {
        let key = TextToolsWindowManager.lastToolKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        let manager = TextToolsWindowManager()
        manager.show(tool: .timestamp)
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "OneBoard 工具箱" && $0.isVisible })
        window.close()
        manager.show()
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), TextTool.timestamp.rawValue)
        XCTAssertTrue(window.isVisible, "重新打开复用原窗口和内存草稿")
        window.close()
    }

    @MainActor
    func testSuspendingRetainsDraftAndResult() {
        let model = TextToolsViewModel(tool: .json, input: "aaa")
        model.output = "result"
        model.suspend()
        XCTAssertEqual(model.input, "aaa")
        XCTAssertEqual(model.output, "result")
        model.tool = .explainError
        XCTAssertEqual(model.input, "")
        model.input = "bbb"
        model.tool = .json
        XCTAssertEqual(model.input, "aaa")
        model.tool = .explainError
        XCTAssertEqual(model.input, "bbb")
    }

    @MainActor
    func testAllShortcutToolsReadBeforeOpenAndAutoRunAppropriately() async {
        for tool in TextTool.allCases {
            var read = false
            await TextToolShortcutAction.run(tool: tool, hasPermission: true, requestPermission: { XCTFail() },
                readText: { read = true; return "  selected text  " }, open: { text, run in
                    XCTAssertEqual(read, tool != .ip)
                    XCTAssertEqual(text, tool == .ip ? "" : "selected text")
                    XCTAssertEqual(run, tool != .crypto && tool != .ip)
                })
        }
    }
    @MainActor
    func testEmptySelectionOpensWithoutRequestAndMissingPermissionDoesNotRead() async {
        var opened = false, prompted = false
        await TextToolShortcutAction.run(tool: .explainError, hasPermission: true, requestPermission: { XCTFail() },
            readText: { " " }, open: { text, run in opened = true; XCTAssertEqual(text, ""); XCTAssertFalse(run) })
        XCTAssertTrue(opened)
        await TextToolShortcutAction.run(tool: .json, hasPermission: false, requestPermission: { prompted = true },
            readText: { XCTFail(); return "" }, open: { _, run in XCTAssertFalse(run) })
        XCTAssertTrue(prompted)
    }
    @MainActor
    func testLocalPasteRestoresSelectionAndSkipsClosedWindow() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let editor = NSTextView(frame: window.contentView!.bounds)
        editor.isRichText = false
        editor.string = "before OLD after"
        window.contentView = editor
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: 7, length: 3))
        let target = try XCTUnwrap(ClipboardLocalPasteTarget(window: window))
        let board = NSPasteboard.general
        let saved = board.pasteboardItems?.map { item in item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) { $0[$1] = item.data(forType: $1) } } ?? []
        defer {
            board.clearContents()
            board.writeObjects(saved.map { data in let item = NSPasteboardItem(); for (type, bytes) in data { item.setData(bytes, forType: type) }; return item })
            window.close()
        }
        board.clearContents(); board.setString("NEW", forType: .string)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertTrue(target.paste())
        XCTAssertEqual(editor.string, "before NEW after")
        window.close()
        XCTAssertFalse(target.paste())
    }
    @MainActor
    func testCoordinatorUsesCapturedLocalActionBeforeTargetIsCleared() async {
        var targetExists = true, pasted = false
        let entry = ClipboardEntry(contentType: "text", plainText: "hello", data: Data(), createdAt: Date())
        let coordinator = ClipboardPasteCoordinator(pasteboardWriter: { _ in }, targetAppProvider: { nil },
            closeClipboardWindow: { targetExists = false },
            localPasteActionProvider: {
                XCTAssertTrue(targetExists)
                return { XCTAssertFalse(targetExists); pasted = true }
            }, pasteAction: { _ in XCTFail("应用内粘贴不走系统模拟按键") })
        coordinator.paste(entry)
        for _ in 0..<100 where !pasted { await Task.yield() }
        XCTAssertTrue(pasted)
    }
}
